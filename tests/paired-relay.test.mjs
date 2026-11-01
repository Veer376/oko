import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {mkdtemp,writeFile,readFile,readdir,chmod,symlink,rm} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import WebSocket from 'ws';
import {PairedRelay} from '../dist/paired-relay.js';
import {ExtensionExecutor} from '../browser-extension/executor.js';
const extensionId='abcdefghijklmnopabcdefghijklmnop',profileId=randomUUID();
const context=(signal=new AbortController().signal,authorize=()=>{})=>({operationId:randomUUID(),generation:0,signal,authorize});
const event=()=>({addListener(){},removeListener(){}});
async function fixture(){
 const root=await mkdtemp('/private/tmp/companion-paired-relay-test-');await writeFile(root+'/config.json',JSON.stringify({version:1,extensionId,pairedProfileId:profileId,root}),{mode:0o600});
 const relay=new PairedRelay({root,extensionId,profileId,timeoutMs:1500});const calls=[];let intercept;
 const tab={id:11,windowId:7,title:'Fixture',url:'https://fixture.test/same',active:true},tabs=[tab],relations=new Map();
 const chrome={windows:{getAll:async()=>[{id:7,type:'normal',focused:true}],getLastFocused:async()=>({id:7,type:'normal',focused:true}),onFocusChanged:event()},tabs:{query:async()=>tabs,get:async id=>{const target=tabs.find(tab=>tab.id===id);assert.ok(target);return target;},onActivated:event(),onRemoved:event(),onReplaced:event()},debugger:{onEvent:event(),onDetach:event(),getTargets:async()=>tabs.map(tab=>({id:'exact-target-'+tab.id,tabId:tab.id,type:'page'})),attach:async args=>{calls.push({method:'attach',args});await intercept?.('attach');},detach:async args=>{calls.push({method:'detach',args});await intercept?.('detach');},sendCommand:async(target,method,params)=>{calls.push({method,target,params});await intercept?.(method);return method==='Target.getTargets'?{targetInfos:tabs.map(tab=>({targetId:'exact-target-'+tab.id,type:'page',...(relations.has(tab.id)?{openerId:relations.get(tab.id)}:{})}))}:method==='Target.getTargetInfo'?{targetInfo:{targetId:'exact-target-11',type:'page',url:tab.url,title:tab.title}}:{};}}};
 const executor=new ExtensionExecutor(chrome,profileId);let ws;
 async function connect(secret){await relay.start();const name=(await readdir(root+'/connections'))[0];const record=JSON.parse(await readFile(root+'/connections/'+name,'utf8'));ws=new WebSocket(record.endpoint,{origin:'chrome-extension://'+extensionId});await new Promise((resolve,reject)=>{ws.once('open',resolve);ws.once('error',reject);});
  const ready=new Promise((resolve,reject)=>{ws.once('message',data=>{const value=JSON.parse(data.toString());if(value.type==='ready'){executor.register(record.id,value=>ws.send(JSON.stringify(value)));resolve();}else reject(Error('Wrong handshake'));});ws.once('close',()=>reject(Error('Authentication refused')));});
  ws.send(JSON.stringify({type:'hello',version:1,secret:secret??record.secret,profileId}));
  if(secret)return {ready,ws,record};
  await ready;ws.on('message',async data=>{const message=JSON.parse(data.toString());try{const result=await executor.dispatch(record.id,message);if(ws.readyState===1)ws.send(JSON.stringify({id:message.id,result}));}catch(error){if(ws.readyState===1)ws.send(JSON.stringify({id:message.id,error:{code:error.code??'failed'}}));}});return {ws,record};
 }
 async function close(){await relay.close();ws?.terminate();await executor.disconnectAll();assert.equal((await readdir(root+'/connections').catch(()=>[])).length,0);await rm(root,{recursive:true});}
 return {root,relay,calls,tabs,relations,chrome,connect,close,intercept:fn=>intercept=fn};
}
test('real WebSocket and extension executor separate discovery from exact acquisition and cleanup',async()=>{
 const f=await fixture();try{await f.connect();const inventory=await f.relay.inventory(context());assert.equal(inventory.tabs.length,1);assert.equal(f.calls.length,0);
  const acquired=await f.relay.acquire({current:true},context());assert.equal(acquired.tab.id,11);assert.equal(acquired.targetInfo.targetId,'exact-target-11');assert.equal(f.calls.filter(c=>c.method==='attach').length,1);
  await f.relay.retire();assert.equal(f.calls.filter(c=>c.method==='detach').length,1);await assert.rejects(f.relay.inventory(context()),/retired/);
 }finally{await f.close();}
});
test('wrong handshake secret cannot access tab metadata, then exact secret connects',async()=>{
 const f=await fixture();try{const bad=await f.connect('A'.repeat(43));await assert.rejects(bad.ready,/refused/);assert.equal(f.calls.length,0);await f.connect();assert.equal((await f.relay.inventory(context())).profileId,profileId);}finally{await f.close();}
});
test('Stop during admitted attachment drains late attach and never publishes acquired target',async()=>{
 const f=await fixture();let enter,release;const entered=new Promise(r=>enter=r),held=new Promise(r=>release=r);
 try{await f.connect();f.intercept(async method=>{if(method==='attach'){enter();await held;}});const pending=f.relay.acquire({current:true},context());const rejected=assert.rejects(pending,/retired|execution_retired/);await entered;const retirement=f.relay.retire();release();await rejected;await retirement;assert.equal(f.calls.filter(c=>c.method==='detach').length,1);}finally{await f.close();}
});
test('unconfirmed detach fences controller until exact cleanup retry',async()=>{
 const f=await fixture();let failures=1;try{await f.connect();await f.relay.acquire({tabId:11},context());f.intercept(async method=>{if(method==='detach'&&failures-- >0)throw Error('busy');});await assert.rejects(f.relay.retire());await assert.rejects(f.relay.acquire({current:true},context()),/retired/);await f.relay.retire();assert.equal(f.calls.filter(c=>c.method==='attach').length,1);}finally{await f.close();}
});
test('pairing configuration must be private and cannot redirect through a symlink',async()=>{
 for(const kind of ['public','symlink']){const f=await fixture();try{if(kind==='public')await chmod(f.root+'/config.json',0o644);else{await writeFile(f.root+'/other.json',await readFile(f.root+'/config.json'),{mode:0o600});await rm(f.root+'/config.json');await symlink(f.root+'/other.json',f.root+'/config.json');}await assert.rejects(f.relay.start());}finally{await f.close();}}
});
test('CDP dispatch rechecks host authority before any further Chrome command',async()=>{
 const f=await fixture();let allowed=true;try{await f.connect();await f.relay.acquire({tabId:11},context(undefined,()=>{if(!allowed)throw Error('Host retired');}));const before=f.calls.length;allowed=false;await assert.rejects(f.relay.cdpCommand({id:1,sessionId:[...f.relay.sessions.values()][0].sessionId,method:'Input.insertText',params:{text:'never'}}),/Host retired/);assert.equal(f.calls.length,before);}finally{await f.close();}
});

test('definite activation refusal does not retire a foreign owner',async()=>{
 const f=await fixture();try{const {ws}=await f.connect();const original=ws.listeners('message').at(-1);ws.off('message',original);let retirement=false;
 ws.on('message',data=>{const message=JSON.parse(data.toString());if(message.method==='companion.activate')ws.send(JSON.stringify({id:message.id,error:{code:'competing_controller'}}));else if(message.method==='companion.retire'){retirement=true;ws.send(JSON.stringify({id:message.id,error:{code:'not_controller'}}));}});
 await assert.rejects(f.relay.acquire({current:true},context()),/competing_controller/);await f.relay.close();assert.equal(retirement,false);assert.equal(f.calls.length,0);
 }finally{await f.close();}
});

test('renderer Runtime waits for frame-tree response queued to Playwright',async()=>{
 const f=await fixture();try{
  await f.connect();await f.relay.acquire({tabId:11},context());
  await f.relay.cdpCommand({id:1,method:'Target.setAutoAttach'});
  const sessionId=[...f.relay.sessions.values()][0].sessionId;
  let enabled=false;const enable=f.relay.cdpCommand({id:3,sessionId,method:'Runtime.enable'}).then(()=>{enabled=true;});
  await new Promise(r=>setImmediate(r));assert.equal(f.calls.filter(c=>c.method==='Runtime.enable').length,0);
  await f.relay.cdpCommand({id:2,sessionId,method:'Page.getFrameTree'});
  assert.equal(enabled,false);assert.equal(f.calls.filter(c=>c.method==='Runtime.enable').length,0);
  f.relay.acknowledgeFrameTree(sessionId);await enable;
  assert.equal(f.calls.filter(c=>c.method==='Runtime.enable').length,1);
 }finally{await f.close();}
});
test('Stop cancels waiting frame initialization without enabling Runtime later',async()=>{
 const f=await fixture();try{
  await f.connect();await f.relay.acquire({tabId:11},context());await f.relay.cdpCommand({id:1,method:'Target.setAutoAttach'});
  const sessionId=[...f.relay.sessions.values()][0].sessionId;
  const enable=assert.rejects(f.relay.cdpCommand({id:2,sessionId,method:'Runtime.enable'}),/retired/);
  await f.relay.retire();await enable;f.relay.acknowledgeFrameTree(sessionId);
  assert.equal(f.calls.filter(c=>c.method==='Runtime.enable').length,0);
 }finally{await f.close();}
});

test('related popup proof crosses the real relay/executor channel without trusting tab-strip opener metadata',async()=>{
 const f=await fixture();try{await f.connect();await f.relay.acquire({tabId:11},context());f.tabs.push({id:12,windowId:7,title:'Fixture',url:'https://fixture.test/same',openerTabId:99});f.relations.set(12,'exact-target-11');
 const related=await f.relay.relatedTabs(11,context());assert.equal(related.parent.tabId,11);assert.deepEqual(related.tabs,[{tabId:12,targetId:'exact-target-12',openerTargetId:'exact-target-11'}]);assert.equal(f.calls.filter(c=>c.method==='attach').length,1);
 }finally{await f.close();}
});
test('related popup discovery reports unavailable protocol metadata instead of falling back to tab-strip IDs',async()=>{
 const f=await fixture();try{await f.connect();await f.relay.acquire({tabId:11},context());f.tabs.push({id:12,windowId:7,url:'https://fixture.test/same',openerTabId:11});f.intercept(async method=>{if(method==='Target.getTargets')throw Error('CDP refused');});await assert.rejects(f.relay.relatedTabs(11,context()),/related_tabs_unavailable/);assert.equal(f.calls.filter(c=>c.method==='attach').length,1);
 }finally{await f.close();}
});
test('Stop during related popup metadata retrieval fences late proof and retires exact owner',async()=>{
 const f=await fixture();let enter,release;const entered=new Promise(r=>enter=r),held=new Promise(r=>release=r);try{await f.connect();await f.relay.acquire({tabId:11},context());f.intercept(async method=>{if(method==='Target.getTargets'){enter();await held;}});const pending=f.relay.relatedTabs(11,context());const rejected=assert.rejects(pending,/retired|execution_retired/);await entered;const retirement=f.relay.retire();release();await rejected;await retirement;assert.equal(f.calls.filter(c=>c.method==='attach').length,1);assert.equal(f.calls.filter(c=>c.method==='detach').length,1);
 }finally{await f.close();}
});


// Clock-only transport fixture: uses the real authenticated message handler so
// reply settlement clears the same command timer as a production WebSocket.
function deadlineFixture(){
 const profile=randomUUID(),relay=new PairedRelay({root:'/private/unused-relay-deadline',extensionId,profileId:profile}),sent=[];
 const socket=new EventEmitter();socket.readyState=1;
 socket.send=(bytes,callback)=>{const message=JSON.parse(bytes);sent.push(message);callback?.();if(message.method==='companion.retire')queueMicrotask(()=>socket.emit('message',Buffer.from(JSON.stringify({id:message.id,result:{cleanup:'confirmed'}}))));};
 socket.close=()=>{socket.readyState=3;socket.emit('close');};
 relay.attachExtension(socket);socket.emit('message',Buffer.from(JSON.stringify({type:'hello',version:1,secret:relay.secret,profileId:profile})));relay.active=true;relay.activationAttempted=true;
 return {relay,sent,reply(id,result={}){socket.emit('message',Buffer.from(JSON.stringify({id,result})));}};
}
test('a dialog-blocked CDP response may arrive after seventeen seconds without fencing the relay',async t=>{
 t.mock.timers.enable({apis:['setTimeout']});const f=deadlineFixture();try{
  let settled=false;const response=f.relay.send('chrome.debugger.sendCommand',[{tabId:11},'Input.dispatchMouseEvent',{type:'mouseReleased'}]).then(()=>{settled=true;});
  const command=f.sent.at(-1);t.mock.timers.tick(17000);await Promise.resolve();assert.equal(settled,false);assert.equal(f.relay.fenced,false);
  f.reply(command.id);await response;t.mock.timers.tick(45000);assert.equal(f.relay.fenced,false);assert.equal(f.relay.pending.size,0);
 }finally{await f.relay.close();}
});
test('unanswered CDP command expires at a finite forty-five seconds and exact cleanup remains available',async t=>{
 t.mock.timers.enable({apis:['setTimeout']});const f=deadlineFixture();try{
  const response=f.relay.send('chrome.debugger.sendCommand',[{tabId:11},'Input.dispatchMouseEvent',{type:'mouseReleased'}]);const rejected=assert.rejects(response,/timed out; cleanup required, no replay/);
  t.mock.timers.tick(44999);await Promise.resolve();assert.equal(f.relay.fenced,false);assert.equal(f.relay.pending.size,1);
  t.mock.timers.tick(1);await rejected;assert.equal(f.relay.fenced,true);assert.equal(f.relay.pending.size,0);
  assert.throws(()=>f.relay.send('chrome.debugger.sendCommand',[{tabId:11},'Input.insertText',{text:'never'}]),/retired|unavailable/);
  await f.relay.retire();assert.equal(f.relay.active,false);assert.equal(f.sent.filter(value=>value.method==='companion.retire').length,1);
 }finally{await f.relay.close();}
});

test('relay validates exact navigation source and observation scope without inventing CDP target IDs',async()=>{
 const f=await fixture();try{await f.connect();await f.relay.acquire({tabId:11},context());const original=f.relay.send.bind(f.relay);let source=11;
 f.relay.send=(method,...args)=>method==='companion.relatedTabs'?Promise.resolve({profileId,browserEpoch:f.relay.browserEpoch,parent:{tabId:11,targetId:'exact-target-11'},provenance:'chrome-navigation-target',scope:'observed-tracking-lifetime',tabs:[{tabId:12,sourceTabId:source,sourceFrameId:0}]}):original(method,...args);
 await f.relay.inventory(context());const result=await f.relay.relatedTabs(11,context());assert.deepEqual(result.tabs,[{tabId:12,sourceTabId:11,sourceFrameId:0}]);source=99;await assert.rejects(f.relay.relatedTabs(11,context()),/navigation identity is unverified/);
 }finally{await f.close();}
});

// A failed exclusive publication must not delete another registered ticket.
test('atomic relay registration refuses an occupied identity and preserves the foreign ticket',async()=>{
 const f=await fixture();const registry=f.root+'/connections';
 try{
  await f.relay.start();const entries=await readdir(registry);const own=entries[0];await f.relay.close();
  const foreign='occupied-ticket';await writeFile(registry+'/'+own,foreign,{mode:0o600});
  const relay=new PairedRelay({root:f.root,extensionId,profileId});relay.identity=own.slice(0,-5);
  await assert.rejects(relay.start(),/EEXIST/);assert.equal(await readFile(registry+'/'+own,'utf8'),foreign);
  assert.equal((await readdir(f.root)).some(name=>name.endsWith('-pending')),false);await relay.close();
 }finally{await rm(registry+'/'+f.relay.identity+'.json',{force:true});await f.close();}
});
