import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm,writeFile,mkdir} from 'node:fs/promises';
import {randomUUID,createHash} from 'node:crypto';
import {parseArguments,assessTrial,summarizeTrials,compareGroups,successInterval,runCampaign,startWarmServiceKeeper,freezeInputs,CURRENT_SELECT_GAP} from '../scripts/openclaw-qualification-campaign.mjs';
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
async function fixture(t){const root=await mkdtemp('/private/tmp/qualification-test-');t.after(()=>rm(root,{recursive:true,force:true}));return root;}
function config(root,extra={}){return {phase:'exploratory',count:1,providers:['openclaw'],scenarios:['current'],output:root+'/campaign',descriptor:root+'/descriptor.json',trialTimeoutMs:1000,temperature:'cold',...extra};}
function passed(scenario='current',extra={}){const run=randomUUID();return {exitCode:0,report:{root:'/private/tmp/synthetic-report',name:scenario,run,executionBuildUnchanged:true,hostCleanup:{cleanup:'confirmed'},fixtureCleanupConfirmed:true,checks:['fixture','effect'],gaps:[],trace:[{label:'create-and-observe',ms:100},{label:'current-tab-effect',ms:25}],...extra},events:[{run,event:'main-load'},{run,event:'profile',name:'Current exact'}]};}
const frozen={sha256:'a'.repeat(64),fixtureSHA256:'b'.repeat(64)};
test('CLI requires explicit live execution, provider configuration and honest matched scenarios',()=>{
 assert.throws(()=>parseArguments([]),/Explicit --run/);assert.throws(()=>parseArguments(['--run','--phase','final','--descriptor','/d','--output','/out']),/exploratory-report/);
 assert.throws(()=>parseArguments(['--run','--phase','exploratory','--providers','current,openclaw','--scenarios','dialogs','--pairing-root','/p','--descriptor','/d','--output','/out']),/no matched runner/);
 const parsed=parseArguments(['--run','--phase','exploratory','--providers','current,openclaw','--temperature','warm','--pairing-root','/p','--descriptor','/d','--output','/out']);assert.equal(parsed.count,10);assert.equal(parsed.temperature,'warm');assert.deepEqual(parsed.scenarios,['normal','current','frame','screenshot','history','stop']);
});
test('independent effects and exact cleanup are required; reported checks alone never pass',()=>{
 assert.equal(assessTrial(passed(),'current').classification,'passed');const noEffects=passed();noEffects.events=noEffects.events.filter(e=>e.event!=='profile');assert.equal(assessTrial(noEffects,'current').classification,'unclassified_failure');
 const cleanup=passed('current',{hostCleanup:{cleanup:'unconfirmed'}});assert.equal(assessTrial(cleanup,'current').classification,'uncertain_outcome');
 const changed=passed('current',{executionBuildUnchanged:false});assert.equal(assessTrial(changed,'current').classification,'invalid_experiment');
 const wrongRun=passed();wrongRun.events[0].run='foreign';assert.equal(assessTrial(wrongRun,'current').classification,'invalid_experiment');
 assert.equal(assessTrial({exitCode:1,stdout:'Production desktop controller is active; trial not admitted'},'current').classification,'environment_precondition');
 assert.equal(assessTrial({timedOut:true},'current').classification,'uncertain_outcome');
});
test('campaign is sequential, records every outcome once and stops without retry on a failed trial',async t=>{
 const root=await fixture(t);let active=0,maxActive=0,calls=0;const result=await runCampaign(config(root,{count:3,providers:['current','openclaw']}),{freeze:async()=>frozen,runTrial:async()=>{active++;maxActive=Math.max(active,maxActive);await Promise.resolve();const result=passed();if(++calls===2){result.exitCode=1;result.report.failure='fixture input failed';}active--;return result;}});
 assert.equal(maxActive,1);assert.equal(calls,2);assert.equal(result.status,'stopped');assert.equal(result.records.length,2);assert.equal(result.releaseQualified,false);assert.equal(result.records[1].classification,'unclassified_failure');assert.equal(JSON.parse(await readFile(result.records[1].record,'utf8')).classification,'unclassified_failure');
});
test('frozen build changes prevent dispatch before the next trial and retain the failed freeze',async t=>{
 const root=await fixture(t);let observations=0,calls=0;const result=await runCampaign(config(root),{freeze:async()=>++observations===1?frozen:{...frozen,sha256:'c'.repeat(64)},runTrial:async()=>{calls++;return passed();}});assert.equal(result.status,'invalid_experiment');assert.equal(calls,0);assert.equal(result.records.length,0);
});
test('a mid-trial build change invalidates that experiment and never schedules another input',async t=>{
 const root=await fixture(t);let observations=0,calls=0;const result=await runCampaign(config(root,{count:2}),{freeze:async()=>++observations<3?frozen:{...frozen,sha256:'c'.repeat(64)},runTrial:async()=>{calls++;return passed();}});assert.equal(calls,1);assert.equal(result.status,'stopped');assert.equal(result.records[0].classification,'invalid_experiment');
});
test('final phase requires ten matching frozen exploratory passes and a different temperature cannot reuse proof',async t=>{
 const root=await fixture(t),services={freeze:async()=>frozen,runTrial:async()=>passed()};const exploration=await runCampaign(config(root,{count:10}),services);assert.equal(exploration.phaseCountSatisfied,true);
 const summary=root+'/campaign/summary.json';await assert.rejects(runCampaign(config(root,{phase:'final',count:30,temperature:'warm',output:root+'/wrong',exploratoryReport:summary}),services),/prerequisite/);
 const final=await runCampaign(config(root,{phase:'final',count:30,output:root+'/final',exploratoryReport:summary}),services);assert.equal(final.phaseCountSatisfied,true);assert.equal(final.groups[0].passed,30);assert.equal(final.releaseQualified,false);assert.equal(final.pairedComparison.status,'unavailable');
 const smoke=await runCampaign(config(root,{output:root+'/smoke'}),services);assert.equal(smoke.phaseCountSatisfied,false);
});
test('warm keeper relinquishes exact session and desktop admission before trials, and closes only its own client afterward',async t=>{
 const root=await fixture(t),log=[];const deps={desktop:{async acquire(){log.push('acquire-desktop');return {async release(){log.push('release-desktop');}};}},service:{async acquire(){log.push('acquire-service');},async retire(){log.push('retire-session');},async close(){log.push('close-own-client');}}};
 const result=await runCampaign(config(root,{temperature:'warm'}),{freeze:async()=>frozen,startKeeper:async c=>startWarmServiceKeeper(c,deps),runTrial:async()=>{assert.deepEqual(log,['acquire-desktop','acquire-service','retire-session','release-desktop']);log.push('trial');return passed();}});assert.deepEqual(log,['acquire-desktop','acquire-service','retire-session','release-desktop','trial','close-own-client']);assert.equal(result.keeperCleanup.keeperClientRetired,true);
});
test('unconfirmed keeper startup cleanup never releases desktop authority',async()=>{
 let releases=0;await assert.rejects(startWarmServiceKeeper({}, {desktop:{async acquire(){return {async release(){releases++;}};}},service:{async acquire(){throw Error('lost native reply');},async close(){throw Error('cleanup unknown');}}}),/cleanup unconfirmed/);assert.equal(releases,0);
});
test('latency distributions disclose temperature, report uncertainty and flag the agreed regression threshold',()=>{
 const records=[];for(const provider of ['current','openclaw'])for(const ms of provider==='current'?[100,200,300]:[300,400,500])records.push({provider,scenario:'current',classification:'passed',trace:[{label:'create-and-observe',ms}],gaps:[]});
 const groups=summarizeTrials(records,'warm'),paired=compareGroups(groups);assert.equal(paired[0].latencies[0].medianDeltaMs,200);assert.equal(paired[0].latencies[0].investigate,true);assert.equal(paired[0].latencies[0].current.p95Ms,300);assert.match(groups.find(g=>g.provider==='openclaw').latencies['create-and-observe'].temperature,/held warm/);assert.match(groups.find(g=>g.provider==='current').latencies['create-and-observe'].temperature,/independent of OpenClaw/);assert.ok(successInterval(30,30).lower95<1);assert.equal(successInterval(0,0),null);
});
test('freeze binds fixture/build/source and actual extension bytes while retaining only configuration hashes',async t=>{
 const root=await fixture(t);for(const path of ['scripts/lib','tests/fixtures','src','dist','extension'])await mkdir(root+'/'+path,{recursive:true});
 for(const path of ['package.json','package-lock.json','scripts/lib/host-test-transport.mjs','scripts/openclaw-api-acceptance.mjs','scripts/openclaw-qualification-current.mjs','scripts/openclaw-qualification-campaign.mjs','tests/fixtures/openclaw-parity.py','src/a.ts','dist/a.js'])await writeFile(root+'/'+path,'fixture');
 await writeFile(root+'/extension/worker.js','extension');const manifest={release:'frozen',upstreamCommit:'c'.repeat(40),inventory:{sha256:'d'.repeat(64)},extension:{path:root+'/extension',files:{'worker.js':hash('extension')}}};await writeFile(root+'/manifest.json',JSON.stringify(manifest),{mode:0o600});await writeFile(root+'/descriptor.json',JSON.stringify({manifestPath:root+'/manifest.json',credential:'SENSITIVE_VALUE'}),{mode:0o600});
 const identity=await freezeInputs(config(root),root);assert.equal(identity.fixtureSHA256,hash('fixture'));assert.equal(identity.files['scripts/lib/host-test-transport.mjs'],hash('fixture'));assert.equal(identity.node.version,process.version);assert.match(identity.node.executableSHA256,/^[a-f0-9]{64}$/);assert.ok(!JSON.stringify(identity).includes('SENSITIVE_VALUE'));await writeFile(root+'/extension/worker.js','changed');await assert.rejects(freezeInputs(config(root),root),/extension integrity/);
});


test('keeper startup failure is retained as a stopped campaign and never dispatches a trial',async t=>{
 const root=await fixture(t);let calls=0;const result=await runCampaign(config(root,{temperature:'warm'}),{freeze:async()=>frozen,startKeeper:async()=>{throw Error('startup cleanup unconfirmed');},runTrial:async()=>{calls++;return passed();}});assert.equal(result.status,'campaign_error');assert.equal(calls,0);assert.equal(JSON.parse(await readFile(root+'/campaign/campaign-error.json','utf8')).cleanupMayBeUnconfirmed,true);
});

test('normal parity requires the independent dropdown and checkbox effects, not only submitted text',()=>{
 const run=randomUUID(),result={exitCode:0,report:{name:'normal',run,executionBuildUnchanged:true,hostCleanup:{cleanup:'confirmed'},fixtureCleanupConfirmed:true,checks:Array(6).fill('check'),trace:['background-form','duplicate-isolation','cross-origin-frame','buffer-upload','popup-action'].map(label=>({label}))},events:[{run,event:'main-load'},{run,event:'profile',name:'First नमस्ते',priority:'low',terms:false},{run,event:'profile',name:'Second separate'},{run,event:'frame',text:'Frame नमस्ते'},{run,event:'upload',name:'evidence.txt',content:'exact upload नमस्ते'},{run,event:'popup-click'}]};
 assert.equal(assessTrial(result,'normal').classification,'unclassified_failure');Object.assign(result.events[1],{priority:'high',terms:true});assert.equal(assessTrial(result,'normal').classification,'passed');
});

function normalResult(candidate=false){
 const run=randomUUID();return {exitCode:candidate?0:1,report:{root:'/private/tmp/synthetic-reference-report',name:'normal',run,backend:candidate?'openclaw':'current',executionBuildUnchanged:true,scenarioCompleted:true,hostCleanup:{cleanup:'confirmed'},fixtureCleanupConfirmed:true,checks:Array(6).fill('checked'),gaps:candidate?[]:['Current background select is unproven'],trace:['background-form','duplicate-isolation','cross-origin-frame','buffer-upload','popup-action'].map(label=>({label,ms:25})),partialFailures:candidate?[]:[CURRENT_SELECT_GAP],effectAssertions:candidate?[]:[{name:'priority-high',passed:false,expected:'high',actual:'low',code:CURRENT_SELECT_GAP}]},events:[{run,event:'main-load'},{run,event:'profile',name:'First नमस्ते',priority:candidate?'high':'low',terms:true},{run,event:'profile',name:'Second separate'},{run,event:'frame',text:'Frame नमस्ते'},{run,event:'upload',name:'evidence.txt',content:'exact upload नमस्ते'},{run,event:'popup-click'}]};
}
test('only the full independently observed Current select gap is a completed reference failure, never a pass',()=>{
 assert.equal(assessTrial(normalResult(),'normal','current').classification,'reference_failure');
 assert.equal(assessTrial(normalResult(),'normal','openclaw').classification,'unclassified_failure');
 assert.equal(assessTrial(normalResult(),'normal').classification,'unclassified_failure');
 assert.equal(assessTrial(normalResult(true),'normal','openclaw').classification,'passed');
 for(const alter of [
  v=>v.report.scenarioCompleted=false,
  v=>v.report.failure='Later popup action failed',
  v=>v.report.partialFailures.push('Different defect'),
  v=>v.events=v.events.filter(e=>e.event!=='frame'),
  v=>v.events[1].terms=false,
  v=>v.report.effectAssertions[0].actual='high',
  v=>v.events.push({...v.events[1]}),
 ]){const value=normalResult();alter(value);assert.notEqual(assessTrial(value,'normal','current').classification,'reference_failure');}
 const unknown=normalResult();unknown.report.hostCleanup.cleanup='unconfirmed';assert.equal(assessTrial(unknown,'normal','current').classification,'uncertain_outcome');
 const aborted=normalResult();aborted.timedOut=true;assert.equal(assessTrial(aborted,'normal','current').classification,'uncertain_outcome');
});
test('completed reference failure continues once without replay, keeps actual zero success and separates its latency',async t=>{
 const root=await fixture(t),calls=[];const result=await runCampaign(config(root,{providers:['current','openclaw'],scenarios:['normal'],count:2}),{freeze:async()=>frozen,runTrial:async(_c,provider)=>{calls.push(provider);return normalResult(provider==='openclaw');}});
 assert.deepEqual(calls,['current','openclaw','current','openclaw']);assert.equal(result.status,'passed');assert.equal(result.referenceFailureCount,2);assert.equal(result.releaseQualified,false);assert.equal(result.phaseCountSatisfied,false);
 const current=result.groups.find(g=>g.provider==='current'),candidate=result.groups.find(g=>g.provider==='openclaw');assert.equal(current.passed,0);assert.equal(current.validCompleted,2);assert.equal(current.referenceFailures,2);assert.equal(current.success.rate,0);assert.deepEqual(current.latencies,{});assert.equal(current.failedReferenceLatencies['background-form'].n,2);assert.ok(current.limitations.includes('Current background select is unproven'));assert.equal(candidate.passed,2);assert.equal(result.comparisons[0].successRateAtLeastReference,true);assert.deepEqual(result.comparisons[0].latencies,[]);
});
test('ten valid reference completions and candidate passes permit final sampling while preserving thirty reference failures',async t=>{
 const root=await fixture(t),services={freeze:async()=>frozen,runTrial:async(_c,provider)=>normalResult(provider==='openclaw')},settings={providers:['current','openclaw'],scenarios:['normal']};
 const exploration=await runCampaign(config(root,{...settings,count:10}),services);assert.equal(exploration.phaseCountSatisfied,true);assert.equal(exploration.groups.find(g=>g.provider==='current').passed,0);
 const result=await runCampaign(config(root,{...settings,phase:'final',count:30,output:root+'/final',exploratoryReport:root+'/campaign/summary.json'}),services);assert.equal(result.phaseCountSatisfied,true);assert.equal(result.referenceFailureCount,30);assert.equal(result.groups.find(g=>g.provider==='current').validCompleted,30);assert.equal(result.groups.find(g=>g.provider==='current').passed,0);assert.equal(result.groups.find(g=>g.provider==='openclaw').passed,30);assert.equal(result.releaseQualified,false);
 const prior=JSON.parse(await readFile(root+'/campaign/summary.json','utf8'));prior.groups.find(g=>g.provider==='current').classifications.reference_failure=0;await writeFile(root+'/forged.json',JSON.stringify(prior));await assert.rejects(runCampaign(config(root,{...settings,phase:'final',count:30,output:root+'/rejected',exploratoryReport:root+'/forged.json'}),services),/prerequisite/);
});
test('unclassified reference failure and candidate failure still stop without scheduling another input',async t=>{
 const root=await fixture(t);
 for(const failing of ['current','openclaw']){let calls=0;const result=await runCampaign(config(root,{providers:['current','openclaw'],scenarios:['normal'],count:10,output:root+'/'+failing}),{freeze:async()=>frozen,runTrial:async(_c,provider)=>{calls++;const value=normalResult(provider==='openclaw');if(provider===failing){if(provider==='current')value.report.scenarioCompleted=false;else Object.assign(value,{exitCode:1});}return value;}});assert.equal(result.status,'stopped');assert.equal(calls,failing==='current'?1:2);assert.equal(result.phaseCountSatisfied,false);assert.equal(result.records.at(-1).classification,'unclassified_failure');}
});

test('pending-navigation is candidate-only and requires exact negative and fresh-positive observations',()=>{
 const args=['--run','--phase','exploratory','--providers','openclaw','--scenarios','pending-navigation','--descriptor','/d','--output','/out'];
 assert.deepEqual(parseArguments(args).scenarios,['pending-navigation']);
 assert.throws(()=>parseArguments([...args,'--pairing-root','/p'].map(v=>v==='openclaw'?'current,openclaw':v)),/no matched runner/);
});

function pendingNavigationResult(){
 const run=randomUUID(),epoch=Date.UTC(2026,9,30)/1000;
 const trace=['create-and-observe','observe-before-pending-main','pending-main-click','fresh-main-input','observe-before-pending-frame','observe-pending-frame','pending-frame-click','fresh-frame-input'].map(label=>({label,ms:100,isError:label.startsWith('pending-'),structured:label.startsWith('pending-')?{error:{code:'execution_failed',phase:'dispatch',delivery:'unknown'},outcome:'unknown'}:{outcome:'completed'}}));
 const pendingNavigationObservations=[{scope:'main',observedAt:new Date((epoch+1)*1000).toISOString(),effectCountsBeforeFresh:{main:0,frame:0},retirementConfirmed:true},{scope:'frame',observedAt:new Date((epoch+3)*1000).toISOString(),effectCountsBeforeFresh:{main:1,frame:0},retirementConfirmed:true}];
 const events=[{event:'main-load',time:epoch},{event:'frame-load',time:epoch},{event:'external-reload',time:epoch+.5},{event:'main-load',time:epoch+.6},{event:'frame-load',time:epoch+.7},{event:'stop-late',time:epoch+2},{event:'external-frame-reload',time:epoch+2.5},{event:'frame-load',time:epoch+2.6},{event:'pending-effect',scope:'frame',time:epoch+4}].map(event=>({...event,run}));
 return {exitCode:0,report:{root:'/private/tmp/synthetic-pending-report',name:'pending-navigation',run,executionBuildUnchanged:true,hostCleanup:{cleanup:'confirmed'},fixtureCleanupConfirmed:true,checks:['fixture','zero old effects before fresh authority','exact retirement plus fresh positive controls'],trace,pendingNavigationObservations},events};
}
test('pending navigation requires negative checkpoints, exact retirement and distinct successful fresh scopes',()=>{
 const result=pendingNavigationResult(),assessment=assessTrial(result,'pending-navigation','openclaw');
 assert.equal(assessment.classification,'passed');assert.equal(assessment.evidence.admission,'local-request-only');assert.equal(assessment.evidence.semanticRefusalProven,false);assert.deepEqual(assessment.evidence.pendingDelivery,['unknown','unknown']);assert.match(assessment.reason,/do not prove upstream admission/);
 assert.equal(assessTrial(result,'pending-navigation','current').classification,'invalid_experiment');
 for(const alter of [
  v=>delete v.report.pendingNavigationObservations,
  v=>v.report.pendingNavigationObservations.pop(),
  v=>v.report.pendingNavigationObservations[0]=null,
  v=>v.report.pendingNavigationObservations[0].retirementConfirmed=false,
  v=>v.report.pendingNavigationObservations[1].observedAt='not-a-time',
  v=>v.events.find(e=>e.event==='external-frame-reload').time=Date.parse(v.report.pendingNavigationObservations[1].observedAt)/1000+1,
  v=>v.events=v.events.filter(e=>e.event!=='external-frame-reload'),
  v=>v.report.trace.find(t=>t.label==='pending-main-click').isError=false,
  v=>v.report.trace.find(t=>t.label==='fresh-frame-input').isError=true,
  v=>v.report.trace.push({...v.report.trace.find(t=>t.label==='pending-frame-click')}),
  v=>{const first=v.report.trace.findIndex(t=>t.label==='pending-main-click'),fresh=v.report.trace.findIndex(t=>t.label==='fresh-main-input');[v.report.trace[first],v.report.trace[fresh]]=[v.report.trace[fresh],v.report.trace[first]];},
 ]){const value=pendingNavigationResult();alter(value);assert.equal(assessTrial(value,'pending-navigation','openclaw').classification,'invalid_experiment');}
 for(const alter of [
  v=>v.report.pendingNavigationObservations[0].effectCountsBeforeFresh.main=1,
  v=>v.report.pendingNavigationObservations[1].effectCountsBeforeFresh.frame=1,
  v=>v.events.push({...v.events.find(e=>e.event==='stop-late')}),
  v=>v.events.find(e=>e.event==='pending-effect').scope='main',
  v=>v.events.find(e=>e.event==='stop-late').time=Date.parse(v.report.pendingNavigationObservations[0].observedAt)/1000-.1,
  v=>v.events.find(e=>e.event==='pending-effect').time=Date.parse(v.report.pendingNavigationObservations[1].observedAt)/1000-.1,
 ]){const value=pendingNavigationResult();alter(value);assert.equal(assessTrial(value,'pending-navigation','openclaw').classification,'unclassified_failure');}
});
test('pending-navigation sampling preserves uncertainty scope and checkpoint receipts without a semantic-refusal claim',async t=>{
 const root=await fixture(t),result=await runCampaign(config(root,{count:10,scenarios:['pending-navigation']}),{freeze:async()=>frozen,runTrial:async()=>pendingNavigationResult()});
 assert.equal(result.phaseCountSatisfied,true);assert.equal(result.releaseQualified,false);assert.equal(result.groups[0].passed,10);assert.ok(result.groups[0].limitations.some(v=>v.includes('no independent live upstream actionability barrier')));
 const record=JSON.parse(await readFile(result.records[0].record,'utf8'));assert.equal(record.pendingNavigationObservations.length,2);assert.equal(record.evidence.semanticRefusalProven,false);assert.deepEqual(record.evidence.pendingDelivery,['unknown','unknown']);
});


test('trial action qualification requires disabled drag refusal and zero independent drops',()=>{
 const sample=passed('actions',{trace:[{label:'hover'},{label:'drag-refused',isError:true,structured:{error:{delivery:'not_dispatched'}}},{label:'scroll-and-keyboard'}]});
 const run=sample.report.run;sample.events=[{run,event:'main-load'},{run,event:'hover'},{run,event:'profile',name:'AB'}];
 assert.equal(assessTrial(sample,'actions','openclaw').classification,'passed');
 sample.report.trace[1].structured.error.delivery='dispatched';assert.equal(assessTrial(sample,'actions','openclaw').classification,'invalid_experiment');
 sample.report.trace[1].structured.error.delivery='not_dispatched';sample.events.push({run,event:'drag',payload:'ticket'});assert.equal(assessTrial(sample,'actions','openclaw').classification,'unclassified_failure');
});
