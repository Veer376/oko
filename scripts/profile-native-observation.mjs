#!/usr/bin/env node
// Opt-in read-only profiling of the existing provider/driver boundary.
import {CuaDriverClient} from 'opensky-cua';
import {OpenSkyProvider} from '../dist/provider.js';
import {readFile,writeFile,mkdir,copyFile,chmod} from 'node:fs/promises';
import {performance} from 'node:perf_hooks';
import {randomUUID,createHash} from 'node:crypto';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
import childProcess from 'node:child_process';
import {syncBuiltinESMExports} from 'node:module';
if(!process.argv.includes('--run'))throw new Error('--run required for the authorized disposable fixture');
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const config=JSON.parse(await readFile(join(root,'build/fixture-runtime.json'),'utf8'));
const directory=join(root,'research/evidence/native-observation-profile',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());
await mkdir(directory,{recursive:true});
const before=JSON.parse(await readFile(join(root,'research/evidence/native-fixture/state.json'),'utf8'));
if(!before.active||!before.windows[0].key)throw new Error('Fixture A must be foreground for this fixed-state profile');
const native=new CuaDriverClient({binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null,allowExistingBrowserProfiles:false});
const dispatches=[],cliEvents=[];let operation='setup';
const originalSpawn=childProcess.spawn;
if(process.argv.includes('--cli-events')){
 childProcess.spawn=function(command,args,options){
  const start=performance.now(),event={operation,tool:args?.includes('call')?args[args.indexOf('call')+2]:args?.[0],stdoutBytes:0,stderrBytes:0};
  const child=originalSpawn(command,args,options);
  if(command===config.binaryPath){
   cliEvents.push(event);
   child.stdout?.on('data',chunk=>{event.stdoutFirstMs??=performance.now()-start;event.stdoutBytes+=Buffer.byteLength(chunk);});
   child.stderr?.on('data',chunk=>{event.stderrFirstMs??=performance.now()-start;event.stderrBytes+=Buffer.byteLength(chunk);});
   child.on('exit',code=>{event.exitMs=performance.now()-start;event.exitCode=code;});
   child.on('close',()=>{event.closeMs=performance.now()-start;});
  }
  return child;
 };
 syncBuiltinESMExports();
}
const driver=new Proxy(native,{get(target,key){
 if(key==='call')return async(tool,args={})=>{
  const start=performance.now();let result;
  try{result=await target.call(tool,args);return result;}
  finally{dispatches.push({operation,tool,ms:performance.now()-start,
   args:Object.fromEntries(Object.entries(args).filter(([key])=>['pid','window_id','include_screenshot','include_accessibility','metadata_only','probe_only','view'].includes(key))),
   response:result?.structured?{status:result.structured.status,delivery:result.structured.delivery}:null});}
 };
 const value=Reflect.get(target,key,target);return typeof value==='function'?value.bind(target):value;
}});
const provider=new OpenSkyProvider(config,driver),observations=[];
let error;
try{
 let app=join(root,'build/Companion Native Fixture.app');
 for(let i=0;i<4;i++){
  operation=i===0?'setup':`observation-${i}`;const start=performance.now();
  const state=await provider.call('get_app_state',{app,disableDiff:true},{operationId:randomUUID(),generation:0,signal:new AbortController().signal});
  observations.push({operation,ms:performance.now()-start,hasA:state.text.includes('Companion Native Fixture — A'),imageBytes:state.screenshotBytes?.length??0});
  app=state.targetHandle??state.app??app;
 }
}catch(e){error=String(e);process.exitCode=1;}
finally{
 operation='cleanup';try{await provider.close();}catch(e){error=String(e);process.exitCode=1;}
 const after=JSON.parse(await readFile(join(root,'research/evidence/native-fixture/state.json'),'utf8'));
 const report={schema_version:1,captured_at:new Date().toISOString(),clock:'monotonic',scope:'Direct existing provider; driver calls measured inclusively. No MCP/worker/model latency included.',
  observations,dispatches,cliEvents,before:{pid:before.pid,windows:before.windows,keyEventCount:before.keyEventCount,clicks:before.clicks},
  after:{pid:after.pid,windows:after.windows,keyEventCount:after.keyEventCount,clicks:after.clicks},error,
  limitations:['Instrumented Proxy adds measurement overhead; source/runtime/driver implementation unchanged.',
   'Driver timings include native execution plus CLI subprocess overhead; native subphases need separate evidence.']};
 const source=await readFile(fileURLToPath(import.meta.url));report.producer_sha256=createHash('sha256').update(source).digest('hex');
 await copyFile(fileURLToPath(import.meta.url),join(directory,'producer.mjs'));await writeFile(join(directory,'report.json'),JSON.stringify(report,null,2)+'\n');
 for(const name of ['producer.mjs','report.json'])await chmod(join(directory,name),0o400);
 childProcess.spawn=originalSpawn;syncBuiltinESMExports();
 process.stdout.write(JSON.stringify({directory,observations,dispatches,cliEvents,error})+'\n');
}
