import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {PairedExtensionBrowserProvider} from '../dist/paired-extension-provider.js';
import {Runtime} from '../dist/runtime.js';

const profileId='11111111-1111-4111-8111-111111111111',browserEpoch='22222222-2222-4222-8222-222222222222';
const selectionTime=1793030400123;
function generation({pauseClick=false,popup=false}={}){
  const calls=[],pages=new Map(),attached=new Set();let connected=true,current=1,fenced=false,release,entered;
  const started=new Promise(resolve=>entered=resolve),held=new Promise(resolve=>release=resolve);
  const tabs=[{id:1,windowId:101,title:'Duplicate title',url:'https://fixture.test/same',active:true},{id:2,windowId:102,title:'Duplicate title',url:'https://fixture.test/same',active:false}];
  if(popup){tabs[1].openerTabId=99;tabs[1].cdpOpenerTargetId='target-1';}
  const browser={isConnected:()=>connected,async close(){calls.push('browser.close');connected=false;release();}};
  const context=new EventEmitter();context.pages=()=>[...attached].map(id=>pages.get(id));context.newPage=async()=>{calls.push('newPage');throw Error('Unexpected new tab');};
  for(const tab of tabs){
    const page=new EventEmitter();page.inputs=0;page.mainFrame=()=>page;page.isClosed=()=>false;page.url=()=>tab.url;page.title=async()=>tab.title;
    const locator={nth(){return this;},async ariaSnapshot(){return '- button "Save '+tab.id+'"';},async elementHandle(){return {async click(){calls.push('click.start:'+tab.id);entered();if(pauseClick)await held;if(!connected||fenced)throw Error('Exact controller retired');page.inputs++;calls.push('click.delivered:'+tab.id);},async dispose(){}};}};
    page.locator=()=>locator;page.getByRole=()=>locator;page.screenshot=async()=>Buffer.from('fixture-image');pages.set(tab.id,page);
  }
  const relay={async start(){calls.push('start');},async inventory(){calls.push('inventory');return {profileId,browserEpoch,selectionSequence:7,tabs:tabs.map(tab=>({...tab,active:tab.id===current})),lastFocusedWindowId:tabs.find(tab=>tab.id===current).windowId,selectionSource:'last_focused'};},
    async acquire(selector){calls.push('acquire:'+JSON.stringify(selector));const tab=tabs.find(tab=>tab.id===(selector.current?current:selector.tabId));assert.ok(tab);attached.add(tab.id);return {tab,targetInfo:{targetId:'target-'+tab.id},selection:{source:'last_focused',sequence:7,observedAt:selectionTime}};},
    async relatedTabs(tabId){calls.push('relatedTabs:'+tabId);return {profileId,browserEpoch,parent:{tabId,targetId:'target-'+tabId},tabs:tabs.filter(tab=>tab.cdpOpenerTargetId==='target-'+tabId).map(tab=>({tabId:tab.id,targetId:'target-'+tab.id,openerTargetId:tab.cdpOpenerTargetId}))};},
    async connectPlaywright(){calls.push('connectPlaywright');return {browser,context};},async pageForTarget(target){calls.push('page:'+target);return pages.get(Number(target.split('-')[1]));},
    async retire(){calls.push('retire');fenced=true;},async close(){calls.push('relay.close');},
  };
  return {relay,calls,pages,started,release,setCurrent(id){current=id;}};
}
function fixture(options={}){
  const generations=[];let factoryCalls=0;
  const browser=new PairedExtensionBrowserProvider({root:'/private/paired-fixture',extensionId:'a'.repeat(32),profileId,...(options.selectedApps?{selectedApps:options.selectedApps}:{})},()=>{factoryCalls++;const value=generation(options);generations.push(value);return value.relay;});
  const native={async call(){throw Error('Unexpected native call');},async revoke(){},async close(){}};
  const runtime=new Runtime(native,undefined,browser);
  return {runtime,browser,generations,get factoryCalls(){return factoryCalls;}};
}
const allText=result=>result.content.filter(part=>part.type==='text').map(part=>part.text).join('\n');

test('one REPL cell acquires the current tab and its snapshot; later cell stays pinned',async()=>{
  const f=fixture();try{
    const first=await f.runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var tab=await browser.tabs.current();var marker="persistent";');
    assert.equal(first.isError,undefined);assert.match(allText(first),/Save 1/);const g=f.generations[0];g.setCurrent(2);
    const next=await f.runtime.execute('await tab.playwright.getByRole("button",{name:"Save 1"}).click();nodeRepl.write(marker);');
    assert.equal(next.isError,undefined);assert.equal(next.content.at(-1).text,'persistent');assert.equal(g.pages.get(1).inputs,1);assert.equal(g.pages.get(2).inputs,0);
    assert.equal(g.calls.filter(call=>call.startsWith('acquire:')).length,1);assert.ok(!g.calls.includes('newPage'));assert.ok(!g.calls.some(call=>/activate|selectTab|group/.test(call)));
  }finally{await f.runtime.close();}
});

test('REPL inventory IDs acquire the exact same-URL tab through tabs.get',async()=>{
  const f=fixture();try{
    const result=await f.runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var inventory=await browser.tabs.list();var tab=await browser.tabs.get(inventory[1].id);await tab.playwright.getByRole("button",{name:"Save 2"}).click();');
    assert.equal(result.isError,undefined);assert.match(allText(result),/Save 2/);const g=f.generations[0];assert.equal(g.pages.get(1).inputs,0);assert.equal(g.pages.get(2).inputs,1);assert.ok(g.calls.includes('acquire:{"tabId":2}'));
  }finally{await f.runtime.close();}
});

test('reset clears facade variables and starts a fresh exact relay generation',async()=>{
  const f=fixture();try{
    assert.equal((await f.runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var tab=await browser.tabs.current();var answer=42;')).isError,undefined);
    const first=f.generations[0];await f.runtime.reset();await f.runtime.settle();assert.equal(first.calls.at(-1),'relay.close');
    const clear=await f.runtime.execute('nodeRepl.write(typeof tab+":"+typeof answer);var fresh=await cua.getBrowser({id:"chrome"});var nextTab=await fresh.tabs.current();');assert.equal(clear.isError,undefined);assert.equal(clear.content[0].text,'undefined:undefined');assert.equal(f.factoryCalls,2);assert.notEqual(f.generations[0].relay,f.generations[1].relay);
  }finally{await f.runtime.close();}
});

test('denied Chrome scope reports no browser and creates no relay resource',async()=>{
  const f=fixture({selectedApps:['com.apple.TextEdit']});try{
    const list=await f.runtime.execute('nodeRepl.write(await cua.listBrowsers({emit:false}));');assert.equal(list.isError,undefined);assert.equal(list.content[0].text,'[]');assert.equal(f.factoryCalls,0);
    const select=await f.runtime.execute('await cua.getBrowser({id:"chrome"});');assert.equal(select.isError,true);assert.match(allText(select),/outside the configured application scope/);assert.equal(f.factoryCalls,0);
  }finally{await f.runtime.close();}
});

test('host retirement drains a paused locator and no input fires after acknowledgement',async()=>{
  const f=fixture({pauseClick:true});try{
    assert.equal((await f.runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var tab=await browser.tabs.current();')).isError,undefined);
    const g=f.generations[0],pending=f.runtime.execute('await tab.playwright.getByRole("button",{name:"Save 1"}).click();nodeRepl.write("late");');
    await g.started;await f.runtime.retire('host_stop');const after=await pending;assert.equal(after.isError,true);assert.equal(g.pages.get(1).inputs,0);assert.ok(!allText(after).includes('"late"'));
    assert.ok(g.calls.indexOf('retire')<g.calls.indexOf('browser.close'));assert.equal(g.calls.at(-1),'relay.close');g.release();await Promise.resolve();assert.equal(g.pages.get(1).inputs,0);
    assert.equal((await f.runtime.execute('nodeRepl.write(typeof tab)')).content[0].text,'undefined');
  }finally{await f.runtime.close();}
});

test('acquisition preserves the extension timestamp instead of replacing it with an empty string',async()=>{
  const f=fixture();try{
    const response=await f.browser.call({operation:'acquire',browser:'chrome',selection:'current'},{operationId:'timestamp',generation:0,signal:new AbortController().signal});
    assert.equal(response.selection.observedAt,selectionTime);assert.equal(typeof response.selection.observedAt,'number');assert.equal(response.selection.sequence,7);
  }finally{await f.runtime.close();}
});


test('persistent popup facade discovers exact opaque related IDs and acquires them without creating a page',async()=>{
 const f=fixture({popup:true});try{
  const first=await f.runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var tab=await browser.tabs.current();var related=await tab.popups();nodeRepl.write({related,supported:browser.capabilities.popups});');
  assert.equal(first.isError,undefined,allText(first));const result=JSON.parse(first.content.at(-1).text);assert.equal(result.supported,true);assert.equal(result.related.length,1);assert.equal(result.related[0].provenance,'cdp-opener-relationship');assert.equal(result.related[0].owned,false);assert.notEqual(result.related[0].id,'2');
  const g=f.generations[0];assert.equal(g.calls.filter(call=>call.startsWith('acquire:')).length,1);assert.equal(g.pages.get(1).inputs,0);assert.equal(g.pages.get(2).inputs,0);
  const next=await f.runtime.execute('var again=await tab.popups();if(again[0].id!==related[0].id)throw Error("Popup identity changed");var popup=await browser.tabs.get(related[0].id);await popup.playwright.getByRole("button",{name:"Save 2"}).click();nodeRepl.write(popup.owned);');
  assert.equal(next.isError,undefined,allText(next));assert.match(allText(next),/Save 2/);assert.equal(next.content.at(-1).text,'false');assert.ok(g.calls.includes('acquire:{"tabId":2}'));assert.equal(g.pages.get(1).inputs,0);assert.equal(g.pages.get(2).inputs,1);assert.ok(!g.calls.includes('newPage'));
  const metadataCalls=g.calls.filter(call=>call==='inventory').length;
  for(const argument of ['{}','"current"']){const rejected=await f.runtime.execute('await tab.popups('+argument+');');assert.equal(rejected.isError,true);assert.match(allText(rejected),/popups\(\) takes no arguments/);}
  assert.equal(g.calls.filter(call=>call==='inventory').length,metadataCalls);
 }finally{await f.runtime.close();}
});
