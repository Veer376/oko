#!/usr/bin/env node
import {realpathSync} from 'node:fs';
import {CuaDriverClient} from 'opensky-cua';
import {NativeReadiness,nativeQuery} from './native-readiness.js';
import {controlFailure,errorResult,ControlFailure} from './control-error.js';
import {DesktopLease,type DesktopAdmission} from './desktop-lease.js';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';
import {ExtensionBrowserProvider} from './extension-provider.js';
import {IsolatedBrowserProvider} from './browser-provider.js';
import {browserDocumentation,type BrowserProvider} from './browser-contract.js';
import { Runtime } from './runtime.js';
import { OpenSkyProvider } from './provider.js';
import {UpstreamNativeProvider} from './upstream-provider.js';
import {UpstreamClient} from './upstream-client.js';
import {UpstreamBrowserBridge} from './upstream-browser-bridge.js';
import {OpenClawServiceClient} from './openclaw-service.js';
import {OpenClawBrowserProvider} from './openclaw-browser-provider.js';
import {PairedExtensionBrowserProvider} from './paired-extension-provider.js';
import { nativeDocumentation, toolSchemas, type NativeProvider } from './contract.js';
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';
import { homedir } from 'node:os';
import {readFile,readdir,rm,open,lstat} from 'node:fs/promises';
import {constants} from 'node:fs';
import {randomUUID,createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {dirname} from 'node:path';
import {DiagnosticJournal,hostDiagnosticCorrelation,diagnosticSpan,type DiagnosticEvent,type DiagnosticCorrelation} from './diagnostics.js';
import {HostAuthority} from './host-authority.js';
import {attachHostChannel,hostDescriptor} from './host-channel.js';

export const tools=[
 {name:'get_status',description:'Read connection, desktop ownership and configured capabilities without input or captured content.',inputSchema:{type:'object',additionalProperties:false,properties:{}}},
 {name:'js',description:`Execute JavaScript with persistent bindings and top-level await. The first call acquires exclusive control across cells; standalone clients must call release_control when finished. Idle standalone control expires after 60 seconds without a pending call; expiry clears bindings. A busy refusal is not queued or replayed. ${nativeDocumentation} Call cua.getBrowser({id}) for the selected browser provider contract.`,inputSchema:{type:'object',additionalProperties:false,properties:{code:{type:'string'},title:{type:'string',minLength:1,maxLength:80},timeout_ms:{type:'integer',minimum:1}},required:['code']}},
 {name:'release_control',description:'Finish this standalone control session: retire native/browser work, clear bindings and module roots, and release exclusive desktop control after confirmed cleanup. Call when finished so another connected client can act. The MCP connection remains open.',inputSchema:{type:'object',additionalProperties:false,properties:{}}},
 {name:'js_reset',description:'Reset the JavaScript kernel, clear bindings and release desktop control after confirmed cleanup. Registered module roots survive this reset. Already-dispatched native work may remain unknown; never replay it.',inputSchema:{type:'object',additionalProperties:false,properties:{}}},
 {name:'js_add_node_module_dir',description:'Register an absolute node_modules directory for ESM package imports. Directories survive reset. Builtins and modules outside registered roots are unavailable.',inputSchema:{type:'object',additionalProperties:false,properties:{path:{type:'string',minLength:1}},required:['path']}},
 {name:'turn_ended',description:'Compatibility notification that revokes this connection’s active execution. Supplied labels are not authenticated host authority. This connection retires its control session and clears bindings after confirmed cleanup. Already-dispatched native effects may remain unknown.',inputSchema:{type:'object',additionalProperties:false,properties:{hook_event_name:{type:'string',minLength:1},session_id:{type:'string',minLength:1},turn_id:{type:'string',minLength:1}},required:['hook_event_name','session_id','turn_id']}}
];
export function createServer(provider:NativeProvider,diagnostics?:DiagnosticJournal,browser?:BrowserProvider,options:{hostControlled?:boolean;hostCleanupTimeoutMs?:number;controlIdleTimeoutMs?:number;desktopLease?:DesktopLease;status?:()=>Promise<unknown>;readiness?:NativeReadiness;resetNativeIdentity?:()=>void;validateConfiguration?:()=>Promise<void>;defaultExecutionTimeoutMs?:number}={}){
 if(options.hostControlled&&typeof provider.revoke!=='function')throw new Error('Host-controlled native provider must acknowledge retirement');
 const defaultExecutionTimeoutMs=options.defaultExecutionTimeoutMs??30000;
 if(!Number.isSafeInteger(defaultExecutionTimeoutMs)||defaultExecutionTimeoutMs<1||defaultExecutionTimeoutMs>90000)throw new Error('Invalid default execution deadline');
 const runtime=new Runtime(provider,diagnostics,browser);
 type RequestOwner={phase:'admitting'|'evaluating'|'retiring'|'cleanup_failed';kind:'cell'|'retirement';abort:AbortController;finished:Promise<void>;finish:()=>void;retirement?:Promise<Awaited<ReturnType<Runtime['reset']>>>};
 let owner:RequestOwner|undefined;
 let controller:DesktopAdmission|undefined;
 const compatibilityEnds=new Map<string,Promise<{nativePending:number;cleanup:string;control:string}>>();
 let idleTimer:NodeJS.Timeout|undefined;
 const idleMs=options.controlIdleTimeoutMs??60000;
 if(!Number.isSafeInteger(idleMs)||idleMs<1||idleMs>3600000)throw new Error('Invalid control idle deadline');
 const clearIdle=()=>{if(idleTimer)clearTimeout(idleTimer);idleTimer=undefined;};
 const armIdle=()=>{
  clearIdle();
  if(!options.hostControlled&&controller&&!owner&&!connectionClosing){
   idleTimer=setTimeout(()=>{idleTimer=undefined;void retireOwned('control_idle').catch(()=>{});},idleMs);
   idleTimer.unref();
  }
 };
 let connectionClosing=false;
 function reserve(kind:RequestOwner['kind']):RequestOwner{
  if(connectionClosing&&kind==='cell')throw controlFailure('execution_failed','readiness','Connection is retiring; no work admitted.','reconnect');
  if(owner)throw owner.phase==='cleanup_failed'
   ?controlFailure('cleanup_unconfirmed','cleanup','Prior request cleanup is unconfirmed. Reset or host retirement must confirm it before new input.','reconnect','not_dispatched','unconfirmed',{kind:'executing_request',pid:process.pid})
   :controlFailure('competing_client','readiness','This connection already owns an executing or retiring request. No second request was admitted.','wait_for_owner','not_dispatched','not_required',{kind:'executing_request',pid:process.pid});
  clearIdle();
  let finish!:()=>void;const finished=new Promise<void>(resolve=>{finish=resolve;});
  return owner={phase:kind==='cell'?'admitting':'retiring',kind,abort:new AbortController(),finished,finish};
 }
 const cleanupFailure=(error:unknown)=>error instanceof ControlFailure&&error.issue.cleanup==='unconfirmed'?error:controlFailure('cleanup_unconfirmed','cleanup','Exact request cleanup is unconfirmed; retry reset or host retirement without replaying input.','reconnect','unknown','unconfirmed',{kind:'executing_request',pid:process.pid});
 /** One retirement barrier joins the owning request, including pending admission.
  * Host Stop clears module authority synchronously even if it joins an MCP reset. */
 function retireOwned(reason:DiagnosticEvent['reason'],clearModules=true):Promise<Awaited<ReturnType<Runtime['reset']>>>{
  clearIdle();
  if(clearModules)runtime.clearModuleDirectories();
  const current=owner??reserve('retirement');
  if(current.retirement)return current.retirement;
  current.phase='retiring';
  const reset=runtime.reset(reason);current.abort.abort();
  const retirement=(async()=>{
   try{
    const value=await reset;
    if(current.kind==='cell')await current.finished;
    await runtime.settle();
    options.resetNativeIdentity?.();
    await controller?.release();controller=undefined;
    if(owner===current)owner=undefined;
    return value;
   }catch(error){current.phase='cleanup_failed';throw cleanupFailure(error);}
   finally{if(current.kind==='retirement')current.finish();}
  })();
  current.retirement=retirement;
  void retirement.catch(()=>{if(current.retirement===retirement)current.retirement=undefined;});
  return retirement;
 }
 const authority=options.hostControlled?new HostAuthority(async reason=>{await retireOwned(({stop:'host_stop',turn_end:'host_turn_end',expired:'host_expired',disconnect:'host_disconnect'} as const)[reason]);},options.hostCleanupTimeoutMs):undefined;
 const exposedTools=authority?tools.filter(tool=>tool.name!=='turn_ended'&&tool.name!=='release_control').map(tool=>tool.name==='get_status'?tool:({...tool,description:tool.description+' Host-controlled mode: include the current host-issued lease with each call. The host alone grants/retires turns.',inputSchema:{...tool.inputSchema,properties:{...tool.inputSchema.properties,lease:{type:'string',pattern:'^[A-Za-z0-9_-]{43}$'}},required:[...(tool.inputSchema.required??[]),'lease']}})) :tools;
 const server=new Server({name:'companion-computer-use',version:'0.1.0'},{capabilities:{tools:{}}});
 server.setRequestHandler(ListToolsRequestSchema,async()=>({tools:exposedTools}));
 server.setRequestHandler(CallToolRequestSchema,async(request,extra)=>{
  const started=performance.now(),spanId=randomUUID();let correlation:DiagnosticCorrelation|undefined;
  let outcome:DiagnosticEvent['outcome']='completed',issue:ReturnType<typeof errorResult>['structuredContent']['error']|undefined;
  const mcpTool=request.params.name as DiagnosticEvent['mcpTool'];
  const record=(event:DiagnosticEvent)=>diagnostics?.record({parentSpanId:spanId,...event,...correlation,mcpTool});
  let toolStarted=false;const startTool=()=>{if(!toolStarted){toolStarted=true;record({event:'tool_start',spanId,parentSpanId:undefined,phase:'tool_call'});}};
  try {
   let args=request.params.arguments??{},authorize:(()=>void)|undefined;
   if(request.params.name==='get_status'){
    startTool();
    const status={server:'companion-computer-use',host:authority?.status()??{phase:'standalone'},desktop:await options.desktopLease?.status()??{scope:'connection_only'},request:{phase:owner?.phase??'idle'},control:{owned:!!controller,idleTimeoutMs:options.hostControlled?null:idleMs},configuration:await options.status?.()??{}};
    return {content:[{type:'text',text:JSON.stringify(status)}],structuredContent:status};
   }
   if(authority){
    const {lease,...payload}=args;authorize=()=>authority.assert(lease);authorize();args=payload;
    // SDK 1.32.1 supplies original params._meta on extra, outside model-authored arguments.
    // A malformed envelope is ignored, never a reason to admit or deny input.
    correlation=hostDiagnosticCorrelation(extra._meta);
    if(request.params.name==='turn_ended'||request.params.name==='release_control')throw new Error('Host-controlled turns retire through the host channel');
   }
   startTool();
   switch(request.params.name){
    case 'js':{
     const input=toolSchemas.js.parse(args),current=reserve('cell');
     const signal=AbortSignal.any([extra.signal,current.abort.signal]);
     const admit=()=>{
      authorize?.();
      if(connectionClosing||signal.aborted||current.phase==='retiring'||owner!==current)throw controlFailure('execution_failed','readiness','Request retired before evaluation; no work replayed.','reconnect');
     };
     try{
      await diagnosticSpan(record,'admission',async()=>{
      if(!controller&&options.desktopLease){
       controller=await options.desktopLease.acquire();admit();
       try{await options.validateConfiguration?.();admit();}catch(error){await controller.release();controller=undefined;throw error;}
      }
      admit();
      if(options.readiness&&await options.readiness.inspect()!=='valid'){
       await runtime.retire();admit();
       await options.readiness.renew();admit();options.resetNativeIdentity?.();
       throw controlFailure('native_context_reset','readiness','Native authority renewed. This cell was not evaluated; create fresh bindings and observe again.','fresh_observation');
      }
      admit();current.phase='evaluating';
      });
      const result=await runtime.execute(input.code,input.timeout_ms??defaultExecutionTimeoutMs,signal,authorize,{...correlation,spanId});
      outcome=result.structuredContent.outcome;issue=result.structuredContent.error;return result;
     }finally{
      try{if(controller){
       if(signal.aborted&&current.phase!=='retiring')await runtime.reset();
       await runtime.settle();
       if(signal.aborted&&current.phase!=='retiring'){options.resetNativeIdentity?.();await controller.release();controller=undefined;}
      }}
      catch(error){current.phase='cleanup_failed';throw cleanupFailure(error);}
      finally{
       if(owner===current&&current.phase!=='retiring'&&current.phase!=='cleanup_failed')owner=undefined;
       current.finish();armIdle();
      }
     }
    }
    case 'release_control':{toolSchemas.js_reset.parse(args);await retireOwned('turn_ended');return {content:[],structuredContent:{cleanup:'confirmed',control:'released'}};}
    case 'js_reset':{toolSchemas.js_reset.parse(args);const value=await retireOwned('reset',false);return {content:[{type:'text',text:JSON.stringify(value)}]};}
    case 'js_add_node_module_dir':{const input=toolSchemas.js_add_node_module_dir.parse(args);await runtime.addModuleDirectory(input.path,authorize);return {content:[{type:'text',text:'Module directory registered'}]};}
    case 'turn_ended':{
     const event=toolSchemas.turn_ended.parse(request.params.arguments??{}),key=JSON.stringify([event.session_id,event.turn_id]);
     const previous=compatibilityEnds.get(key);
     if(previous)return {content:[],structuredContent:{...await previous,duplicate:true,control:'unchanged'}};
     const ending=(async()=>{runtime.turnEnded(event);await retireOwned('turn_ended');return {nativePending:0,cleanup:'confirmed',control:'released'};})();
     compatibilityEnds.set(key,ending);if(compatibilityEnds.size>4096)compatibilityEnds.delete(compatibilityEnds.keys().next().value!);
     return {content:[],structuredContent:await ending};
    }
    default:throw new Error(`Unknown tool: ${request.params.name}`);
   }
  }catch(error){const failure=errorResult(error);issue=failure.structuredContent.error;outcome='failed';return failure;}
  finally{startTool();record({event:'tool_end',spanId,parentSpanId:undefined,phase:'tool_call',outcome,elapsedMs:performance.now()-started,...(issue?{code:issue.code,failurePhase:issue.phase,correlationID:issue.correlationID,delivery:issue.delivery,cleanup:issue.cleanup}:{})});}
 });
 // Transport closure and signals share one observed cleanup attempt. The
 // underlying Runtime retains ownership for an explicit later cleanup retry.
 let closing:Promise<void>|undefined;
 const closeRuntime=()=>{
  if(closing)return closing;
  connectionClosing=true;
  const priorExitCode=process.exitCode;
  // A pending Promise alone cannot keep Node alive. Pending native cleanup
  // must never become a successful natural exit if no handles remain.
  process.exitCode=1;
  closing=(async()=>{
  try{
   const hostReceipt=await authority?.disconnect();
   if(!authority)await retireOwned('close');
   await runtime.close();
   if(hostReceipt&&hostReceipt.cleanup!=='confirmed')throw new Error('Host retirement unconfirmed');
   process.exitCode=priorExitCode??0;
  }
  catch{
   const message='Native cleanup unconfirmed during shutdown; effects may remain unknown';
   process.stderr.write(message+'\n');process.exitCode=1;
   throw new Error(message);
  }
 })();
  return closing;
 };
 server.onclose=()=>void closeRuntime().catch(()=>{});
 return {server,runtime,closeRuntime,authority};
}
/** Only the process that registered this exact private marker may remove it. */
export async function retireConnectionMarker(path:string,identity:{pid:number;release?:string;bootSessionUUID?:string}):Promise<void>{
 const file=await open(path,constants.O_RDONLY|constants.O_NOFOLLOW);
 let before;
 try{
  before=await file.stat();
  if(!before.isFile()||before.uid!==process.getuid?.()||(before.mode&0o077)||before.size>2048)throw new Error('Invalid connection ownership');
  const record=JSON.parse(await file.readFile('utf8'));
  if(record.pid!==identity.pid||(identity.release!==undefined&&record.release!==identity.release)||(identity.bootSessionUUID!==undefined&&record.bootSessionUUID!==identity.bootSessionUUID))throw new Error('Connection ownership changed');
 }finally{await file.close();}
 const current=await lstat(path);
 if(current.dev!==before.dev||current.ino!==before.ino||current.mtimeMs!==before.mtimeMs||current.ctimeMs!==before.ctimeMs)throw new Error('Connection ownership changed');
 await rm(path);
}
export async function main(){
 const hostFd=hostDescriptor(process.env.COMPANION_CUA_HOST_FD);
 const binaryPath=process.env.COMPANION_CUA_BINARY;
 const appPath=process.env.COMPANION_CUA_APP;
 const nativeProvider=process.env.COMPANION_CUA_NATIVE_PROVIDER??'opensky';
 if(!['opensky','upstream'].includes(nativeProvider))throw new Error('COMPANION_CUA_NATIVE_PROVIDER must be opensky or upstream');
 if(nativeProvider==='opensky'&&(!binaryPath||!appPath))throw new Error('Set COMPANION_CUA_BINARY and COMPANION_CUA_APP explicitly. This server never discovers or starts a helper automatically.');
 if(nativeProvider==='upstream'&&(process.env.COMPANION_CUA_RELEASE||process.env.COMPANION_CUA_PROFILE||process.env.COMPANION_CUA_BOOTSTRAP))throw new Error('Upstream trial cannot reuse an old helper bootstrap authorization profile');
 const upstreamExecutable=process.env.COMPANION_CUA_UPSTREAM_EXECUTABLE;
 if(nativeProvider==='upstream'&&(!upstreamExecutable||!upstreamExecutable.startsWith('/')))throw new Error('Upstream provider requires an explicit absolute COMPANION_CUA_UPSTREAM_EXECUTABLE');
 const homeDir=process.env.COMPANION_CUA_HOME??join(homedir(),'Library','Application Support','CompanionComputerUse');
 const foregroundPolicy=process.env.COMPANION_CUA_FOREGROUND??'allow';
 if(foregroundPolicy!=='allow'&&foregroundPolicy!=='deny')throw new Error('COMPANION_CUA_FOREGROUND must be allow or deny');
 const coordinatePolicy=process.env.COMPANION_CUA_COORDINATES??'allow';
 if(coordinatePolicy!=='allow'&&coordinatePolicy!=='deny')throw new Error('COMPANION_CUA_COORDINATES must be allow or deny');
 const nativeTransport=process.env.COMPANION_CUA_NATIVE_TRANSPORT??'cli';
 if(nativeTransport!=='cli'&&nativeTransport!=='daemon')throw new Error('COMPANION_CUA_NATIVE_TRANSPORT must be cli or daemon');
 const selectedApps=JSON.parse(process.env.COMPANION_CUA_SELECTED_APPS??'[]');
 if(!Array.isArray(selectedApps)||!selectedApps.every(value=>typeof value==='string'&&value.length))throw new Error('Selected app scope must be a string array');
 const upstreamOptions:ConstructorParameters<typeof UpstreamNativeProvider>[0]={command:upstreamExecutable!,args:['mcp',...(process.env.COMPANION_CUA_UPSTREAM_SOCKET?['--socket',process.env.COMPANION_CUA_UPSTREAM_SOCKET]:[])],coordinatePolicy,selectedApps,env:{PATH:process.env.PATH??'/usr/bin:/bin',HOME:homedir()}};
 const upstreamClient=nativeProvider==='upstream'?new UpstreamClient(upstreamOptions):undefined;
 const provider=upstreamClient?new UpstreamNativeProvider(upstreamOptions,upstreamClient):new OpenSkyProvider({binaryPath:binaryPath!,appPath:appPath!,homeDir,socket:process.env.COMPANION_CUA_SOCKET,foregroundPolicy,coordinatePolicy,nativeTransport});
 const diagnostics=new DiagnosticJournal(join(homeDir,'diagnostics'),{
  runtimeBuild:await runtimeBuildHash(),configuredNativeBuild:await fileHash(nativeProvider==='upstream'?upstreamExecutable!:binaryPath!),
 });
 const browserPath=process.env.COMPANION_CUA_BROWSER_EXECUTABLE;
 const browserMode=process.env.COMPANION_CUA_BROWSER_MODE??'isolated';
 if(!['isolated','existing','upstream','paired','openclaw-api'].includes(browserMode))throw new Error('COMPANION_CUA_BROWSER_MODE must be isolated, existing, upstream, paired or openclaw-api');
 if(browserMode==='upstream'&&!upstreamClient)throw new Error('Upstream browser mode requires the upstream native session owner');
 if(browserMode==='existing'&&!browserPath)throw new Error('Existing Chrome requires COMPANION_CUA_BROWSER_EXECUTABLE');
 let pairing: {root:string;extensionId:string;profileId:string}|undefined;
 if(browserMode==='paired'){
  const root=process.env.COMPANION_CUA_BROWSER_PAIRING_ROOT;if(!root||!root.startsWith('/'))throw new Error('Explicit browser pairing root required');
  const info=await lstat(join(root,'config.json'));if(!info.isFile()||info.isSymbolicLink()||info.uid!==process.getuid?.()||info.mode&0o077)throw new Error('Private paired browser configuration required');
  const config=JSON.parse(await readFile(join(root,'config.json'),'utf8'));
  pairing={root,extensionId:config.extensionId,profileId:config.pairedProfileId};
 }
 const browser=browserMode==='openclaw-api'?new OpenClawBrowserProvider({...(process.env.COMPANION_CUA_OPENCLAW_MANIFEST?{service:new OpenClawServiceClient({root:process.env.COMPANION_CUA_OPENCLAW_SERVICE_ROOT??'',manifestPath:process.env.COMPANION_CUA_OPENCLAW_MANIFEST,admission:()=>{if(!desktopLease)throw new Error('Desktop admission unavailable');return {token:desktopLease.admissionToken(),pid:process.pid,bootSessionUUID:process.env.COMPANION_CUA_BOOT_SESSION_UUID??'',desktopLeasePath:process.env.COMPANION_CUA_DESKTOP_LEASE??''};}}),allowBorrowedClose:true}:{}),baseURL:process.env.COMPANION_CUA_OPENCLAW_URL??'',tokenFile:process.env.COMPANION_CUA_OPENCLAW_TOKEN_FILE??'',profile:process.env.COMPANION_CUA_OPENCLAW_PROFILE??'',version:process.env.COMPANION_CUA_OPENCLAW_VERSION??'',retirementMode:process.env.COMPANION_CUA_OPENCLAW_OWNED_SERVICE==='1'?'exclusive-profile':'client-only',selectedApps}):pairing?new PairedExtensionBrowserProvider({...pairing,selectedApps}):browserMode==='upstream'?new UpstreamBrowserBridge(upstreamClient!,selectedApps):browserMode==='existing'?new ExtensionBrowserProvider({executablePath:browserPath!,tokenFile:process.env.COMPANION_CUA_EXTENSION_TOKEN_FILE??join(homedir(),'.config/playwright-extension/chrome.env'),workspace:homeDir,profileDirName:process.env.COMPANION_CUA_CHROME_PROFILE,clientName:'Mac Voice Companion'}):browserPath?new IsolatedBrowserProvider({executablePath:browserPath}):undefined;
 const statusClient=nativeProvider==='opensky'?new CuaDriverClient({binaryPath:binaryPath!,appPath:appPath!,socket:process.env.COMPANION_CUA_SOCKET,autoStart:false,autoInstall:false,env:{...process.env,CUA_HOME:homeDir}}):undefined;
 const leasePath=process.env.COMPANION_CUA_DESKTOP_LEASE;
 const desktopLease=leasePath?new DesktopLease(leasePath,process.env.COMPANION_CUA_BOOT_SESSION_UUID):undefined;
 const readiness=nativeProvider==='opensky'&&desktopLease&&process.env.COMPANION_CUA_PROFILE&&process.env.COMPANION_CUA_BOOTSTRAP?new NativeReadiness(process.env.COMPANION_CUA_SOCKET!,process.env.COMPANION_CUA_PROFILE,process.env.COMPANION_CUA_BOOTSTRAP,desktopLease):undefined;
 const {server,closeRuntime,authority}=createServer(provider,diagnostics,browser,{hostControlled:hostFd!==undefined,defaultExecutionTimeoutMs:browserMode==='openclaw-api'&&process.env.COMPANION_CUA_OPENCLAW_MANIFEST?90000:30000,validateConfiguration:process.env.COMPANION_CUA_CONNECTION_PROFILE?()=>verifyConfiguration(process.env.COMPANION_CUA_CONNECTION_PROFILE!,process.env.COMPANION_CUA_CONNECTION_PROFILE_SHA256!):undefined,desktopLease,readiness,resetNativeIdentity:provider instanceof OpenSkyProvider?()=>provider.resetRetiredDaemonIdentity():undefined,status:async()=>({release:process.env.COMPANION_CUA_RELEASE??'development',nativeProvider,nativeTransport:nativeProvider==='upstream'?'mcp':nativeTransport,foregroundPolicy:nativeProvider==='upstream'?'background_only':foregroundPolicy,coordinatePolicy,browser:{mode:browserMode,configured:!!browser,availability:'not_probed'},selectedApps,readiness:process.env.COMPANION_CUA_RELEASE?'bootstrap_verified':'not_probed',authorization:readiness?{lifetime:await readiness.inspect()}:{availability:'not_probed'},...(nativeProvider==='upstream'?{nativeCapabilities:{exactWindowBinding:true,paste:false,selectText:false,heldInput:false,modifiedClick:false,drag:false,fractionalPageScroll:false}}:{}),permissions:statusClient?await (readiness?nativeQuery(process.env.COMPANION_CUA_SOCKET!,'authorization_status').then(value=>value.macos_permissions):statusClient.permissionStatus()).then(value=>value?{accessibility:value.accessibility===true,screenRecording:value.screen_recording===true,attribution:'helper'}:{availability:'unknown'}).catch(()=>({availability:'unknown'})):{availability:'not_probed',attribution:'upstream_driver'}})});
 let hostChannel:ReturnType<typeof attachHostChannel>|undefined;
 let shutdownPromise:Promise<void>|undefined;
 const shutdown=()=>{
  if(!shutdownPromise){
   shutdownPromise=closeRuntime().then(async()=>{
    await server.close();
    const marker=process.env.COMPANION_CUA_CONNECTION_MARKER;if(marker)await retireConnectionMarker(marker,{pid:process.pid,release:process.env.COMPANION_CUA_RELEASE,bootSessionUUID:process.env.COMPANION_CUA_BOOT_SESSION_UUID});
   },()=>{process.exitCode=1;}).catch(()=>{
    process.stderr.write('Server shutdown incomplete\n');process.exitCode=1;
   }).finally(()=>hostChannel?.destroy());
  }
  return shutdownPromise;
 };
 server.onclose=()=>void shutdown();
 const signalShutdown=()=>void shutdown().then(()=>process.exit(Number(process.exitCode??1)));
 process.once('SIGINT',signalShutdown);process.once('SIGTERM',signalShutdown);
 process.stdin.once('end',()=>void shutdown());
 if(hostFd!==undefined)hostChannel=attachHostChannel(hostFd,authority!,reason=>{if(reason!=='disconnect')process.exitCode=1;void shutdown();});
 await server.connect(new StdioServerTransport());
}
async function fileHash(path:string):Promise<string>{try{return createHash('sha256').update(await readFile(path)).digest('hex');}catch{return 'unavailable';}}
async function runtimeBuildHash():Promise<string>{
 try{
  const hash=createHash('sha256');let count=0;
  async function collect(root:string,relative=''):Promise<void>{
   const entries=await readdir(join(root,relative),{withFileTypes:true});
   for(const entry of entries.sort((a,b)=>a.name.localeCompare(b.name))){
    const next=join(relative,entry.name);
    if(entry.isDirectory())await collect(root,next);
    else if(entry.isFile()&&entry.name.endsWith('.js')){
     if(++count>500)throw new Error('Build inventory exceeds bound');
     hash.update(next+'\0').update(await readFile(join(root,next))).update('\0');
    }
   }
  }
  await collect(dirname(fileURLToPath(import.meta.url)));
  await collect(dirname(fileURLToPath(import.meta.resolve('opensky-cua'))));
  return hash.digest('hex');
 }catch{return 'unavailable';}
}
if(process.argv[1]&&fileURLToPath(import.meta.url)===realpathSync(process.argv[1]))main().catch(error=>{process.stderr.write(`${error instanceof Error?error.message:String(error)}\n`);process.exitCode=1;});

export async function verifyConfiguration(path:string,expected:string):Promise<void>{
 if(!path.startsWith('/')||!/^[a-f0-9]{64}$/.test(expected))throw controlFailure('invalid_configuration','readiness','Installed configuration identity unavailable; reconnect before control.','reconnect');
 try{
  const fd=await open(path,constants.O_RDONLY|constants.O_NOFOLLOW);
  try{const info=await fd.stat();if(!info.isFile()||info.uid!==process.getuid?.()||info.mode&0o077||info.size>16*1024*1024)throw Error('Invalid profile');const actual=createHash('sha256').update(await fd.readFile()).digest('hex');if(actual!==expected)throw Error('Changed profile');}finally{await fd.close();}
 }catch{throw controlFailure('invalid_configuration','readiness','Installed configuration changed; reconnect. This cell was not evaluated.','reconnect');}
}
