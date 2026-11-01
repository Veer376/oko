import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,chmod,symlink,rm,mkdir} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {WebSocketServer} from 'ws';
import {validateEndpoint,endpointFromMarker,InventoryConnection,inspectInventory,verifyPlaywrightRead,runProbe,runSupervisedProbe,ProbeFailure} from '../scripts/chrome-session-probe.mjs';

const browserPath='/devtools/browser/fixture-123';
const marker=async t=>{const root=await mkdtemp(join(tmpdir(),'companion-cdp-probe-'));t.after(()=>rm(root,{force:true,recursive:true}));return {root,path:join(root,'DevToolsActivePort')};};
test('endpoint accepts only exact loopback browser websocket URLs and never leaks rejected material',()=>{
  assert.equal(validateEndpoint('ws://127.0.0.1:9222'+browserPath),'ws://127.0.0.1:9222'+browserPath);
  assert.equal(validateEndpoint('ws://[::1]:9222'+browserPath),'ws://[::1]:9222'+browserPath);
  for(const endpoint of ['https://127.0.0.1:9222'+browserPath,'ws://localhost:9222'+browserPath,'ws://remote.invalid:9222'+browserPath,'ws://user:SECRET@127.0.0.1:9222'+browserPath,'ws://127.0.0.1:9222'+browserPath+'?token=SECRET','ws://127.0.0.1:9222/devtools/page/id','ws://127.0.0.1:9222'+browserPath+'#SECRET'])assert.throws(()=>validateEndpoint(endpoint),error=>error instanceof ProbeFailure&&error.code==='invalid_endpoint'&&!error.message.includes('SECRET'));
});
test('marker validates format/ownership and refuses symlink, directory, writable or oversized input',async t=>{
  const {path,root}=await marker(t);await writeFile(path,'9222\n'+browserPath+'\n',{mode:0o600});
  assert.equal(await endpointFromMarker(path),'ws://127.0.0.1:9222'+browserPath);
  await symlink(path,join(root,'link'));await assert.rejects(endpointFromMarker(join(root,'link')),ProbeFailure);
  await mkdir(join(root,'directory'));await assert.rejects(endpointFromMarker(join(root,'directory')),ProbeFailure);
  await chmod(path,0o666);await assert.rejects(endpointFromMarker(path),{code:'unsafe_marker'});await chmod(path,0o600);
  for(const content of ['0\n'+browserPath,'65536\n'+browserPath,'9222\n'+browserPath+'\nSECRET','9222\n/devtools/page/SECRET','x'.repeat(513)]){await writeFile(path,content);await assert.rejects(endpointFromMarker(path),ProbeFailure);}
  await assert.rejects(endpointFromMarker('relative'),{code:'absolute_marker_required'});
});
test('readiness only discovers marker and refuses to connect without explicit authorization',async t=>{
  const {path}=await marker(t);await writeFile(path,'9222\n'+browserPath+'\n',{mode:0o600});
  const report=await runProbe({marker:path});assert.equal(report.status,'permission_required');assert.deepEqual(report.spans.map(s=>s.phase),['discovery']);
  const absent=await runProbe({marker:path+'-missing',authorized:true});assert.equal(absent.code,'marker_missing');assert.equal(absent.phase,'discovery');
});
async function localConnection(t,handler,{timeoutMs=100}={}){
  const server=new WebSocketServer({host:'127.0.0.1',port:0,path:browserPath});await new Promise(resolve=>server.once('listening',resolve));
  t.after(async()=>{for(const client of server.clients)client.terminate();await new Promise(resolve=>server.close(resolve));});
  server.on('connection',ws=>ws.on('message',bytes=>handler(ws,JSON.parse(bytes.toString()))));
  const connection=await InventoryConnection.connect('ws://127.0.0.1:'+server.address().port+browserPath,{timeoutMs});t.after(()=>connection.close());return connection;
}
test('live protocol transport only sends allowlisted inventory commands and sanitizes peer errors',async t=>{
  const commands=[];const connection=await localConnection(t,(ws,message)=>{commands.push(message.method);ws.send(JSON.stringify(message.method==='Browser.getVersion'?{id:message.id,result:{product:'Chrome/156.0.1.2'}}:{id:message.id,error:{message:'SECRET page title'}}));});
  assert.equal((await connection.send('Browser.getVersion')).product,'Chrome/156.0.1.2');
  await assert.rejects(connection.send('Browser.close'),{code:'command_not_allowed'});
  await assert.rejects(connection.send('Target.createTarget',{url:'https://SECRET.invalid'}),{code:'command_not_allowed'});
  await assert.rejects(connection.send('Browser.getWindowForTarget',{targetId:'tab-1'}),error=>error.code==='protocol_refused'&&!error.message.includes('SECRET'));
  assert.deepEqual(commands,['Browser.getVersion','Browser.getWindowForTarget']);
});
test('transport timeout and disconnect are explicit and pending work drains',async t=>{
  const connection=await localConnection(t,()=>{},{timeoutMs:25});await assert.rejects(connection.send('Browser.getVersion'),{code:'operation_timeout'});
  const pending=connection.send('Target.getTargets');connection.close();await assert.rejects(pending,{code:'disconnected'});
});
const fakeInventory=(tabs,windowFor=()=>1)=>({send:async(method,params)=>method==='Browser.getVersion'?{product:'Chrome/156.0.1.2'}:method==='Target.getTargets'?{targetInfos:tabs}:{windowId:windowFor(params.targetId)}});
const tab=(id,active)=>({type:'tab',targetId:id,title:'PRIVATE TITLE',url:'https://PRIVATE.invalid',embedderData:{tabActive:active}});
test('tabActive is per-window only: multiple active windows never become a global current target',async()=>{
  const result=await inspectInventory(fakeInventory([tab('a',true),tab('b',false),tab('c',true)],id=>id==='c'?2:1));
  assert.equal(result.activeSelection,'per_window_only');assert.equal(result.windows,2);assert.equal(result.foregroundMapping,'unverified');assert.equal(result.pageMapping,'unverified');
  assert.doesNotMatch(JSON.stringify(result),/PRIVATE|targetId|windowId/);
});
test('missing/inconsistent active metadata and ambiguous windows remain unavailable',async()=>{
  for(const tabs of [[{type:'tab',targetId:'a'}],[tab('a',true),tab('b',true)],[tab('a',false)]])assert.equal((await inspectInventory(fakeInventory(tabs))).activeSelection,'unavailable');
  assert.equal((await inspectInventory(fakeInventory([tab('a',true),tab('b',false)]),{maxTargets:1})).inventoryTruncated,true);
  await assert.rejects(inspectInventory(fakeInventory([tab('a',true),tab('a',false)])),{code:'invalid_target_identity'});
});
test('refused window mapping is explicit, connection failure does not masquerade as a capability gap',async()=>{
  const fake=fakeInventory([tab('a',true)]),send=fake.send;fake.send=async(method,args)=>{if(method==='Browser.getWindowForTarget')throw new ProbeFailure('protocol_refused','inventory');return send(method,args);};
  const report=await inspectInventory(fake);assert.equal(report.windowLookupFailures,1);assert.equal(report.activeSelection,'unavailable');
  fake.send=async()=>{throw new ProbeFailure('disconnected','inventory');};await assert.rejects(inspectInventory(fake),{code:'disconnected'});
});
function fakePlaywright({navigate=false,target='wanted'}={}){
  const events=[],frames=[{frameTree:{frame:{id:'frame-1',loaderId:'doc-1'}}},{frameTree:{frame:{id:'frame-1',loaderId:navigate?'doc-2':'doc-1'}}}];
  const page={locator(selector){assert.equal(selector,'html');return {async ariaSnapshot(){events.push('snapshot');return '- heading PRIVATE CONTENT';}};}};
  const context={pages:()=>[page],async newCDPSession(){return {async send(method){events.push(method);if(method==='Target.getTargetInfo')return {targetInfo:{targetId:target}};if(method==='Page.getFrameTree')return frames.shift();assert.fail(method);},async detach(){events.push('detach');}};}};
  const browser={contexts:()=>[context],async close(){events.push('disconnect');}};
  return {events,loadPlaywright:async()=>({chromium:{async connectOverCDP(endpoint,options){assert.equal(options.noDefaults,true);events.push('connect');return browser;}}})};
}
test('Playwright proof reads only exact page, validates document, disconnects and emits no content',async()=>{
  const fixture=fakePlaywright(),result=await verifyPlaywrightRead('ws://127.0.0.1:9222'+browserPath,'wanted',fixture);
  assert.equal(result.exactPageRead,true);assert.equal(result.documentValidated,true);assert.equal(fixture.events.at(-1),'disconnect');assert.doesNotMatch(JSON.stringify(result),/PRIVATE/);
});
test('Playwright missing target and navigation never return a successful observation',async()=>{
  for(const options of [{target:'other'},{navigate:true}]){
    const fixture=fakePlaywright(options);await assert.rejects(verifyPlaywrightRead('ws://127.0.0.1:9222'+browserPath,'wanted',fixture),ProbeFailure);
    assert.equal(fixture.events.at(-1),'disconnect');if(options.target)assert.ok(!fixture.events.includes('snapshot'));
  }
});
test('cancelled proof avoids discovery/connection work and content',async()=>{
  const controller=new AbortController();controller.abort();
  await assert.rejects(inspectInventory(fakeInventory([tab('a',true)]),{signal:controller.signal}),{code:'cancelled'});
  const fixture=fakePlaywright();await assert.rejects(verifyPlaywrightRead('ws://127.0.0.1:9222'+browserPath,'wanted',{...fixture,signal:controller.signal}),{code:'cancelled'});assert.deepEqual(fixture.events,[]);
});

test('real wire inventory explicitly includes tab targets excluded by CDP defaults',async t=>{
  const connection=await localConnection(t,(ws,message)=>{
    let result;
    if(message.method==='Browser.getVersion')result={product:'Chrome/156.0.1.2'};
    else if(message.method==='Target.getTargets'){
      assert.deepEqual(message.params,{filter:[{type:'tab',exclude:false},{type:'page',exclude:false},{exclude:true}]});
      result={targetInfos:[tab('wire-tab',true)]};
    }else result={windowId:17};
    ws.send(JSON.stringify({id:message.id,result}));
  });
  assert.equal((await inspectInventory(connection)).activeSelection,'per_window_only');
});

test('malformed JSON response shape fails pending work without throwing from event handler',async t=>{
  const connection=await localConnection(t,ws=>ws.send('null'));
  await assert.rejects(connection.send('Browser.getVersion'),{code:'invalid_response'});
});
test('supervisor bounds stalled peer and verifies probe process exit',async t=>{
  const {path}=await marker(t);
  const server=new WebSocketServer({host:'127.0.0.1',port:0,path:browserPath});await new Promise(resolve=>server.once('listening',resolve));
  t.after(async()=>{for(const client of server.clients)client.terminate();await new Promise(resolve=>server.close(resolve));});
  await writeFile(path,`${server.address().port}\n${browserPath}\n`,{mode:0o600});
  const result=await runSupervisedProbe({marker:path,authorized:true},{deadlineMs:100});
  assert.equal(result.code,'probe_deadline');assert.equal(result.cleanup,'process_exit_confirmed');
});
test('supervisor preserves metadata-only readiness result and handles pre-cancel',async t=>{
  const {path}=await marker(t);await writeFile(path,'9222\n'+browserPath+'\n',{mode:0o600});
  const result=await runSupervisedProbe({marker:path});assert.equal(result.status,'permission_required');assert.equal(result.cleanup,'process_exit_confirmed');
  const controller=new AbortController();controller.abort();
  assert.equal((await runSupervisedProbe({marker:path},{signal:controller.signal})).cleanup,'not_started');
});
