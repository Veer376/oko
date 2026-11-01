#!/usr/bin/env node
/** Read-only CDP feasibility probe. Never enables debugging, launches Chrome or creates tabs. */
import {constants} from 'node:fs';
import {open} from 'node:fs/promises';
import {isAbsolute,resolve} from 'node:path';
import {pathToFileURL,fileURLToPath} from 'node:url';
import {fork} from 'node:child_process';

export class ProbeFailure extends Error {
  constructor(code,phase){super(code);this.code=code;this.phase=phase;}
}
const fail=(code,phase)=>{throw new ProbeFailure(code,phase);};
const exactTarget=value=>typeof value==='string'&&/^[a-zA-Z0-9_.-]{1,128}$/.test(value);
export function validateEndpoint(value){
  let u;try{u=new URL(value);}catch{fail('invalid_endpoint','discovery');}
  if(u.protocol!=='ws:'||!['127.0.0.1','[::1]'].includes(u.hostname)||!u.port||u.username||u.password||u.search||u.hash||!/^\/devtools\/browser\/[a-zA-Z0-9-]{1,128}$/.test(u.pathname))fail('invalid_endpoint','discovery');
  return u.href;
}
export async function endpointFromMarker(path){
  if(!isAbsolute(path))fail('absolute_marker_required','discovery');
  let file;
  try{
    file=await open(path,constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK);
    const stat=await file.stat();
    if(!stat.isFile()||stat.size>512||stat.uid!==process.getuid()||(stat.mode&0o022)!==0)fail('unsafe_marker','discovery');
    const buffer=Buffer.alloc(513);const {bytesRead}=await file.read(buffer,0,513,0);
    if(bytesRead>512)fail('invalid_marker','discovery');
    const lines=buffer.subarray(0,bytesRead).toString('utf8').trimEnd().split('\n');
    if(lines.length!==2||!/^\d{1,5}$/.test(lines[0])||Number(lines[0])<1||Number(lines[0])>65535)fail('invalid_marker','discovery');
    return validateEndpoint(`ws://127.0.0.1:${Number(lines[0])}${lines[1]}`);
  }catch(error){
    if(error instanceof ProbeFailure)throw error;
    const code=error?.code==='ENOENT'?'marker_missing':['EACCES','EPERM'].includes(error?.code)?'marker_access_denied':'marker_unavailable';
    fail(code,'discovery');
  }finally{await file?.close();}
}

/** Only the three inventory commands below are permitted on this transport. */
export class InventoryConnection {
  #socket;#pending=new Map();#id=0;#closed=false;#timeout;
  constructor(socket,timeout){
    this.#socket=socket;this.#timeout=timeout;
    socket.addEventListener('message',event=>{
      if(typeof event.data!=='string'||Buffer.byteLength(event.data)>2*1024*1024)return this.#terminate('invalid_response');
      let message;try{message=JSON.parse(event.data);}catch{return this.#terminate('invalid_response');}
      if(!message||typeof message!=='object'||Array.isArray(message))return this.#terminate('invalid_response');
      const call=this.#pending.get(message.id);if(!call)return;
      this.#pending.delete(message.id);clearTimeout(call.timer);
      if(message.error)call.reject(new ProbeFailure('protocol_refused',call.phase));else call.resolve(message.result);
    });
    socket.addEventListener('close',()=>this.#terminate('disconnected'));
    socket.addEventListener('error',()=>this.#terminate('connection_failed'));
  }
  static async connect(endpoint,{timeoutMs=5000,signal}={}){
    validateEndpoint(endpoint);
    if(signal?.aborted)fail('cancelled','connect');
    const socket=new WebSocket(endpoint);
    const connection=new InventoryConnection(socket,timeoutMs);
    try{
      await new Promise((resolve,reject)=>{
        const finish=error=>{clearTimeout(timer);signal?.removeEventListener('abort',abort);socket.removeEventListener('open',opened);socket.removeEventListener('error',errorHandler);socket.removeEventListener('close',closed);error?reject(error):resolve();};
        const opened=()=>finish(),errorHandler=()=>finish(new ProbeFailure('connection_failed','connect')),closed=()=>finish(new ProbeFailure('disconnected','connect'));
        const abort=()=>finish(new ProbeFailure('cancelled','connect'));
        const timer=setTimeout(()=>finish(new ProbeFailure('connection_timeout','connect')),timeoutMs);
        socket.addEventListener('open',opened,{once:true});socket.addEventListener('error',errorHandler,{once:true});socket.addEventListener('close',closed,{once:true});signal?.addEventListener('abort',abort,{once:true});
      });
      if(signal){const abort=()=>connection.close();signal.addEventListener('abort',abort,{once:true});socket.addEventListener('close',()=>signal.removeEventListener('abort',abort),{once:true});}
      return connection;
    }catch(error){connection.close();throw error;}
  }
  send(method,params={},phase='inventory'){
    const allowed=method==='Browser.getVersion'&&Object.keys(params).length===0||method==='Target.getTargets'&&Object.keys(params).length===0||method==='Browser.getWindowForTarget'&&Object.keys(params).length===1&&exactTarget(params.targetId);
    if(!allowed)return Promise.reject(new ProbeFailure('command_not_allowed',phase));
    if(this.#closed)return Promise.reject(new ProbeFailure('disconnected',phase));
    const id=++this.#id;
    return new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>{this.#pending.delete(id);reject(new ProbeFailure('operation_timeout',phase));},this.#timeout);
      this.#pending.set(id,{resolve,reject,timer,phase});
      try{this.#socket.send(JSON.stringify({id,method,params:method==='Target.getTargets'?{filter:[{type:'tab',exclude:false},{type:'page',exclude:false},{exclude:true}]}:params}));}catch{clearTimeout(timer);this.#pending.delete(id);reject(new ProbeFailure('disconnected',phase));}
    });
  }
  #terminate(code){
    this.#closed=true;
    for(const call of this.#pending.values()){clearTimeout(call.timer);call.reject(new ProbeFailure(code,call.phase));}this.#pending.clear();
    if(this.#socket.readyState<2)this.#socket.close();
  }
  close(){this.#terminate('disconnected');}
}

/** Private CDP target data is reduced before output; no title/URL/content is returned. */
export async function inspectInventory(connection,{maxTargets=256,signal}={}){
  const check=()=>{if(signal?.aborted)fail('cancelled','inventory');};check();
  const version=await connection.send('Browser.getVersion');check();
  const inventory=await connection.send('Target.getTargets');check();
  if(!Array.isArray(inventory?.targetInfos))fail('invalid_target_inventory','inventory');
  const targets=inventory.targetInfos;
  const tabs=targets.filter(t=>t?.type==='tab'),pages=targets.filter(t=>t?.type==='page');
  const report={chromeVersion:typeof version?.product==='string'&&/^Chrome\/\d+(\.\d+){1,3}$/.test(version.product)?version.product:'unavailable',totalTargets:targets.length,tabTargets:tabs.length,pageTargets:pages.length,activeMetadataTargets:0,activeTabTargets:0,windows:0,ambiguousWindows:0,windowLookupFailures:0,inventoryTruncated:tabs.length>maxTargets,activeSelection:'unavailable',foregroundMapping:'unverified',pageMapping:'unverified'};
  const windows=new Map(),ids=new Set();
  for(const tab of tabs.slice(0,maxTargets)){
    check();
    if(!exactTarget(tab.targetId)||ids.has(tab.targetId))fail('invalid_target_identity','inventory');ids.add(tab.targetId);
    if(typeof tab.embedderData?.tabActive!=='boolean')continue;
    report.activeMetadataTargets++;if(tab.embedderData.tabActive)report.activeTabTargets++;
    try{
      const result=await connection.send('Browser.getWindowForTarget',{targetId:tab.targetId});check();
      if(!Number.isSafeInteger(result?.windowId)||result.windowId<=0){report.windowLookupFailures++;continue;}
      const state=windows.get(result.windowId)??{tabs:0,active:0};state.tabs++;if(tab.embedderData.tabActive)state.active++;windows.set(result.windowId,state);
    }catch(error){check();if(!(error instanceof ProbeFailure)||error.code!=='protocol_refused')throw error;report.windowLookupFailures++;}
  }
  report.windows=windows.size;report.ambiguousWindows=[...windows.values()].filter(w=>w.active!==1).length;
  if(!report.inventoryTruncated&&tabs.length>0&&report.activeMetadataTargets===tabs.length&&report.windowLookupFailures===0&&report.ambiguousWindows===0)report.activeSelection='per_window_only';
  return report;
}

/** Opt-in engine proof on an explicit page ID. Never picks first/URL/active heuristics. */
export async function verifyPlaywrightRead(endpoint,pageTarget,{timeoutMs=5000,signal,loadPlaywright=()=>import('playwright-core')}={}){
  validateEndpoint(endpoint);if(!exactTarget(pageTarget))fail('exact_page_target_required','playwright');
  if(signal?.aborted)fail('cancelled','playwright');
  const {chromium}=await loadPlaywright();let browser,selected,inspected=0;
  const check=()=>{if(signal?.aborted)fail('cancelled','playwright');};
  try{
    check();browser=await chromium.connectOverCDP(endpoint,{noDefaults:true,timeout:timeoutMs});check();
    const contexts=browser.contexts();
    for(const context of contexts)for(const page of context.pages()){
      check();if(++inspected>256)fail('page_inventory_truncated','playwright');
      const session=await context.newCDPSession(page);
      try{const {targetInfo}=await session.send('Target.getTargetInfo');check();if(targetInfo?.targetId===pageTarget){if(selected)fail('ambiguous_page_target','playwright');selected={page,context};}}
      finally{await session.detach();}
    }
    if(!selected)fail('exact_page_unavailable','playwright');
    const session=await selected.context.newCDPSession(selected.page);
    try{
      const before=await session.send('Page.getFrameTree');check();
      const snapshot=await selected.page.locator('html').ariaSnapshot({timeout:timeoutMs});check();
      const after=await session.send('Page.getFrameTree');check();
      const a=before?.frameTree?.frame,b=after?.frameTree?.frame;
      if(!a?.id||!a?.loaderId||a.id!==b?.id||a.loaderId!==b?.loaderId)fail('document_changed','playwright');
      const {targetInfo}=await session.send('Target.getTargetInfo');check();
      if(targetInfo?.targetId!==pageTarget)fail('target_changed','playwright');
      return {exactPageRead:true,contexts:contexts.length,pagesInspected:inspected,snapshotBytes:Buffer.byteLength(snapshot),documentValidated:true};
    }finally{await session.detach();}
  }catch(error){if(error instanceof ProbeFailure)throw error;fail('playwright_probe_failed','playwright');}
  finally{await browser?.close();}
}

export async function runProbe(options){
  const spans=[],started=performance.now();let connection;
  const measure=async(phase,operation)=>{options.onPhase?.(phase);const start=performance.now();try{const result=await operation();spans.push({phase,elapsedMs:performance.now()-start,outcome:'completed'});return result;}catch(error){spans.push({phase,elapsedMs:performance.now()-start,outcome:'failed'});throw error;}};
  try{
    const endpoint=await measure('discovery',()=>endpointFromMarker(options.marker));
    if(!options.authorized)return {schemaVersion:1,status:'permission_required',phase:'connect',markerValidated:true,spans};
    connection=await measure('connect',()=>InventoryConnection.connect(endpoint,options));
    const inventory=await measure('inventory',()=>inspectInventory(connection,options));
    let playwright;
    if(options.pageTarget)playwright=await measure('playwright',()=>verifyPlaywrightRead(endpoint,options.pageTarget,options));
    return {schemaVersion:1,status:'completed',inventory,...(playwright?{playwright}:{}),elapsedMs:performance.now()-started,spans};
  }catch(error){return {schemaVersion:1,status:'unavailable',code:error instanceof ProbeFailure?error.code:'probe_failed',phase:error instanceof ProbeFailure?error.phase:'unknown',elapsedMs:performance.now()-started,spans};}
  finally{connection?.close();}
}

/** Subprocess exit bounds even Playwright's no-timeout protocol/cleanup awaits. */
export function runSupervisedProbe(options,{deadlineMs=15000,signal}={}){
  if(signal?.aborted)return Promise.resolve({schemaVersion:1,status:'unavailable',code:'cancelled',phase:'discovery',cleanup:'not_started'});
  return new Promise(resolve=>{
    let child;try{child=fork(fileURLToPath(import.meta.url),['--probe-worker'],{execArgv:[],stdio:['ignore','ignore','ignore','ipc']});}
    catch{return resolve({schemaVersion:1,status:'unavailable',code:'probe_process_failed',phase:'discovery',cleanup:'not_started'});}
    let phase='discovery',report,reason,settled=false,killTimer,exitTimer;
    const finish=value=>{if(settled)return;settled=true;clearTimeout(deadline);clearTimeout(killTimer);clearTimeout(exitTimer);signal?.removeEventListener('abort',abort);resolve(value);};
    const stop=code=>{
      if(reason)return;reason=code;
      child.kill('SIGTERM');
      killTimer=setTimeout(()=>child.kill('SIGKILL'),500);
      exitTimer=setTimeout(()=>finish({schemaVersion:1,status:'unavailable',code,phase,cleanup:'process_exit_unconfirmed'}),2500);
    };
    const abort=()=>stop('cancelled');
    const deadline=setTimeout(()=>stop('probe_deadline'),deadlineMs);
    signal?.addEventListener('abort',abort,{once:true});if(signal?.aborted)abort();
    child.on('message',message=>{
      if(message?.kind==='phase'&&['discovery','connect','inventory','playwright'].includes(message.phase))phase=message.phase;
      if(message?.kind==='result'&&message.report&&Buffer.byteLength(JSON.stringify(message.report))<32768)report=message.report;
    });
    child.once('error',()=>stop('probe_process_failed'));
    child.once('exit',code=>{
      if(reason)return finish({schemaVersion:1,status:'unavailable',code:reason,phase,cleanup:'process_exit_confirmed'});
      if(code!==0||!report)return finish({schemaVersion:1,status:'unavailable',code:'probe_process_failed',phase,cleanup:'process_exit_confirmed'});
      finish({...report,cleanup:'process_exit_confirmed'});
    });
    child.send({marker:options.marker,authorized:options.authorized===true,pageTarget:options.pageTarget,timeoutMs:3000},error=>{if(error)stop('probe_process_failed');});
  });
}

if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
  if(process.argv[2]==='--probe-worker'&&process.send){
    process.once('message',async options=>{
      const report=await runProbe({...options,onPhase:phase=>process.send?.({kind:'phase',phase})});
      process.send?.({kind:'result',report},undefined,{},()=>process.disconnect());
    });
  }else{
    let options;try{
      const args=process.argv.slice(2);options={};
      while(args.length){const key=args.shift();if(key==='--authorized')options.authorized=true;else if(key==='--marker'&&!options.marker)options.marker=args.shift();else if(key==='--page-target'&&!options.pageTarget)options.pageTarget=args.shift();else fail('invalid_arguments','arguments');}
      if(!options.marker)fail('marker_required','arguments');
    }catch{process.stdout.write(JSON.stringify({status:'unavailable',code:'invalid_arguments',usage:'node scripts/chrome-session-probe.mjs --marker /absolute/private/DevToolsActivePort [--authorized] [--page-target EXACT_CDP_PAGE_ID]'})+'\n');process.exit(2);}
    const abort=new AbortController();
    const interrupt=()=>abort.abort();process.once('SIGINT',interrupt);process.once('SIGTERM',interrupt);
    const report=await runSupervisedProbe(options,{signal:abort.signal});process.stdout.write(JSON.stringify(report,null,2)+'\n');
    process.exitCode=report.status==='completed'?0:report.status==='permission_required'?2:1;
  }
}
