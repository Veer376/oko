#!/usr/bin/env node
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';
import { Runtime } from './runtime.js';
import { OpenSkyProvider } from './provider.js';
import { nativeDocumentation, toolSchemas, type NativeProvider } from './contract.js';
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';
import { homedir } from 'node:os';
import {readFile,readdir} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {dirname} from 'node:path';
import {DiagnosticJournal} from './diagnostics.js';

export const tools=[
 {name:'js',description:`Execute JavaScript with persistent bindings and top-level await. ${nativeDocumentation}`,inputSchema:{type:'object',additionalProperties:false,properties:{code:{type:'string'},title:{type:'string',minLength:1,maxLength:80},timeout_ms:{type:'integer',minimum:1}},required:['code']}},
 {name:'js_reset',description:'Reset the JavaScript kernel and clear bindings. Already-dispatched native work may remain unknown; never replay it.',inputSchema:{type:'object',additionalProperties:false,properties:{}}},
 {name:'js_add_node_module_dir',description:'Register an absolute node_modules directory for ESM package imports. Directories survive reset. Builtins and modules outside registered roots are unavailable.',inputSchema:{type:'object',additionalProperties:false,properties:{path:{type:'string',minLength:1}},required:['path']}},
 {name:'turn_ended',description:'Compatibility notification that revokes this connection’s active execution. Supplied labels are not authenticated host authority. Active execution is reset; idle bindings remain. Already-dispatched native effects may remain unknown.',inputSchema:{type:'object',additionalProperties:false,properties:{hook_event_name:{type:'string',minLength:1},session_id:{type:'string',minLength:1},turn_id:{type:'string',minLength:1}},required:['hook_event_name','session_id','turn_id']}}
];
export function createServer(provider:NativeProvider,diagnostics?:DiagnosticJournal){
 const runtime=new Runtime(provider,diagnostics);
 const server=new Server({name:'companion-computer-use',version:'0.1.0'},{capabilities:{tools:{}}});
 server.setRequestHandler(ListToolsRequestSchema,async()=>({tools}));
 server.setRequestHandler(CallToolRequestSchema,async(request,extra)=>{
  try {
   switch(request.params.name){
    case 'js':{const input=toolSchemas.js.parse(request.params.arguments??{});return await runtime.execute(input.code,input.timeout_ms,extra.signal);}
    case 'js_reset':toolSchemas.js_reset.parse(request.params.arguments??{});return {content:[{type:'text',text:JSON.stringify(await runtime.reset())}]};
    case 'js_add_node_module_dir':{const input=toolSchemas.js_add_node_module_dir.parse(request.params.arguments??{});await runtime.addModuleDirectory(input.path);return {content:[{type:'text',text:'Module directory registered'}]};}
    case 'turn_ended':return {content:[],structuredContent:runtime.turnEnded(toolSchemas.turn_ended.parse(request.params.arguments??{}))};
    default:throw new Error(`Unknown tool: ${request.params.name}`);
   }
  }catch(error){return {isError:true,content:[{type:'text',text:error instanceof Error?error.message:String(error)}]};}
 });
 // Transport closure and signals share one observed cleanup attempt. The
 // underlying Runtime retains ownership for an explicit later cleanup retry.
 let closing:Promise<void>|undefined;
 const closeRuntime=()=>{
  if(closing)return closing;
  const priorExitCode=process.exitCode;
  // A pending Promise alone cannot keep Node alive. Pending native cleanup
  // must never become a successful natural exit if no handles remain.
  process.exitCode=1;
  closing=(async()=>{
  try{await runtime.close();process.exitCode=priorExitCode??0;}
  catch{
   const message='Native cleanup unconfirmed during shutdown; effects may remain unknown';
   process.stderr.write(message+'\n');process.exitCode=1;
   throw new Error(message);
  }
 })();
  return closing;
 };
 server.onclose=()=>void closeRuntime().catch(()=>{});
 return {server,runtime,closeRuntime};
}
export async function main(){
 const binaryPath=process.env.COMPANION_CUA_BINARY;
 const appPath=process.env.COMPANION_CUA_APP;
 if(!binaryPath||!appPath)throw new Error('Set COMPANION_CUA_BINARY and COMPANION_CUA_APP explicitly. This server never discovers or starts a helper automatically.');
 const homeDir=process.env.COMPANION_CUA_HOME??join(homedir(),'Library','Application Support','CompanionComputerUse');
 const foregroundPolicy=process.env.COMPANION_CUA_FOREGROUND??'allow';
 if(foregroundPolicy!=='allow'&&foregroundPolicy!=='deny')throw new Error('COMPANION_CUA_FOREGROUND must be allow or deny');
 const provider=new OpenSkyProvider({binaryPath,appPath,homeDir,socket:process.env.COMPANION_CUA_SOCKET,foregroundPolicy});
 const diagnostics=new DiagnosticJournal(join(homeDir,'diagnostics'),{
  runtimeBuild:await runtimeBuildHash(),configuredNativeBuild:await fileHash(binaryPath),
 });
 const {server,closeRuntime}=createServer(provider,diagnostics);
 let shutdownPromise:Promise<void>|undefined;
 const shutdown=()=>{
  if(!shutdownPromise){
   shutdownPromise=closeRuntime().then(async()=>{
    await server.close();
   },()=>{process.exitCode=1;}).catch(()=>{
    process.stderr.write('Server shutdown incomplete\n');process.exitCode=1;
   });
  }
  return shutdownPromise;
 };
 server.onclose=()=>void shutdown();
 const signalShutdown=()=>void shutdown().then(()=>process.exit(Number(process.exitCode??1)));
 process.once('SIGINT',signalShutdown);process.once('SIGTERM',signalShutdown);
 process.stdin.once('end',()=>void shutdown());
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
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href)main().catch(error=>{process.stderr.write(`${error instanceof Error?error.message:String(error)}\n`);process.exitCode=1;});
