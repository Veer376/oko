import {createHash,randomBytes,randomUUID} from 'node:crypto';
import {constants} from 'node:fs';
import {open,mkdir,lstat,readFile,writeFile,unlink,realpath} from 'node:fs/promises';
import {isAbsolute,join,relative,resolve} from 'node:path';
import {spawn,type ChildProcess} from 'node:child_process';
import {connect} from 'node:net';

export type OpenClawAdmission={token:string;pid:number;bootSessionUUID:string;desktopLeasePath:string};
export type OpenClawServiceManifest={version:1;release:string;profile:string;node:string;nodeSHA256:string;packageRoot:string;runtimeRoot?:string;stateRoot:string;gatewayPort:number;apiPort:number;relayPort:number;desktopLeasePath:string;files:Record<string,string>;inventory?:{path:string;sha256:string};upstreamVersion:string;upstreamCommit:string;extension?:{path:string;id:string;version:string;files:Record<string,string>}};
export type ServiceHttpRequest={method:string;path:string;body?:unknown;query?:Record<string,unknown>};
export type ServiceHttpResponse={status:number;body:unknown};
export class OpenClawServiceError extends Error {
 constructor(readonly code:'service_unavailable'|'service_busy'|'stale_session'|'cleanup_unconfirmed'|'configuration_mismatch'|'invalid_request',message:string,readonly uncertain=false){super(message);}
}
export interface OwnedOpenClawGateway {request(request:ServiceHttpRequest,signal:AbortSignal):Promise<ServiceHttpResponse>;retire():Promise<void>;close():Promise<void>}
export type GatewayFactory=(signal:AbortSignal)=>Promise<OwnedOpenClawGateway>;
export type OpenClawSession={serviceEpoch:string;sessionId:string};
type Session=OpenClawSession&{client:string;admission:OpenClawAdmission;live:boolean;abort:AbortController;pending:Set<Promise<unknown>>;startup?:Promise<void>;retirement?:Promise<void>;uncertain:boolean};
const failure=(code:ConstructorParameters<typeof OpenClawServiceError>[0],message:string,uncertain=false)=>new OpenClawServiceError(code,message,uncertain);
const UUID=/^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/i;
export async function privateBytes(path:string,limit=16*1024*1024):Promise<Buffer>{
 const file=await open(path,constants.O_RDONLY|constants.O_NOFOLLOW);
 try{const s=await file.stat();if(!s.isFile()||s.uid!==process.getuid?.()||(s.mode&0o077)||s.size>limit)throw failure('configuration_mismatch','An owned private regular file is required');return await file.readFile();}finally{await file.close();}
}
export async function privateDirectory(path:string,create=false){
 if(!isAbsolute(path))throw failure('configuration_mismatch','Absolute private directory required');if(create)await mkdir(path,{recursive:true,mode:0o700});
 const s=await lstat(path);if(!s.isDirectory()||s.isSymbolicLink()||s.uid!==process.getuid?.()||(s.mode&0o077))throw failure('configuration_mismatch','Owned private directory required');
}
export async function validateDesktopAdmission(admission:OpenClawAdmission,path:string){
 if(!admission||!UUID.test(admission.token)||!UUID.test(admission.bootSessionUUID)||!Number.isSafeInteger(admission.pid)||admission.pid<1||admission.desktopLeasePath!==path)throw failure('stale_session','Desktop admission is invalid');
 await privateDirectory(path);const record=JSON.parse((await privateBytes(join(path,'owner.json'),2048)).toString('utf8'));
 if(record.version!==1||record.token!==admission.token||record.pid!==admission.pid||record.bootSessionUUID!==admission.bootSessionUUID)throw failure('stale_session','Desktop admission no longer owns control');
}
export function validateServiceRoute(request:ServiceHttpRequest){
 if(!request||!['GET','POST','DELETE'].includes(request.method)||typeof request.path!=='string')throw failure('invalid_request','Unsupported browser service request');
 const gets=new Set(['/','/tabs','/tabs/current','/tabs/popups','/snapshot','/dialogs','/downloads','/screenshot']);
 const posts=new Set(['/tabs/open','/act','/navigate','/navigation','/hooks/dialog','/hooks/file-chooser','/download','/wait/download','/screenshot']);
 if(!(request.method==='GET'&&gets.has(request.path)||request.method==='POST'&&posts.has(request.path)||request.method==='DELETE'&&/^\/tabs\/[A-Za-z\d_-]{1,256}$/.test(request.path)))throw failure('invalid_request','Only supported browser HTTP routes may be forwarded');
 if(request.query!==undefined&&(typeof request.query!=='object'||request.query===null||Array.isArray(request.query)))throw failure('invalid_request','Invalid browser query');
 if(request.body&&typeof request.body==='object'&&Object.hasOwn(request.body,'profile'))throw failure('invalid_request','Browser profile is owned by the service');
 if(request.query&&Object.hasOwn(request.query,'profile'))throw failure('invalid_request','Browser profile is owned by the service');
 if(Buffer.byteLength(JSON.stringify(request))>2*1024*1024)throw failure('invalid_request','Browser request limit exceeded');
}

/** One owner of browser resources. It never releases the native DesktopLease. */
export class OpenClawServiceOwner {
 readonly epoch=randomUUID();private clients=new Set<string>();private current?:Session;private gateway?:OwnedOpenClawGateway;private closing?:Promise<void>;private closed=false;private retired=new Set<string>();
 constructor(private readonly createGateway:GatewayFactory,private readonly authorize:(a:OpenClawAdmission)=>Promise<void>,private readonly idle:()=>void|Promise<void>=()=>{},private readonly recordRetirement:(lease:OpenClawSession)=>Promise<void>=async()=>{},private readonly recordAdmission:(lease:OpenClawSession,admission:OpenClawAdmission)=>Promise<void>=async()=>{}){}
 register(){if(this.closed)throw failure('service_unavailable','Browser service is closing');const id=randomUUID();this.clients.add(id);return id;}
 status(){return {serviceEpoch:this.epoch,clients:this.clients.size,active:!!this.current,cleanup:this.current&&!this.current.live?'unconfirmed':'confirmed',gatewayStarted:!!this.gateway};}
 async acquire(client:string,admission:OpenClawAdmission,signal=new AbortController().signal,requestedSessionId?:string):Promise<OpenClawSession>{
  if(requestedSessionId!==undefined&&!UUID.test(requestedSessionId))throw failure('invalid_request','Invalid browser acquisition identity');
  if(this.closed||!this.clients.has(client)||signal.aborted)throw failure('service_unavailable','Browser client is unavailable');
  if(this.current){const current=this.current;if(current.client===client&&current.live&&current.admission.token===admission.token){await current.startup;this.assert(current);await this.authorize(admission);this.assert(current);return {serviceEpoch:this.epoch,sessionId:current.sessionId};}throw failure('service_busy','Browser work belongs to another controller or cleanup is unconfirmed');}
  const session:Session={serviceEpoch:this.epoch,sessionId:requestedSessionId??randomUUID(),client,admission:{...admission},live:true,abort:new AbortController(),pending:new Set(),uncertain:false};this.current=session;
  const cancel=()=>{session.live=false;session.abort.abort();};signal.addEventListener('abort',cancel,{once:true});
  session.startup=(async()=>{
   await this.authorize(admission);this.assert(session);await this.recordAdmission({serviceEpoch:this.epoch,sessionId:session.sessionId},admission);this.assert(session);
   if(!this.gateway)this.gateway=await this.createGateway(session.abort.signal);
   this.assert(session);await this.authorize(admission);this.assert(session);
  })();
  try{await session.startup;return {serviceEpoch:this.epoch,sessionId:session.sessionId};}
  catch(error){session.live=false;session.abort.abort();if(error instanceof OpenClawServiceError&&!error.uncertain&&!this.gateway){if(this.current===session)this.current=undefined;}else session.uncertain=true;throw error;}
  finally{signal.removeEventListener('abort',cancel);}
 }
 private assert(session:Session){if(this.closed||this.current!==session||!session.live||session.abort.signal.aborted||session.uncertain)throw failure('stale_session','Browser session retired',session.uncertain);}
 private session(client:string,lease:OpenClawSession,live=true){const session=this.current;if(!session||session.client!==client||session.sessionId!==lease?.sessionId||lease.serviceEpoch!==this.epoch)throw failure('stale_session','Browser session identity changed');if(live)this.assert(session);return session;}
 async request(client:string,lease:OpenClawSession,request:ServiceHttpRequest,signal=new AbortController().signal):Promise<ServiceHttpResponse>{
  validateServiceRoute(request);const session=this.session(client,lease);if(signal.aborted)throw failure('stale_session','Browser request cancelled before forwarding');
  const action=(async()=>{
   await this.authorize(session.admission);this.assert(session);if(signal.aborted)throw failure('stale_session','Browser request cancelled before forwarding');
   if(!this.gateway)throw failure('service_unavailable','Browser service is unavailable');
   const mutation=request.method!=='GET';let dispatched=false;
   try{dispatched=true;const value=await this.gateway.request(request,AbortSignal.any([signal,session.abort.signal]));
    this.assert(session);if(signal.aborted)throw failure('stale_session','Browser request cancelled after forwarding');
    // Preserve the upstream receipt before fencing later work on an uncertain mutation.
    if(mutation&&value.status>=500)session.uncertain=true;return value;
   }catch(error){if(mutation&&dispatched)session.uncertain=true;throw error;}
  })();session.pending.add(action);try{return await action;}finally{session.pending.delete(action);}
 }
 retire(client:string,lease:OpenClawSession):Promise<void>{
  // An old receipt is idempotent and can never retire a newer controller.
  const session=this.current;if(!session||session.sessionId!==lease?.sessionId||lease.serviceEpoch!==this.epoch){if(lease?.serviceEpoch===this.epoch&&this.retired.has(lease.sessionId))return Promise.resolve();return Promise.reject(failure('cleanup_unconfirmed','Exact browser retirement receipt is unavailable',true));}if(session.client!==client)return Promise.reject(failure('cleanup_unconfirmed','Browser session belongs to another client',true));
  if(session.retirement)return session.retirement;session.live=false;session.abort.abort();
  const retirement=(async()=>{
   await session.startup?.catch(()=>{});
   if(this.gateway)await this.gateway.retire();else if(session.uncertain)throw failure('cleanup_unconfirmed','Browser startup cleanup is unconfirmed',true);
   await Promise.allSettled([...session.pending]);await this.recordRetirement({serviceEpoch:session.serviceEpoch,sessionId:session.sessionId});this.retired.add(session.sessionId);if(this.retired.size>4096)this.retired.delete(this.retired.values().next().value!);if(this.current===session)this.current=undefined;
  })();session.retirement=retirement;void retirement.catch(()=>{session.uncertain=true;if(session.retirement===retirement)session.retirement=undefined;});return retirement;
 }
 async unregister(client:string){
  if(!this.clients.has(client))return;this.clients.delete(client);const current=this.current;if(current?.client===client)await this.retire(client,current);
  if(!this.clients.size&&!this.current)await this.idle();
 }
 async retireClient(client:string){const session=this.current;if(session?.client===client)await this.retire(client,session);}
 async retryRetirement(client:string,lease:OpenClawSession,admission:OpenClawAdmission){const session=this.current;if(session&&session.sessionId===lease.sessionId&&lease.serviceEpoch===this.epoch&&session.client!==client){if(session.live||this.clients.has(session.client)||admission.token!==session.admission.token||admission.pid!==session.admission.pid||admission.bootSessionUUID!==session.admission.bootSessionUUID)throw failure('cleanup_unconfirmed','Browser cleanup belongs to another controller',true);await this.authorize(admission);if(this.closed||!this.clients.has(client)||this.current!==session||session.live||this.clients.has(session.client))throw failure('cleanup_unconfirmed','Browser cleanup ownership changed while authorizing',true);session.client=client;}return this.retire(client,lease);}
 close():Promise<void>{if(this.closing)return this.closing;this.closed=true;const closing=(async()=>{const current=this.current;if(current)await this.retire(current.client,current);this.closed=true;await this.gateway?.close();this.gateway=undefined;this.clients.clear();})();this.closing=closing;void closing.catch(()=>{if(this.closing===closing)this.closing=undefined;});return closing;}
}

export async function readServiceManifest(path:string,verifyFiles=true):Promise<{manifest:OpenClawServiceManifest;digest:string}>{
 const bytes=await privateBytes(path);const m=JSON.parse(bytes.toString('utf8')) as OpenClawServiceManifest;
 if(m.version!==1||typeof m.release!=='string'||!/^[-\w.]{1,128}$/.test(m.release)||typeof m.profile!=='string'||!/^[-\w]{1,80}$/.test(m.profile)||!/^\d{4}\.\d{1,2}\.\d{1,2}$/.test(m.upstreamVersion)||!/^([a-f\d]{40}|[a-f\d]{64})$/.test(m.upstreamCommit)||!m.files||typeof m.files!=='object'||Array.isArray(m.files))throw failure('configuration_mismatch','Invalid OpenClaw release manifest');
 for(const key of ['node','packageRoot','stateRoot','desktopLeasePath'] as const)if(typeof m[key]!=='string'||!isAbsolute(m[key]))throw failure('configuration_mismatch','Absolute release paths required');
 const runtime=m.runtimeRoot??m.packageRoot;if(!isAbsolute(runtime)||relative(runtime,m.packageRoot).startsWith('..')||m.apiPort!==m.gatewayPort+2||new Set([m.gatewayPort,m.apiPort,m.relayPort]).size!==3||[m.gatewayPort,m.apiPort,m.relayPort].some(v=>!Number.isSafeInteger(v)||v<1024||v>65535))throw failure('configuration_mismatch','Invalid runtime or listener configuration');
 let files=m.files;
 if(m.inventory){
  if(!isAbsolute(m.inventory.path)||!/^[a-f\d]{64}$/.test(m.inventory.sha256))throw failure('configuration_mismatch','Invalid runtime inventory pointer');
  if(verifyFiles){const bytes=await privateBytes(m.inventory.path,64*1024*1024);if(createHash('sha256').update(bytes).digest('hex')!==m.inventory.sha256)throw failure('configuration_mismatch','Runtime inventory integrity mismatch');files=JSON.parse(bytes.toString('utf8'));if(!files||typeof files!=='object'||Array.isArray(files))throw failure('configuration_mismatch','Invalid runtime inventory');}
 }
 const entry=relative(runtime,join(m.packageRoot,'openclaw.mjs'));if(!m.files[entry])throw failure('configuration_mismatch','Public CLI entrypoint is absent from release inventory');
 const entries=Object.entries(files);for(const [name,hash] of entries)if(!name||isAbsolute(name)||name.split(/[\\/]/).includes('..')||!/^([a-f\d]{64})$/.test(hash))throw failure('configuration_mismatch','Invalid release inventory');
 if(verifyFiles){let at=0;await Promise.all(Array.from({length:Math.min(16,entries.length)},async()=>{for(;;){const index=at++;if(index>=entries.length)return;const [name,hash]=entries[index],file=join(runtime,name),stat=await lstat(file);if(!stat.isFile()||stat.isSymbolicLink()||createHash('sha256').update(await readFile(file)).digest('hex')!==hash)throw failure('configuration_mismatch','OpenClaw release integrity mismatch');}}));}
 if(m.extension){
  const extension=m.extension;if(!isAbsolute(extension.path)||!/^([a-p]{32})$/.test(extension.id)||typeof extension.version!=='string'||!extension.files||typeof extension.files!=='object'||Array.isArray(extension.files))throw failure('configuration_mismatch','Invalid extension inventory');
  if(verifyFiles)await privateDirectory(extension.path);
  for(const [name,hash] of Object.entries(extension.files)){if(!name||isAbsolute(name)||name.split(/[\\/]/).includes('..')||!/^[a-f\d]{64}$/.test(hash))throw failure('configuration_mismatch','Invalid extension inventory');if(verifyFiles){const path=join(extension.path,name),info=await lstat(path);if(!info.isFile()||info.isSymbolicLink()||createHash('sha256').update(await readFile(path)).digest('hex')!==hash)throw failure('configuration_mismatch','Extension release integrity mismatch');}}
 }
 if(!/^[a-f\d]{64}$/.test(m.nodeSHA256)||verifyFiles&&createHash('sha256').update(await readFile(m.node)).digest('hex')!==m.nodeSHA256)throw failure('configuration_mismatch','Pinned Node integrity mismatch');
 return {manifest:m,digest:createHash('sha256').update(bytes).digest('hex')};
}

export async function ownedScreenshot(stateRoot:string,input:unknown):Promise<{dataURL:string}>{
 const value=input as {path?:unknown};if(typeof value?.path!=='string')throw failure('service_unavailable','Screenshot artifact unavailable');
 const directory=await realpath(join(stateRoot,'media','browser')),actual=await realpath(value.path);
 if(relative(directory,actual).startsWith('..')||isAbsolute(relative(directory,actual)))throw failure('configuration_mismatch','Screenshot artifact is outside the owned browser store');
 const file=await open(actual,constants.O_RDONLY|constants.O_NOFOLLOW);
 try{const info=await file.stat();if(!info.isFile()||info.uid!==process.getuid?.()||info.size<4||info.size>5*1024*1024)throw failure('configuration_mismatch','Invalid screenshot artifact');const bytes=await file.readFile();const type=bytes[0]===137&&bytes.subarray(1,4).toString()==='PNG'?'png':bytes[0]===255&&bytes[1]===216?'jpeg':undefined;if(!type)throw failure('configuration_mismatch','Unrecognized screenshot artifact');return {dataURL:'data:image/'+type+';base64,'+bytes.toString('base64')};}finally{await file.close();}
}

async function listenerOpen(port:number){return new Promise<boolean>(resolve=>{const socket=connect(port,'127.0.0.1');const finish=(value:boolean)=>{socket.destroy();resolve(value);};socket.once('connect',()=>finish(true));socket.once('error',()=>finish(false));socket.setTimeout(500,()=>finish(true));});}

export async function launchOwnedGateway(manifest:OpenClawServiceManifest,ownerRoot:string,signal:AbortSignal,onStarted?:(pid:number)=>Promise<void>):Promise<OwnedOpenClawGateway>{
 if(signal.aborted)throw failure('service_unavailable','Browser startup cancelled');
 for(const port of [manifest.gatewayPort,manifest.apiPort,manifest.relayPort])if(await listenerOpen(port))throw failure('service_unavailable','A private browser listener port is occupied; no process started');
 if(signal.aborted)throw failure('service_unavailable','Browser startup cancelled');
 await privateDirectory(manifest.stateRoot,true);await privateDirectory(join(manifest.stateRoot,'credentials'),true);
 const token=randomBytes(32).toString('hex');const configPath=join(ownerRoot,'gateway.json');
 const config={gateway:{mode:'local',bind:'loopback',port:manifest.gatewayPort,auth:{mode:'token',token}},browser:{enabled:true,defaultProfile:manifest.profile,profiles:{[manifest.profile]:{driver:'extension',cdpPort:manifest.relayPort}},extensionRelay:{allowLegacyAuth:false},ssrfPolicy:{allowedHostnames:['127.0.0.1','localhost']}},discovery:{mdns:{mode:'off'}},cron:{enabled:false}};
 await writeFile(configPath,JSON.stringify(config),{mode:0o600,flag:'wx'});
 const log=await open(join(ownerRoot,'gateway.log'),'wx',0o600);
 let child:ChildProcess;try{child=spawn(manifest.node,[join(manifest.packageRoot,'openclaw.mjs'),'gateway','run','--port',String(manifest.gatewayPort),'--bind','loopback','--allow-unconfigured'],{cwd:manifest.packageRoot,env:{HOME:process.env.HOME,PATH:process.env.PATH??'/usr/bin:/bin',TMPDIR:process.env.TMPDIR,OPENCLAW_STATE_DIR:manifest.stateRoot,OPENCLAW_CONFIG_PATH:configPath,OPENCLAW_OAUTH_DIR:join(manifest.stateRoot,'credentials'),OPENCLAW_EAGER_BROWSER_CONTROL_SERVER:'1',OPENCLAW_NO_RESPAWN:'1'},stdio:['ignore',log.fd,log.fd]});}finally{await log.close();}
 let exited=false,spawnError=false;const ended=new Promise<void>(resolve=>{child.once('exit',()=>{exited=true;resolve();});child.once('error',()=>{spawnError=true;exited=true;resolve();});});
 const request=async(request:ServiceHttpRequest,signal:AbortSignal):Promise<ServiceHttpResponse>=>{
  if(exited)throw failure('service_unavailable','Owned Gateway is unavailable',true);const url=new URL(request.path,'http://127.0.0.1:'+manifest.apiPort);url.searchParams.set('profile',manifest.profile);for(const [key,value]of Object.entries(request.query??{}))if(value!==undefined)url.searchParams.set(key,String(value));
  const response=await fetch(url,{method:request.method,headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},body:request.body===undefined?undefined:JSON.stringify(request.body),redirect:'error',signal});
  const reader=response.body?.getReader();if(!reader)throw failure('service_unavailable','Browser response unavailable',true);const parts:Uint8Array[]=[];let size=0;try{while(true){const part=await reader.read();if(part.done)break;size+=part.value.length;if(size>8*1024*1024){await reader.cancel();throw failure('service_unavailable','Browser response limit exceeded',true);}parts.push(part.value);}}finally{reader.releaseLock();}
  let body:unknown;try{body=JSON.parse(Buffer.concat(parts).toString('utf8'));}catch{throw failure('service_unavailable','Browser response was not valid JSON',true);}if(response.ok&&request.path==='/screenshot')body={...(body as object),...await ownedScreenshot(manifest.stateRoot,body)};return {status:response.status,body};
 };
 const close=async()=>{if(!exited){child.kill('SIGTERM');let timer:NodeJS.Timeout|undefined;try{await Promise.race([ended,new Promise<void>((_,reject)=>timer=setTimeout(()=>reject(failure('cleanup_unconfirmed','Owned Gateway exit unconfirmed',true)),10000))]);}finally{if(timer)clearTimeout(timer);}}if(!exited)throw failure('cleanup_unconfirmed','Owned Gateway exit unconfirmed',true);for(const port of [manifest.gatewayPort,manifest.apiPort,manifest.relayPort]){const open=await listenerOpen(port);if(open)throw failure('cleanup_unconfirmed','Owned browser listener retirement unconfirmed',true);}};
 try{
  if(child.pid)await onStarted?.(child.pid);const deadline=Date.now()+10000;
  for(;;){if(signal.aborted)throw failure('service_unavailable','Browser startup cancelled');if(exited)throw failure('service_unavailable',spawnError?'Owned Gateway could not start':'Owned Gateway exited during startup');try{const value=await request({method:'GET',path:'/'},AbortSignal.any([signal,AbortSignal.timeout(1000)]));const body=value.body as any;if(value.status===200&&body.driver==='extension'&&body.attachOnly===true)break;}catch(error){if(signal.aborted)throw error;}if(Date.now()>=deadline)throw failure('service_unavailable','Owned browser API did not become ready');await new Promise(r=>setTimeout(r,100));}
 }catch(error){try{await close();}catch{throw failure('cleanup_unconfirmed','Browser startup cleanup unconfirmed',true);}for(const path of [configPath,join(ownerRoot,'gateway.log')])await unlink(path).catch(error=>{if(error.code!=='ENOENT')throw error;});throw error instanceof OpenClawServiceError?error:failure('service_unavailable','Browser startup failed');}
 return {request,retire:async()=>{const value=await request({method:'POST',path:'/stop'},AbortSignal.timeout(12000));const body=value.body as any;if(value.status!==200||body.ok!==true||typeof body.stopped!=='boolean'||body.profile!==manifest.profile)throw failure('cleanup_unconfirmed','Owned profile cleanup receipt unverified',true);},close};
}
