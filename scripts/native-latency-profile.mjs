#!/usr/bin/env node
// Diagnostic execution on the owned fixture. This is not paired acceptance.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,rename,rm} from 'node:fs/promises';
import {randomUUID,createHash} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {CuaDriverClient} from 'opensky-cua';
import {OpenSkyProvider} from '../dist/provider.js';
import {baseline,exactIndex} from './lib/native-cohort.mjs';

if(!process.argv.includes('--run'))throw new Error('--run explicitly enables disposable native input');
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const config=await read(join(root,'build/fixture-runtime.json'));
const fixture=await read(join(root,'build/native-milestone-current.json'));
const out=join(fixture.directory,'latency-profile-'+randomUUID());await mkdir(out);
const lock=join(root,'build/native-comparison.lock');await mkdir(lock);
const owner=randomUUID();await writeFile(join(lock,'owner.json'),JSON.stringify({runID:owner,pid:process.pid,scope:'owned fixture latency diagnosis'}));
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const rows=[],trials=[];let phase='setup',failure;
const driver=new CuaDriverClient({binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
const call=driver.call.bind(driver);
driver.call=async(tool,args)=>{
 const started=performance.now();
 try{const result=await call(tool,args);rows.push({phase,tool,elapsedMs:performance.now()-started,outcome:'returned'});return result;}
 catch(error){rows.push({phase,tool,elapsedMs:performance.now()-started,outcome:'error'});throw error;}
};
const provider=new OpenSkyProvider(config,driver);
const invoke=(method,args)=>provider.call(method,args,{operationId:randomUUID(),generation:1,signal:new AbortController().signal});
async function focus(){
 const id=randomUUID(),temp=join(fixture.oracle,'profile-command-'+id+'.tmp');
 await writeFile(temp,JSON.stringify({id,action:'focus',window:1}));await rename(temp,join(fixture.oracle,'command.json'));
 for(let i=0;i<150;i++){const s=await read(join(fixture.oracle,'state.json'));if(s.lastCommand===id&&s.active&&s.windows[1].key)return s;await pause(20);}
 throw new Error('Owned fixture focus precondition unavailable');
}
const digest=async p=>createHash('sha256').update(await readFile(p)).digest('hex');
const beforeHash=await digest(config.binaryPath);
try{
 await focus();const initial=await invoke('get_app_state',{app:fixture.fixture,disableDiff:true});const app=initial.targetHandle;
 for(let n=0;n<10;n++){
  phase='prepare-'+n;await focus();let state=await invoke('get_app_state',{app,disableDiff:true});
  await invoke('set_value',{app,element_index:exactIndex(state.text,'fixture.field.B'),value:baseline});
  state=await invoke('get_app_state',{app,disableDiff:true});
  await invoke('select_text',{app,element_index:exactIndex(state.text,'fixture.field.B'),text:baseline});
  await invoke('get_app_state',{app,disableDiff:true});
  const before=await read(join(fixture.oracle,'state.json'));assert.equal(before.windows[1].key,true);assert.equal(before.windows[1].text,baseline);
  const rowStart=rows.length,started=performance.now();phase='measured-'+n;
  await invoke('press_key',{app,key:'Left'});const elapsedMs=performance.now()-started;
  phase='observe-'+n;await invoke('get_app_state',{app,disableDiff:true});const after=await read(join(fixture.oracle,'state.json'));
  assert.deepEqual(after.windows[1].selection,[0,0]);assert.equal(after.windows[0].text,before.windows[0].text);
  trials.push({n,elapsedMs,steps:rows.slice(rowStart).filter(r=>r.phase==='measured-'+n),target:{pid:before.pid,window:before.windows[1].windowId},effectVerified:true});
 }
}catch(error){failure=String(error.stack??error);process.exitCode=1;}
finally{
 phase='cleanup';try{await provider.close();}catch(error){failure=(failure??'')+'\ncleanup: '+String(error);process.exitCode=1;}
 const afterHash=await digest(config.binaryPath);if(beforeHash!==afterHash){failure=(failure??'')+'\nhelper changed';process.exitCode=1;}
 await writeFile(join(out,'report.json'),JSON.stringify({helperSha256:beforeHash,unchanged:beforeHash===afterHash,trials,rows,failure,candidateOnly:true,limitations:['Direct provider diagnostic excludes MCP/evaluator transport and model time.','RPC time includes CLI process startup, socket transport and native execution; it does not identify individual native phases.','No protection or observation deadline is changed.']},null,2)+'\n');
 await writeFile(join(out,'runner.mjs'),await readFile(fileURLToPath(import.meta.url)));
 assert.equal((await read(join(lock,'owner.json'))).runID,owner);await rm(lock,{recursive:true});console.log(JSON.stringify({out,trials:trials.length,failure}));
}
