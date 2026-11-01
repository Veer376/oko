import {ControlFailure,controlFailure,type ControlIssue} from './control-error.js';
import { fork, type ChildProcess } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { realpath, stat } from 'node:fs/promises';
import { isAbsolute, basename } from 'node:path';
import { fileURLToPath } from 'node:url';
import { imageOutput } from '../vendor/opensky/dist/node-repl.js';
import {DiagnosticJournal,diagnosticSpan,type DiagnosticEvent,type DiagnosticTrace} from './diagnostics.js';
import {validateBrowser,browserDocumentation,type BrowserProvider,type BrowserCallRecord} from './browser-contract.js';
import { nativeDocumentation, validateNative, NoDispatchError, type Content, type NativeProvider, type NativeCallRecord } from './contract.js';

export interface ExecutionResult { [key:string]:unknown; content:Content[]; isError?:boolean; structuredContent:{error?:ControlIssue;failures?:ControlIssue[];outcome:'completed'|'failed'|'unknown';generation:number;nativePending:number;nativeCalls:NativeCallRecord[];nativeCallsOmitted:number;browserPending:number;browserCalls:BrowserCallRecord[];browserCallsOmitted:number;diagnostics?:ReturnType<DiagnosticJournal['health']>} }
type Execution={trace:DiagnosticTrace;failure?:ControlIssue;failures:ControlIssue[];id:number;generation:number;startedAt:number;authorize?:()=>void;revocationReason?:DiagnosticEvent['reason'];content:Content[];resolve:(result:ExecutionResult)=>void;timer:NodeJS.Timeout;signal:AbortController;revoked:boolean;dispatched:Set<string>;unknown:boolean;nativeCalls:NativeCallRecord[];nativeCallsOmitted:number;browserCalls:BrowserCallRecord[];browserCallsOmitted:number};

/** One supervised evaluator and one native-operation lane per MCP connection. */
export class Runtime {
  private worker?:ChildProcess;
  private starting?:Promise<void>;
  private active?:Execution;
  private sequence=0;
  private generation=0;
  private closed=false;
  private inFlight=new Set<string>();
  private browserInFlight=new Set<string>();
  private drainWaiters=new Set<()=>void>();
  private nativeRetirement?:Promise<void>;
  private nativeCleanup:'idle'|'pending'|'failed'='idle';
  private moduleDirectories:string[]=[];
  private ended=new Set<string>();
  private lastTrace?:DiagnosticTrace;
  constructor(private readonly provider:NativeProvider,private readonly diagnostics?:DiagnosticJournal,private readonly browser?:BrowserProvider){}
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
  async execute(code:string,timeoutMs=30000,signal?:AbortSignal,authorize?:()=>void,diagnosticContext:DiagnosticTrace={}):Promise<ExecutionResult>{
    authorize?.();
    if(this.closed)throw new Error('Runtime closed');
    if(this.active)throw new Error('Evaluator busy; wait for the active cell or reset it');
    // Reserve before awaiting startup so two simultaneous requests cannot both enter.
    const id=++this.sequence,generation=this.generation;
    const trace:DiagnosticTrace={...diagnosticContext,parentSpanId:diagnosticContext.spanId,spanId:randomUUID()};this.lastTrace=trace;
    const result=new Promise<ExecutionResult>(resolve=>{
      const timer=setTimeout(()=>{if(this.active?.id!==id)return;this.revoke('Execution timed out; kernel reset. Native effects already dispatched may be unknown','timeout');this.killWorker();this.finish('Execution timed out; kernel reset',true);},Math.min(timeoutMs,2147483647));
      this.active={trace,id,generation:this.generation,startedAt:performance.now(),authorize,content:[],failures:[],resolve,timer,signal:new AbortController(),revoked:false,dispatched:new Set(),unknown:false,nativeCalls:[],nativeCallsOmitted:0,browserCalls:[],browserCallsOmitted:0};
      this.diagnostics?.record({...trace,event:'execution_start',execution:id,generation:this.generation});
    });
    const abort=()=>{if(this.active?.id!==id)return;this.revoke('Execution cancelled; dispatched native effects may be unknown','cancelled');this.killWorker();this.finish('Execution cancelled; kernel reset',true);};
    signal?.addEventListener('abort',abort,{once:true});
    try {
      if(signal?.aborted)abort();
      if(this.activeId()===id) {
        const connectionState=this.worker?.connected?'reused':'cold';
        await diagnosticSpan(event=>this.diagnostics?.record({...trace,...event,parentSpanId:trace.spanId,execution:id,generation,late:this.active?.id!==id||this.active.revoked}),
          'evaluator_startup',()=>this.ensureWorker(),{connectionState,processRole:'server'});
        authorize?.();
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
    try{active.authorize?.();}catch{return;}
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
    const browserCall=message.method==='browser';
    let validated:ReturnType<typeof validateNative>|{method:'browser';args:ReturnType<typeof validateBrowser>};
    try {
      if(active.revoked||active.generation!==this.generation)throw new Error('Execution revoked; no native input sent');
      if(this.nativeCleanup!=='idle')throw new NoDispatchError(`Native session cleanup ${this.nativeCleanup}; reset retries exact cleanup, no input sent`);
      if(this.inFlight.size)throw new Error('Native executor busy or prior dispatched operation unresolved; no input sent');
      if(browserCall){
        const args=validateBrowser(message.args);
        if(!this.browser){if(args.operation==='list'){respond([]);return;}throw new NoDispatchError('Browser provider unavailable; configure an explicit isolated browser executable');}
        validated={method:'browser',args};
      }else validated=validateNative(message.method,message.args);
    } catch(error){this.diagnostics?.record({...active.trace,event:'native_end',execution:active.id,generation:active.generation,outcome:'refused',reason:'no_dispatch',...(browserCall?{method:'browser' as const}:{})});respond(undefined,error instanceof Error?error.message:String(error));return;}
    const operationId=randomUUID();
    const startedAt=performance.now();
    const {hostRunID,toolCallID,interactionID,submissionID}=active.trace;
    const correlation={hostRunID,toolCallID,interactionID,submissionID};
    const browserFields=validated.method==='browser'?{browserOperation:validated.args.operation,browserAction:validated.args.operation==='locator'?validated.args.action:validated.args.operation==='openclaw'?validated.args.request.action:undefined}:{};
    const trace=(event:DiagnosticEvent)=>this.diagnostics?.record({spanId:operationId,parentSpanId:active.trace.spanId,...event,...browserFields,...correlation,execution:active.id,generation:active.generation,operationId,late:this.active!==active||active.revoked});
    trace({event:'native_start',method:validated.method});
    this.inFlight.add(operationId);active.dispatched.add(operationId);if(browserCall)this.browserInFlight.add(operationId);
    try {
      const dispatchContext={operationId,generation:active.generation,signal:active.signal.signal,authorize:active.authorize,recordNativeCall:(record:NativeCallRecord)=>{
        // The journal validates this adapter receipt against closed enums;
        // arbitrary provider strings never become diagnostic payloads.
        trace({event:'native_receipt',...record} as DiagnosticEvent);
        if(this.active!==active)return;
        if(active.nativeCalls.length<256)active.nativeCalls.push({...record,operationId});else ++active.nativeCallsOmitted;
      },recordDiagnostic:trace};
      const value=validated.method==='browser'?await this.browser!.call(validated.args,dispatchContext):await this.provider.call(validated.method,validated.args,dispatchContext);
      trace({event:'native_end',method:validated.method,outcome:active.revoked?'unknown':'completed',...(active.revocationReason?{reason:active.revocationReason}:{}),elapsedMs:performance.now()-startedAt});
      if(browserCall)this.recordBrowser(active,validated.args as ReturnType<typeof validateBrowser>,active.revoked?'unknown':'completed',startedAt);
      if(active.revoked||active.generation!==this.generation){active.unknown=true;respond(undefined,'Operation outcome unknown after revocation; no retry was attempted');}
      else respond(value);
    } catch(error){
      const refusal=error instanceof NoDispatchError||error instanceof ControlFailure&&error.issue.delivery==='not_dispatched';
      const failure=error instanceof ControlFailure?error:controlFailure('execution_failed','dispatch',error instanceof Error?error.message:String(error),'fresh_observation',refusal?'not_dispatched':'unknown');
      active.failure=failure.issue;if(active.failures.length<16)active.failures.push(failure.issue);
      trace({event:'native_end',method:validated.method,outcome:refusal?'refused':'unknown',reason:refusal?'no_dispatch':active.revocationReason??'provider_error',failurePhase:failure.issue.phase,cleanup:failure.issue.cleanup,code:failure.issue.code,correlationID:failure.issue.correlationID,elapsedMs:performance.now()-startedAt});
      if(browserCall)this.recordBrowser(active,validated.args as ReturnType<typeof validateBrowser>,refusal?'refused':'unknown',startedAt);
      if(!refusal)active.unknown=true;
      respond(undefined,`${failure.issue.code}: ${failure.message}. Recovery: ${failure.issue.recovery}; delivery: ${failure.issue.delivery}; reference: ${failure.issue.correlationID}`);
    } finally {
      this.inFlight.delete(operationId);this.browserInFlight.delete(operationId);active.dispatched.delete(operationId);
      if(!this.inFlight.size){for(const resolve of this.drainWaiters)resolve();this.drainWaiters.clear();}
    }
  }
  private recordBrowser(active:Execution,request:ReturnType<typeof validateBrowser>,outcome:BrowserCallRecord['outcome'],startedAt:number):void {
    if(this.active!==active)return;
    const action=request.operation==='upstream'||request.operation==='openclaw'?request.request.action:request.operation==='locator'?request.action:undefined;
    if(active.browserCalls.length<256)active.browserCalls.push({operation:request.operation,...(action?{action}:{}),outcome,elapsedMs:performance.now()-startedAt});else ++active.browserCallsOmitted;
  }
  private revoke(reason:string,code:DiagnosticEvent['reason']='reset'):void {
    const active=this.active,trace=active?.trace??this.lastTrace;++this.generation;
    this.diagnostics?.record({...trace,event:'revoke',execution:active?.id,generation:this.generation,reason:code,pending:this.inFlight.size});
    // Native retirement owns its own lifetime; killing the evaluator must not
    // kill the exact session cleanup needed before another generation acts.
    if(this.provider.revoke||this.browser){
      this.nativeCleanup='pending';
      const retirement=(async()=>{
        const results=await Promise.allSettled([Promise.resolve().then(()=>this.provider.revoke?.()),Promise.resolve().then(()=>this.browser?.revoke())]);
        if(results.some(result=>result.status==='rejected'))throw new Error('Provider cleanup unconfirmed');
      })();
      this.nativeRetirement=retirement;
      void retirement.then(()=>{if(this.nativeRetirement===retirement)this.nativeCleanup='idle';this.diagnostics?.record({...trace,event:'cleanup',outcome:'completed',reason:'cleanup_confirmed'});},()=>{if(this.nativeRetirement===retirement)this.nativeCleanup='failed';this.diagnostics?.record({...trace,event:'cleanup',outcome:'unknown',reason:'cleanup_failed'});});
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
    this.diagnostics?.record({...active.trace,event:'execution_end',execution:active.id,generation:active.generation,outcome,elapsedMs:performance.now()-active.startedAt,pending:this.inFlight.size,...(active.revocationReason?{reason:active.revocationReason}:isError?{reason:'evaluation_error' as const}:{})});
    const delivered=active.nativeCalls.some(call=>call.outcome==='completed')||active.browserCalls.some(call=>call.outcome==='completed'&&(
      call.operation==='upstream'?['click','type','select','navigate'].includes(call.action??''):
      call.operation==='openclaw'?['click','type','select','press','hover','drag','scroll','scrollIntoView','dialog','upload','download'].includes(call.action??''):
      call.operation==='locator'?['click','fill','press','check','uncheck'].includes(call.action??''):
      ['new','close','goto','back','forward','reload'].includes(call.operation)));
    const delivery=active.unknown?'unknown':delivered?'dispatched':'not_dispatched';
    const failure=isError?{...(active.failure??controlFailure('execution_failed','evaluation','Execution failed','fresh_observation').issue),delivery,cleanup:this.nativeCleanup==='failed'?'unconfirmed':this.nativeCleanup==='pending'?'pending':'not_required'} as ControlIssue:undefined;
    active.resolve({content:active.content,isError:isError||undefined,structuredContent:{...(failure?{error:failure}:{}),...(active.failures.length?{failures:active.failures}:{}),outcome,generation:active.generation,nativePending:this.inFlight.size-this.browserInFlight.size,browserPending:this.browserInFlight.size,browserCalls:[...active.browserCalls],browserCallsOmitted:active.browserCallsOmitted,nativeCalls:[...active.nativeCalls],nativeCallsOmitted:active.nativeCallsOmitted,...(this.diagnostics?{diagnostics:this.diagnostics.health()}:{})}});
  }
  private killWorker(){const worker=this.worker;this.worker=undefined;this.starting=undefined;worker?.kill('SIGKILL');}
  async reset(reason:DiagnosticEvent['reason']='reset'):Promise<{nativePending:number;nativeCleanup:'idle'|'pending'|'failed'}>{this.revoke('Kernel reset; dispatched native effects may be unknown',reason);this.killWorker();this.finish('Kernel reset',true);return {nativePending:this.inFlight.size,nativeCleanup:this.nativeCleanup};}
  /** Host acknowledgement waits for provider retirement AND dispatched replies.
   * This does not prove absence of application effects after delivered input. */
  clearModuleDirectories():void {this.moduleDirectories=[];}
  async retire(reason:DiagnosticEvent['reason']='reset'):Promise<void>{
    this.clearModuleDirectories();
    await this.reset(reason);
    let waiter:(()=>void)|undefined;
    const drained=this.inFlight.size?new Promise<void>(resolve=>{waiter=resolve;this.drainWaiters.add(resolve);}):Promise.resolve();
    try{await Promise.all([this.nativeRetirement,drained]);}finally{if(waiter)this.drainWaiters.delete(waiter);}
  }
  async settle():Promise<void>{
    let waiter:(()=>void)|undefined;
    const drained=this.inFlight.size?new Promise<void>(resolve=>{waiter=resolve;this.drainWaiters.add(resolve);}):Promise.resolve();
    try{await Promise.all([this.nativeRetirement,drained]);if(this.nativeCleanup==='failed')throw controlFailure('cleanup_unconfirmed','cleanup','Exact native cleanup is unconfirmed. Retry cleanup through Reconnect; do not replay input.','reconnect','unknown','unconfirmed');}
    finally{if(waiter)this.drainWaiters.delete(waiter);}
  }
  turnEnded(event:{hook_event_name:string;session_id:string;turn_id:string}):{nativePending:number;duplicate?:boolean}{
    const key=JSON.stringify([event.session_id,event.turn_id]);
    if(this.ended.has(key))return {nativePending:this.inFlight.size,duplicate:true};
    this.ended.add(key);
    if(this.ended.size>4096)this.ended.delete(this.ended.values().next().value!);
    if(this.active){this.revoke('Turn ended; native dispatch revoked; pending effects may be unknown','turn_ended');this.killWorker();this.finish('Turn ended; kernel reset to fence deferred work',true);}
    return {nativePending:this.inFlight.size};
  }
  async addModuleDirectory(path:string,authorize?:()=>void):Promise<void>{
    authorize?.();
    if(!isAbsolute(path))throw new Error('Module directory must be absolute');
    const canonical=await realpath(path);
    if(basename(canonical)!=='node_modules'||!(await stat(canonical)).isDirectory())throw new Error('Expected an existing node_modules directory');
    authorize?.();if(!this.moduleDirectories.includes(canonical))this.moduleDirectories.push(canonical);
  }
  async close():Promise<void>{
    try{
      if(!this.closed){this.closed=true;this.diagnostics?.record({...this.lastTrace,event:'cleanup',reason:'close',pending:this.inFlight.size});await this.reset();}
      const cleanup=await Promise.allSettled([Promise.resolve().then(()=>this.provider.close?.()),Promise.resolve().then(()=>this.browser?.close())]);
      if(cleanup.some(result=>result.status==='rejected'))throw new Error('Provider close unconfirmed');
      // Retirement callbacks retain their own lifetime, including late native
      // receipts. A final provider close supersedes an earlier failed attempt.
      await this.nativeRetirement?.catch(()=>undefined);
      this.diagnostics?.record({...this.lastTrace,event:'cleanup',outcome:'completed',reason:'cleanup_confirmed'});
      await this.diagnostics?.close();
    }catch(error){this.diagnostics?.record({...this.lastTrace,event:'cleanup',outcome:'unknown',reason:'cleanup_failed'});await this.diagnostics?.flush();throw error;}
  }
  documentation(){return nativeDocumentation+' Call cua.getBrowser({id}) for the selected browser provider contract.';}
}
