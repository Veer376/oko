import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {PairedExtensionBrowserProvider} from '../dist/paired-extension-provider.js';
import {NoDispatchError} from '../dist/contract.js';

const profileId='11111111-1111-4111-8111-111111111111';
const browserEpoch='22222222-2222-4222-8222-222222222222';
const config={root:'/private/paired-fixture',extensionId:'a'.repeat(32),profileId};
const context=(controller=new AbortController(),authorize)=>({operationId:'paired-provider-test',generation:0,signal:controller.signal,authorize});
function fixture(){
  const calls=[],pages=new Map(),acquired=new Set();let connected=true,current=1,epoch=browserEpoch,intercept;
  let tabs=[{id:1,windowId:101,title:'Duplicate',url:'https://fixture.test/same',active:true},{id:2,windowId:102,title:'Duplicate',url:'https://fixture.test/same',active:false}];
  const browser={isConnected:()=>connected,async close(){calls.push({method:'browser.close'});connected=false;}};
  const pwcontext=new EventEmitter();pwcontext.pages=()=>[...acquired].map(id=>pages.get(id));
  pwcontext.newPage=async()=>{calls.push({method:'newPage'});throw Error('Unexpected new tab');};
  const register=tab=>{
    if(pages.has(tab.id))return;
    const page=new EventEmitter();page.inputCount=0;page.closed=false;page.mainFrame=()=>page;page.isClosed=()=>page.closed;page.url=()=>tab.url;page.title=async()=>tab.title;
    const locator={nth(){return this;},first(){return this;},async ariaSnapshot(){return '- button "Save '+tab.id+'"';},async elementHandle(){return {async click(){page.inputCount++;},async fill(){page.inputCount++;},async dispose(){}};}};
    page.locator=()=>locator;page.getByRole=()=>locator;page.screenshot=async()=>Buffer.from('fixture-image');pages.set(tab.id,page);
  };
  for(const tab of tabs)register(tab);
  const relay={
    async start(){calls.push({method:'start'});},
    async inventory(ctx){calls.push({method:'inventory'});await intercept?.('inventory',ctx);return {profileId,browserEpoch:epoch,selectionSequence:7,tabs:tabs.map(t=>({...t,active:t.id===current})),lastFocusedWindowId:tabs.find(t=>t.id===current)?.windowId??null,selectionSource:'last_focused'};},
    async acquire(selector,ctx){calls.push({method:'acquire',selector});await intercept?.('acquire',ctx);const id=selector.current?current:selector.tabId;const tab=tabs.find(t=>t.id===id);if(!tab)throw new NoDispatchError('Exact tab closed');acquired.add(id);return {tab,targetInfo:{targetId:'target-'+id},selection:{source:'last_focused',sequence:7,observedAt:'2026-10-27T00:00:00Z'}};},
    async relatedTabs(tabId,ctx){calls.push({method:'relatedTabs',tabId});await intercept?.('relatedTabs',ctx);return {profileId,browserEpoch:epoch,parent:{tabId,targetId:'target-'+tabId},tabs:tabs.filter(tab=>tab.cdpOpenerTargetId==='target-'+tabId).map(tab=>({tabId:tab.id,targetId:'target-'+tab.id,openerTargetId:tab.cdpOpenerTargetId}))};},
    async connectPlaywright(){calls.push({method:'connectPlaywright'});connected=true;return {browser,context:pwcontext};},
    async pageForTarget(target){calls.push({method:'pageForTarget',target});return pages.get(Number(target.split('-')[1]));},
    async retire(){calls.push({method:'retire'});await intercept?.('retire');},
    async close(){calls.push({method:'relay.close'});await intercept?.('close');},
  };
  const provider=new PairedExtensionBrowserProvider(config,()=>relay);
  return {provider,relay,calls,pages,setCurrent(id){current=id;},setTabs(value){tabs=value;for(const tab of tabs)register(tab);},setEpoch(value){epoch=value;},intercept(value){intercept=value;}};
}
const inventory=provider=>provider.call({operation:'tabs',browser:'chrome'},context());
const current=provider=>provider.call({operation:'acquire',browser:'chrome',selection:'current'},context());
const click=(provider,tab)=>provider.call({operation:'locator',tab:tab.id,document:tab.document,steps:[{kind:'getByRole',value:'button',options:{name:'Save'}}],action:'click'},context());

test('paired inventory returns opaque stable IDs without debugger acquisition or Playwright startup',async()=>{
  const f=fixture();try{
    const first=await inventory(f.provider),second=await inventory(f.provider);
    assert.equal(first.length,2);assert.equal(first[0].id,second[0].id);assert.notEqual(first[0].id,first[1].id);assert.equal(first[0].url,first[1].url);assert.notEqual(first[0].id,'1');
    assert.ok(f.calls.every(call=>['start','inventory'].includes(call.method)));
    assert.equal((await f.provider.call({operation:'select',id:'chrome'},context())).capabilities.inventoryScope,'paired-profile');
  }finally{await f.provider.close();}
});
test('current-tab acquisition returns its fresh observation and remains pinned after selection changes',async()=>{
  const f=fixture();try{
    const bound=await current(f.provider);assert.match(bound.state,/Save 1/);assert.equal(bound.selection.source,'last_focused');assert.equal(bound.windowId,101);
    f.setCurrent(2);await click(f.provider,bound);assert.equal(f.pages.get(1).inputCount,1);assert.equal(f.pages.get(2).inputCount,0);assert.equal(f.calls.filter(c=>c.method==='acquire').length,1);
  }finally{await f.provider.close();}
});
test('same-URL inventory acquisition binds the selected opaque tab instead of title or URL',async()=>{
  const f=fixture();try{
    const tabs=await inventory(f.provider);const bound=await f.provider.call({operation:'claim',tab:tabs[1].id},context());
    assert.match(bound.state,/Save 2/);assert.deepEqual(f.calls.find(c=>c.method==='acquire').selector,{tabId:2});await click(f.provider,bound);assert.equal(f.pages.get(1).inputCount,0);assert.equal(f.pages.get(2).inputCount,1);
  }finally{await f.provider.close();}
});
test('closed inventory IDs refuse with no replacement, acquisition or new tab',async()=>{
  const f=fixture();try{
    const tabs=await inventory(f.provider);f.setTabs([{id:2,windowId:102,title:'Duplicate',url:'https://fixture.test/same'}]);
    await assert.rejects(f.provider.call({operation:'bind',tab:tabs[0].id},context()),/closed or stale/);
    assert.equal(f.calls.filter(c=>['acquire','connectPlaywright','newPage'].includes(c.method)).length,0);
  }finally{await f.provider.close();}
});
test('extension restart fences inventory and old bindings until confirmed retirement',async()=>{
  const f=fixture();try{
    const bound=await current(f.provider);await inventory(f.provider);f.setEpoch('33333333-3333-4333-8333-333333333333');
    await assert.rejects(inventory(f.provider),/restarted|relationship identity/);await assert.rejects(click(f.provider,bound),/retired/);assert.equal(f.pages.get(1).inputCount,0);
  }finally{await f.provider.close();}
});
test('Stop during acquire fences the suspended result and invokes relay retirement before CDP cleanup',async()=>{
  const f=fixture();let entered,release;const started=new Promise(resolve=>entered=resolve),held=new Promise(resolve=>release=resolve);
  f.intercept(async method=>{if(method==='acquire'){entered();await held;}});
  const call=current(f.provider);const rejection=assert.rejects(call,/retired/);await started;
  const cleanup=f.provider.revoke();assert.equal(f.calls.at(-1).method,'retire');release();await rejection;await cleanup;
  assert.equal(f.calls.filter(c=>c.method==='connectPlaywright').length,0);assert.equal(f.calls.at(-1).method,'relay.close');await f.provider.close();
});
test('post-await host authority is rechecked before publishing inventory or acquiring input',async()=>{
  const f=fixture();let allowed=true;f.intercept(async method=>{if(method==='inventory')allowed=false;});
  const c=context(new AbortController(),()=>{if(!allowed)throw new NoDispatchError('Host authority retired');});
  try{await assert.rejects(f.provider.call({operation:'tabs',browser:'chrome'},c),/Host authority retired/);assert.equal(f.calls.filter(c=>c.method==='acquire').length,0);}finally{await f.provider.close();}
});
test('cleanup failure preserves exact owner, fences reuse and permits cleanup retry',async()=>{
  const f=fixture();let failures=1;f.intercept(async method=>{if(method==='retire'&&failures-- >0)throw Error('Native cleanup pending');});
  await inventory(f.provider);await assert.rejects(f.provider.revoke(),/unconfirmed/);await assert.rejects(inventory(f.provider),/fenced/);
  await f.provider.revoke();assert.equal(f.calls.filter(c=>c.method==='retire').length,2);assert.equal(f.calls.filter(c=>c.method==='relay.close').length,1);await f.provider.close();
});
test('cancelled acquisition and foreign browser refuse before touching the extension',async()=>{
  const f=fixture(),controller=new AbortController();controller.abort();
  try{
    await assert.rejects(f.provider.call({operation:'acquire',browser:'chrome',selection:'current'},context(controller)),/fenced/);
    await assert.rejects(f.provider.call({operation:'tabs',browser:'other'},context()),/unavailable/);assert.equal(f.calls.length,0);
  }finally{await f.provider.close();}
});

const popups=(provider,tab,c=context())=>provider.call({operation:'popups',tab:tab.id},c);
test('related popup discovery uses exact CDP opener identity and never attaches or claims related tabs',async()=>{
 const f=fixture();try{
  const parent=await current(f.provider);f.setTabs([{id:1,windowId:101,title:'Duplicate',url:'https://fixture.test/same'},
   {id:2,windowId:102,title:'Duplicate',url:'https://fixture.test/same',openerTabId:1,cdpOpenerTargetId:'target-1'},
   {id:3,windowId:103,title:'Duplicate',url:'https://fixture.test/same',openerTabId:99},
   {id:4,windowId:104,title:'Duplicate',url:'https://fixture.test/same'}]);
  const before=f.calls.filter(c=>c.method==='acquire').length;const first=await popups(f.provider,parent),second=await popups(f.provider,parent);
  assert.equal(first.length,1);assert.equal(first[0].id,second[0].id);assert.equal(first[0].provenance,'cdp-opener-relationship');assert.equal(first[0].owned,false);assert.equal(first[0].claimed,false);assert.notEqual(first[0].id,'2');assert.equal(f.calls.filter(c=>c.method==='acquire').length,before);
  const bound=await f.provider.call({operation:'bind',tab:first[0].id},context());assert.match(bound.state,/Save 2/);assert.equal(f.calls.filter(c=>c.method==='acquire').at(-1).selector.tabId,2);
  await assert.rejects(f.provider.call({operation:'close',tab:bound.id},context()),/Borrowed tabs cannot be closed/);
 }finally{await f.provider.close();}
});
test('popup discovery refuses an unknown inventory ID and a closed exact parent before metadata lookup',async()=>{
 const f=fixture();try{
  const listed=await inventory(f.provider);const before=f.calls.length;await assert.rejects(popups(f.provider,listed[0]),/unknown or closed/);assert.equal(f.calls.length,before);
  const parent=await current(f.provider);f.pages.get(1).closed=true;const acquired=f.calls.filter(c=>c.method==='acquire').length;await assert.rejects(popups(f.provider,parent),/unknown or closed/);assert.equal(f.calls.filter(c=>c.method==='acquire').length,acquired);
 }finally{await f.provider.close();}
});
test('closed or replaced popup parent never resolves by duplicate URL or title',async()=>{
 const f=fixture();try{
  const parent=await current(f.provider);f.setTabs([{id:9,windowId:101,title:'Duplicate',url:'https://fixture.test/same'},{id:2,windowId:102,title:'Duplicate',url:'https://fixture.test/same',openerTabId:9}]);
  await assert.rejects(popups(f.provider,parent),/closed or stale/);assert.equal(f.calls.filter(c=>c.method==='acquire').length,1);
 }finally{await f.provider.close();}
});
test('current-tab acquisition captures initial epoch and a restarted browser invalidates popup parents',async()=>{
 const f=fixture();try{const parent=await current(f.provider);f.setEpoch('33333333-3333-4333-8333-333333333333');await assert.rejects(popups(f.provider,parent),/restarted|relationship identity/);await assert.rejects(click(f.provider,parent),/retired/);}finally{await f.provider.close();}
});
test('popup discovery rechecks host authority after asynchronous inventory',async()=>{
 const f=fixture();let allowed=true;try{const parent=await current(f.provider);f.intercept(async method=>{if(method==='inventory')allowed=false;});const c=context(new AbortController(),()=>{if(!allowed)throw new NoDispatchError('Host authority retired');});await assert.rejects(popups(f.provider,parent,c),/Host authority retired/);assert.equal(f.calls.filter(c=>c.method==='acquire').length,1);}finally{await f.provider.close();}
});
test('a remapped bound page handle fences rather than becoming a different popup parent',async()=>{
 const f=fixture();try{const parent=await current(f.provider),listed=await inventory(f.provider);f.relay.pageForTarget=async()=>f.pages.get(1);await assert.rejects(f.provider.call({operation:'bind',tab:listed.find(t=>t.windowId===102).id},context()),/mapping changed/);await assert.rejects(popups(f.provider,parent),/retired/);}finally{await f.provider.close();}
});
test('popup discovery permits a live exact parent moving between normal windows',async()=>{
 const f=fixture();try{const parent=await current(f.provider);f.setTabs([{id:1,windowId:205,title:'Moved',url:'https://fixture.test/else'},{id:2,windowId:102,title:'Duplicate',url:'https://fixture.test/same',openerTabId:1,cdpOpenerTargetId:'target-1'}]);const related=await popups(f.provider,parent);assert.equal(related.length,1);assert.equal(related[0].windowId,102);assert.equal(f.calls.filter(c=>c.method==='acquire').length,1);}finally{await f.provider.close();}
});

test('popup relationship metadata refuses a forged parent target and duplicate child mapping',async()=>{
 const f=fixture();try{const parent=await current(f.provider);f.relay.relatedTabs=async()=>({profileId,browserEpoch,parent:{tabId:1,targetId:'different-target'},tabs:[]});await assert.rejects(popups(f.provider,parent),/relationship identity/);
 f.relay.relatedTabs=async()=>({profileId,browserEpoch,parent:{tabId:1,targetId:'target-1'},tabs:[{tabId:2,targetId:'target-2',openerTargetId:'target-1'},{tabId:2,targetId:'target-2',openerTargetId:'target-1'}]});await assert.rejects(popups(f.provider,parent),/mapping is unverified/);
 }finally{await f.provider.close();}
});

test('navigation-event popup proofs preserve opaque acquisition identity without trusting tab-strip opener',async()=>{
 const f=fixture();try{
  const parent=await current(f.provider);f.setTabs([{id:1,windowId:101,title:'Same',url:'https://fixture.test/same'},{id:2,windowId:102,title:'Same',url:'https://fixture.test/same',openerTabId:99}]);
  f.relay.relatedTabs=async()=>({profileId,browserEpoch,parent:{tabId:1,targetId:'target-1'},provenance:'chrome-navigation-target',scope:'observed-tracking-lifetime',tabs:[{tabId:2,sourceTabId:1,sourceFrameId:4}]});
  const related=await f.provider.call({operation:'popups',tab:parent.id},context());assert.equal(related.length,1);assert.equal(related[0].provenance,'chrome-navigation-target');assert.equal(related[0].scope,'observed-tracking-lifetime');assert.equal(related[0].owned,false);
  const child=await f.provider.call({operation:'bind',tab:related[0].id},context());await click(f.provider,child);assert.equal(f.pages.get(2).inputCount,1);assert.equal(f.pages.get(1).inputCount,0);
  f.relay.relatedTabs=async()=>({profileId,browserEpoch,parent:{tabId:1,targetId:'target-1'},provenance:'chrome-navigation-target',scope:'observed-tracking-lifetime',tabs:[{tabId:2,sourceTabId:99,sourceFrameId:0}]});await assert.rejects(f.provider.call({operation:'popups',tab:parent.id},context()),/mapping is unverified/);
 }finally{await f.provider.close();}
});
