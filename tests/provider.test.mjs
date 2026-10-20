import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, rm, access } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { OpenSkyProvider } from '../dist/provider.js';
import { DispatchDriver } from '../dist/dispatch-driver.js';
import { NoDispatchError } from '../dist/contract.js';
const context=signal=>({operationId:'test',generation:1,signal:signal??new AbortController().signal});
const result=structured=>({structured,text:'',raw:structured});
function driverFixture(implementation) {
 const calls=[];
 return {calls,driver:{sessionOwnership:{kind:'cli-explicit'},async call(tool,args){calls.push({tool,args});return result(tool==='end_session'?{session:args.session,active:false}:await implementation(tool,args));},async status(){return {running:true,text:''};},async ensureDaemon(){}}};
}
async function providerFixture(t,implementation) {
 const homeDir=await mkdtemp(join(tmpdir(),'companion-provider-'));t.after(()=>rm(homeDir,{recursive:true,force:true}));
 const fixture=driverFixture(implementation);
 const provider=new OpenSkyProvider({binaryPath:'/unused/bin',appPath:'/unused/app',homeDir},fixture.driver);
 t.after(()=>provider.close());return {...fixture,provider,homeDir};
}
test('actual SDK app discovery is fenced between low-level calls after abort',async t=>{
 let release,entered;const started=new Promise(resolve=>entered=resolve);
 const {provider,calls}=await providerFixture(t,async tool=>{
  assert.equal(tool,'list_apps');entered();await new Promise(resolve=>release=resolve);
  return [{name:'Fixture',bundle_id:'fixture.app',pid:123,running:true}];
 });
 const controller=new AbortController();
 const pending=provider.call('get_app_state',{app:'Fixture'},context(controller.signal));
 await started;controller.abort();release();
 await assert.rejects(pending,NoDispatchError);
 assert.deepEqual(calls.map(call=>call.tool),['list_apps']);
 // Revocation fences future workflow steps, but exact session finalization remains possible.
 await provider.close();
 assert.deepEqual(calls.map(call=>call.tool),['list_apps','end_session']);
 assert.equal(calls[1].args.session,calls[0].args.session);
});
test('abort before first low-level dispatch is explicitly no-dispatch',async t=>{
 const {provider,calls}=await providerFixture(t,async()=>[]);
 const controller=new AbortController();controller.abort();
 await assert.rejects(provider.call('list_apps',{},context(controller.signal)),NoDispatchError);
 await provider.close();assert.equal(calls.length,0);
});
test('driver operation context stays isolated when another operation remains live',async()=>{
 const fixture=driverFixture(async()=>[]);const guarded=new DispatchDriver(fixture.driver);
 const first=new AbortController(),second=new AbortController();let release,entered;
 const started=new Promise(resolve=>entered=resolve);
 const pending=guarded.run(context(first.signal),async()=>{await guarded.call('list_apps',{session:'first'});entered();await new Promise(resolve=>release=resolve);await guarded.call('type_text',{session:'first'});});
 await started;first.abort();
 await guarded.run(context(second.signal),()=>guarded.call('list_apps',{session:'second'}));
 release();await assert.rejects(pending,NoDispatchError);
 assert.deepEqual(fixture.calls.map(call=>[call.tool,call.args.session]),[['list_apps','first'],['list_apps','second']]);
 guarded.beginClose();await guarded.call('end_session',{session:'first'});
 await assert.rejects(guarded.call('end_session',{session:'foreign'}),NoDispatchError);
 await assert.rejects(guarded.call('type_text',{session:'first'}),NoDispatchError);
});
test('two providers share transport configuration but cleanup exact independent sessions and files',async t=>{
 const {provider:first,homeDir,calls,driver}=await providerFixture(t,async()=>[]);
 const second=new OpenSkyProvider({binaryPath:'/unused/bin',appPath:'/unused/app',homeDir},driver);
 t.after(()=>second.close());
 await first.call('list_apps',{},context());await second.call('list_apps',{},context());
 assert.notEqual(calls[0].args.session,calls[1].args.session);
 await mkdir(first.stateDirectory,{recursive:true});await mkdir(second.stateDirectory,{recursive:true});
 await writeFile(join(first.stateDirectory,'owner'),'first');await writeFile(join(second.stateDirectory,'owner'),'second');
 await writeFile(join(homeDir,'shared'),'helper');
 await first.close();await assert.rejects(access(first.stateDirectory));
 assert.equal(await readFile(join(second.stateDirectory,'owner'),'utf8'),'second');
 assert.equal(await readFile(join(homeDir,'shared'),'utf8'),'helper');
 assert.deepEqual(calls.filter(call=>call.tool==='end_session').map(call=>call.args.session),[calls[0].args.session]);
 await second.call('list_apps',{},context());await second.close();
 assert.deepEqual(calls.filter(call=>call.tool==='end_session').map(call=>call.args.session),[calls[0].args.session,calls[1].args.session]);
});
test('native facade refuses Finder file-label rename before set_value input dispatch',async t=>{
 const field={element_index:8,element_token:'snapshot:8',role:'AXTextField',value:'Draft',url:'file:///owned/Draft/',actions:['AXOpen','AXConfirm'],settable:true,enabled:true};
 const window={pid:123,window_id:1,is_on_screen:true,on_current_space:true,layer:0,title:'Fixture',frame:{x:0,y:0,width:400,height:300}};
 const {provider,calls}=await providerFixture(t,async(tool,args)=>{
  if(tool==='list_apps')return [{name:'Finder',bundle_id:'com.apple.finder',pid:123,running:true}];
  if(tool==='list_windows')return {windows:[window]};
  if(tool==='get_window_state')return {pid:123,window_id:1,snapshot_id:'snapshot',tree_markdown:'[8] AXTextField Draft',elements:[field],frame:window.frame};
  throw new Error(`Unexpected native call ${tool}`);
 });
 const state=await provider.call('get_app_state',{app:'Finder'},context());
 await assert.rejects(provider.call('set_value',{app:state.targetHandle,element_index:8,value:'Renamed'},context()),error=>error.code==='file_name_needs_rename');
 assert.equal(calls.some(call=>['set_value','invoke_menu','press_key','hotkey'].includes(call.tool)),false);
});
test('unconfirmed cleanup retains connection state and retries the same owned session',async t=>{
 const {provider,calls,driver}=await providerFixture(t,async()=>[]);
 const original=driver.call;let confirmed=false;
 driver.call=async(tool,args)=>tool==='end_session'&&!confirmed?(calls.push({tool,args}),result({session:args.session,active:true})):original(tool,args);
 await provider.call('list_apps',{},context());
 await mkdir(provider.stateDirectory,{recursive:true});await writeFile(join(provider.stateDirectory,'owned'),'retained');
 await assert.rejects(provider.close(),/not confirmed/);
 assert.equal(await readFile(join(provider.stateDirectory,'owned'),'utf8'),'retained');
 await assert.rejects(provider.call('list_apps',{},context()),NoDispatchError);
 confirmed=true;await provider.close();await assert.rejects(access(provider.stateDirectory));
 assert.deepEqual(calls.filter(call=>call.tool==='end_session').map(call=>call.args.session),[calls[0].args.session,calls[0].args.session]);
});
test('default CLI transport does not revive or replay an expired exact session',async t=>{
 const homeDir=await mkdtemp(join(tmpdir(),'companion-cli-'));t.after(()=>rm(homeDir,{recursive:true,force:true}));
 const binaryPath=join(homeDir,'fixture-driver.mjs'),logPath=join(homeDir,'calls.ndjson');
 await writeFile(binaryPath,`#!/usr/bin/env node
import { appendFileSync } from 'node:fs';
const argv=process.argv.slice(2);
if(argv[0]==='--version')console.log('opensky-driver fixture');
else if(argv[0]==='--opensky-driver-identity')console.log(JSON.stringify({product:'opensky-driver',protocolVersion:1}));
else if(argv[0]==='status')console.log('running');
else if(argv[0]==='call'){
 const tool=argv[2],args=JSON.parse(argv[3]);appendFileSync(${JSON.stringify(logPath)},JSON.stringify({tool,args})+'\\n');
 console.log(JSON.stringify({structuredContent:tool==='end_session'?{session:args.session,active:false}:{status:'refused',refusal:{code:'session_ended',message:'expired session'}}}));
}else process.exit(1);
`,{mode:0o755});
 const provider=new OpenSkyProvider({binaryPath,appPath:join(homeDir,'unused.app'),homeDir});t.after(()=>provider.close());
 await assert.rejects(provider.call('list_apps',{},context()),error=>error.code==='session_ended');
 await provider.close();
 const calls=(await readFile(logPath,'utf8')).trim().split('\n').map(line=>JSON.parse(line));
 assert.deepEqual(calls.map(call=>call.tool),['list_apps','end_session']);
 assert.equal(calls[0].args.session,calls[1].args.session);
});
test('Stop requests the exact pending native session, drains old workflow, then rotates session and cache',async t=>{
 let release,entered,stopSeen;
 const enteredPromise=new Promise(resolve=>entered=resolve),stopped=new Promise(resolve=>stopSeen=resolve);
 const {provider,calls,driver}=await providerFixture(t,async tool=>{
  if(tool==='list_apps') {entered();await new Promise(resolve=>release=resolve);return [{name:'Fixture',bundle_id:'fixture.app',pid:123,running:true}];}
  throw new Error(`Old workflow escaped its fence: ${tool}`);
 });
 const original=driver.call;let pending=true;
 driver.call=async(tool,args)=>{
  if(tool==='end_session'&&pending){calls.push({tool,args});stopSeen();const error=new Error('pending native worker');error.code='session_cleanup_pending';error.details={session:args.session};throw error;}
  return original(tool,args);
 };
 const oldState=provider.stateDirectory;
 const running=provider.call('get_app_state',{app:'Fixture'},context());
 // Install a rejection handler before retirement deliberately interrupts the workflow.
 const outcome=assert.rejects(running,NoDispatchError);
 await enteredPromise;
 const retirement=provider.revoke();await stopped;
 const oldSession=calls[0].args.session;
 assert.equal(calls[1].args.session,oldSession);
 await assert.rejects(provider.call('list_apps',{},context()),NoDispatchError);
 pending=false;release();await outcome;await retirement;
 assert.deepEqual(calls.map(call=>call.tool),['list_apps','end_session','end_session']);
 assert.ok(calls.every(call=>call.args.session===oldSession));
 // New calls must never restore the ended label or inherit cached handles.
 driver.call=async(tool,args)=>{calls.push({tool,args});return result(tool==='end_session'?{session:args.session,active:false}:[]);};
 await provider.call('list_apps',{},context());
 assert.notEqual(calls.at(-1).args.session,oldSession);
 assert.notEqual(provider.stateDirectory,oldState);
 await provider.close();
 assert.equal(calls.some(call=>call.tool==='start_session'),false);
});
test('failed retirement retains files, fences replacement, and retries only old exact cleanup',async t=>{
 const {provider,calls,driver}=await providerFixture(t,async()=>[]);
 await provider.call('list_apps',{},context());const oldSession=calls[0].args.session,oldState=provider.stateDirectory;
 await mkdir(oldState,{recursive:true});await writeFile(join(oldState,'owner'),'retained');
 const original=driver.call;let confirmed=false;
 driver.call=async(tool,args)=>tool==='end_session'&&!confirmed?(calls.push({tool,args}),result({session:args.session,active:true})):original(tool,args);
 await assert.rejects(provider.revoke(),/not confirmed/);
 assert.equal(await readFile(join(oldState,'owner'),'utf8'),'retained');
 await assert.rejects(provider.call('list_apps',{},context()),NoDispatchError);
 assert.equal(provider.stateDirectory,oldState);
 confirmed=true;await provider.revoke();await assert.rejects(access(oldState));
 const ends=calls.filter(call=>call.tool==='end_session');
 assert.deepEqual(ends.map(call=>call.args.session),[oldSession,oldSession]);
 await provider.call('list_apps',{},context());assert.notEqual(calls.at(-1).args.session,oldSession);
});

test('actual SDK coordinate scroll preserves fractional page units through native transport',async t=>{
 const window={pid:123,window_id:1,is_on_screen:true,on_current_space:true,layer:0,title:'Fixture',frame:{x:0,y:0,width:600,height:512}};
 const {provider,calls}=await providerFixture(t,async(tool)=>{
  if(tool==='list_apps')return [{name:'Fixture',bundle_id:'fixture.app',pid:123,running:true}];
  if(tool==='list_windows')return {windows:[window]};
  if(tool==='get_window_state')return {pid:123,window_id:1,snapshot_id:'snapshot',tree_markdown:'fixture',elements:[],frame:window.frame};
  if(tool==='scroll')return {effect:'unverifiable',delivery:{mode:'background'}};
  throw new Error('Unexpected tool '+tool);
 });
 const state=await provider.call('get_app_state',{app:'Fixture'},context());
 await provider.call('scroll',{app:state.targetHandle,x:300,y:100,direction:'down',pages:0.5},context());
 const sent=calls.filter(call=>call.tool==='scroll');assert.equal(sent.length,1);
 assert.equal(sent[0].args.pages,0.5);assert.equal(sent[0].args.amount,undefined);assert.equal(sent[0].args.by,undefined);
 assert.equal(sent[0].args.pid,123);assert.equal(sent[0].args.window_id,1);
});

test('actual SDK revalidates host authority between native steps even before a timer abort arrives',async t=>{
 let authorized=true;
 const {provider,calls}=await providerFixture(t,async tool=>{
  assert.equal(tool,'list_apps');authorized=false;
  return [{name:'Fixture',bundle_id:'fixture.app',pid:123,running:true}];
 });
 const c={...context(),authorize(){if(!authorized)throw new NoDispatchError('expired');}};
 await assert.rejects(provider.call('get_app_state',{app:'Fixture'},c),NoDispatchError);
 assert.equal(c.signal.aborted,false);assert.deepEqual(calls.map(x=>x.tool),['list_apps']);
 await provider.close();assert.deepEqual(calls.map(x=>x.tool),['list_apps','end_session']);
});

test('coordinate policy rejects explicit positions and drag before native dispatch without blocking semantic input',async()=>{
 const f=driverFixture(async()=>[]),provider=new OpenSkyProvider({binaryPath:'/unused/bin',appPath:'/unused.app',coordinatePolicy:'deny'},f.driver);
 try{
  for(const [method,args] of [['click',{app:'fixture',x:1,y:2}],['scroll',{app:'fixture',x:1,y:2,direction:'down'}],['drag',{app:'fixture',from_x:1,from_y:2,to_x:3,to_y:4}]])await assert.rejects(provider.call(method,args,context()),/Coordinate input policy/);
  assert.equal(f.calls.length,0);await provider.call('list_apps',{},context());assert.equal(f.calls[0].tool,'list_apps');
 }finally{await provider.close();}
});

test('validated refusal retains delivery and accounts for earlier mutations in one workflow',async()=>{
 const {controlFailure,ControlFailure}=await import('../dist/control-error.js');
 let refuse=false;const f=driverFixture(async()=>{if(refuse)throw controlFailure('policy_idle_expired','authorization','idle timeout exceeded','reconnect');return {effect:'confirmed'};});
 const driver=new DispatchDriver(f.driver),records=[],c={...context(),recordNativeCall:x=>records.push(x)};
 await assert.rejects(driver.run(c,async()=>{refuse=true;await driver.call('set_value',{session:'owned'});}),e=>e instanceof ControlFailure&&e.issue.delivery==='not_dispatched');
 assert.equal(records.at(-1).outcome,'refused');refuse=false;
 await assert.rejects(driver.run(c,async()=>{await driver.call('set_value',{session:'owned'});refuse=true;await driver.call('set_value',{session:'owned'});}),e=>e instanceof ControlFailure&&e.issue.delivery==='dispatched');
 assert.deepEqual(records.slice(-2).map(x=>x.outcome),['completed','refused']);
});
