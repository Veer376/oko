import {connect,type Socket} from 'node:net';
import {spawn} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {join} from 'node:path';
import {mkdir,writeFile,lstat} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import {recoverCrashedOpenClaw} from './openclaw-service-recovery.js';
import {OpenClawServiceError,privateBytes,privateDirectory,readServiceManifest,type OpenClawAdmission,type OpenClawSession,type ServiceHttpResponse} from './openclaw-service-owner.js';
export {OpenClawServiceError};
export type {OpenClawAdmission,OpenClawSession,OpenClawServiceManifest,ServiceHttpResponse} from './openclaw-service-owner.js';
type Context={signal:AbortSignal;authorize?:()=>void};
export interface OpenClawServiceClientOptions {root:string;manifestPath:string;admission:()=>OpenClawAdmission;startupTimeoutMs?:number;acquisitionTimeoutMs?:number;requestTimeoutMs?:number;spawnService?:(root:string,manifestPath:string)=>void}
type Pending={resolve:(v:any)=>void;reject:(e:Error)=>void;timer:NodeJS.Timeout;mutation:boolean};
const unavailable=(uncertain=false)=>new OpenClawServiceError('service_unavailable','Private browser service unavailable',uncertain);
export class OpenClawServiceClient {
 private identity?:{browserRelease:string;serviceEpoch:string};
 get diagnosticIdentity(){return this.identity?{...this.identity}:undefined;}
 private socket?:Socket;private connecting?:Promise<void>;private sequence=0;private pending=new Map<number,Pending>();private lease?:OpenClawSession;private acquisition?:Promise<OpenClawSession>;private retirement?:Promise<void>;private closed=false;
 constructor(private readonly options:OpenClawServiceClientOptions){}
 private disconnected(socket:Socket){if(this.socket!==socket)return;this.socket=undefined;for(const p of this.pending.values()){clearTimeout(p.timer);p.reject(unavailable(p.mutation));}this.pending.clear();}
 private async open(){
  if(this.closed)throw unavailable();if(this.socket&&!this.socket.destroyed)return;if(this.connecting)return this.connecting;
  const connecting=(async()=>{
   await privateDirectory(this.options.root,true);const loaded=await readServiceManifest(this.options.manifestPath,false);const socketPath=join(this.options.root,'control.sock');
   const attach=()=>new Promise<Socket>((resolve,reject)=>{const socket=connect(socketPath);socket.once('connect',()=>resolve(socket));socket.once('error',error=>{socket.destroy();reject(error);});});
   let socket:Socket|undefined;try{socket=await attach();}catch(error:any){if(!['ENOENT','ECONNREFUSED'].includes(error.code))throw unavailable();}
   if(!socket){
    let starter=false;try{await mkdir(join(this.options.root,'owner'),{mode:0o700});starter=true;}catch(error:any){if(error.code!=='EEXIST')throw unavailable();}
    if(!starter&&this.lease){await recoverCrashedOpenClaw(this.options.root,this.options.manifestPath,this.lease,this.options.admission());await mkdir(join(this.options.root,'owner'),{mode:0o700});starter=true;}
    if(starter){await writeFile(join(this.options.root,'owner','owner.json'),JSON.stringify({version:1,starterPID:process.pid,manifestPath:this.options.manifestPath,manifestDigest:loaded.digest,startupId:randomUUID()}),{mode:0o600,flag:'wx'});
     if(this.options.spawnService)this.options.spawnService(this.options.root,this.options.manifestPath);else{const child=spawn(process.execPath,[fileURLToPath(new URL('./openclaw-service-main.js',import.meta.url)),this.options.root,this.options.manifestPath],{detached:true,stdio:'ignore',env:{HOME:process.env.HOME,PATH:process.env.PATH,TMPDIR:process.env.TMPDIR}});child.on('error',()=>{});child.unref();}
    }
    const deadline=Date.now()+(this.options.startupTimeoutMs??12000);for(;;){if(this.closed)throw unavailable();try{socket=await attach();break;}catch{}if(Date.now()>=deadline)throw new OpenClawServiceError('cleanup_unconfirmed','Existing browser service cannot be verified; its owner record remains fenced',true);await new Promise(r=>setTimeout(r,40));}
   }
   if(this.closed){socket.destroy();throw unavailable();}this.socket=socket;let buffer=Buffer.alloc(0);socket.on('error',()=>{});socket.once('close',()=>this.disconnected(socket!));socket.on('data',bytes=>{buffer=Buffer.concat([buffer,bytes]);if(buffer.length>12*1024*1024){socket!.destroy();return;}for(;;){const end=buffer.indexOf(10);if(end<0)break;const line=buffer.subarray(0,end);buffer=buffer.subarray(end+1);try{const value=JSON.parse(line.toString('utf8')),p=this.pending.get(value.id);if(!p)continue;this.pending.delete(value.id);clearTimeout(p.timer);if(value.error)p.reject(new OpenClawServiceError(value.error.code,'Private browser service refused request',value.error.uncertain===true));else p.resolve(value.result);}catch{socket!.destroy();return;}}});
   try{const hello=await this.send('hello',{manifestDigest:loaded.digest},false);this.identity={browserRelease:loaded.digest,serviceEpoch:hello.serviceEpoch};}catch(error){socket.destroy();throw error;}
  })();this.connecting=connecting;try{await connecting;}finally{if(this.connecting===connecting)this.connecting=undefined;}
 }
 private send(method:string,args:Record<string,unknown>,mutation=false,signal?:AbortSignal):Promise<any>{
  const socket=this.socket;if(!socket||socket.destroyed||signal?.aborted)return Promise.reject(unavailable());const id=++this.sequence;
  return new Promise((resolve,reject)=>{const cancel=()=>{const p=this.pending.get(id);if(!p)return;this.pending.delete(id);clearTimeout(p.timer);signal?.removeEventListener('abort',cancel);if(method==='cancel'){reject(unavailable(mutation));return;}void this.send('cancel',{requestId:id}).then(()=>reject(unavailable(mutation)),()=>reject(unavailable(true)));};
   // The provider owns its 30s dispatched-operation deadline. Give upstream's
   // 20s actionability timeout and cleanup grace room to return their receipt;
   // control acknowledgements keep their existing independent 20s bound.
   const timeout=method==='acquire'?(this.options.acquisitionTimeoutMs??45000):(this.options.requestTimeoutMs??(method==='request'?35000:20000));
   const timer=setTimeout(cancel,timeout);const done=(fn:(v:any)=>void)=>(value:any)=>{signal?.removeEventListener('abort',cancel);fn(value);};this.pending.set(id,{resolve:done(resolve),reject:done(reject),timer,mutation});signal?.addEventListener('abort',cancel,{once:true});socket.write(JSON.stringify({id,method,...args})+'\n',error=>{if(error){this.pending.delete(id);clearTimeout(timer);signal?.removeEventListener('abort',cancel);reject(unavailable(mutation));}});
  });
 }
 async acquire(context:Context):Promise<OpenClawSession>{
  context.authorize?.();if(this.closed||context.signal.aborted)throw unavailable();if(this.acquisition)return this.acquisition;if(this.lease)return this.lease;
  const acquire=(async()=>{await this.open();context.authorize?.();if(this.closed||context.signal.aborted)throw unavailable();const candidate={serviceEpoch:this.identity!.serviceEpoch,sessionId:randomUUID()};this.lease=candidate;let lease:OpenClawSession;try{lease=await this.send('acquire',{admission:this.options.admission(),sessionId:candidate.sessionId},true,context.signal);}catch(error){if(error instanceof OpenClawServiceError&&!error.uncertain&&this.lease===candidate)this.lease=undefined;throw error;}if(lease.serviceEpoch!==candidate.serviceEpoch||lease.sessionId!==candidate.sessionId)throw new OpenClawServiceError('cleanup_unconfirmed','Browser acquisition identity did not match',true);this.lease=lease;if(this.closed||context.signal.aborted)throw unavailable();return lease;})();this.acquisition=acquire;try{return await acquire;}finally{if(this.acquisition===acquire)this.acquisition=undefined;}
 }
 async request(method:string,path:string,body?:unknown,query?:Record<string,unknown>,signal?:AbortSignal):Promise<ServiceHttpResponse>{await this.acquisition;if(!this.lease)throw unavailable();await this.open();return this.send('request',{lease:this.lease,request:{method,path,...(body===undefined?{}:{body}),...(query===undefined?{}:{query})}},method!=='GET',signal);}
 retire():Promise<void>{if(this.retirement)return this.retirement;const retirement=(async()=>{await this.acquisition?.catch(()=>{});const lease=this.lease;if(!lease)return;await this.open();const value=await this.send('retire',{lease,admission:this.options.admission()},true);if(value.cleanup!=='confirmed'||value.serviceEpoch!==lease.serviceEpoch||value.sessionId!==lease.sessionId)throw new OpenClawServiceError('cleanup_unconfirmed','Browser cleanup receipt did not match',true);if(this.lease===lease)this.lease=undefined;})();this.retirement=retirement;void retirement.then(()=>{if(this.retirement===retirement)this.retirement=undefined;},()=>{if(this.retirement===retirement)this.retirement=undefined;});return retirement;}
 async close(){
  if(this.closed)return;await this.retire();let receipt:any;
  if(this.socket&&!this.socket.destroyed)receipt=await this.send('close',{});
  this.socket?.end();this.socket=undefined;
  if(receipt?.last){
   const deadline=Date.now()+5000;
   for(;;){
    try{const value=JSON.parse((await privateBytes(join(this.options.root,'owner','owner.json'),8192)).toString('utf8'));if(value.serviceEpoch&&value.serviceEpoch!==receipt.serviceEpoch)break;}
    catch(error:any){if(error.code==='ENOENT'){try{await lstat(join(this.options.root,'owner'));}catch(missing:any){if(missing.code==='ENOENT')break;throw missing;}}else throw new OpenClawServiceError('cleanup_unconfirmed','Browser owner cleanup record unavailable',true);}
    if(Date.now()>=deadline)throw new OpenClawServiceError('cleanup_unconfirmed','Browser owner shutdown unconfirmed',true);
    await new Promise(r=>setTimeout(r,20));
   }
  }
  this.closed=true;
 }

}
