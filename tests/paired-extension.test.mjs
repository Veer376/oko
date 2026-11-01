import test from 'node:test';
import assert from 'node:assert/strict';
import {ExtensionExecutor} from '../browser-extension/executor.js';
const PROFILE='00000000-0000-4000-8000-000000000001',A='00000000-0000-4000-8000-000000000002',B='00000000-0000-4000-8000-000000000003',E='00000000-0000-4000-8000-000000000004',F='00000000-0000-4000-8000-000000000005';
class Event {listeners=new Set();addListener(f){this.listeners.add(f);}removeListener(f){this.listeners.delete(f);}emit(...args){for(const f of this.listeners)f(...args);}}
function fixture(){
 let selected=11,focused=true,hook;const calls=[],events=[];const attached=new Set(),cdpOpeners=new Map();
 const tabs=[{id:11,windowId:1,url:'https://fixture.test/same',title:'Same',active:true},{id:12,windowId:1,url:'https://fixture.test/same',title:'Same',active:false},{id:13,windowId:2,url:'https://fixture.test/other',title:'Other',active:true},{id:14,windowId:1,url:'chrome://settings',title:'Protected',active:false},{id:15,windowId:3,url:'https://private.test',incognito:true,active:true}];
 const chrome={tabs:{onActivated:new Event(),onRemoved:new Event(),onReplaced:new Event(),async query(q){calls.push({method:'tabs.query',args:q});await hook?.('tabs.query',q);return q.active?tabs.filter(t=>t.id===selected):tabs.map(t=>({...t}));},async get(id){calls.push({method:'tabs.get',args:id});await hook?.('tabs.get',id);const tab=tabs.find(t=>t.id===id);if(!tab)throw Error('not found');return {...tab};},async create(o){calls.push({method:'tabs.create',args:o});const tab={id:20,windowId:1,title:'Created',active:false,...o};tabs.push(tab);return tab;},async remove(id){calls.push({method:'tabs.remove',args:id});tabs.splice(tabs.findIndex(t=>t.id===id),1);}},windows:{onFocusChanged:new Event(),async getAll(){calls.push({method:'windows.getAll'});return[{id:1,type:'normal',focused},{id:2,type:'normal',focused:false},{id:3,type:'normal',incognito:true}];},async getLastFocused(){return{id:1,type:'normal',focused};}},debugger:{onEvent:new Event(),onDetach:new Event(),async getTargets(){calls.push({method:'debugger.getTargets'});await hook?.('debugger.getTargets');return tabs.map(tab=>({id:'target-'+tab.id,tabId:tab.id,type:'page'}));},async attach(target,version){calls.push({method:'debugger.attach',args:target});await hook?.('debugger.attach',target);if(attached.has(target.tabId))throw Error('Already attached');attached.add(target.tabId);},async sendCommand(target,method,params){calls.push({method,args:{target,params}});await hook?.(method,{target,params});return method==='Target.getTargets'?{targetInfos:tabs.map(tab=>({targetId:'target-'+tab.id,type:'page',...(cdpOpeners.has(tab.id)?{openerId:cdpOpeners.get(tab.id)}:{})}))}:method==='Target.getTargetInfo'?{targetInfo:{targetId:'target-'+target.tabId,type:'page',title:'Same',url:'https://fixture.test/same'}}:{};},async detach(target){calls.push({method:'debugger.detach',args:target});await hook?.('debugger.detach',target);attached.delete(target.tabId);}}};
 const windows=[{id:1,type:'normal'},{id:2,type:'normal'},{id:3,type:'normal',incognito:true}];
 chrome.windows.getAll=async options=>{calls.push({method:'windows.getAll',args:options});return windows.map(window=>({...window,focused:window.id===tabs.find(t=>t.id===selected)?.windowId&&focused}));};
 chrome.windows.getLastFocused=async options=>({...windows.find(window=>window.id===tabs.find(t=>t.id===selected)?.windowId),focused});
 const executor=new ExtensionExecutor(chrome,PROFILE,{makeUUID:()=>F,now:()=>1000});executor.register(A,v=>events.push({connection:A,value:v}));executor.register(B,v=>events.push({connection:B,value:v}));
 let sequence=0;const call=(method,params=[],epoch=E,connection=A)=>executor.dispatch(connection,{id:++sequence,method,params,epoch});
 return{executor,chrome,tabs,windows,calls,events,attached,cdpOpeners,call,setSelected(id){selected=id;},setFocused(v){focused=v;},intercept(f){hook=f;}};
}
function gate(){let release,entered;const held=new Promise(r=>release=r),start=new Promise(r=>entered=r);return{held,start,release,entered};}
async function active(f){await f.call('companion.activate',[E]);return f;}
async function acquired(f,id=11){await active(f);return f.call('companion.acquire',[{tabId:id}]);}

test('inventory advertises normal web tabs without attaching or regrouping',async()=>{
 const f=fixture(),inventory=await f.call('companion.inventory');assert.deepEqual(inventory.tabs.map(t=>t.id),[11,12,13]);assert.equal(inventory.selectionSource,'focused');assert.equal(inventory.lastFocusedWindowId,1);assert.equal(inventory.profileId,PROFILE);assert.equal(f.attached.size,0);assert.ok(!f.calls.some(c=>c.method.startsWith('debugger.')||c.method==='tabs.create'));
});
test('current acquisition uses exact active-tab identity while duplicate URLs remain distinct',async()=>{
 const f=await active(fixture());f.setSelected(12);f.setFocused(false);const result=await f.call('companion.acquire',[{current:true}]);assert.equal(result.tab.id,12);assert.equal(result.targetInfo.targetId,'target-12');assert.equal(result.selection.source,'last_focused');assert.ok(f.calls.some(c=>c.method==='tabs.query'&&c.args.active===true&&c.args.lastFocusedWindow===true));assert.deepEqual([...f.attached],[12]);assert.equal(f.calls.filter(c=>c.method==='tabs.create').length,0);
});
test('selection changes do not redirect an acquired tab or its input',async()=>{
 const f=fixture();await acquired(f,11);f.setSelected(12);await f.call('chrome.debugger.sendCommand',[{tabId:11},'Input.insertText',{text:'fixture'}]);assert.equal(f.calls.at(-1).args.target.tabId,11);assert.ok(!f.attached.has(12));
});
test('only one controller owns input while other clients may read inventory',async()=>{
 const f=await active(fixture());await assert.rejects(f.call('companion.activate',[F],F,B),/competing_controller/);assert.equal((await f.call('companion.inventory',[],F,B)).tabs.length,3);await assert.rejects(f.call('companion.acquire',[{tabId:11}],F,B),/not_controller/);await assert.rejects(f.call('companion.retire',[E],E,B),/not_controller/);assert.equal(f.attached.size,0);
});
test('ended epochs cannot reactivate; confirmed retirement admits a new owner',async()=>{
 const f=fixture();await acquired(f);assert.deepEqual(await f.call('companion.retire',[E]),{cleanup:'confirmed'});assert.equal(f.attached.size,0);assert.deepEqual(await f.call('companion.retire',[E]),{cleanup:'confirmed'});await assert.rejects(f.call('companion.activate',[E]),/execution_retired/);assert.deepEqual(await f.call('companion.activate',[F],F,B),{active:true});
});
test('Stop during pending attach waits and detaches the late target before acknowledgement',async()=>{
 const f=await active(fixture()),g=gate();f.intercept(async method=>{if(method==='debugger.attach'){g.entered();await g.held;}});const pending=f.call('companion.acquire',[{tabId:11}]);await g.start;let acknowledged=false;const stop=f.call('companion.retire',[E]).then(v=>{acknowledged=true;return v;});await new Promise(r=>setImmediate(r));assert.equal(acknowledged,false);await assert.rejects(f.call('companion.acquire',[{tabId:12}]),/execution_retired/);g.release();await assert.rejects(pending,/execution_retired/);await stop;assert.equal(acknowledged,true);assert.equal(f.attached.size,0);assert.equal(f.calls.filter(c=>c.method==='Target.getTargetInfo').length,0);
});
test('Stop during admitted CDP drains it, blocks follow-on input and releases held keys',async()=>{
 const f=fixture();await acquired(f);const g=gate();f.intercept(async method=>{if(method==='Input.dispatchKeyEvent'){g.entered();await g.held;}});const pending=f.call('chrome.debugger.sendCommand',[{tabId:11},'Input.dispatchKeyEvent',{type:'keyDown',key:'Shift',code:'ShiftLeft',modifiers:8}]);await g.start;const stop=f.call('companion.retire',[E]);await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:11},'Input.insertText',{text:'late'}]),/execution_retired/);g.release();await assert.rejects(pending,/execution_retired/);await stop;const keys=f.calls.filter(c=>c.method==='Input.dispatchKeyEvent');assert.deepEqual(keys.map(c=>c.args.params.type),['keyDown','keyUp']);assert.equal(keys[1].args.params.modifiers,0);assert.equal(f.attached.size,0);
});
test('focus emulation is restored in cleanup before debugger detach',async()=>{
 const f=fixture();await acquired(f);await f.call('chrome.debugger.sendCommand',[{tabId:11},'Emulation.setFocusEmulationEnabled',{enabled:true}]);await f.call('companion.retire',[E]);const actions=f.calls.filter(c=>['Emulation.setFocusEmulationEnabled','debugger.detach'].includes(c.method));assert.deepEqual(actions.map(c=>c.method),['Emulation.setFocusEmulationEnabled','Emulation.setFocusEmulationEnabled','debugger.detach']);assert.equal(actions[1].args.params.enabled,false);
});
test('failed cleanup keeps ownership fenced and retries the same owner only',async()=>{
 const f=fixture();await acquired(f);let refuse=true;f.intercept(async method=>{if(method==='debugger.detach'&&refuse)throw Error('detach failed');});await assert.rejects(f.call('companion.retire',[E]),/cleanup_unconfirmed/);await assert.rejects(f.call('companion.activate',[F],F,B),/cleanup_unconfirmed/);assert.ok(f.attached.has(11));refuse=false;assert.deepEqual(await f.call('companion.retire',[E]),{cleanup:'confirmed'});assert.equal(f.attached.size,0);
});
test('foreign debugger attachment failure never detaches the other debugger',async()=>{
 const f=await active(fixture());f.attached.add(11);await assert.rejects(f.call('companion.acquire',[{tabId:11}]),/debugger_unavailable/);await f.call('companion.retire',[E]);assert.ok(f.attached.has(11));assert.equal(f.calls.filter(c=>c.method==='debugger.detach').length,0);
});
test('raw commands cannot reach unacquired tabs or invented child sessions',async()=>{
 const f=fixture();await acquired(f);await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:12},'Runtime.evaluate',{expression:'1'}]),/foreign_target/);await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:11,sessionId:'invented'},'Runtime.evaluate',{expression:'1'}]),/foreign_target/);await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:11},'Target.createTarget',{url:'https://fixture.test'}]),/invalid_debugger_command/);assert.equal(f.calls.filter(c=>c.method==='Runtime.evaluate').length,0);
});
test('only debugger-announced child sessions inherit the exact acquired parent',async()=>{
 const f=fixture();await acquired(f);f.chrome.debugger.onEvent.emit({tabId:12},'Target.attachedToTarget',{sessionId:'foreign'});assert.equal(f.events.length,0);f.chrome.debugger.onEvent.emit({tabId:11},'Target.attachedToTarget',{sessionId:'child'});await f.call('chrome.debugger.sendCommand',[{tabId:11,sessionId:'child'},'Runtime.evaluate',{expression:'1'}]);assert.deepEqual(f.calls.at(-1).args.target,{tabId:11,sessionId:'child'});f.chrome.debugger.onEvent.emit({tabId:11},'Target.detachedFromTarget',{sessionId:'child'});await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:11,sessionId:'child'},'Runtime.evaluate',{expression:'1'}]),/foreign_target/);
});
test('external debugger detach invalidates ownership with no automatic reattach',async()=>{
 const f=fixture();await acquired(f);f.chrome.debugger.onDetach.emit({tabId:11},'canceled_by_user');await new Promise(r=>setImmediate(r));await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:11},'Input.insertText',{text:'late'}]),/foreign_target/);assert.equal(f.calls.filter(c=>c.method==='debugger.attach').length,1);assert.equal(f.events[0].value.method,'chrome.debugger.onDetach');
});
test('protected and incognito tabs refuse before debugger attachment',async()=>{
 const f=await active(fixture());for(const tabId of [14,15])await assert.rejects(f.call('companion.acquire',[{tabId}]),/target_unavailable/);assert.equal(f.calls.filter(c=>c.method==='debugger.attach').length,0);
});
test('created tabs are explicit and borrowed tabs cannot be closed by a raw request',async()=>{
 const f=fixture();await acquired(f);await assert.rejects(f.call('companion.close',[{tabId:11}]),/borrowed_tab_close_requires_intent/);const result=await f.call('companion.create',[{url:'https://fixture.test/new'}]);assert.equal(result.tab.id,20);assert.equal(f.calls.find(c=>c.method==='tabs.create').args.active,false);assert.deepEqual(await f.call('companion.close',[{tabId:20}]),{closed:true});
});
test('disconnect fences pending work, drains and detaches without closing physical tabs',async()=>{
 const f=fixture();await acquired(f);await f.executor.disconnect(A);assert.equal(f.attached.size,0);assert.equal(f.calls.filter(c=>c.method==='tabs.remove').length,0);await assert.rejects(f.call('companion.inventory'),/connection_closed/);
});

test('duplicate request IDs refuse rather than replay native input',async()=>{
 const f=fixture();await acquired(f);const message={id:100,method:'chrome.debugger.sendCommand',params:[{tabId:11},'Input.insertText',{text:'once'}],epoch:E};await f.executor.dispatch(A,message);await assert.rejects(f.executor.dispatch(A,message),/duplicate_request/);assert.equal(f.calls.filter(c=>c.method==='Input.insertText').length,1);
});
test('an uncertain key-down failure retains release cleanup responsibility',async()=>{
 const f=fixture();await acquired(f);f.intercept(async(method,args)=>{if(method==='Input.dispatchKeyEvent'&&args.params.type==='keyDown')throw Error('lost response');});await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:11},'Input.dispatchKeyEvent',{type:'keyDown',key:'Control',code:'ControlLeft'}]),/lost response/);await f.call('companion.retire',[E]);assert.deepEqual(f.calls.filter(c=>c.method==='Input.dispatchKeyEvent').map(c=>c.args.params.type),['keyDown','keyUp']);assert.equal(f.attached.size,0);
});
test('retiring owner may perform only exact focus restoration while drain is pending',async()=>{
 const f=fixture();await acquired(f);await f.call('chrome.debugger.sendCommand',[{tabId:11},'Emulation.setFocusEmulationEnabled',{enabled:true}]);const g=gate();f.intercept(async method=>{if(method==='Runtime.evaluate'){g.entered();await g.held;}});const pending=f.call('chrome.debugger.sendCommand',[{tabId:11},'Runtime.evaluate',{expression:'1'}]);await g.start;const stop=f.call('companion.retire',[E]);await f.call('chrome.debugger.sendCommand',[{tabId:11},'Emulation.setFocusEmulationEnabled',{enabled:false}]);await assert.rejects(f.call('chrome.debugger.sendCommand',[{tabId:11},'Emulation.setFocusEmulationEnabled',{enabled:true}]),/execution_retired/);g.release();await assert.rejects(pending,/execution_retired/);await stop;assert.equal(f.attached.size,0);
});

test('MV3 background registers message/alarm handlers before asynchronous storage initialization',async()=>{
 const fs=await import('node:fs/promises'),path=await import('node:path'),os=await import('node:os');
 const source=await fs.readFile(new URL('../browser-extension/background.js',import.meta.url),'utf8');
 // Parse using the same runtime parser after converting the outer module body
 // into a synchronous function: any top-level await becomes a syntax error.
 assert.doesNotThrow(()=>new Function(source.replace(/^import .*;\n/m,'')));
 const f=fixture(),hold=gate(),runtimeMessages=new Event(),alarms=new Event();let storageSet=false,hello;
 const api={...f.chrome,permissions:{async contains(){return false;}},storage:{local:{async get(){await hold.held;return{profileId:PROFILE,enabled:false};},async set(){storageSet=true;}}},runtime:{id:'a'.repeat(32),onMessage:runtimeMessages,connectNative(){return{onMessage:new Event(),onDisconnect:new Event(),postMessage(m){hello=m;}};}},alarms:{onAlarm:alarms,async create(){}}};
 const previous=globalThis.chrome;globalThis.chrome=api;
 try{
  await import(new URL('../browser-extension/background.js?registration-test',import.meta.url));
  assert.equal(runtimeMessages.listeners.size,1);assert.equal(alarms.listeners.size,1);
  const handler=[...runtimeMessages.listeners][0];let reply;
  assert.equal(handler({action:'status'},{id:api.runtime.id,url:'chrome-extension://'+api.runtime.id+'/popup.html'},value=>reply=value),true);
  assert.equal(reply,undefined);hold.release();await new Promise(r=>setImmediate(r));assert.equal(reply.status,'not_paired');
  const pair=await new Promise(resolve=>handler({action:'pair'},{id:api.runtime.id,url:'chrome-extension://'+api.runtime.id+'/popup.html'},resolve));assert.equal(pair.status,'pairing_requested');assert.equal(storageSet,true);assert.equal(hello.type,'pair');
  let rejected;assert.equal(handler({action:'pair'},{id:api.runtime.id,url:'https://untrusted.test'},v=>rejected=v),false);assert.equal(rejected.status,'invalid_sender');
 }finally{globalThis.chrome=previous;}
});

test('created-tab acquisition waits for its committed URL without a second create or internal-page attach',async()=>{
 const f=await active(fixture());const create=f.chrome.tabs.create;f.chrome.tabs.create=async options=>{const tab=await create(options);tab.pendingUrl=tab.url;tab.url='chrome://newtab/';return tab;};let reads=0;
 f.intercept(async(method,id)=>{if(method==='tabs.get'&&id===20){reads++;const tab=f.tabs.find(t=>t.id===20);if(reads===3){tab.url='https://fixture.test/new';delete tab.pendingUrl;}}});
 const result=await f.call('companion.create',[{url:'https://fixture.test/new'}]);assert.equal(result.tab.id,20);assert.equal(result.tab.url,'https://fixture.test/new');assert.ok(reads>=3);assert.equal(f.calls.filter(c=>c.method==='tabs.create').length,1);assert.deepEqual(f.calls.filter(c=>c.method==='debugger.attach').map(c=>c.args.tabId),[20]);
});
test('a created tab closed during URL readiness returns its identity and never attaches a replacement',async()=>{
 const f=await active(fixture());const create=f.chrome.tabs.create;f.chrome.tabs.create=async options=>{const tab=await create(options);tab.pendingUrl=tab.url;tab.url='chrome://newtab/';return tab;};f.intercept(async(method,id)=>{if(method==='tabs.get'&&id===20)f.tabs.splice(f.tabs.findIndex(t=>t.id===20),1);});
 await assert.rejects(f.call('companion.create',[{url:'https://fixture.test/new'}]),error=>error.code==='created_tab_unavailable'&&error.createdTabId===20);assert.equal(f.calls.filter(c=>c.method==='debugger.attach').length,0);assert.equal(f.calls.filter(c=>c.method==='tabs.create').length,1);assert.equal(f.executor.owner.createdTabs.has(20),true);
});
test('Stop during created-tab readiness blocks attachment and keeps the original created tab intact',async()=>{
 const f=await active(fixture()),g=gate();const create=f.chrome.tabs.create;f.chrome.tabs.create=async options=>{const tab=await create(options);tab.pendingUrl=tab.url;tab.url='chrome://newtab/';return tab;};f.intercept(async(method,id)=>{if(method==='tabs.get'&&id===20){g.entered();await g.held;}});
 const pending=f.call('companion.create',[{url:'https://fixture.test/new'}]);await g.start;const stop=f.call('companion.retire',[E]);g.release();await assert.rejects(pending,error=>error.code==='execution_retired'&&error.createdTabId===20);await stop;assert.equal(f.calls.filter(c=>c.method==='debugger.attach').length,0);assert.equal(f.calls.filter(c=>c.method==='tabs.remove').length,0);assert.ok(f.tabs.some(t=>t.id===20));assert.equal(f.calls.filter(c=>c.method==='tabs.create').length,1);
});
test('created-tab readiness has a bounded deadline and does not attach a pending URL',async()=>{
 const f=fixture();let elapsed=0;f.executor.monotonic=()=>elapsed;f.executor.pause=async ms=>{elapsed+=ms;};const create=f.chrome.tabs.create;f.chrome.tabs.create=async options=>{const tab=await create(options);tab.pendingUrl=tab.url;tab.url='about:blank';return tab;};await active(f);
 await assert.rejects(f.call('companion.create',[{url:'https://fixture.test/new'}]),error=>error.code==='created_tab_not_ready'&&error.createdTabId===20);assert.equal(elapsed,4000);assert.equal(f.calls.filter(c=>c.method==='debugger.attach').length,0);assert.equal(f.calls.filter(c=>c.method==='tabs.create').length,1);
});

test('same-owner recovery preserves creation provenance without granting it to later controllers',async()=>{
 const f=fixture();let elapsed=0;f.executor.monotonic=()=>elapsed;f.executor.pause=async ms=>{elapsed+=ms;};const create=f.chrome.tabs.create;f.chrome.tabs.create=async options=>{const tab=await create(options);tab.pendingUrl=tab.url;tab.url='chrome://newtab/';return tab;};await active(f);
 await assert.rejects(f.call('companion.create',[{url:'https://fixture.test/new'}]),/created_tab_not_ready/);const physical=f.tabs.find(t=>t.id===20);physical.url='https://fixture.test/new';delete physical.pendingUrl;
 const recovered=await f.call('companion.acquire',[{tabId:20}]);assert.equal(recovered.created,true);assert.deepEqual(await f.call('companion.close',[{tabId:20}]),{closed:true});
 f.chrome.tabs.create=async options=>{const tab={id:21,windowId:1,title:'Second',...options};f.tabs.push(tab);return tab;};
 const second=await f.call('companion.create',[{url:'about:blank'}]);assert.equal(second.created,true);await f.call('companion.retire',[E]);await f.call('companion.activate',[F],F,B);const borrowed=await f.call('companion.acquire',[{tabId:second.tab.id}],F,B);assert.equal(borrowed.created,false);await assert.rejects(f.call('companion.close',[{tabId:borrowed.tab.id}],F,B),/borrowed_tab_close_requires_intent/);
});

test('Stop dismisses its exact dialog before waiting for blocked mouse release', {timeout:1000}, async()=>{
 const f=fixture();await acquired(f);const g=gate();
 f.intercept(async(method,args)=>{
  if(method==='Input.dispatchMouseEvent'&&args.params.type==='mouseReleased'){f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogOpening',{type:'prompt',message:'fixture'});g.entered();await g.held;}
  if(method==='Page.handleJavaScriptDialog'){assert.deepEqual(args.target,{tabId:11});assert.deepEqual(args.params,{accept:false});f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogClosed',{});g.release();}
 });
 const pending=f.call('chrome.debugger.sendCommand',[{tabId:11},'Input.dispatchMouseEvent',{type:'mouseReleased',button:'left',x:1,y:1}]);await g.start;
 const rejected=assert.rejects(pending,/execution_retired/);await f.call('companion.retire',[E]);await rejected;
 assert.equal(f.attached.size,0);assert.equal(f.calls.filter(c=>c.method==='Page.handleJavaScriptDialog').length,1);
 const methods=f.calls.map(c=>c.method);assert.ok(methods.indexOf('Page.handleJavaScriptDialog')<methods.indexOf('debugger.detach'));
});
test('a dialog opening after Stop wakes the command drain and is dismissed only on its announced child session', {timeout:1000}, async()=>{
 const f=fixture();await acquired(f);f.chrome.debugger.onEvent.emit({tabId:11},'Target.attachedToTarget',{sessionId:'child'});const g=gate();
 f.intercept(async(method,args)=>{if(method==='Runtime.evaluate'){g.entered();await g.held;}if(method==='Page.handleJavaScriptDialog'){assert.deepEqual(args.target,{tabId:11,sessionId:'child'});g.release();}});
 const pending=f.call('chrome.debugger.sendCommand',[{tabId:11,sessionId:'child'},'Runtime.evaluate',{expression:'fixture'}]);await g.start;const rejected=assert.rejects(pending,/execution_retired/);
 const stop=f.call('companion.retire',[E]);await new Promise(r=>setImmediate(r));
 f.chrome.debugger.onEvent.emit({tabId:12},'Page.javascriptDialogOpening',{});f.chrome.debugger.onEvent.emit({tabId:11,sessionId:'invented'},'Page.javascriptDialogOpening',{});
 assert.equal(f.calls.filter(c=>c.method==='Page.handleJavaScriptDialog').length,0);
 f.chrome.debugger.onEvent.emit({tabId:11,sessionId:'child'},'Page.javascriptDialogOpening',{});await stop;await rejected;
 assert.equal(f.calls.filter(c=>c.method==='Page.handleJavaScriptDialog').length,1);assert.equal(f.attached.size,0);
});
test('dialog dismissal failure keeps the owner fenced and allows exact cleanup retry without replaying input', {timeout:1000}, async()=>{
 const f=fixture();await acquired(f);const g=gate();let refuse=true;
 f.intercept(async(method)=>{if(method==='Runtime.evaluate'){g.entered();await g.held;}if(method==='Page.handleJavaScriptDialog'){if(refuse)throw Error('refused');g.release();}});
 const pending=f.call('chrome.debugger.sendCommand',[{tabId:11},'Runtime.evaluate',{expression:'fixture'}]);await g.start;const rejected=assert.rejects(pending,/execution_retired/);f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogOpening',{});
 await assert.rejects(f.call('companion.retire',[E]),/cleanup_unconfirmed/);await assert.rejects(f.call('companion.activate',[F],F,B),/cleanup_unconfirmed/);assert.ok(f.attached.has(11));
 refuse=false;assert.deepEqual(await f.call('companion.retire',[E]),{cleanup:'confirmed'});await rejected;
 assert.equal(f.calls.filter(c=>c.method==='Runtime.evaluate').length,1);assert.equal(f.calls.filter(c=>c.method==='Page.handleJavaScriptDialog').length,2);assert.equal(f.attached.size,0);
});
test('normal sessions retain dialogs without auto-dismiss and a closed dialog is not handled again',async()=>{
 const f=fixture();await acquired(f);f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogOpening',{});await new Promise(r=>setImmediate(r));assert.equal(f.calls.filter(c=>c.method==='Page.handleJavaScriptDialog').length,0);
 f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogClosed',{});await f.call('companion.retire',[E]);assert.equal(f.calls.filter(c=>c.method==='Page.handleJavaScriptDialog').length,0);
});
test('a dialog during held-key release is dismissed before cleanup can finish', {timeout:1000}, async()=>{
 const f=fixture();await acquired(f);await f.call('chrome.debugger.sendCommand',[{tabId:11},'Input.dispatchKeyEvent',{type:'keyDown',key:'Enter',code:'Enter'}]);const g=gate();
 f.intercept(async(method,args)=>{if(method==='Input.dispatchKeyEvent'&&args.params.type==='keyUp'){f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogOpening',{});g.entered();await g.held;}if(method==='Page.handleJavaScriptDialog')g.release();});
 await f.call('companion.retire',[E]);assert.equal(f.attached.size,0);assert.equal(f.calls.filter(c=>c.method==='Page.handleJavaScriptDialog').length,1);assert.deepEqual(f.calls.filter(c=>c.method==='Input.dispatchKeyEvent').map(c=>c.args.params.type),['keyDown','keyUp']);
});
test('independent dialog-closed evidence permits cleanup despite a raced dismissal error',async()=>{
 const f=fixture();await acquired(f);f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogOpening',{});
 f.intercept(async method=>{if(method==='Page.handleJavaScriptDialog'){f.chrome.debugger.onEvent.emit({tabId:11},'Page.javascriptDialogClosed',{});throw Error('already closed');}});
 assert.deepEqual(await f.call('companion.retire',[E]),{cleanup:'confirmed'});assert.equal(f.attached.size,0);
});

test('inventory preserves only positive Chrome opener identities without attaching related tabs',async()=>{
 const f=fixture();f.tabs.find(t=>t.id===12).openerTabId=11;f.tabs.find(t=>t.id===13).openerTabId=-1;
 const inventory=await f.call('companion.inventory');assert.equal(inventory.tabs.find(t=>t.id===12).openerTabId,11);assert.ok(!('openerTabId' in inventory.tabs.find(t=>t.id===13)));assert.equal(f.attached.size,0);assert.equal(f.calls.filter(c=>c.method==='tabs.create').length,0);
});

test('related tabs use CDP opener targets instead of the tab-strip opener ID',async()=>{
 const f=fixture();f.tabs.find(tab=>tab.id===12).openerTabId=13;f.tabs.find(tab=>tab.id===13).openerTabId=11;f.cdpOpeners.set(12,'target-11');f.cdpOpeners.set(13,'target-99');await acquired(f);const related=await f.call('companion.relatedTabs',[{tabId:11}]);
 assert.equal(related.parent.targetId,'target-11');assert.deepEqual(related.tabs,[{tabId:12,targetId:'target-12',openerTargetId:'target-11'}]);assert.equal(related.profileId,PROFILE);assert.deepEqual([...f.attached],[11]);assert.equal(f.calls.filter(c=>c.method==='debugger.attach').length,1);assert.equal(f.executor.owner.createdTabs.size,0);
});
test('related tab metadata maps only eligible exact Chrome target IDs without URL matching',async()=>{
 const f=fixture();for(const id of [12,14,15])f.cdpOpeners.set(id,'target-11');await acquired(f);f.chrome.debugger.getTargets=async()=>[{id:'target-11',tabId:11,type:'page'},{id:'different-target',tabId:12,type:'page'},{id:'target-14',tabId:14,type:'page'},{id:'target-15',tabId:15,type:'page'}];
 assert.deepEqual((await f.call('companion.relatedTabs',[{tabId:11}])).tabs,[]);assert.deepEqual([...f.attached],[11]);
});
test('related discovery refuses missing parent mapping, unavailable APIs and unacquired parents',async()=>{
 const f=fixture();await acquired(f);await assert.rejects(f.call('companion.relatedTabs',[{tabId:12}]),/foreign_target/);
 const getTargets=f.chrome.debugger.getTargets;f.chrome.debugger.getTargets=async()=>[];await assert.rejects(f.call('companion.relatedTabs',[{tabId:11}]),/mapping_unverified/);f.chrome.debugger.getTargets=getTargets;
 f.intercept(async method=>{if(method==='Target.getTargets')throw Error('method refused');});await assert.rejects(f.call('companion.relatedTabs',[{tabId:11}]),/related_tabs_unavailable/);assert.equal(f.calls.filter(c=>c.method==='debugger.attach').length,1);
});
test('Stop during related metadata retrieval fences its result without attaching children',async()=>{
 const f=fixture(),g=gate();await acquired(f);f.intercept(async method=>{if(method==='Target.getTargets'){g.entered();await g.held;}});
 const pending=f.call('companion.relatedTabs',[{tabId:11}]);const rejected=assert.rejects(pending,/execution_retired/);await g.start;const stop=f.call('companion.retire',[E]);g.release();await rejected;await stop;assert.equal(f.calls.filter(c=>c.method==='debugger.getTargets').length,0);assert.equal(f.attached.size,0);
});
test('related tabs can originate from a debugger-announced iframe target and expire on detach',async()=>{
 const f=fixture();await acquired(f);f.cdpOpeners.set(12,'frame-target');f.chrome.debugger.onEvent.emit({tabId:11},'Target.attachedToTarget',{sessionId:'child',targetInfo:{type:'iframe',targetId:'frame-target'}});
 assert.equal((await f.call('companion.relatedTabs',[{tabId:11}])).tabs[0].tabId,12);f.chrome.debugger.onEvent.emit({tabId:11},'Target.detachedFromTarget',{sessionId:'child'});assert.deepEqual((await f.call('companion.relatedTabs',[{tabId:11}])).tabs,[]);
});

test('current acquisition selects the focused ordinary web popup without falling back to a normal window',async()=>{
 const f=fixture();f.windows.push({id:4,type:'popup'});f.tabs.push({id:16,windowId:4,url:'https://fixture.test/popup',title:'Web popup',active:true});f.setSelected(16);
 const inventory=await f.call('companion.inventory');assert.ok(inventory.tabs.some(tab=>tab.id===16));assert.equal(inventory.lastFocusedWindowId,4);assert.equal(inventory.selectionSource,'focused');
 await active(f);const acquired=await f.call('companion.acquire',[{current:true}]);assert.equal(acquired.tab.id,16);assert.equal(acquired.tab.windowId,4);assert.deepEqual([...f.attached],[16]);assert.deepEqual(f.calls.find(call=>call.method==='windows.getAll').args.windowTypes,['normal','popup']);
});
test('related CDP popup proof includes eligible popup windows without acquiring them',async()=>{
 const f=fixture();f.windows.push({id:4,type:'popup'});f.tabs.push({id:16,windowId:4,url:'https://fixture.test/popup',title:'Web popup',active:true,openerTabId:99});f.cdpOpeners.set(16,'target-11');await acquired(f);
 assert.deepEqual((await f.call('companion.relatedTabs',[{tabId:11}])).tabs,[{tabId:16,targetId:'target-16',openerTargetId:'target-11'}]);assert.deepEqual([...f.attached],[11]);
});
test('unsupported app, panel, devtools and incognito popup windows never become eligible targets',async()=>{
 const f=await active(fixture());for(const [offset,type,incognito] of [[0,'app',false],[1,'panel',false],[2,'devtools',false],[3,'popup',true]]){const id=16+offset,windowId=4+offset;f.windows.push({id:windowId,type,incognito});f.tabs.push({id,windowId,url:'https://fixture.test/unsupported',active:true,incognito});f.setSelected(id);
  await assert.rejects(f.call('companion.acquire',[{current:true}]),/current_tab_unavailable/);await assert.rejects(f.call('companion.acquire',[{tabId:id}]),/target_unavailable/);assert.ok(!(await f.call('companion.inventory')).tabs.some(tab=>tab.id===id));
 }assert.equal(f.attached.size,0);
});

test('optional navigation events identify popup source without tab-strip or global CDP lookup',async()=>{
 const f=fixture(),navigation=new Event();f.chrome.webNavigation={onCreatedNavigationTarget:navigation};f.chrome.permissions={contains:async()=>true};
 const executor=new ExtensionExecutor(f.chrome,PROFILE,{makeUUID:()=>F,navigationGranted:true});executor.register(A,()=>{});let id=0;
 const call=(method,params=[])=>executor.dispatch(A,{id:++id,method,params,epoch:E});await call('companion.activate',[E]);await call('companion.acquire',[{tabId:11}]);
 f.tabs.find(t=>t.id===12).openerTabId=99;navigation.emit({tabId:12,sourceTabId:11,sourceFrameId:3});
 const before=f.calls.length,result=await call('companion.relatedTabs',[{tabId:11}]);assert.equal(result.provenance,'chrome-navigation-target');assert.equal(result.scope,'observed-tracking-lifetime');assert.deepEqual(result.tabs,[{tabId:12,sourceTabId:11,sourceFrameId:3}]);assert.ok(!f.calls.slice(before).some(c=>['Target.getTargets','debugger.getTargets','debugger.attach'].includes(c.method)));
 f.chrome.tabs.onRemoved.emit(12);assert.deepEqual((await call('companion.relatedTabs',[{tabId:11}])).tabs,[]);await call('companion.retire',[E]);
});
test('popup tracking does not invent history and revoked permission refuses cached relationships',async()=>{
 const f=fixture(),navigation=new Event();let allowed=true;f.chrome.webNavigation={onCreatedNavigationTarget:navigation};f.chrome.permissions={contains:async()=>allowed};
 const executor=new ExtensionExecutor(f.chrome,PROFILE,{makeUUID:()=>F,navigationGranted:true});executor.register(A,()=>{});let id=0;const call=(method,params=[])=>executor.dispatch(A,{id:++id,method,params,epoch:E});await call('companion.activate',[E]);await call('companion.acquire',[{tabId:11}]);
 assert.deepEqual((await call('companion.relatedTabs',[{tabId:11}])).tabs,[]);navigation.emit({tabId:12,sourceTabId:11,sourceFrameId:0});allowed=false;await assert.rejects(call('companion.relatedTabs',[{tabId:11}]),/related_tabs_unavailable/);assert.equal(executor.popupRelations.size,0);await call('companion.retire',[E]);
});
test('bounded navigation history refuses incomplete popup results after overflow',async()=>{
 const f=fixture(),navigation=new Event();f.chrome.webNavigation={onCreatedNavigationTarget:navigation};const executor=new ExtensionExecutor(f.chrome,PROFILE,{makeUUID:()=>F,navigationGranted:true});executor.register(A,()=>{});let id=0;const call=(method,params=[])=>executor.dispatch(A,{id:++id,method,params,epoch:E});await call('companion.activate',[E]);await call('companion.acquire',[{tabId:11}]);
 for(let n=100;n<4197;n++)navigation.emit({tabId:n,sourceTabId:11,sourceFrameId:0});assert.equal(executor.popupRelations.size,4096);await assert.rejects(call('companion.relatedTabs',[{tabId:11}]),/related_tabs_limit/);await call('companion.retire',[E]);
});

test('background tracks a grant made while running without relying on the popup to reload it',async()=>{
 const f=fixture(),runtimeMessages=new Event(),alarms=new Event(),added=new Event(),removed=new Event(),navigation=new Event();let granted=false;
 const api={...f.chrome,webNavigation:{onCreatedNavigationTarget:navigation},permissions:{onAdded:added,onRemoved:removed,async contains(){return granted;}},storage:{local:{async get(){return{profileId:PROFILE,enabled:false};},async set(){}}},runtime:{id:'a'.repeat(32),onMessage:runtimeMessages},alarms:{onAlarm:alarms,async create(){}}};
 const previous=globalThis.chrome;globalThis.chrome=api;
 try{await import(new URL('../browser-extension/background.js?permission-lifecycle-test',import.meta.url));await new Promise(r=>setImmediate(r));assert.equal(navigation.listeners.size,0);assert.equal(added.listeners.size,1);
  granted=true;added.emit({permissions:['webNavigation']});await new Promise(r=>setImmediate(r));assert.equal(navigation.listeners.size,1);
  added.emit({permissions:['webNavigation']});await new Promise(r=>setImmediate(r));assert.equal(navigation.listeners.size,1);
  granted=false;removed.emit({permissions:['webNavigation']});await new Promise(r=>setImmediate(r));assert.equal(navigation.listeners.size,0);
  added.emit({permissions:['webNavigation']});await new Promise(r=>setImmediate(r));assert.equal(navigation.listeners.size,0,'Late added notification cannot override the authoritative removed grant');
 }finally{globalThis.chrome=previous;}
});
