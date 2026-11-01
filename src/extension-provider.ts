import {fork,type ChildProcess} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {isAbsolute} from 'node:path';
import {randomUUID} from 'node:crypto';
import {diagnosticSpan,sanitizeDiagnosticEvent,emitDiagnostic,type DiagnosticEvent} from './diagnostics.js';
import {NoDispatchError,type DispatchContext} from './contract.js';
import {validateBrowser,type BrowserProvider,type BrowserRequest} from './browser-contract.js';

export interface ExtensionConfig {executablePath:string;tokenFile:string;workspace:string;profileDirName?:string;clientName:string}
type Call={operation:BrowserRequest['operation'];action?:Extract<BrowserRequest,{operation:'locator'}>['action'];record?:DispatchContext['recordDiagnostic'];resolve:(value:unknown)=>void;reject:(error:Error)=>void};
type Connection={record?:DispatchContext['recordDiagnostic'];worker:ChildProcess;ready:Promise<void>;exit:Promise<void>;pending:Map<number,Call>;retired:boolean;acknowledged:boolean;exited:boolean;retireResolve?:()=>void;retireReject?:(error:Error)=>void};
/** Per-MCP-client connection. The child owns credentials, Playwright and CDP lifetimes. */
export class ExtensionBrowserProvider implements BrowserProvider {
  private current?:Connection;
  private retirement?:Promise<void>;
  private cleanup:'idle'|'pending'|'failed'='idle';
  private closed=false;
  private sequence=0;
  constructor(private readonly config:ExtensionConfig){
    for(const path of [config.executablePath,config.tokenFile,config.workspace])if(!isAbsolute(path))throw new Error('Explicit absolute extension paths required');
    if(!config.clientName.trim()||config.clientName.length>100)throw new Error('A bounded extension client label is required');
    if(config.profileDirName!==undefined&&(!/^[^/\\\0]{1,80}$/.test(config.profileDirName)||['.','..'].includes(config.profileDirName)))throw new Error('Invalid Chrome profile directory name');
  }
  private descriptor(){return {id:'chrome',name:'Connected Chrome',type:'extension',headless:false,capabilities:{existingProfiles:true,extension:true,borrowedTabs:true,inventoryScope:'extension-granted-tabs',snapshot:'main-document-aria',locators:true,screenshot:true,navigation:true,frames:false,preview:false}};}
  private connection():Connection{
    if(this.closed||this.cleanup!=='idle'||this.current?.retired)throw new NoDispatchError('Browser connection fenced; cleanup pending or unconfirmed');
    if(this.current)return this.current;
    const worker=fork(fileURLToPath(new URL('./extension-worker.js',import.meta.url)),[],{execArgv:[],env:{PATH:process.env.PATH,HOME:process.env.HOME,TMPDIR:process.env.TMPDIR},stdio:['ignore','ignore','ignore','ipc']});
    let readyResolve!:()=>void,readyReject!:(error:Error)=>void,exitResolve!:()=>void;
    const connection:Connection={worker,ready:new Promise((resolve,reject)=>{readyResolve=resolve;readyReject=reject;}),exit:new Promise(resolve=>exitResolve=resolve),pending:new Map(),retired:false,acknowledged:false,exited:false};
    this.current=connection;
    const timer=setTimeout(()=>{readyReject(new Error('Extension process startup timed out'));worker.kill('SIGKILL');},10000);
    worker.on('message',(message:any)=>{
      if(message.kind==='ready'){clearTimeout(timer);readyResolve();return;}
      if(message.kind==='retired'){connection.acknowledged=true;return;}
      if(message.kind==='retirement_failed'){connection.retireReject?.(new Error('Extension retirement unconfirmed'));return;}
      if(message.kind==='diagnostic'){
        const call=connection.pending.get(message.id);if(!call)return;
        const clean=sanitizeDiagnosticEvent(message.event);
        if(!clean||!['span_start','span_end','browser_dispatch'].includes(String(clean.event)))return;
        // Worker data cannot overwrite runtime-owned correlation, operation or lifecycle state.
        const safe:Record<string,unknown>={};
        for(const key of ['event','phase','spanId','parentSpanId','browserOperation','browserAction','connectionState','count','outcome','elapsedMs','sourceTimestamp','sourceSequence','sourceInstanceID','targetAlias','documentAlias','route','effect'])if(clean[key]!==undefined)safe[key]=clean[key];
        emitDiagnostic(call.record,{...safe,browserOperation:call.operation,browserAction:call.action,processRole:'extension_worker'} as DiagnosticEvent);return;
      }
      if(message.kind!=='result')return;
      const pending=connection.pending.get(message.id);if(!pending)return;connection.pending.delete(message.id);
      if(message.error)pending.reject(message.noDispatch?new NoDispatchError(message.error):new Error(message.error));else pending.resolve(message.value);
    });
    worker.once('error',()=>{clearTimeout(timer);readyReject(new Error('Extension process failed'));});
    worker.once('exit',()=>{
      clearTimeout(timer);connection.exited=true;readyReject(new Error('Extension process exited'));
      for(const call of connection.pending.values()){emitDiagnostic(call.record,{event:'cleanup',reason:'worker_exit',outcome:'unknown',pending:connection.pending.size,processRole:'server'});call.reject(new Error('Extension process exited; dispatched effects may be unknown'));}
      connection.pending.clear();exitResolve();
      if(connection.acknowledged)connection.retireResolve?.();else{this.cleanup='failed';connection.retireReject?.(new Error('Extension process exited without retirement acknowledgement'));}
    });
    void connection.ready.catch(()=>{});
    worker.send({kind:'initialize',config:{...this.config,clientName:this.config.clientName+' '+randomUUID().slice(0,8)}});
    return connection;
  }
  async call(input:BrowserRequest,context:DispatchContext):Promise<unknown>{
    context.authorize?.();
    if(this.closed||this.cleanup!=='idle'||context.signal.aborted)throw new NoDispatchError('Browser connection fenced; no input sent');
    let request:BrowserRequest;
    try{request=validateBrowser(input);}catch{throw new NoDispatchError('Invalid browser request; no input sent');}
    if(request.operation==='acquire')throw new NoDispatchError('Current/exact-profile acquisition requires the paired extension provider');
    if(request.operation==='upstream')throw new NoDispatchError('Driver browser API requires the upstream browser provider');
    if(request.operation==='list')return [this.descriptor()];
    if(request.operation==='select'){if(request.id!=='chrome')throw new NoDispatchError('Requested browser unavailable; no fallback selected');return this.descriptor();}
    if('browser' in request&&request.browser!=='chrome')throw new NoDispatchError('Requested browser unavailable; no fallback selected');
    const connectionState=this.current?'reused':'cold';
    const connection=await diagnosticSpan(context.recordDiagnostic,'extension_worker_startup',async()=>{const value=this.connection();await value.ready;return value;},{connectionState,processRole:'server'});
    context.authorize?.();
    if(connection.retired||context.signal.aborted||this.cleanup!=='idle')throw new NoDispatchError('Browser request revoked before extension dispatch');
    connection.record=context.recordDiagnostic;
    const id=++this.sequence;
    return new Promise((resolve,reject)=>{
      connection.pending.set(id,{operation:request.operation,action:request.operation==='locator'?request.action:undefined,resolve,reject,record:context.recordDiagnostic});
      connection.worker.send({kind:'call',id,request,operationId:context.operationId,generation:context.generation},error=>{
        if(error){connection.pending.delete(id);reject(new Error('Extension transport failed; effects may be unknown'));}
      });
    });
  }
  revoke():Promise<void>{
    if(this.cleanup==='pending')return this.retirement!;
    const connection=this.current;if(!connection)return Promise.resolve();
    connection.retired=true;this.cleanup='pending';
    this.retirement=diagnosticSpan(connection.record,'browser_cleanup',async()=>{
      const acknowledgement=new Promise<void>((resolve,reject)=>{connection.retireResolve=resolve;connection.retireReject=reject;});
      const timer=setTimeout(()=>{connection.worker.kill('SIGKILL');connection.retireReject?.(new Error('Extension retirement timed out; effects may be unknown'));},15000);
      try{
        if(connection.exited){if(!connection.acknowledged)throw new Error('Extension crash retirement unconfirmed');connection.retireResolve?.();}
        else connection.worker.send({kind:'retire'},error=>{if(error)connection.retireReject?.(new Error('Extension retirement transport failed'));});
        await acknowledgement;await connection.exit;
        if(this.current===connection)this.current=undefined;this.cleanup='idle';
      }catch(error){this.cleanup='failed';throw error;}finally{clearTimeout(timer);}
    },{processRole:'server'});
    void this.retirement.catch(()=>{});return this.retirement;
  }
  async close():Promise<void>{this.closed=true;await this.revoke();}
}
