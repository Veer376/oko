#!/usr/bin/env node
import {realpathSync} from 'node:fs';
import {CuaDriverClient} from 'opensky-cua';
import {NativeReadiness,nativeQuery} from './native-readiness.js';
import {controlFailure,errorResult,ControlFailure} from './control-error.js';
import {DesktopLease} from './desktop-lease.js';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';
import {ExtensionBrowserProvider} from './extension-provider.js';
import {IsolatedBrowserProvider} from './browser-provider.js';
import {browserDocumentation,type BrowserProvider} from './browser-contract.js';
import { Runtime } from './runtime.js';
import { OpenSkyProvider } from './provider.js';
import { nativeDocumentation, toolSchemas, type NativeProvider } from './contract.js';
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';
import { homedir } from 'node:os';
import {readFile,readdir,rm} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {dirname} from 'node:path';
import {DiagnosticJournal} from './diagnostics.js';
import {HostAuthority} from './host-authority.js';
import {attachHostChannel,hostDescriptor} from './host-channel.js';

export const tools=[
 {name:'get_status',description:'Read connection, desktop ownership and configured capabilities without input or captured content.',inputSchema:{type:'object',additionalProperties:false,properties:{}}},
 {name:'js',description:`Execute JavaScript with persistent bindings and top-level await. ${nativeDocumentation} ${browserDocumentation}`,inputSchema:{type:'object',additionalProperties:false,properties:{code:{type:'string'},title:{type:'string',minLength:1,maxLength:80},timeout_ms:{type:'integer',minimum:1}},required:['code']}},
 {name:'js_reset',description:'Reset the JavaScript kernel and clear bindings. Already-dispatched native work may remain unknown; never replay it.',inputSchema:{type:'object',additionalProperties:false,properties:{}}},
 {name:'js_add_node_module_dir',description:'Register an absolute node_modules directory for ESM package imports. Directories survive reset. Builtins and modules outside registered roots are unavailable.',inputSchema:{type:'object',additionalProperties:false,properties:{path:{type:'string',minLength:1}},required:['path']}},
 {name:'turn_ended',description:'Compatibility notification that revokes this connection’s active execution. Supplied labels are not authenticated host authority. Active execution is reset; idle bindings remain. Already-dispatched native effects may remain unknown.',inputSchema:{type:'object',additionalProperties:false,properties:{hook_event_name:{type:'string',minLength:1},session_id:{type:'string',minLength:1},turn_id:{type:'string',minLength:1}},required:['hook_event_name','session_id','turn_id']}}
];
export function createServer(provider:NativeProvider,diagnostics?:DiagnosticJournal,browser?:BrowserProvider,options:{hostControlled?:boolean;hostCleanupTimeoutMs?:number;desktopLease?:DesktopLease;status?:()=>Promise<unknown>;readiness?:NativeReadiness;resetNativeIdentity?:()=>void}={}){
 if(options.hostControlled&&typeof provider.revoke!=='function')throw new Error('Host-controlled native provider must acknowledge retirement');
 const runtime=new Runtime(provider,diagnostics,browser);
 let preparation:Promise<void>|undefined;
 let connectionClosing=false;
 const authority=options.hostControlled?new HostAuthority(async reason=>{await runtime.retire(({stop:'host_stop',turn_end:'host_turn_end',expired:'host_expired',disconnect:'host_disconnect'} as const)[reason]);await preparation?.catch(()=>{});await runtime.settle();await options.desktopLease?.release();},options.hostCleanupTimeoutMs):undefined;
 const exposedTools=authority?tools.filter(tool=>tool.name!=='turn_ended').map(tool=>tool.name==='get_status'?tool:({...tool,description:tool.description+' Host-controlled mode: include the current host-issued lease with each call. The host alone grants/retires turns.',inputSchema:{...tool.inputSchema,properties:{...tool.inputSchema.properties,lease:{type:'string',pattern:'^[A-Za-z0-9_-]{43}$'}},required:[...(tool.inputSchema.required??[]),'lease']}})) :tools;
 const server=new Server({name:'companion-computer-use',version:'0.1.0'},{capabilities:{tools:{}}});
 server.setRequestHandler(ListToolsRequestSchema,async()=>({tools:exposedTools}));
 server.setRequestHandler(CallToolRequestSchema,async(request,extra)=>{
  try {
   let args=request.params.arguments??{},authorize:(()=>void)|undefined;
   if(request.params.name==='get_status'){
    const status={server:'companion-computer-use',host:authority?.status()??{phase:'standalone'},desktop:await options.desktopLease?.status()??{scope:'connection_only'},configuration:await options.status?.()??{}};
    return {content:[{type:'text',text:JSON.stringify(status)}],structuredContent:status};
   }
   if(authority){
    const {lease,...payload}=args;authorize=()=>authority.assert(lease);authorize();args=payload;
    if(request.params.name==='turn_ended')throw new Error('Host-controlled turns retire through the host channel');
   }
   switch(request.params.name){
    case 'js':{const input=toolSchemas.js.parse(args);try{
     preparation=(async()=>{
      await options.desktopLease?.acquire();authorize?.();
      if(connectionClosing||extra.signal.aborted)throw controlFailure('execution_failed','readiness','Connection retired before cell admission.','reconnect');
      if(options.readiness&&await options.readiness.inspect()!=='valid'){
       // This cell has not reached evaluation. Stop joins this preparation
       // before releasing desktop ownership, even while renewal is pending.
       await runtime.retire();authorize?.();if(connectionClosing||extra.signal.aborted)throw new Error('Request cancelled before renewal');
       await options.readiness.renew();authorize?.();options.resetNativeIdentity?.();
       throw controlFailure('native_context_reset','readiness','Native authority renewed. This cell was not evaluated; create fresh bindings and observe again.','fresh_observation');
      }
     })();
     try{await preparation;}finally{preparation=undefined;}
     return await runtime.execute(input.code,input.timeout_ms,extra.signal,authorize);
    }finally{if(options.desktopLease){try{await runtime.settle();}catch(error){if(error instanceof ControlFailure)throw error;throw controlFailure('cleanup_unconfirmed','cleanup','Pending native replies or cleanup hooks remain unconfirmed. Reconnect retries retirement without replaying input.','reconnect','unknown','unconfirmed');}await options.desktopLease.release();}}}
    case 'js_reset':{toolSchemas.js_reset.parse(args);const value=await runtime.reset();await runtime.settle();await options.desktopLease?.release();return {content:[{type:'text',text:JSON.stringify(value)}]};}
    case 'js_add_node_module_dir':{const input=toolSchemas.js_add_node_module_dir.parse(args);await runtime.addModuleDirectory(input.path,authorize);return {content:[{type:'text',text:'Module directory registered'}]};}
    case 'turn_ended':return {content:[],structuredContent:runtime.turnEnded(toolSchemas.turn_ended.parse(request.params.arguments??{}))};
    default:throw new Error(`Unknown tool: ${request.params.name}`);
   }
  }catch(error){return errorResult(error);}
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
   await preparation?.catch(()=>{});
   await runtime.close();
   await options.desktopLease?.release();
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
export async function main(){
 const hostFd=hostDescriptor(process.env.COMPANION_CUA_HOST_FD);
 const binaryPath=process.env.COMPANION_CUA_BINARY;
 const appPath=process.env.COMPANION_CUA_APP;
 if(!binaryPath||!appPath)throw new Error('Set COMPANION_CUA_BINARY and COMPANION_CUA_APP explicitly. This server never discovers or starts a helper automatically.');
 const homeDir=process.env.COMPANION_CUA_HOME??join(homedir(),'Library','Application Support','CompanionComputerUse');
 const foregroundPolicy=process.env.COMPANION_CUA_FOREGROUND??'allow';
 if(foregroundPolicy!=='allow'&&foregroundPolicy!=='deny')throw new Error('COMPANION_CUA_FOREGROUND must be allow or deny');
 const coordinatePolicy=process.env.COMPANION_CUA_COORDINATES??'allow';
 if(coordinatePolicy!=='allow'&&coordinatePolicy!=='deny')throw new Error('COMPANION_CUA_COORDINATES must be allow or deny');
 const nativeTransport=process.env.COMPANION_CUA_NATIVE_TRANSPORT??'cli';
 if(nativeTransport!=='cli'&&nativeTransport!=='daemon')throw new Error('COMPANION_CUA_NATIVE_TRANSPORT must be cli or daemon');
 const provider=new OpenSkyProvider({binaryPath,appPath,homeDir,socket:process.env.COMPANION_CUA_SOCKET,foregroundPolicy,coordinatePolicy,nativeTransport});
 const diagnostics=new DiagnosticJournal(join(homeDir,'diagnostics'),{
  runtimeBuild:await runtimeBuildHash(),configuredNativeBuild:await fileHash(binaryPath),
 });
 const browserPath=process.env.COMPANION_CUA_BROWSER_EXECUTABLE;
 const browserMode=process.env.COMPANION_CUA_BROWSER_MODE??'isolated';
 if(!['isolated','existing'].includes(browserMode))throw new Error('COMPANION_CUA_BROWSER_MODE must be isolated or existing');
 if(browserMode==='existing'&&!browserPath)throw new Error('Existing Chrome requires COMPANION_CUA_BROWSER_EXECUTABLE');
 const browser=browserMode==='existing'?new ExtensionBrowserProvider({executablePath:browserPath!,tokenFile:process.env.COMPANION_CUA_EXTENSION_TOKEN_FILE??join(homedir(),'.config','playwright-extension','chrome.env'),workspace:homeDir,profileDirName:process.env.COMPANION_CUA_CHROME_PROFILE,clientName:'Mac Voice Companion'}):browserPath?new IsolatedBrowserProvider({executablePath:browserPath}):undefined;
 const statusClient=new CuaDriverClient({binaryPath,appPath,socket:process.env.COMPANION_CUA_SOCKET,autoStart:false,autoInstall:false,env:{...process.env,CUA_HOME:homeDir}});
 const leasePath=process.env.COMPANION_CUA_DESKTOP_LEASE;
 const desktopLease=leasePath?new DesktopLease(leasePath):undefined;
 const readiness=desktopLease&&process.env.COMPANION_CUA_PROFILE&&process.env.COMPANION_CUA_BOOTSTRAP?new NativeReadiness(process.env.COMPANION_CUA_SOCKET!,process.env.COMPANION_CUA_PROFILE,process.env.COMPANION_CUA_BOOTSTRAP,desktopLease):undefined;
 const {server,closeRuntime,authority}=createServer(provider,diagnostics,browser,{hostControlled:hostFd!==undefined,desktopLease,readiness,resetNativeIdentity:()=>provider.resetRetiredDaemonIdentity(),status:async()=>({release:process.env.COMPANION_CUA_RELEASE??'development',nativeTransport,foregroundPolicy,coordinatePolicy,browser:{mode:browserMode,configured:!!browser,availability:'not_probed'},selectedApps:JSON.parse(process.env.COMPANION_CUA_SELECTED_APPS??'[]'),readiness:process.env.COMPANION_CUA_RELEASE?'bootstrap_verified':'not_probed',authorization:readiness?{lifetime:await readiness.inspect()}:{availability:'not_probed'},permissions:await (readiness?nativeQuery(process.env.COMPANION_CUA_SOCKET!,'authorization_status').then(value=>value.macos_permissions):statusClient.permissionStatus()).then(value=>value?{accessibility:value.accessibility===true,screenRecording:value.screen_recording===true,attribution:'helper'}:{availability:'unknown'}).catch(()=>({availability:'unknown'}))})});
 let hostChannel:ReturnType<typeof attachHostChannel>|undefined;
 let shutdownPromise:Promise<void>|undefined;
 const shutdown=()=>{
  if(!shutdownPromise){
   shutdownPromise=closeRuntime().then(async()=>{
    await server.close();
    const marker=process.env.COMPANION_CUA_CONNECTION_MARKER;if(marker)await rm(marker);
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
