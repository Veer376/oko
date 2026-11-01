import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {randomUUID} from 'node:crypto';
import {EventEmitter} from 'node:events';
import {spawnSync} from 'node:child_process';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {InMemoryTransport} from '@modelcontextprotocol/sdk/inMemory.js';
import {createServer} from '../dist/server.js';
import {DiagnosticJournal,hostDiagnosticCorrelation,diagnosticSpan,diagnosticStep} from '../dist/diagnostics.js';
import {Runtime} from '../dist/runtime.js';
import {ExtensionBrowserProvider} from '../dist/extension-provider.js';
import {PlaywrightBrowserProvider} from '../dist/browser-provider.js';
const identity={runtimeBuild:'a'.repeat(64),configuredNativeBuild:'b'.repeat(64)};
const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return {promise,resolve};};
async function fixture(t){
 const directory=await mkdtemp(join(tmpdir(),'browser-phases-'));
 const journal=new DiagnosticJournal(directory,identity,{maxBytes:1024*1024,maxQueue:1024});
 t.after(async()=>{await journal.close();await rm(directory,{recursive:true,force:true});});
 return {directory,journal,read:async()=>{await journal.flush();return (await readFile(join(journal.directory,'events.jsonl'),'utf8')).trim().split('\n').filter(Boolean).map(JSON.parse);}};
}
const meta=()=>({'dev.macvoicecompanion/diagnostics':{v:1,runID:randomUUID(),toolCallID:randomUUID(),interactionID:randomUUID(),submissionID:randomUUID()}});
async function serverFixture(t,journal,hostControlled=true){
 let native=0;const resources=createServer({async call(){native++;return [];},async revoke(){}},journal,undefined,{hostControlled});
 const client=new Client({name:'trace-fixture',version:'1'},{capabilities:{}}),[ct,st]=InMemoryTransport.createLinkedPair();
 await resources.server.connect(st);await client.connect(ct);
 t.after(async()=>{await client.close();await resources.closeRuntime();});
 return {...resources,client,count:()=>native};
}
test('trusted host request metadata survives actual MCP SDK dispatch and correlates tool, execution and operation',async t=>{
 const f=await fixture(t),s=await serverFixture(t,f.journal),grant=s.authority.begin('trace-one',60000),_meta=meta(),ids=_meta['dev.macvoicecompanion/diagnostics'];
 const result=await s.client.callTool({name:'js',arguments:{lease:grant.lease,code:'await cua.listApps({emit:false});'},_meta});assert.equal(result.isError,undefined);
 const rows=await f.read(),end=rows.find(row=>row.event==='tool_end'),start=rows.find(row=>row.event==='tool_start'),execution=rows.find(row=>row.event==='execution_start'),operation=rows.find(row=>row.event==='native_start');
 assert.equal(start.toolCallID,ids.toolCallID);assert.equal(start.spanId,end.spanId);assert.equal(start.parentSpanId,undefined);assert.equal(end.parentSpanId,undefined);
 assert.equal(end.hostRunID,ids.runID);assert.equal(end.toolCallID,ids.toolCallID);assert.equal(end.interactionID,ids.interactionID);assert.equal(end.submissionID,ids.submissionID);
 assert.equal(execution.parentSpanId,end.spanId);assert.equal(operation.parentSpanId,execution.spanId);assert.equal(operation.toolCallID,ids.toolCallID);
 assert.equal(rows.find(row=>row.event==='span_end'&&row.phase==='admission').outcome,'completed');assert.equal(s.count(),1);
 assert.ok(rows.every(row=>row.schemaVersion===2));assert.ok(!JSON.stringify(rows).includes(grant.lease));
});
test('diagnostic envelopes cannot mint authority and standalone clients cannot assert trusted correlation',async t=>{
 const f=await fixture(t),s=await serverFixture(t,f.journal),_meta=meta();
 const denied=await s.client.callTool({name:'js',arguments:{lease:'A'.repeat(43),code:'await cua.listApps();'},_meta});assert.equal(denied.isError,true);assert.equal(s.count(),0);
 assert.ok((await f.read()).every(row=>row.hostRunID===undefined&&row.toolCallID===undefined));
 const f2=await fixture(t),standalone=await serverFixture(t,f2.journal,false);
 assert.equal((await standalone.client.callTool({name:'js',arguments:{code:'await cua.listApps({emit:false});'},_meta})).isError,undefined);
 assert.ok((await f2.read()).every(row=>row.hostRunID===undefined&&row.toolCallID===undefined));
});
test('malformed correlation and accessors are ignored without changing valid host execution',async t=>{
 const hostile={};Object.defineProperty(hostile,'dev.macvoicecompanion/diagnostics',{get(){throw Error('must not execute');}});assert.equal(hostDiagnosticCorrelation(hostile),undefined);
 const valid=meta(),broken={...valid['dev.macvoicecompanion/diagnostics'],toolCallID:'SECRET_INVALID'};
 assert.equal(hostDiagnosticCorrelation({'dev.macvoicecompanion/diagnostics':broken}),undefined);
 const f=await fixture(t),s=await serverFixture(t,f.journal),grant=s.authority.begin('trace-malformed',60000);
 const result=await s.client.callTool({name:'js',arguments:{lease:grant.lease,code:'await cua.listApps({emit:false});'},_meta:{'dev.macvoicecompanion/diagnostics':broken}});
 assert.equal(result.isError,undefined);assert.equal(s.count(),1);assert.ok((await f.read()).every(row=>row.toolCallID===undefined));
});
test('failed admitted request keeps host and failure correlation before evaluator startup',async t=>{
 const f=await fixture(t),resources=createServer({async call(){throw Error('must not dispatch');},async revoke(){}},f.journal,undefined,{hostControlled:true,desktopLease:{async acquire(){throw new Error('fixture refusal');},async status(){return {};}}});
 const client=new Client({name:'failed-admission',version:'1'},{capabilities:{}}),[ct,st]=InMemoryTransport.createLinkedPair();await resources.server.connect(st);await client.connect(ct);t.after(async()=>{await client.close();await resources.closeRuntime();});
 const grant=resources.authority.begin('admission',60000),_meta=meta(),result=await client.callTool({name:'js',arguments:{lease:grant.lease,code:'await cua.listApps();'},_meta});
 assert.equal(result.isError,true);const rows=await f.read(),end=rows.find(row=>row.event==='tool_end');
 assert.equal(end.toolCallID,_meta['dev.macvoicecompanion/diagnostics'].toolCallID);assert.equal(end.correlationID,result.structuredContent.error.correlationID);assert.ok(!rows.some(row=>row.event==='execution_start'));
 assert.equal(rows.find(row=>row.phase==='admission'&&row.event==='span_end').outcome,'failed');
});
test('worker readiness is not Chrome readiness; failed preflight is distinct from token or CDP work',async t=>{
 const f=await fixture(t),provider=new ExtensionBrowserProvider({executablePath:'/never-running-SECRET-browser',tokenFile:'/SECRET-token',workspace:'/SECRET-workspace',clientName:'fixture'});
 t.after(()=>provider.close());
 for(let n=0;n<2;n++)await assert.rejects(provider.call({operation:'tabs',browser:'chrome'},{operationId:randomUUID(),generation:0,signal:new AbortController().signal,recordDiagnostic:event=>f.journal.record(event)}),/Chrome is not running/);
 const rows=await f.read();assert.deepEqual(rows.filter(row=>row.event==='span_end'&&row.phase==='extension_worker_startup').map(row=>[row.outcome,row.connectionState]),[['completed','cold'],['completed','reused']]);
 const preflight=rows.filter(row=>row.phase==='browser_preflight'&&row.event==='span_end');assert.equal(preflight.length,1);assert.ok(preflight.every(row=>row.outcome==='failed'&&row.processRole==='extension_worker'&&row.sourceSequence>0&&row.sourceTimestamp));
 assert.deepEqual(rows.filter(row=>row.phase==='browser_operation'&&row.event==='span_start').map(row=>row.connectionState),['cold','cold']);
 assert.ok(!rows.some(row=>['browser_credentials','browser_factory','cdp_readiness'].includes(row.phase)));assert.ok(!JSON.stringify(rows).includes('SECRET'));
});
function browserFixture(){
 const context=new EventEmitter(),page=new EventEmitter(),frame={};let inputs=0,connected=true;
 page.mainFrame=()=>frame;page.url=()=>'https://SECRET.invalid/private';page.title=async()=>'SECRET title';page.isClosed=()=>false;
 const locator={nth(){return locator;},async ariaSnapshot(){return '- button SECRET_PAGE';},async elementHandle(){return {async click(){inputs++;},async dispose(){}};}};
 page.locator=()=>locator;page.getByRole=()=>locator;context.pages=()=>[page];
 const browser={isConnected:()=>connected,async close(){connected=false;}};
 return {context,page,browser,inputs:()=>inputs};
}
test('browser phases distinguish borrowed-tab refusal, allowed input and stale documents without page content',async t=>{
 const f=await fixture(t),fake=browserFixture(),browser=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:async()=>({browser:fake.browser,context:fake.context})});
 const runtime=new Runtime({async call(){throw Error('native path not allowed');}},f.journal,browser);t.after(()=>runtime.close());
 const first=await runtime.execute(`let b=await cua.getBrowser({id:'chrome'});let tabs=await b.user.openTabs();let tab=await b.tabs.get(tabs[0].id);await tab.playwright.getByRole('button',{name:'SECRET_SELECTOR'}).click();`);assert.equal(first.isError,true);assert.equal(fake.inputs(),0);
 const second=await runtime.execute(`tab=await b.user.claimTab(tabs[0].id);await tab.playwright.getByRole('button',{name:'SECRET_SELECTOR'}).click();`);assert.equal(second.isError,undefined);assert.equal(fake.inputs(),1);
 await runtime.execute('await b.user.openTabs();');
 fake.page.emit('framenavigated',fake.page.mainFrame());const third=await runtime.execute(`await tab.playwright.getByRole('button',{name:'SECRET_SELECTOR'}).click();`);assert.equal(third.isError,true);assert.equal(fake.inputs(),1);
 const rows=await f.read();assert.ok(!JSON.stringify(rows).includes('SECRET'));
 const failedPermission=rows.find(row=>row.phase==='browser_permission'&&row.event==='span_end'&&row.outcome==='failed');assert.ok(failedPermission);
 assert.ok(!rows.some(row=>row.operationId===failedPermission.operationId&&row.event==='browser_dispatch'));
 const stale=rows.find(row=>row.phase==='document_validation'&&row.event==='span_end'&&row.outcome==='failed');assert.ok(stale);assert.ok(stale.targetAlias&&stale.documentAlias);
 assert.ok(!rows.some(row=>row.operationId===stale.operationId&&row.phase==='locator_resolution'));
 const input=rows.find(row=>row.phase==='locator_action'&&row.event==='span_end'&&row.outcome==='completed');assert.equal(input.browserOperation,'locator');assert.equal(input.browserAction,'click');
 assert.ok(rows.some(row=>row.operationId===input.operationId&&row.event==='browser_dispatch'&&row.effect==='unverifiable'));
 assert.ok(rows.some(row=>row.phase==='browser_readiness'&&row.connectionState==='warm'));
});
test('Stop keeps exact host correlation on late browser phases and waits for cleanup',async t=>{
 const f=await fixture(t),entered=deferred(),release=deferred();
 const browser={async call(_r,c){entered.resolve(c);await release.promise;c.recordDiagnostic({event:'span_end',phase:'snapshot',spanId:randomUUID(),outcome:'completed'});return [];},async revoke(){await release.promise;},async close(){await release.promise;}};
 const runtime=new Runtime({async call(){},async revoke(){}},f.journal,browser);t.after(()=>runtime.close());
 const ids=hostDiagnosticCorrelation(meta()),running=runtime.execute('await cua.listBrowsers({emit:false});',30000,undefined,undefined,ids);await entered.promise;
 const retirement=runtime.retire('host_stop');await running;let done=false;void retirement.then(()=>done=true);await new Promise(r=>setImmediate(r));assert.equal(done,false);
 release.resolve();await retirement;const rows=await f.read(),late=rows.find(row=>row.phase==='snapshot');assert.equal(late.late,true);assert.equal(late.toolCallID,ids.toolCallID);
 const revoke=rows.find(row=>row.event==='revoke'&&row.reason==='host_stop');assert.equal(revoke.hostRunID,ids.hostRunID);assert.ok(late.sequence>revoke.sequence);
 assert.ok(rows.some(row=>row.event==='cleanup'&&row.reason==='cleanup_confirmed'&&row.toolCallID===ids.toolCallID));
});
test('inspector retains browser and failure fields, supports selectors, and flags rotation and collection loss',async t=>{
 const f=await fixture(t),ids=hostDiagnosticCorrelation(meta()),operationId=randomUUID(),correlationID=randomUUID(),spanId=randomUUID();
 f.journal.record({...ids,event:'span_start',spanId,operationId,method:'browser',phase:'snapshot',browserOperation:'locator',browserAction:'count'});
 f.journal.record({...ids,event:'span_end',spanId,operationId,method:'browser',phase:'snapshot',browserOperation:'locator',browserAction:'count',outcome:'failed',code:'execution_failed',failurePhase:'dispatch',cleanup:'not_required',correlationID,elapsedMs:4});await f.journal.close();
 const run=f.journal.health().runId,inspect=(...args)=>{const r=spawnSync('python3',['scripts/diagnostics.py','--directory',f.directory,'inspect',...args],{encoding:'utf8'});assert.equal(r.status,0,r.stderr);return JSON.parse(r.stdout);};
 const good=inspect('--interaction',ids.interactionID,'--tool-call',ids.toolCallID);assert.equal(good.matches,2);assert.equal(good.selectionIncomplete,false);assert.equal(good.records[1].correlationID,correlationID);assert.equal(good.records[1].browserAction,'count');assert.equal(good.records[1].method,'browser');assert.equal(good.records[1].failurePhase,'dispatch');
 const limited=inspect('--run',run,'--operation',operationId,'--limit','1');assert.equal(limited.omittedRecords,1);assert.equal(limited.selectionIncomplete,true);
 const path=join(f.journal.directory,'events.jsonl'),rows=(await readFile(path,'utf8')).trim().split('\n');await writeFile(path,rows.slice(1).join('\n')+'\n');
 const truncated=inspect('--run',run);assert.equal(truncated.incomplete,true);assert.ok(truncated.incompleteReasons.includes('sequence_gap_or_rotation'));
 const marker=join(f.journal.directory,'closed.json'),health=JSON.parse(await readFile(marker,'utf8'));health.captureHealth.dropped=1;await writeFile(marker,JSON.stringify(health));assert.ok(inspect('--run',run).incompleteReasons.includes('capture_loss'));
});
test('diagnostic sink failures do not hide successful work or change the thrown operation error',async()=>{
 const sink=()=>{throw Error('diagnostic failure');};assert.equal(diagnosticStep(sink,'document_validation',()=>42),42);assert.equal(await diagnosticSpan(sink,'snapshot',async()=>42),42);
 const error=new Error('original failure');assert.throws(()=>diagnosticStep(sink,'document_validation',()=>{throw error;}),e=>e===error);await assert.rejects(diagnosticSpan(sink,'snapshot',async()=>{throw error;}),e=>e===error);
});

test('sidecar IPC forwards only browser diagnostic fields and records an actual worker crash',async t=>{
 const f=await fixture(t),provider=new ExtensionBrowserProvider({executablePath:'/not-running',tokenFile:'/unused',workspace:'/unused',clientName:'ipc-fixture'}),connection=provider.connection();await connection.ready;
 const operationId=randomUUID(),toolCallID=randomUUID(),foreign=randomUUID();let rejected=false;
 connection.pending.set(17,{operation:'tabs',resolve(){},reject(){rejected=true;},record:event=>f.journal.record({...event,operationId,toolCallID})});
 connection.worker.emit('message',{kind:'diagnostic',id:17,event:{event:'browser_dispatch',browserOperation:'locator',browserAction:'click',route:'dom',effect:'unverifiable',hostRunID:foreign,toolCallID:foreign,operationId:foreign,execution:999,reason:'host_stop',url:'SECRET',selector:'SECRET'}});
 connection.worker.emit('message',{kind:'diagnostic',id:17,event:{event:'revoke',reason:'host_stop'}});
 connection.worker.kill('SIGKILL');await connection.exit;
 const rows=await f.read(),dispatch=rows.find(row=>row.event==='browser_dispatch');assert.ok(dispatch);assert.equal(dispatch.operationId,operationId);assert.equal(dispatch.toolCallID,toolCallID);assert.equal(dispatch.hostRunID,undefined);assert.equal(dispatch.execution,undefined);assert.equal(dispatch.reason,undefined);assert.equal(dispatch.browserOperation,'tabs');assert.equal(dispatch.browserAction,undefined);
 assert.equal(rows.some(row=>row.event==='revoke'),false);assert.equal(rejected,true);assert.ok(rows.some(row=>row.reason==='worker_exit'&&row.outcome==='unknown'&&row.operationId===operationId));assert.ok(!JSON.stringify(rows).includes('SECRET'));
 await assert.rejects(provider.close(),/unconfirmed/);
});

test('runtime binds diagnostic browser operation and action to the validated request',async t=>{
 const f=await fixture(t),browser={async call(_r,c){c.recordDiagnostic({event:'span_end',phase:'snapshot',spanId:randomUUID(),browserOperation:'locator',browserAction:'fill',outcome:'completed'});return [];},async revoke(){},async close(){}};
 const runtime=new Runtime({async call(){}},f.journal,browser);t.after(()=>runtime.close());
 assert.equal((await runtime.execute('await cua.listBrowsers({emit:false});')).isError,undefined);
 const row=(await f.read()).find(row=>row.phase==='snapshot');assert.equal(row.browserOperation,'list');assert.equal(row.browserAction,undefined);
});
