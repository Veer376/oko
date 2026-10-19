import { fork, type ChildProcess } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { realpath, stat } from 'node:fs/promises';
import { isAbsolute, basename } from 'node:path';
import { fileURLToPath } from 'node:url';
import { imageOutput } from '../vendor/opensky/dist/node-repl.js';
import {DiagnosticJournal,type DiagnosticEvent} from './diagnostics.js';
import { nativeDocumentation, validateNative, NoDispatchError, type Content, type NativeProvider, type NativeCallRecord } from './contract.js';

export interface ExecutionResult { [key:string]:unknown; content:Content[]; isError?:boolean; structuredContent:{outcome:'completed'|'failed'|'unknown';generation:number;nativePending:number;nativeCalls:NativeCallRecord[];nativeCallsOmitted:number;diagnostics?:ReturnType<DiagnosticJournal['health']>} }
type Execution={id:number;generation:number;startedAt:number;revocationReason?:DiagnosticEvent['reason'];content:Content[];resolve:(result:ExecutionResult)=>void;timer:NodeJS.Timeout;signal:AbortController;revoked:boolean;dispatched:Set<string>;unknown:boolean;nativeCalls:NativeCallRecord[];nativeCallsOmitted:number};

/** One supervised evaluator and one native-operation lane per MCP connection. */
export class Runtime {
  private worker?:ChildProcess;
  private starting?:Promise<void>;
  private active?:Execution;
  private sequence=0;
  private generation=0;
  private closed=false;
  private inFlight=new Set<string>();
  private nativeRetirement?:Promise<void>;
  private nativeCleanup:'idle'|'pending'|'failed'='idle';
  private moduleDirectories:string[]=[];
  private ended=new Set<string>();
  constructor(private readonly provider:NativeProvider,private readonly diagnostics?:DiagnosticJournal){}
  private async ensureWorker():Promise<void> {
    if(this.closed)throw new Error('Runtime closed');
    if(this.starting)return this.starting;
    if(this.worker?.connected)return;
    const worker=fork(fileURLToPath(new URL('./worker.js',import.meta.url)),[],{execArgv:['--experimental-vm-modules','--disable-warning=ExperimentalWarning'],env:{PATH:process.env.PATH,HOME:process.env.HOME,TMPDIR:process.env.TMPDIR},stdio:['ignore','ignore','pipe','ipc']});
    this.worker=worker;
    this.starting=new Promise<void>((resolve,reject)=>{
      const timer=setTimeout(()=>{worker.kill('SIGKILL');reject(new Error('Evaluator startup timed out'));},10000);
      const ready=(message:any)=>{if(message.kind==='ready'){clearTimeout(timer);worker.off('message',ready);resolve();}};
      worker.on('message',ready);
      worker.once('error',error=>{clearTimeout(timer);reject(error);});
      worker.once('exit',()=>{clearTimeout(timer);reject(new Error('Evaluator exited before startup'));});
    }).finally(()=>{this.starting=undefined;});
    worker.on('message',message=>void this.onMessage(worker,message));
    worker.on('exit',()=>{if(this.worker!==worker)return;this.worker=undefined;if(this.active){this.revoke('Evaluator exited; dispatched native effects may be unknown','worker_exit');this.finish('Evaluator exited',true);}});
    worker.stderr?.on('data',()=>{/* Worker diagnostics cannot corrupt MCP stdout or expose evaluated content. */});
    return this.starting;
  }
  async execute(code:string,timeoutMs=30000,signal?:AbortSignal):Promise<ExecutionResult>{
    if(this.closed)throw new Error('Runtime closed');
    if(this.active)throw new Error('Evaluator busy; wait for the active cell or reset it');
    // Reserve before awaiting startup so two simultaneous requests cannot both enter.
    const id=++this.sequence;
    const result=new Promise<ExecutionResult>(resolve=>{
      const timer=setTimeout(()=>{if(this.active?.id!==id)return;this.revoke('Execution timed out; kernel reset. Native effects already dispatched may be unknown','timeout');this.killWorker();this.finish('Execution timed out; kernel reset',true);},Math.min(timeoutMs,2147483647));
      this.active={id,generation:this.generation,startedAt:performance.now(),content:[],resolve,timer,signal:new AbortController(),revoked:false,dispatched:new Set(),unknown:false,nativeCalls:[],nativeCallsOmitted:0};
      this.diagnostics?.record({event:'execution_start',execution:id,generation:this.generation});
    });
    const abort=()=>{if(this.active?.id!==id)return;this.revoke('Execution cancelled; dispatched native effects may be unknown','cancelled');this.killWorker();this.finish('Execution cancelled; kernel reset',true);};
    signal?.addEventListener('abort',abort,{once:true});
    try {
      if(signal?.aborted)abort();
      if(this.activeId()===id) {
        await this.ensureWorker();
        if(this.activeId()===id)this.worker!.send({kind:'evaluate',execution:id,code,timeoutMs:Math.min(timeoutMs,2147483647),moduleDirectories:this.moduleDirectories});
      }
    } catch(error){if(this.activeId()===id)this.finish(String(error),true);}
    return result.finally(()=>signal?.removeEventListener('abort',abort));
  }
  private activeId(){return this.active?.id;}
  private async onMessage(worker:ChildProcess,message:any):Promise<void>{
    if(worker!==this.worker)return;
    const active=this.active;
    if(!active||message.execution!==active.id)return;
    if(message.kind==='execution_timeout'){
      this.revoke('Execution timed out; kernel reset. Native effects already dispatched may be unknown','worker_timeout');
      this.killWorker();this.finish('Execution timed out; kernel reset',true);return;
    }
    if(message.kind==='output') {
      if(active.revoked)return;
      try {
        const item=message.content;
        if(item?.type==='text'&&typeof item.text==='string')active.content.push({type:'text',text:item.text});
        else if(item?.type==='image')active.content.push(imageOutput(`data:${item.mimeType};base64,${item.data}`));
        else throw new Error('Invalid evaluator output');
      } catch(error){this.revoke('Invalid evaluator output','invalid_output');this.killWorker();this.finish(String(error),true);}
      return;
    }
    if(message.kind==='done'){
      // A worker completion must never orphan a native response. Fail closed if
      // evaluator task accounting regresses; retain pending effects as unknown.
      if(active.dispatched.size){this.revoke('Evaluator completed while native work remained pending; effects may be unknown','pending_work');this.killWorker();this.finish('Evaluator completed while native work remained pending; kernel reset',true);return;}
      this.finish(message.error,Boolean(message.error));return;
    }
    if(message.kind!=='rpc')return;
    const respond=(value:unknown,error?:string)=>{if(this.worker===worker&&this.active?.id===active.id&&worker.connected)worker.send({kind:'rpc_result',id:message.id,...(error?{error}:{value})});};
    let validated:ReturnType<typeof validateNative>;
    try {
      if(active.revoked||active.generation!==this.generation)throw new Error('Execution revoked; no native input sent');
      if(this.nativeCleanup!=='idle')throw new NoDispatchError(`Native session cleanup ${this.nativeCleanup}; reset retries exact cleanup, no input sent`);
      if(this.inFlight.size)throw new Error('Native executor busy or prior dispatched operation unresolved; no input sent');
      validated=validateNative(message.method,message.args);
    } catch(error){this.diagnostics?.record({event:'native_end',execution:active.id,generation:active.generation,outcome:'refused',reason:'no_dispatch'});respond(undefined,error instanceof Error?error.message:String(error));return;}
    const operationId=randomUUID();
    const startedAt=performance.now();
    const trace=(event:DiagnosticEvent)=>this.diagnostics?.record({...event,execution:active.id,generation:active.generation,operationId,late:this.active!==active||active.revoked});
    trace({event:'native_start',method:validated.method});
    this.inFlight.add(operationId);active.dispatched.add(operationId);
    try {
      const value=await this.provider.call(validated.method,validated.args,{operationId,generation:active.generation,signal:active.signal.signal,recordNativeCall:record=>{
        // The journal validates this adapter receipt against closed enums;
        // arbitrary provider strings never become diagnostic payloads.
        trace({event:'native_receipt',...record} as DiagnosticEvent);
        if(this.active!==active)return;
        if(active.nativeCalls.length<256)active.nativeCalls.push({...record,operationId});else ++active.nativeCallsOmitted;
      },recordDiagnostic:trace});
      trace({event:'native_end',method:validated.method,outcome:active.revoked?'unknown':'completed',...(active.revocationReason?{reason:active.revocationReason}:{}),elapsedMs:performance.now()-startedAt});
      if(active.revoked||active.generation!==this.generation){active.unknown=true;respond(undefined,'Operation outcome unknown after revocation; no retry was attempted');}
      else respond(value);
    } catch(error){
      trace({event:'native_end',method:validated.method,outcome:error instanceof NoDispatchError?'refused':'unknown',reason:error instanceof NoDispatchError?'no_dispatch':active.revocationReason??'provider_error',elapsedMs:performance.now()-startedAt});
      // Provider failures may follow input delivery. Never replay the operation.
      if(error instanceof NoDispatchError)respond(undefined,error.message);
      else {active.unknown=true;respond(undefined,`Native operation failed; effects may be unknown: ${error instanceof Error?error.message:String(error)}`);}
    } finally {this.inFlight.delete(operationId);active.dispatched.delete(operationId);}
  }
  private revoke(reason:string,code:DiagnosticEvent['reason']='reset'):void {
    const active=this.active;++this.generation;
    this.diagnostics?.record({event:'revoke',execution:active?.id,generation:this.generation,reason:code,pending:this.inFlight.size});
    // Native retirement owns its own lifetime; killing the evaluator must not
    // kill the exact session cleanup needed before another generation acts.
    if(this.provider.revoke){
      this.nativeCleanup='pending';
      const retirement=Promise.resolve().then(()=>this.provider.revoke!());
      this.nativeRetirement=retirement;
      void retirement.then(()=>{if(this.nativeRetirement===retirement)this.nativeCleanup='idle';this.diagnostics?.record({event:'cleanup',outcome:'completed',reason:'cleanup_confirmed'});},()=>{if(this.nativeRetirement===retirement)this.nativeCleanup='failed';this.diagnostics?.record({event:'cleanup',outcome:'unknown',reason:'cleanup_failed'});});
    }
    if(!active)return;
    active.revoked=true;active.revocationReason=code;active.signal.abort();
    if(active.dispatched.size)active.unknown=true;
    active.content.push({type:'text',text:reason});
  }
  private finish(error?:string,isError=false):void {
    const active=this.active;if(!active)return;
    clearTimeout(active.timer);this.active=undefined;
    if(error)active.content.push({type:'text',text:error});
    const outcome=active.unknown?'unknown':isError?'failed':'completed';
    this.diagnostics?.record({event:'execution_end',execution:active.id,generation:active.generation,outcome,elapsedMs:performance.now()-active.startedAt,pending:this.inFlight.size,...(active.revocationReason?{reason:active.revocationReason}:isError?{reason:'evaluation_error' as const}:{})});
    active.resolve({content:active.content,isError:isError||undefined,structuredContent:{outcome,generation:active.generation,nativePending:this.inFlight.size,nativeCalls:[...active.nativeCalls],nativeCallsOmitted:active.nativeCallsOmitted,...(this.diagnostics?{diagnostics:this.diagnostics.health()}:{})}});
  }
  private killWorker(){const worker=this.worker;this.worker=undefined;this.starting=undefined;worker?.kill('SIGKILL');}
  async reset():Promise<{nativePending:number;nativeCleanup:'idle'|'pending'|'failed'}>{this.revoke('Kernel reset; dispatched native effects may be unknown');this.killWorker();this.finish('Kernel reset',true);return {nativePending:this.inFlight.size,nativeCleanup:this.nativeCleanup};}
  turnEnded(event:{hook_event_name:string;session_id:string;turn_id:string}):{nativePending:number;duplicate?:boolean}{
    const key=JSON.stringify([event.session_id,event.turn_id]);
    if(this.ended.has(key))return {nativePending:this.inFlight.size,duplicate:true};
    this.ended.add(key);
    if(this.ended.size>4096)this.ended.delete(this.ended.values().next().value!);
    if(this.active){this.revoke('Turn ended; native dispatch revoked; pending effects may be unknown','turn_ended');this.killWorker();this.finish('Turn ended; kernel reset to fence deferred work',true);}
    return {nativePending:this.inFlight.size};
  }
  async addModuleDirectory(path:string):Promise<void>{
    if(!isAbsolute(path))throw new Error('Module directory must be absolute');
    const canonical=await realpath(path);
    if(basename(canonical)!=='node_modules'||!(await stat(canonical)).isDirectory())throw new Error('Expected an existing node_modules directory');
    if(!this.moduleDirectories.includes(canonical))this.moduleDirectories.push(canonical);
  }
  async close():Promise<void>{
    try{
      if(!this.closed){this.closed=true;this.diagnostics?.record({event:'cleanup',reason:'close',pending:this.inFlight.size});await this.reset();}
      await this.provider.close?.();
      // Retirement callbacks retain their own lifetime, including late native
      // receipts. A final provider close supersedes an earlier failed attempt.
      await this.nativeRetirement?.catch(()=>undefined);
      this.diagnostics?.record({event:'cleanup',outcome:'completed',reason:'cleanup_confirmed'});
      await this.diagnostics?.close();
    }catch(error){this.diagnostics?.record({event:'cleanup',outcome:'unknown',reason:'cleanup_failed'});await this.diagnostics?.flush();throw error;}
  }
  documentation(){return nativeDocumentation;}
}
