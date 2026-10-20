#!/usr/bin/env node
// Opt-in diagnosis on an already owned fixture session; never paired acceptance.
import assert from 'node:assert/strict';
import {readFile,writeFile,mkdir,rename} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {randomUUID,createHash} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
import {CuaDriverClient} from 'opensky-cua';
import {OpenSkyProvider} from '../dist/provider.js';
import {exactIndex,baseline} from './lib/native-cohort.mjs';
import {isVisibleFixture} from './lib/visible-fixture.mjs';
import {startSampleCapture} from './lib/sample-capture.mjs';
if(!process.argv.includes('--run'))throw new Error('--run is required for owned fixture input');
const arg=n=>process.argv[process.argv.indexOf(n)+1];
const first=process.argv.includes('--first')?arg('--first'):'md';
assert.ok(['md','html','text'].includes(first));
const sampled=process.argv.includes('--sample');
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const save=async(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
const config=await read(join(root,'build/fixture-runtime.json'));
const context=await read(join(root,'build/native-milestone-current.json'));
assert.equal((await read(join(root,'build/native-comparison.lock/owner.json'))).runID,context.runID);
const owned=await read(join(context.directory,'owned-processes.json'));
assert.equal(execFileSync('ps',['-p',String(owned.helperPid),'-o','comm='],{encoding:'utf8'}).trim(),config.binaryPath);
const digest=async p=>createHash('sha256').update(await readFile(p)).digest('hex');
assert.equal(await digest(config.binaryPath),context.helper_sha256);
const out=join(context.directory,'rich-paste-profile-'+randomUUID());await mkdir(out);
const rows=[],trials=[];let phase='setup',failure;
const pause=ms=>new Promise(r=>setTimeout(r,ms));
async function command(action,extra={}){
 const id=randomUUID(),tmp=join(context.oracle,'profile-'+id+'.tmp');await save(tmp,{id,action,...extra});await rename(tmp,join(context.oracle,'command.json'));
 for(let n=0;n<200;n++){const s=await read(join(context.oracle,'state.json'));if(s.lastCommand===id)return s;await pause(20);}
 throw new Error('Fixture did not acknowledge '+action);
}
async function sampler(index){
 const file=join(out,'sample-'+index+'.txt');
 const capture=await startSampleCapture('/usr/bin/script',['-q','/dev/null','/usr/bin/sample',String(owned.helperPid),'2','1','-file',file]);
 return {completed:capture.completed.then(result=>({...result,file}))};
}
const driver=new CuaDriverClient({binaryPath:config.binaryPath,appPath:config.appPath,socket:config.socket,env:{...process.env,CUA_HOME:config.homeDir},autoStart:false,autoInstall:false,timeoutMs:null});
const nativeCall=driver.call.bind(driver);
driver.call=async(tool,args)=>{const at=performance.now(),wallStart=Date.now();try{return await nativeCall(tool,args);}finally{rows.push({phase,tool,elapsedMs:performance.now()-at,wallStart,wallEnd:Date.now()});}};
const provider=new OpenSkyProvider(config,driver);
const invoke=(method,args)=>provider.call(method,args,{operationId:randomUUID(),generation:1,signal:new AbortController().signal});
try{
 await command('cleanupNewerClipboardWriter');await command('showRichPaste');await command('resetRichPaste');
 const initial=await invoke('get_app_state',{app:context.fixture,disableDiff:true});const app=initial.targetHandle;
 const sequence=[first,first,first==='text'?'md':'text','md'];
 for(const [index,format] of sequence.entries()){
  phase='prepare-'+index;await command('showRichPaste');let state=await invoke('get_app_state',{app,disableDiff:true});
  await invoke('set_value',{app,element_index:exactIndex(state.text,'fixture.rich.editor'),value:baseline});
  state=await invoke('get_app_state',{app,disableDiff:true});await invoke('select_text',{app,element_index:exactIndex(state.text,'fixture.rich.editor'),text:baseline});
  await invoke('get_app_state',{app,disableDiff:true});const before=await command('clipboardFingerprint');
  const catalogue=await driver.call('list_windows',{pid:before.pid});assert.ok(isVisibleFixture({...before,windows:[before.richPaste]},catalogue.structured,0),'Full-sized rich fixture required');
  const profile=sampled&&index===0?await sampler(index):undefined;
  phase='paste-'+index;const start=performance.now(),wallStart=Date.now(),offset=rows.length;
  const text=format==='md'?'**bold** plain':format==='html'?'<b>bold</b> plain':'plain probe';
  let error;try{await invoke('paste',{app,text,format});}catch(e){error=String(e);}
  const elapsedMs=performance.now()-start,wallEnd=Date.now();phase='observe-'+index;
  await invoke('get_app_state',{app,disableDiff:true});const after=await command('clipboardFingerprint');
  const expected=format==='text'?'plain probe':'bold plain';assert.equal(error,undefined);assert.equal(after.richPaste.text.replace(/\n$/,''),expected);if(format!=='text')assert.equal(after.richPaste.boldUTF16Length,4);
  assert.equal(after.pid,before.pid);assert.equal(after.richPaste.windowId,before.richPaste.windowId);
  for(let n=0;n<2;n++){assert.equal(after.windows[n].text,before.windows[n].text);assert.equal(after.windows[n].clicks,before.windows[n].clicks);}
  const contents=({changeCount,...x})=>x;assert.deepEqual(contents(before.clipboardFingerprint),contents(after.clipboardFingerprint));
  const trial={index,format,firstInHelperLifetime:index===0,sampled:Boolean(profile),elapsedMs,wallStart,wallEnd,rpcs:rows.slice(offset).filter(x=>x.phase==='paste-'+index),effectVerified:true,clipboardPreserved:true};
  await save(join(out,'trial-'+index+'.json'),{trial,before,after});
  const sample=profile?await profile.completed:undefined;if(sample){await save(join(out,'sample-'+index+'-capture.json'),sample);assert.equal(sample.code,0);assert.equal(sample.captureFailure,undefined);assert.ok(sample.readyAt<=wallStart&&sample.finishedAt>=wallEnd,'Sampling must cover the measured operation');assert.ok((await readFile(sample.file)).length<8*1024*1024);}
  trials.push({index,format,firstInHelperLifetime:index===0,sampled:Boolean(profile),elapsedMs,wallStart,wallEnd,rpcs:rows.slice(offset).filter(x=>x.phase==='paste-'+index),effectVerified:true,clipboardPreserved:true,sample});
  await save(join(out,'trial-'+index+'.json'),{trial:trials.at(-1),before,after});
 }
}catch(e){failure=String(e.stack??e);process.exitCode=1;}
finally{
 try{await provider.close();}catch(e){failure=(failure??'')+'\ncleanup: '+String(e);process.exitCode=1;}
 const unchanged=await digest(config.binaryPath)===context.helper_sha256;if(!unchanged){failure=(failure??'')+'\nhelper changed';process.exitCode=1;}
 await writeFile(join(out,'runner.mjs'),await readFile(fileURLToPath(import.meta.url)));
 await save(join(out,'report.json'),{helperSha256:context.helper_sha256,fixtureSha256:context.fixture_sha256,first,sampled,unchanged,trials,rows,failure,candidateOnly:true,acceptance:false,limits:['Direct provider excludes MCP/evaluator/model time.','First means first paste in this owned helper lifetime; OS-wide caches remain uncontrolled.','Stack sampling perturbs timing; sampled runs are diagnostic only.','Successful final read-back does not identify an earlier slow phase without matching stack evidence.']});
 console.log(JSON.stringify({out,trials:trials.length,failure}));
}
