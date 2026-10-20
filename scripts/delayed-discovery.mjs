import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {readFile,writeFile,mkdir,readdir,chmod} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {join} from 'node:path';
import {timingHealth,activationOutcome,backgroundFocusReady} from './delayed-trial-validation.mjs';
import {randomUUID,createHash} from 'node:crypto';
const root=process.cwd(),mode=process.argv[2],side=process.argv[3]??'reference';
const pause=ms=>new Promise(r=>setTimeout(r,ms));const read=async p=>JSON.parse(await readFile(p,'utf8'));const write=(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n');
const current=join(root,'build/delayed-discovery-current.json');
const app=join(root,'build/Companion Native Fixture.app'),sentinel=join(root,'build/Companion Foreground Sentinel.app');
let context=mode==='start'?{out:join(root,'research/evidence/native-delayed-discovery',new Date().toISOString().replaceAll(':','-')+'-'+randomUUID()),owned:[],trials:{},runID:randomUUID()}:await read(current);
const save=()=>write(current,context);
const lockDir=join(root,'build/native-comparison.lock');
if(mode==='start'){
 await mkdir(lockDir); // Never steal an existing run, even if its owner is gone.
 await write(join(lockDir,'owner.json'),{runID:context.runID,out:context.out});
}else{
 const owner=await read(join(lockDir,'owner.json'));
 if(owner.runID!==context.runID||owner.out!==context.out)throw new Error('Comparison run does not own UI lock');
}
const commandLock=join(lockDir,'command');await mkdir(commandLock);

async function wait(dir,predicate){for(let i=0;i<150;i++){try{const s=await read(join(dir,'state.json'));if(predicate(s))return s;}catch{}await pause(40);}throw new Error('Oracle precondition timeout '+dir);}
async function command(dir,action,args={}){const before=await read(join(dir,'state.json'));const sequence=before.sequence??0;const id=randomUUID(),temp=join(dir,'command-'+id+'.tmp');await write(temp,{id,action,...args});const {rename}=await import('node:fs/promises');await rename(temp,join(dir,'command.json'));if(action==='quit')return;return wait(dir,s=>s.lastCommand===id&&(dir!==foreground||(s.events??[]).some(e=>e.sequence>sequence&&e.kind==='command:'+action)));}
function verifyOwner(owned){const comm=execFileSync('ps',['-p',String(owned.pid),'-o','comm='],{encoding:'utf8'}).trim();const args=execFileSync('ps',['-p',String(owned.pid),'-o','command='],{encoding:'utf8'});if(comm!==owned.binary||!args.includes(owned.dir))throw new Error('Owned process identity changed');}
const fixture=join(context.out,'fixture'),foreground=join(context.out,'sentinel');
const setupCode=`var delayedApp=await cua.getApp(${JSON.stringify(app)});var delayedObservation=await delayedApp.getAXStateAndScreenshot({emit:false,disableDiffing:true});var delayedLines=delayedObservation.state.split("\\n").filter(line=>line.includes("fixture.delayed.trigger"));if(delayedLines.length!==1)throw new Error("Need one delayed-effect trigger");var delayedMatch=/^\\s*(?:-\\s*)?(?:\\[(\\d+)\\]|(\\d+))\\s/.exec(delayedLines[0]);if(!delayedMatch)throw new Error("Unrecognized trigger index");var delayedIndex=Number(delayedMatch[1]??delayedMatch[2]);nodeRepl.write("DE_BOUND "+JSON.stringify({index:delayedIndex,state:delayedObservation.state}));if(!delayedObservation.screenshot)throw new Error("Missing capture");await nodeRepl.emitImage(delayedObservation.screenshot);`;
const trial=context.trials[side];
try {
if(mode==='start'){
 await mkdir(context.out,{recursive:true});await save();
 const running=execFileSync('ps',['-axo','comm='],{encoding:'utf8'}).split('\n').map(s=>s.trim());
 for(const [bundle,name,dir] of [[app,'fixture',fixture],[sentinel,'sentinel',foreground]]){
  execFileSync('codesign',['--verify','--strict',bundle]);const stamp=await read(join(bundle,'Contents/Resources',name+'-build.json'));const src=join(root,'tests',name==='fixture'?'NativeFixture.swift':'ForegroundSentinel.swift');if(createHash('sha256').update(await readFile(src)).digest('hex')!==stamp.source_sha256)throw new Error('Signed fixture source mismatch');
  const binary=join(bundle,'Contents/MacOS',name);if(running.includes(binary))throw new Error('Existing disposable process; do not share');await mkdir(dir);execFileSync('open',['-n',bundle,'--args',dir]);const s=await wait(dir,s=>s.pid);const owned={pid:s.pid,binary,dir};verifyOwner(owned);context.owned.push(owned);await save();
 }
 context.artifacts=[];
 const files=['tests/NativeFixture.swift','tests/ForegroundSentinel.swift','build/Companion Native Fixture.app/Contents/MacOS/fixture','build/Companion Foreground Sentinel.app/Contents/MacOS/sentinel','scripts/delayed-discovery.mjs','scripts/delayed-trial-validation.mjs','scripts/delayed-capture-check.py','scripts/delayed-reference-watch.mjs','build/fixture-runtime.json','patches/native-identity.patch','patches/opensky-launch-env.patch','research/reference-baseline.json'];
 const config=await read(join(root,'build/fixture-runtime.json'));
 const {relative}=await import('node:path');files.push(relative(root,config.binaryPath));
 async function compiled(dir){for(const entry of await readdir(join(root,dir),{withFileTypes:true})){const path=join(dir,entry.name);if(entry.isDirectory())await compiled(path);else if(entry.name.endsWith('.js'))files.push(path);}}
 await compiled('dist');await compiled('vendor/opensky/dist');
 for(const f of files){const data=await readFile(join(root,f));const dest=join(context.out,'artifact-'+context.artifacts.length);await writeFile(dest,data);await chmod(dest,0o400);context.artifacts.push({source:f,sha256:createHash('sha256').update(data).digest('hex'),snapshot:dest});}
 await writeFile(join(context.out,'setup.js'),setupCode);await save();console.log(JSON.stringify(context));
}else if(mode==='control'){
 const condition=process.argv[4];if(!['background-yielded','background-unyielded'].includes(condition))throw new Error('Explicit control condition required');
 if(Object.keys(context.trials).length)throw new Error('Controls require a fresh pre-backend process');
 context.controls??={};if(context.controls[condition])throw new Error('Control already retained; do not overwrite');
 await command(fixture,'resetDelayedEffect');const before=await prepareFocus(condition);
 const armed=await command(fixture,'armDelayedEffect',{mode:'activation',delayMs:1250});if(armed.delayedCommandStatus!=='armed')throw new Error('Control arm refused');
 const observing=await command(foreground,'beginObservation',{strictSampling:true,strictHeartbeat:true});
 if(observing.observation.id!==observing.lastCommand)throw new Error('Fresh observation required');
 const wallStart=Date.now(),start=performance.now();await command(fixture,'triggerDelayedEffectSelfTest');
 const sample={wallStart,wallEnd:Date.now(),elapsedMs:performance.now()-start};await pause(2400);
 const final=await command(fixture,'snapshot'),ended=await command(foreground,'endObservation');
 const trace=await read(join(foreground,ended.observation.export));
 const health=timingHealth(sample,trace,observing.observation.id,context.owned[1].pid,{allowedForegroundPids:context.owned.map(o=>o.pid)});
 const lab=final.delayedEffect;const valid=health.valid&&trace.samples[0].frontmostPid===context.owned[1].pid&&lab.actionCount===1&&lab.effectCount===1&&lab.eventsDropped===0&&lab.events.filter(e=>e.kind==='action').every(e=>e.origin==='fixture_self_test')&&lab.events.some(e=>e.kind==='activation_requested');
 const report={condition,scope:'Oracle activation control only; no computer-use backend',before,final,sample,trace,timingHealth:health,valid,outcome:activationOutcome(trace,before.pid)};
 await write(join(context.out,'control-'+condition+'.json'),report);context.controls[condition]={valid,targetObservedForeground:report.outcome.targetObservedForeground};await save();
 console.log(JSON.stringify({condition,valid,outcome:report.outcome,timingHealth:health}));
}else if(mode==='prepare-post'){
 if(!trial?.finished)throw new Error('Observation must finish before capture restoration');
 await prepareFocus('foreground');trial.postCaptureRestoration=true;await write(join(trial.dir,'capture-restoration.json'),await read(join(fixture,'state.json')));await save();
}else if(mode==='prepare'||mode==='candidate'){
 if(context.trials[side])throw new Error('Trial exists; do not replay');
 if(Object.values(context.trials).some(t=>t.armed&&(!t.finished||!t.captures?.post?.valid)))throw new Error('An action outcome is pending; do not overlap or replay');
 for(const owned of context.owned)verifyOwner(owned);
 const condition=process.argv[6]??'foreground';
 if(!['foreground','background-yielded','background-unyielded'].includes(condition))throw new Error('Unknown focus condition');
 if(condition!=='foreground'&&(!context.controls?.[condition]?.valid||!context.controls?.['background-yielded']?.targetObservedForeground))throw new Error('Valid condition control and successful yielded positive control required');
 await command(fixture,'resetDelayedEffect');const before=await prepareFocus(condition);
 const dir=join(context.out,side);await mkdir(dir);
 context.trials[side]={dir,before,condition,createdWallMs:Date.now(),effect:process.argv[4]??'quiet',delayMs:Number(process.argv[5]??750),operation:`var delayedStart=performance.now();var delayedWallStart=Date.now();var delayedFailure=null;try{await delayedApp.click(delayedIndex);}catch(error){delayedFailure=String(error.message??error);}var delayedEnd=performance.now();var delayedWallEnd=Date.now();nodeRepl.write("DE_ACTION "+JSON.stringify({trial:${JSON.stringify(side+'-'+randomUUID())},elapsedMs:delayedEnd-delayedStart,wallStart:delayedWallStart,wallEnd:delayedWallEnd,error:delayedFailure}));`};await write(join(dir,'before.json'),before);await writeFile(join(dir,'operation.js'),context.trials[side].operation);await save();
 if(mode==='prepare'){console.log(JSON.stringify({dir,setupCode,operation:context.trials[side].operation}));}
 else{
  const config=await read(join(root,'build/fixture-runtime.json'));
  const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket},stderr:'pipe'});const client=new Client({name:'delayed-discovery',version:'0.1'},{capabilities:{}});
  try{await client.connect(transport);const bound=await client.callTool({name:'js',arguments:{code:setupCode}});await write(join(dir,'setup-receipt.json'),bound);if(bound.isError)throw new Error('Candidate setup refused');await validateCapture('setup',join(dir,'setup-receipt.json'),join(dir,'before.json'));await arm();const result=await client.callTool({name:'js',arguments:{code:context.trials[side].operation}});await write(join(dir,'action-receipt.json'),result);await finish(result);if(context.trials[side].condition!=='foreground'){await prepareFocus('foreground');context.trials[side].postCaptureRestoration=true;await write(join(dir,'capture-restoration.json'),await read(join(fixture,'state.json')));await save();}await write(join(dir,'post-observation.json'),await client.callTool({name:'js',arguments:{code:'await delayedApp.getAXStateAndScreenshot({disableDiffing:true});'}}));await validateCapture('post',join(dir,'post-observation.json'),join(dir,'final.json'));await completeReport();}finally{await client.close();}
 }
}else if(mode==='capture-reference'){
 const rollout=process.argv[4],label=process.argv[5];if(!['setup','post'].includes(label))throw new Error('Capture label required');
 const code=label==='setup'?setupCode:'await delayedApp.getAXStateAndScreenshot({disableDiffing:true});';
 const records=(await readFile(rollout,'utf8')).split('\n').filter(Boolean).map(JSON.parse);
 const calls=records.filter(r=>r.type==='response_item'&&r.payload?.type==='function_call'&&r.payload.namespace==='mcp__cua_repl'&&r.payload.name==='js'&&Date.parse(r.timestamp)>=trial.createdWallMs-1000).filter(r=>JSON.parse(r.payload.arguments).code.trim()===code.trim());
 if(calls.length!==1)throw new Error('Need one exact current-trial capture call');
 const destination=join(trial.dir,'reference-'+label);await mkdir(destination);
 const codePath=join(destination,'operation.js');await writeFile(codePath,code);
 const py='import importlib.util,json,sys;from pathlib import Path;s=importlib.util.spec_from_file_location("a",sys.argv[1]);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);print(json.dumps(m.export_reference(sys.argv[2],sys.argv[3],Path(sys.argv[4]).read_text(),sys.argv[5])))';
 const receipt=JSON.parse(execFileSync('python3',['-c',py,join(root,'scripts/observation_artifacts.py'),rollout,calls[0].payload.call_id,codePath,destination],{encoding:'utf8',maxBuffer:8*1024*1024}));
 const receiptPath=join(trial.dir,label+'-receipt.json');await write(receiptPath,receipt);
 await validateCapture(label,receiptPath,join(trial.dir,label==='setup'?'before.json':'final.json'));
 if(label==='post')await completeReport();console.log(JSON.stringify(context.trials[side].captures));
}else if(mode==='arm'){await arm();console.log(JSON.stringify(context.trials[side]));}
else if(mode==='finish-reference'){
 const rollout=process.argv[4],records=(await readFile(rollout,'utf8')).split('\n').filter(Boolean).map(s=>JSON.parse(s));
 const calls=records.filter(r=>r.type==='response_item'&&r.payload?.type==='function_call'&&r.payload.namespace==='mcp__cua_repl'&&r.payload.name==='js').filter(r=>{try{return JSON.parse(r.payload.arguments).code.trim()===trial.operation.trim();}catch{return false;}});if(calls.length!==1)throw new Error('Need one exact reference operation call');
 const python='import importlib.util,json,sys;from pathlib import Path;s=importlib.util.spec_from_file_location("a",sys.argv[1]);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);print(json.dumps(m.export_reference(sys.argv[2],sys.argv[3],Path(sys.argv[4]).read_text(),sys.argv[5])))';
 const receipt=JSON.parse(execFileSync('python3',['-c',python,join(root,'scripts/observation_artifacts.py'),rollout,calls[0].payload.call_id,join(trial.dir,'operation.js'),trial.dir],{encoding:'utf8',maxBuffer:8*1024*1024}));await write(join(trial.dir,'action-receipt.json'),receipt);await finish(receipt);
}else if(mode==='stop'){
 for(const owned of [...context.owned].reverse()){try{verifyOwner(owned);await command(owned.dir,'quit');}catch(error){if(execFileSync('ps',['-axo','pid='],{encoding:'utf8'}).split('\n').some(x=>x.trim()===String(owned.pid)))throw error;}}
 for(let i=0;i<150;i++){const alive=execFileSync('ps',['-axo','pid='],{encoding:'utf8'}).split('\n').map(s=>s.trim());if(context.owned.every(o=>!alive.includes(String(o.pid))))break;await pause(40);}const running=execFileSync('ps',['-axo','pid='],{encoding:'utf8'}).split('\n').map(s=>s.trim());context.closed=context.owned.every(o=>!running.includes(String(o.pid)));await save();if(!context.closed)throw new Error('Owned processes remain alive');context.releaseLock=true;await save();console.log(JSON.stringify({closed:context.closed,out:context.out}));
}else throw new Error('Unknown mode');
} catch(error) {
 await mkdir(context.out,{recursive:true});
 await write(join(context.out,'failure-'+Date.now()+'-'+randomUUID()+'.json'),{mode,side,error:String(error.stack??error),noReplay:true});
 throw error;
} finally {
 const {rmdir,unlink}=await import('node:fs/promises');await rmdir(commandLock);
 if(context.releaseLock){await unlink(join(lockDir,'owner.json'));await rmdir(lockDir);}
}
async function validateCapture(label,receipt,oracle){
 const t=context.trials[side];const output=execFileSync('python3',[join(root,'scripts/delayed-capture-check.py'),receipt,oracle,join(t.dir,'capture-'+label)],{encoding:'utf8'});
 t.captures??={};t.captures[label]=JSON.parse(output);await save();
}
async function completeReport(){
 const t=context.trials[side],report=await read(join(t.dir,'report.json'));
 report.postCaptureRestoration=t.postCaptureRestoration===true;
 report.captureHealthy=t.captures?.setup?.valid===true&&t.captures?.post?.valid===true;
 report.validDiscoveryTrial=report.timingHealth.valid&&report.oracleHealthy&&report.captureHealthy&&report.sample.error===null;
 await write(join(t.dir,'report.json'),report);await save();console.log(JSON.stringify(report));
}

async function prepareFocus(condition){
 execFileSync('open',['-a',sentinel]); // Explicit owned-app setup, outside measured action.
 if(condition!=='foreground')await command(foreground,'shareStageWithApplications');
 await command(foreground,'focus');await wait(foreground,s=>s.active&&s.key);
 await command(foreground,'yieldToFixture',{pid:context.owned[0].pid});await command(fixture,'showDelayedEffect');
 await wait(fixture,s=>s.active&&s.delayedEffect.key);
 if(condition!=='foreground'){
  await command(foreground,'focus');await wait(foreground,s=>s.active&&s.key);
  if(condition==='background-yielded')await command(foreground,'yieldToFixture',{pid:context.owned[0].pid});
  await wait(foreground,s=>s.active&&s.key);await wait(fixture,s=>!s.active&&!s.delayedEffect.key);
 }
 return read(join(fixture,'state.json'));
}
async function arm(){const t=context.trials[side];if(!t||t.armed)throw new Error('Trial unavailable/already armed');if(t.captures?.setup?.valid!==true)throw new Error('Capture validation required before input');
 for(const artifact of context.artifacts){if(createHash('sha256').update(await readFile(join(root,artifact.source))).digest('hex')!==artifact.sha256)throw new Error('Frozen artifact changed: '+artifact.source);}if(t.condition!=='foreground'){
 const probes=[];let stableSince=null,ready=false;
 for(let i=0;i<120;i++){
  const target=await read(join(fixture,'state.json')),sentinelState=await read(join(foreground,'state.json')),now=Date.now();
  const okay=backgroundFocusReady(target,sentinelState,now);
  probes.push({wallMs:now,target,sentinel:sentinelState});
  stableSince=okay?(stableSince??now):null;
  if(stableSince!==null&&now-stableSince>=200){ready=true;break;}
  await pause(50);
 }
 await write(join(t.dir,'pre-arm-focus-'+randomUUID()+'.json'),{ready,probes});
 if(!ready)throw new Error('Background focus did not stabilize before input');
}const s=await command(fixture,'armDelayedEffect',{mode:t.effect,delayMs:t.delayMs});if(s.delayedCommandStatus!=='armed')throw new Error('Arm refused');t.armed=s;const o=await command(foreground,'beginObservation',{strictSampling:true,strictHeartbeat:true});if(o.observation.id!==o.lastCommand)throw new Error('Fresh observer required');t.observationID=o.observation.id;t.observerBefore=o;await write(join(t.dir,'armed.json'),{target:s,observer:o});await save();}
async function finish(receipt){const t=context.trials[side];if(t.finished)throw new Error('Already finished');await pause(Math.max(1600,t.delayMs+600));const final=await command(fixture,'snapshot');const observer=await command(foreground,'endObservation');const trace=await read(join(foreground,observer.observation.export));await write(join(t.dir,'final.json'),final);await write(join(t.dir,'observer.json'),{state:observer,trace});const labels=(receipt.content??[]).filter(b=>b.type==='text').flatMap(b=>b.text.split('\n')).filter(l=>l.startsWith('DE_ACTION '));if(labels.length!==1)throw new Error('Exact action marker unavailable');const sample=JSON.parse(labels[0].slice(10));const lab=final.delayedEffect;const effectEvent=lab.events.find(e=>e.kind==='effect_applied');const offsets=trace.samples.map(s=>s.wallMs-s.uptimeMs);const lo=Math.min(...offsets),hi=Math.max(...offsets);const returnInterval=[sample.wallEnd-hi-1,sample.wallEnd-lo+1];const temporal=effectEvent?(effectEvent.uptimeMs<returnInterval[0]?'effect_before_return':effectEvent.uptimeMs>returnInterval[1]?'effect_after_return':'overlapping_clock_uncertainty'):'no_effect';const expectedPid=t.condition==='foreground'?t.before.pid:context.owned[1].pid;const health=timingHealth(sample,trace,t.observationID,expectedPid,t.condition==='foreground'?{}:{allowedForegroundPids:context.owned.map(o=>o.pid)});if(t.condition!=='foreground'&&trace.samples[0]?.frontmostPid!==expectedPid){health.valid=false;health.failures.push('initial_background_precondition');}const report={condition:t.condition,activationOutcome:activationOutcome(trace,t.before.pid),timingHealth:health,validDiscoveryTrial:false,captureHealthy:false,side,effect:t.effect,delayMs:t.delayMs,sample,temporal,returnUptimeInterval:returnInterval,effectEvent,clockOffsetSpreadMs:hi-lo,wallVsMonotonicDeltaMs:sample.wallEnd-sample.wallStart-sample.elapsedMs,oracleHealthy:final.pid===t.before.pid&&lab.generation===t.before.delayedEffect.generation&&lab.eventsDropped===0&&lab.actionCount===1&&lab.effectCount===(t.effect==='quiet'?0:1)&&lab.phase==='applied'&&lab.events.filter(e=>e.kind==='action').every(e=>e.origin==='button_action')&&final.windows.every((w,i)=>w.text===t.before.windows[i].text&&w.clicks===t.before.windows[i].clicks),actionCount:lab.actionCount,effectCount:lab.effectCount,origins:lab.events.filter(e=>e.kind==='action').map(e=>e.origin),observerHealthy:trace.id===t.observationID&&trace.reason==='requested'&&trace.samplesDropped===0&&trace.eventsDropped===0&&trace.maxSampleGapMs<100&&trace.strictSamplingRequested===true&&trace.strictSamplingStopped===true&&trace.heartbeatStrict===true&&trace.heartbeatStopped===true&&trace.heartbeatDropped===0&&trace.heartbeatUptimeMs.length>1&&Math.max(...trace.heartbeatUptimeMs.slice(1).map((t,i)=>t-trace.heartbeatUptimeMs[i]))<100,observerMaxGapMs:trace.maxSampleGapMs,observedPids:[...new Set(trace.samples.map(s=>s.frontmostPid))],ownSentinelInput:trace.ownInputCounts,classification:'discovery_only_no_acceptance_gate',limitations:['One scripted trial per backend; no success-rate or performance distribution.','Wall/uptime offset brackets and client monotonic delta are retained; reject timing if clocks step.','Native acknowledgement unavailable in reference; client return is measured.','Foreground/pointer sampling may miss transitions shorter than sample gaps; notifications are delivery times.','Full capture/source attribution must be reviewed separately.']};await write(join(t.dir,'report.json'),report);t.finished=true;await save();console.log(JSON.stringify(report));}
