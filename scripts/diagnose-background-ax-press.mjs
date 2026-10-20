// Explicit disposable-fixture AX-only diagnostic. Does not satisfy capture/compatibility gates.
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {readFile,writeFile,mkdir,rename,rmdir} from 'node:fs/promises';
import {execFileSync} from 'node:child_process';
import {join} from 'node:path';
import {randomUUID,createHash} from 'node:crypto';
import {timingHealth,activationOutcome,backgroundFocusReady} from './delayed-trial-validation.mjs';
if(!process.argv.includes('--run'))throw Error('Use --run for the disposable lab only');
const responderProbe=process.argv.includes('--responder');
const renewGrant=process.argv.includes('--renew-grant');
const quietProbe=process.argv.includes('--quiet');
if(quietProbe&&(responderProbe||renewGrant))throw Error('Quiet probe cannot renew a grant or use the responder lab');
const root=process.cwd(),read=async p=>JSON.parse(await readFile(p,'utf8')),write=(p,v)=>writeFile(p,JSON.stringify(v,null,2)+'\n'),pause=ms=>new Promise(r=>setTimeout(r,ms));
const context=await read('build/delayed-discovery-current.json'),trial=context.trials.candidate;
if(!trial||trial.armed||trial.condition!=='background-yielded'||trial.effect!=='activation')throw Error('Fresh yielded activation setup required');
if(context.controls['background-yielded']?.targetObservedForeground!==true||!context.controls['background-unyielded']?.valid)throw Error('Valid controls required');
const owner=await read('build/native-comparison.lock/owner.json');if(owner.runID!==context.runID)throw Error('Run lock mismatch');
const lock=join(root,'build/native-comparison.lock/command');await mkdir(lock);
const fixture=join(context.out,'fixture'),sentinel=join(context.out,'sentinel'),dir=join(trial.dir,'ax-only-diagnostic');await mkdir(dir);
let client,observing=false,failure=null,report=null;
async function command(directory,action,args={}){
 const before=await read(join(directory,'state.json')),id=randomUUID(),tmp=join(directory,id+'.tmp');await write(tmp,{id,action,...args});await rename(tmp,join(directory,'command.json'));
 for(let i=0;i<150;i++){const s=await read(join(directory,'state.json'));if(s.lastCommand===id&&(directory!==sentinel||s.events.some(e=>e.sequence>before.sequence&&e.kind==='command:'+action)))return s;await pause(40);}throw Error('Command receipt timeout '+action);
}
try{
 for(const o of context.owned){if(execFileSync('ps',['-p',String(o.pid),'-o','comm='],{encoding:'utf8'}).trim()!==o.binary||!execFileSync('ps',['-p',String(o.pid),'-o','command='],{encoding:'utf8'}).includes(o.dir))throw Error('Fixture ownership changed');}
 for(const a of context.artifacts)if(createHash('sha256').update(await readFile(join(root,a.source))).digest('hex')!==a.sha256)throw Error('Frozen producer changed');
 await writeFile(join(dir,'producer.mjs'),await readFile(new URL(import.meta.url)));
 const config=await read('build/fixture-runtime.json');
 const transport=new StdioClientTransport({command:process.execPath,args:[join(root,'dist/server.js')],cwd:root,env:{PATH:process.env.PATH,HOME:process.env.HOME,COMPANION_CUA_BINARY:config.binaryPath,COMPANION_CUA_APP:config.appPath,COMPANION_CUA_HOME:config.homeDir,COMPANION_CUA_SOCKET:config.socket},stderr:'pipe'});
 client=new Client({name:'ax-priming-causal-diagnostic',version:'0.1'},{capabilities:{}});await client.connect(transport);
 if(responderProbe){
  await command(sentinel,'focus');await pause(100);await command(sentinel,'yieldToFixture',{pid:context.owned[0].pid});await command(fixture,'showResponderProbe');await pause(150);const control=await command(fixture,'triggerResponderSelfTest');await write(join(dir,'responder-positive-control.json'),control);if(control.responderProbe.count!==1)throw Error('Foreground responder-chain positive control failed');await command(sentinel,'focus');
 }
 const setup=`var diagApp=await cua.getApp(${JSON.stringify(join(root,'build/Companion Native Fixture.app'))});var diagState=await diagApp.getAXState({emit:false,disableDiffing:true});var diagLine=diagState.split("\\n").filter(l=>l.includes(${JSON.stringify(responderProbe?"fixture.responder.invoke":"fixture.delayed.trigger")}));if(diagLine.length!==1)throw Error("One exact trigger required");var diagMatch=/^\\s*(?:-\\s*)?(?:\\[(\\d+)\\]|(\\d+))\\s/.exec(diagLine[0]);if(!diagMatch)throw Error("Invalid index");var diagIndex=Number(diagMatch[1]??diagMatch[2]);nodeRepl.write("DIAG_BOUND "+JSON.stringify({index:diagIndex,state:diagState}));`;
 const bound=await client.callTool({name:'js',arguments:{code:setup}});await write(join(dir,'setup-receipt.json'),bound);if(bound.isError)throw Error('AX binding refused');
 let stable=null,ready=false;const probes=[];
 for(let i=0;i<120;i++){const target=await read(join(fixture,'state.json')),s=await read(join(sentinel,'state.json')),now=Date.now();probes.push({target,sentinel:s,now});stable=backgroundFocusReady(target,s,now)?(stable??now):null;if(stable!==null&&now-stable>=200){ready=true;break;}await pause(50);}
 await write(join(dir,'focus-probes.json'),{ready,probes});if(!ready)throw Error('Background precondition unstable');
 const before=responderProbe?await command(fixture,'snapshot'):await command(fixture,'armDelayedEffect',{mode:quietProbe?'quiet':'activation',delayMs:1250});if(!responderProbe&&before.delayedCommandStatus!=='armed')throw Error('Arm refused');
 const obs=await command(sentinel,'beginObservation',{strictSampling:true,strictHeartbeat:true});observing=true;
 trial.armed=before;trial.observationID=obs.observation.id;await write('build/delayed-discovery-current.json',context);
 const operation=`var diagStart=performance.now();var diagWallStart=Date.now();var diagError=null;try{await diagApp.click(diagIndex);}catch(e){diagError=String(e.message??e);}nodeRepl.write("DIAG_ACTION "+JSON.stringify({elapsedMs:performance.now()-diagStart,wallStart:diagWallStart,wallEnd:Date.now(),error:diagError}));`;
 await writeFile(join(dir,'operation.js'),operation);
 const receipt=await client.callTool({name:'js',arguments:{code:operation}});await write(join(dir,'action-receipt.json'),receipt);
 if(renewGrant){const renewed=await command(sentinel,'yieldToFixture',{pid:context.owned[0].pid});await write(join(dir,'renewed-grant.json'),renewed);}
 await pause(1900);const final=await command(fixture,'snapshot'),ended=await command(sentinel,'endObservation');observing=false;
 const trace=await read(join(sentinel,ended.observation.export));await write(join(dir,'oracles.json'),{before,final,observer:ended,trace});
 const lines=(receipt.content??[]).filter(b=>b.type==='text').flatMap(b=>b.text.split('\n')).filter(l=>l.startsWith('DIAG_ACTION '));if(lines.length!==1)throw Error('One action timing required');const sample=JSON.parse(lines[0].slice(12));
 const health=timingHealth(sample,trace,obs.observation.id,context.owned[1].pid,{allowedForegroundPids:context.owned.map(o=>o.pid)});
 const action=final.delayedEffect.events.find(e=>e.kind==='action'),request=final.delayedEffect.events.find(e=>e.kind==='activation_requested');
 const route=(receipt.structuredContent?.nativeCalls??[]).find(c=>c.tool==='click');
 const correct=responderProbe?(final.pid===before.pid&&final.responderProbe.count===before.responderProbe.count+1&&route?.route==='accessibility'&&route?.actualDelivery==='background'):final.pid===before.pid&&final.delayedEffect.generation===before.delayedEffect.generation&&final.delayedEffect.actionCount===1&&final.delayedEffect.effectCount===(quietProbe?0:1)&&final.delayedEffect.phase==='applied'&&final.delayedEffect.eventsDropped===0&&action?.origin==='button_action'&&route?.actualDelivery==='background'&&route?.route==='accessibility';
 const finalFocus={targetActive:final.active,targetEffectKey:final.delayedEffect.effectKey,targetForeground:trace.samples.at(-1)?.frontmostPid===before.pid,sentinelActive:trace.samples.at(-1)?.sentinelActive,sentinelKey:trace.samples.at(-1)?.sentinelKey};
 report={scope:'AX-only causal diagnostic, no capture/compatibility acceptance',responderProbe,renewGrant,quietProbe,responderBefore:before.responderProbe,responderAfter:final.responderProbe,validDiagnostic:health.valid&&correct&&sample.error===null,health,correct,sample,route,action,request,outcome:activationOutcome(trace,before.pid),finalFocus,captureUnavailable:true};
 await write(join(dir,'report.json'),report);trial.finished=true;trial.diagnosticOnly=true;await write('build/delayed-discovery-current.json',context);
 const post=await client.callTool({name:'js',arguments:{code:'await diagApp.getAXState({disableDiffing:true});'}});await write(join(dir,'post-ax-receipt.json'),post);
}catch(e){failure=String(e.stack??e);await write(join(dir,'failure.json'),{failure,noReplay:true});}
finally{if(observing){try{await command(sentinel,'endObservation');}catch{}}await client?.close();await rmdir(lock);}
console.log(JSON.stringify({dir,report,failure}));if(failure)process.exitCode=1;
