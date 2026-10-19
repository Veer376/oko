#!/usr/bin/env node
// Explicit coordinator for the disposable fixture; no reference private IPC.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {readFile,writeFile,mkdir,copyFile,chmod} from 'node:fs/promises';
import {globSync} from 'node:fs';
import {createHash,randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {dirname,join} from 'node:path';
import {fileURLToPath} from 'node:url';
const root=dirname(dirname(fileURLToPath(import.meta.url)));
const arg=name=>{const i=process.argv.indexOf(name);return i<0?undefined:process.argv[i+1];};
const mode=arg('--mode'),run=arg('--directory'),index=Number(arg('--index')??0),window=Number(arg('--window')??0);
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const write=async(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
const hash=b=>createHash('sha256').update(b).digest('hex');
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const oracle=join(root,'research/evidence/native-fixture');
async function command(action,window=0){
 const id=randomUUID();await write(join(oracle,'command.json'),{id,action,window});
 for(let i=0;i<100;i++){const state=await read(join(oracle,'state.json'));if(state.lastCommand===id)return state;await delay(30);}
 throw new Error('Fixture mailbox did not acknowledge '+action);
}
function scenario(before,code,selected){
 const equals=(id,phase,source,pointer,expected,critical=false)=>({id,phase,source,pointer,relation:'equals',expected,critical});
 const same=(id,phase,pointer,critical=false)=>({id,phase,source:'after',pointer,relation:'equals',compare:{source:'before',pointer},critical});
 return {experiment_id:'native.observation',variant:`focused_${selected}_full_capture`,operation_code:code,
  initial_state:{windows:{source:'before',pointer:'/windows'},active:{source:'before',pointer:'/active'}},
  assertions:[equals('active','precondition','before','/active',true),
   equals('focused-window','precondition','before',`/windows/${selected==='A'?0:1}/key`,true),
   same('process-stable','capture_health','/pid'),same('windows-stable','capture_health','/windows'),
   same('foreground-stable','capture_health','/active'),same('mouse-stable','capture_health','/mouseEventCount'),
   equals('mouse-capture-complete','capture_health','after','/mouseEventsDropped',0),
   equals('time-bracket','capture_health','sample','/timeBracket',true),
   equals('image-decoded','capture_health','sample','/image/decoded',true),
   equals('ax-selected-window','effect','sample','/axWindow',selected),
   equals('image-selected-window','effect','sample','/image/window',selected),
   equals('ax-image-correspond','effect','sample','/axMatchesImage',true),
   equals('image-width','effect','sample','/image/width',Math.round(before.windows[0].frame.width*before.windows[0].backingScale)),
   equals('image-height','effect','sample','/image/height',Math.round(before.windows[0].frame.height*before.windows[0].backingScale)),
   same('no-clicks','effect','/clicks',true),same('no-keys','effect','/keyEventCount',true),
   same('A-text-preserved','effect','/windows/0/text',true),same('B-text-preserved','effect','/windows/1/text',true)]};
}
async function prepare(side,index,window){
 if(!Number.isSafeInteger(index)||index<0||![0,1].includes(window))throw new Error('Invalid trial selection');
 const context=await read(join(run,'context.json'));
 await command('focus',window);await command('observeMouse');const before=await command('snapshot');
 if(before.pid!==context.fixture_pid||!before.active||!before.windows[window].key||before.windows.some(w=>!w.visible||w.minimized))throw new Error('Fixed fixture precondition unavailable; no observation attempted');
 const directory=join(run,side,String(index));await mkdir(directory,{recursive:true});
 if(await readFile(join(directory,'before.json')).then(()=>true,()=>false))throw new Error('Trial already prepared; never overwrite or replay');
 const code=await readFile(join(run,'operation.js'),'utf8');
 await write(join(directory,'before.json'),before);await write(join(directory,'scenario.json'),scenario(before,code,window===0?'A':'B'));
 return directory;
}
async function finish(side,index,receipt){
 const directory=join(run,side,String(index)),before=await read(join(directory,'before.json'));
 const after=await command('snapshot');await write(join(directory,'after.json'),after);
 if(receipt)await write(join(directory,'tool-receipt.json'),receipt);
 const args=['--directory',directory];
 if(side==='reference')args.push('--rollout',arg('--rollout'),'--call-id',arg('--call-id'));
 else args.push('--receipt',join(directory,'tool-receipt.json'));
 let sample;
 try{sample=JSON.parse(execFileSync('python3',[join(root,'scripts/observation_artifacts.py'),...args],{encoding:'utf8'}));}
 catch(error){await write(join(directory,'capture-health.json'),{status:'invalid_experiment',reason:String(error)});throw error;}
 if(sample.index!==index)throw new Error('Sample index mismatch; no inferred pairing');
 sample.timeBracket=before.publishedAt<=sample.startedAt&&sample.endedAt<=after.publishedAt;
 const samplePath=join(directory,'sample.json');await chmod(samplePath,0o600);await write(samplePath,sample);await chmod(samplePath,0o400);
 const context=await read(join(run,'context.json'));
 await write(join(directory,'input.json'),{reference_id:context.reference_id,candidate_id:context.candidate_id,side,
  phase:context.phase,trial_index:index,capture_authority:'live-tool-receipt',
  timings:{clock:sample.clock,operation_ms:sample.elapsedMs,scope:'getAXStateAndScreenshot'},
  observations:{before:join(directory,'before.json'),after:join(directory,'after.json'),sample:samplePath},
  tool_receipt:join(directory,'tool-receipt.json')});
 const trial=execFileSync('python3',[join(root,'scripts/comparison.py'),'record','--scenario',join(directory,'scenario.json'),'--input',join(directory,'input.json'),'--corpus',join(run,'paired-trials')],{encoding:'utf8'}).trim();
 await write(join(directory,'capture-health.json'),{status:'complete',trial});
 const result={side,index,ax:sample.axWindow,image:sample.image.window,clock:sample.clock,ms:sample.elapsedMs,trial};
 process.stdout.write(JSON.stringify(result)+'\n');return result;
}
if(mode==='create'){
 const directory=join(root,'research/evidence/native-observation-comparison',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID());
 await mkdir(join(directory,'artifacts'),{recursive:true});
 const config=await read(join(root,'build/fixture-runtime.json')),baseline=await read(join(root,'research/reference-baseline.json'));
 const paths=[...globSync('**/*.js',{cwd:join(root,'dist')}).sort().map(p=>join(root,'dist',p)),
  ...globSync('**/*.js',{cwd:join(root,'vendor/opensky/dist')}).sort().map(p=>join(root,'vendor/opensky/dist',p)),
  config.binaryPath,join(config.appPath,'Contents/Resources/native-build.json'),join(config.appPath,'Contents/Resources/native-source.patch'),
  join(root,'build/Companion Native Fixture.app/Contents/MacOS/fixture'),join(root,'build/Companion Native Fixture.app/Contents/Resources/fixture-source.swift'),
  join(root,'scripts/native-observation-comparison.mjs'),join(root,'scripts/observation_artifacts.py'),join(root,'scripts/comparison.py')];
 const artifacts=[];
 for(const [i,path] of paths.entries()){
  const before=hash(await readFile(path)),snapshot=join(directory,'artifacts',String(i));await copyFile(path,snapshot);
  if(before!==hash(await readFile(snapshot))||before!==hash(await readFile(path)))throw new Error('Source changed during freeze');
  await chmod(snapshot,0o400);artifacts.push({path,snapshot,sha256:before});
 }
 const code='let comparisonStartedAt=Date.now();let comparisonMonotonic=typeof performance!=="undefined"&&typeof performance.now==="function";let comparisonStart=comparisonMonotonic?performance.now():Date.now();let comparisonShot=await comparisonApp.getAXStateAndScreenshot({emit:false,disableDiffing:true});let comparisonElapsed=(comparisonMonotonic?performance.now():Date.now())-comparisonStart;let comparisonEndedAt=Date.now();nodeRepl.write("CUA_OBSERVATION "+JSON.stringify({index:comparisonIndex++,startedAt:comparisonStartedAt,endedAt:comparisonEndedAt,clock:comparisonMonotonic?"monotonic":"wall",elapsedMs:comparisonElapsed,state:comparisonShot.state}));await nodeRepl.emitImage(comparisonShot.screenshot);';
 await writeFile(join(directory,'operation.js'),code+'\n');
 await writeFile(join(directory,'setup.js'),`let comparisonApp=await cua.getApp(${JSON.stringify(join(root,'build/Companion Native Fixture.app'))});let comparisonIndex=0;\n`);
 const state=await command('snapshot');
 await write(join(directory,'context.json'),{schema_version:1,phase:'exploratory',reference_id:baseline.baseline_id,
  candidate_id:hash(JSON.stringify(artifacts.map(({path,sha256})=>({path,sha256})))),fixture_pid:state.pid,artifacts,
  limitations:['Single signed disposable AppKit fixture on one host; fixed focused-window observations only.',
   'Reference observations use actual CUA tool; exact call/output exported automatically from this chat transcript.',
   'Reference has monotonic performance.now; candidate may use wall clock. Wall timings cannot satisfy latency gate.',
   'Per-observation before/after oracle brackets do not prove capture atomicity or application settlement.']});
 process.stdout.write(JSON.stringify({directory,setup:await readFile(join(directory,'setup.js'),'utf8'),code})+'\n');
}else if(mode==='prepare-reference'){process.stdout.write(JSON.stringify({directory:await prepare('reference',index,window)})+'\n');}
else if(mode==='finish-reference'){await finish('reference',index);}
else if(mode==='candidate'){
 const config=await read(join(root,'build/fixture-runtime.json'));
 const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,
  env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket},stderr:'pipe'});
 const client=new Client({name:'native-observation-comparison',version:'0.1.0'},{capabilities:{}});
 try{
  await client.connect(transport);await command('focus',0);
  const setup=await client.callTool({name:'js',arguments:{code:await readFile(join(run,'setup.js'),'utf8'),timeout_ms:30000}});
  await write(join(run,'candidate-setup-receipt.json'),setup);if(setup.isError)throw new Error('Candidate setup refused; no trial replay');
  const windows=JSON.parse(arg('--windows')??'[0,0,0,0,0,0,0,0,0,0]');
  for(const [i,w] of windows.entries()){
   await prepare('candidate',i,w);
   const receipt=await client.callTool({name:'js',arguments:{code:await readFile(join(run,'operation.js'),'utf8'),timeout_ms:30000}});
   await finish('candidate',i,receipt);
  }
 }finally{await client.close();}
}else if(mode==='summarize'){
 const result=JSON.parse(execFileSync('python3',[join(root,'scripts/comparison.py'),'summarize','--corpus',join(run,'paired-trials')],{encoding:'utf8'}));
 await write(join(run,'summary.json'),result);process.stdout.write(JSON.stringify(result)+'\n');
}else{throw new Error('Choose create, prepare-reference, finish-reference, candidate or summarize');}
