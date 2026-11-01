import {createServer,type Socket} from 'node:net';
import {mkdir,readFile,writeFile,rename,unlink,rmdir,lstat,chmod,readdir} from 'node:fs/promises';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {OpenClawServiceOwner,OpenClawServiceError,privateBytes,privateDirectory,readServiceManifest,validateDesktopAdmission,launchOwnedGateway,type OpenClawSession} from './openclaw-service-owner.js';

const MAX=12*1024*1024;
const errorValue=(error:unknown)=>error instanceof OpenClawServiceError?{code:error.code,uncertain:error.uncertain}:{code:'service_unavailable',uncertain:true};
function processStart(pid:number){return execFileSync('/bin/ps',['-p',String(pid),'-o','lstart='],{encoding:'utf8'}).trim();}
export async function runOpenClawService(root:string,manifestPath:string){
 await privateDirectory(root);const directory=join(root,'owner');await privateDirectory(directory);
 const initial=JSON.parse((await privateBytes(join(directory,'owner.json'),8192)).toString('utf8'));
 const loaded=await readServiceManifest(manifestPath,false),manifest=loaded.manifest;
 if(initial.manifestDigest!==loaded.digest||initial.manifestPath!==manifestPath)throw new Error('Service startup identity mismatch');
 const socketPath=join(root,'control.sock'),receipts=join(root,'receipts');await privateDirectory(receipts,true);
 const record={...initial,pid:process.pid,processStart:processStart(process.pid),serviceEpoch:'',bootSessionUUID:execFileSync('/usr/sbin/sysctl',['-n','kern.bootsessionuuid'],{encoding:'utf8'}).trim(),activeSession:undefined as undefined|{sessionId:string;controllerSHA256:string},gateway:undefined as undefined|{pid:number;processStart:string}};
 let storeTail=Promise.resolve();
 function store(){const bytes=JSON.stringify(record);storeTail=storeTail.then(async()=>{const path=join(directory,'owner.json'),temp=join(directory,'owner.tmp');await writeFile(temp,bytes,{mode:0o600});await rename(temp,path);});return storeTail;}
 const sockets=new Set<Socket>();let stopping=false;let abandonment:NodeJS.Timeout|undefined;
 const owner=new OpenClawServiceOwner(async signal=>{try{const checked=await readServiceManifest(manifestPath);if(checked.digest!==loaded.digest)throw new Error('Changed manifest');}catch{throw new OpenClawServiceError('configuration_mismatch','Private browser release integrity verification failed');}if(signal.aborted)throw new OpenClawServiceError('service_unavailable','Browser startup cancelled');return launchOwnedGateway(manifest,directory,signal,async pid=>{record.gateway={pid,processStart:processStart(pid)};await store();});},a=>validateDesktopAdmission(a,manifest.desktopLeasePath),async()=>{await owner.close();},async lease=>{
  const file=join(receipts,lease.serviceEpoch+'-'+lease.sessionId+'.json');await writeFile(file,JSON.stringify({version:1,...lease,release:manifest.release,manifestDigest:loaded.digest,cleanup:'confirmed',retiredAt:new Date().toISOString()}),{mode:0o600,flag:'wx'}).catch(async error=>{if(error.code!=='EEXIST')throw error;const receipt=JSON.parse((await privateBytes(file,4096)).toString('utf8'));if(receipt.serviceEpoch!==lease.serviceEpoch||receipt.sessionId!==lease.sessionId||receipt.cleanup!=='confirmed')throw error;});record.activeSession=undefined;await store();
 },async(lease,admission)=>{record.activeSession={sessionId:lease.sessionId,controllerSHA256:createHash('sha256').update(admission.token).digest('hex')};await store();});record.serviceEpoch=owner.epoch;await store();
 const server=createServer(socket=>{
  sockets.add(socket);socket.setNoDelay(true);let client:string|undefined;let buffer=Buffer.alloc(0),handshake=false;const activeIds=new Set<number>();const pending=new Map<number,{abort:AbortController;settled:Promise<void>}>();
  const send=(value:unknown)=>{if(!socket.destroyed)socket.write(JSON.stringify(value)+'\n');};
  const handle=async(message:any)=>{
   const id=message?.id;if(!Number.isSafeInteger(id)||id<1||activeIds.has(id)||activeIds.size>=64)return socket.destroy();activeIds.add(id);
   try{
    if(message.method==='hello'){
     if(handshake||message.manifestDigest!==loaded.digest)throw new OpenClawServiceError('configuration_mismatch','Service release changed');handshake=true;client=owner.register();if(abandonment){clearTimeout(abandonment);abandonment=undefined;}send({id,result:{version:1,...owner.status(),clientId:client,release:manifest.release}});return;
    }
    if(!client)throw new OpenClawServiceError('invalid_request','Handshake required');
    if(message.method==='cancel'){const request=pending.get(message.requestId);request?.abort.abort();await request?.settled;send({id,result:{cancelled:true}});return;}
    if(message.method==='acquire'){
     const abort=new AbortController();let finish!:()=>void;const settled=new Promise<void>(resolve=>finish=resolve);pending.set(id,{abort,settled});try{send({id,result:await owner.acquire(client,message.admission,abort.signal,message.sessionId)});}finally{try{if(abort.signal.aborted)await owner.retireClient(client);}finally{pending.delete(id);finish();}}return;
    }
    if(message.method==='request'){
     const abort=new AbortController();let finish!:()=>void;const settled=new Promise<void>(resolve=>finish=resolve);pending.set(id,{abort,settled});try{send({id,result:await owner.request(client,message.lease,message.request,abort.signal)});}finally{pending.delete(id);finish();}return;
    }
    if(message.method==='retire'){
     const lease=message.lease as OpenClawSession;
     if(lease?.serviceEpoch!==owner.epoch){
      if(!/^[a-f\d-]{36}$/.test(lease?.serviceEpoch??'')||!/^[a-f\d-]{36}$/.test(lease?.sessionId??''))throw new OpenClawServiceError('cleanup_unconfirmed','Invalid old retirement identity',true);
      const receipt=JSON.parse((await privateBytes(join(receipts,lease.serviceEpoch+'-'+lease.sessionId+'.json'),4096)).toString('utf8'));if(receipt.cleanup!=='confirmed'||receipt.serviceEpoch!==lease.serviceEpoch||receipt.sessionId!==lease.sessionId)throw new OpenClawServiceError('cleanup_unconfirmed','Exact prior cleanup receipt missing',true);
     }else await owner.retryRetirement(client,lease,message.admission);
     send({id,result:{cleanup:'confirmed',serviceEpoch:lease.serviceEpoch,sessionId:lease.sessionId}});return;
    }
    if(message.method==='close'){await owner.unregister(client);client=undefined;send({id,result:{closed:true,last:owner.status().clients===0,serviceEpoch:owner.epoch}});socket.end();if(owner.status().clients===0)void stop().catch(()=>{});return;}
    if(message.method==='status'){send({id,result:owner.status()});return;}
    throw new OpenClawServiceError('invalid_request','Unknown service method');
   }catch(error){send({id,error:errorValue(error)});}finally{activeIds.delete(id);}
  };
  socket.on('data',bytes=>{buffer=Buffer.concat([buffer,bytes]);if(buffer.length>MAX){socket.destroy();return;}for(;;){const end=buffer.indexOf(10);if(end<0)break;const line=buffer.subarray(0,end);buffer=buffer.subarray(end+1);try{const value=JSON.parse(line.toString('utf8'));void handle(value);}catch{socket.destroy();return;}}});
  socket.once('close',()=>{sockets.delete(socket);for(const request of pending.values())request.abort.abort();if(client)void owner.unregister(client).then(()=>{if(owner.status().clients===0)void stop().catch(()=>{});},()=>{});});socket.on('error',()=>{});
 });
 async function stop(){if(stopping)return;stopping=true;try{await owner.close();for(const socket of sockets)socket.end();await new Promise<void>(resolve=>server.close(()=>resolve()));const latest=JSON.parse((await privateBytes(join(directory,'owner.json'),8192)).toString('utf8'));if(latest.serviceEpoch!==owner.epoch||latest.pid!==process.pid)throw new Error('Service cleanup identity changed');const allowed=new Set(['gateway.json','gateway.json.last-good','gateway.log','owner.json']);if((await readdir(directory)).some(file=>!allowed.has(file)))throw new Error('Unexpected owned service file; cleanup remains fenced');for(const file of ['gateway.json','gateway.json.last-good','gateway.log','owner.json'])await unlink(join(directory,file)).catch(error=>{if(error.code!=='ENOENT')throw error;});await rmdir(directory);if(abandonment)clearTimeout(abandonment);}catch(error){stopping=false;throw error;}}
 process.on('SIGTERM',()=>{void stop().then(()=>process.exit(0),()=>process.exitCode=1);});process.on('SIGINT',()=>{void stop().then(()=>process.exit(0),()=>process.exitCode=1);});
 await new Promise<void>((resolve,reject)=>{server.once('error',reject);server.listen(socketPath,()=>{void chmod(socketPath,0o600).then(resolve,reject);});});
 abandonment=setTimeout(()=>{if(owner.status().clients===0)void stop().catch(()=>{});},10000);abandonment.unref();
}
if(process.argv[1]?.endsWith('openclaw-service-main.js')){
 const root=process.argv[2],manifest=process.argv[3];if(!root||!manifest)process.exitCode=1;else void runOpenClawService(root,manifest).catch(()=>{process.exitCode=1;});
}
