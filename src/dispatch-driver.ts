import { AsyncLocalStorage } from 'node:async_hooks';
import {OpenSkyError,type OpenSky,type RecoveryDiagnostic} from 'opensky-cua';
import {ControlFailure,controlFailure,type Delivery} from './control-error.js';
import { NoDispatchError, type DispatchContext, type NativeCallRecord } from './contract.js';
import type {DiagnosticEvent} from './diagnostics.js';

export type NativeDriver = OpenSky['driver'];
type Operation = { context:DispatchContext; dispatches:number;delivery:Delivery };

/** Fence SDK workflow steps in the parent. An admitted transport call is not cancellable here. */
export class DispatchDriver implements NativeDriver {
  readonly sessionOwnership:NativeDriver['sessionOwnership'];
  private readonly operations=new AsyncLocalStorage<Operation>();
  private readonly sessions=new Set<string>();
  private closing=false;
  constructor(private readonly driver:NativeDriver,private readonly foregroundPolicy:'allow'|'deny'='allow') { this.sessionOwnership=driver.sessionOwnership; }
  run<T>(context:DispatchContext,operation:()=>Promise<T>):Promise<T> {
    return this.operations.run({context,dispatches:0,delivery:'not_dispatched'},async()=>{this.admit();return operation();});
  }
  recordRecovery(event:RecoveryDiagnostic):void {
    this.diagnostic({event:'recovery',...event});
  }
  private diagnostic(event:DiagnosticEvent):void {try{this.operations.getStore()?.context.recordDiagnostic?.(event);}catch{/* Capture failure cannot change input delivery. */}}
  private admit():Operation {
    const operation=this.operations.getStore();
    try{operation?.context.authorize?.();}catch{
      if(operation?.delivery!==undefined&&operation.delivery!=='not_dispatched')throw new Error('Host authority expired during SDK workflow; earlier dispatched effects may be unknown');
      throw new NoDispatchError('Current host authority required before this SDK workflow step');
    }
    if(!operation||this.closing||operation.context.signal.aborted) {
      const reason='Native dispatch revoked before this SDK workflow step; no retry was attempted';
      if(operation?.delivery!==undefined&&operation.delivery!=='not_dispatched')throw new Error(`${reason}; earlier dispatched effects may be unknown`);
      throw new NoDispatchError(reason);
    }
    return operation;
  }
  async call(tool:string,args:Record<string,unknown>={}):Promise<Awaited<ReturnType<NativeDriver['call']>>> {
    // Only SDK-owned exact session cleanup bypasses operation revocation.
    if(this.closing&&tool==='end_session'&&typeof args.session==='string'&&this.sessions.has(args.session)) {
      const result=await this.driver.call(tool,args);
      const receipt=result.structured as {session?:unknown;active?:unknown}|null;
      if(receipt?.session===args.session&&receipt.active===false)this.sessions.delete(args.session);
      return result;
    }
    const operation=this.operations.getStore();
    // The SDK may record ownership immediately before a fence refuses dispatch.
    // Retain that exact label so close can request an idempotent inactive receipt.
    if(operation&&typeof args.session==='string')this.sessions.add(args.session);
    const admitted=this.admit();
    const requestedDelivery=args.delivery_mode==='foreground'||args.dispatch==='foreground'?'foreground':args.delivery_mode==='background'?'background':'unspecified';
    // Native selection can activate the target internally even though its
    // schema has no delivery_mode. Refuse that known activation route too.
    if(this.foregroundPolicy==='deny'&&(requestedDelivery==='foreground'||['bring_to_front','launch_app','invoke_menu','select_text'].includes(tool))){
      admitted.context.recordNativeCall?.({tool,outcome:'refused',requestedDelivery});
      const reason=`Foreground policy refuses ${tool} before this dispatch`;
      if(admitted.delivery!=='not_dispatched')throw new Error(`${reason}; earlier SDK steps may already have run`);
      throw new NoDispatchError(reason);
    }
    ++admitted.dispatches;
    this.diagnostic({event:'native_step',tool:tool as DiagnosticEvent['tool'],requestedDelivery});
    try {
      const result=await this.driver.call(tool,args);
      // The upstream CLI adapter accepts empty/non-JSON output as successful
      // text. A broken/lost reply can follow actual input, so retain unknown
      // effects rather than allowing an SDK void method to report success.
      const reply=result.structured;
      if(reply===null||typeof reply!=='object'||(!Array.isArray(reply)&&Object.keys(reply).length===0)){
        this.beginClose();
        throw new Error('Native reply missing or malformed; effects may be unknown; no retry was attempted. Reset requires exact session cleanup before further input');
      }
      if(nativeMutations.has(tool)){
        const receipt=nativeRecord(tool,requestedDelivery,result.structured);
        if(receipt.outcome!=='refused'&&admitted.delivery!=='unknown')admitted.delivery='dispatched';
        admitted.context.recordNativeCall?.(receipt);
      }
      return result;
    } catch(error){
      let failure=error;
      if(error instanceof OpenSkyError&&error.details&&typeof error.details==='object'&&'delivery' in error.details&&error.details.delivery==='not_dispatched')failure=controlFailure('transport_failure','transport',error.message,'reconnect');
      const refused=failure instanceof ControlFailure&&failure.issue.delivery==='not_dispatched'||failure instanceof NoDispatchError;
      if(nativeMutations.has(tool)){
        admitted.context.recordNativeCall?.({tool,outcome:refused?'refused':'unknown',requestedDelivery});
        if(!refused)admitted.delivery='unknown';
      }
      if(failure instanceof ControlFailure&&admitted.delivery!=='not_dispatched')throw new ControlFailure(failure.message,{...failure.issue,delivery:admitted.delivery});
      throw failure;
    }
  }
  async status():Promise<Awaited<ReturnType<NativeDriver['status']>>> { this.admit();return this.driver.status(); }
  async ensureDaemon():Promise<void> { this.admit();await this.driver.ensureDaemon(); }
  async listTools():Promise<string[]> {
    this.admit();
    if(!this.driver.listTools)throw new NoDispatchError('Native driver registry inspection is unavailable');
    return this.driver.listTools();
  }
  /** Request exact native session termination without waiting for an admitted SDK workflow. */
  async requestStop():Promise<void> {
    this.beginClose();
    const failures:unknown[]=[];
    await Promise.all([...this.sessions].map(async session=>{
      try {
        const result=await this.driver.call('end_session',{session});
        const receipt=result.structured as {session?:unknown;active?:unknown;code?:unknown}|null;
        if(receipt?.session===session&&(receipt.active===false||receipt.code==='session_cleanup_pending'||receipt.code==='session_cleanup_partial'))return;
        throw new Error('Exact native Stop receipt was not confirmed');
      }catch(error){
        const failure=error as {code?:unknown;details?:{session?:unknown}};
        if((failure.code==='session_cleanup_pending'||failure.code==='session_cleanup_partial')&&failure.details?.session===session)return;
        failures.push(error);
      }
    }));
    if(failures.length)throw new AggregateError(failures,'Native Stop request unconfirmed; final exact cleanup still required');
  }
  beginClose():void { this.closing=true; }
}

const nativeMutations=new Set(['click','double_click','right_click','drag','scroll','type_text','press_key','hotkey','set_value','select_text','native_paste','bring_to_front','launch_app','invoke_menu']);
function nativeRecord(tool:string,requestedDelivery:NativeCallRecord['requestedDelivery'],raw:unknown):NativeCallRecord {
  const value=raw&&typeof raw==='object'?raw as Record<string,unknown>:{};
  const delivery=value.delivery&&typeof value.delivery==='object'?value.delivery as Record<string,unknown>:{};
  const record:NativeCallRecord={tool,outcome:'completed',requestedDelivery};
  if(['background','foreground','not_applicable','unknown'].includes(String(delivery.mode)))record.actualDelivery=delivery.mode as NativeCallRecord['actualDelivery'];
  if(['accessibility','synthetic_events','global_input','system_api','dom','trusted_input'].includes(String(value.route)))record.route=String(value.route);
  if(['confirmed','partial','unverifiable','suspected_noop','refused'].includes(String(value.effect)))record.effect=String(value.effect);
  if(record.effect==='refused')record.outcome='refused';
  return record;
}
