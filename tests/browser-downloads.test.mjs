import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {randomUUID} from 'node:crypto';
import {PairedRelay} from '../dist/paired-relay.js';
import {PlaywrightBrowserProvider} from '../dist/browser-provider.js';
import {PairedExtensionBrowserProvider} from '../dist/paired-extension-provider.js';
import {validateBrowser} from '../dist/browser-contract.js';
import {Runtime} from '../dist/runtime.js';
const context=(signal=new AbortController().signal)=>({operationId:'downloads',generation:0,signal});
function fixture(){
 const relay=new PairedRelay({root:'/private/unused-download-fixture',extensionId:'a'.repeat(32),profileId:randomUUID()}),browser=new EventEmitter(),ctx=new EventEmitter();let connected=true;const proofs=[];
 const pages=[1,2].map(id=>{const page=new EventEmitter();page.isClosed=()=>false;page.url=()=>'https://same.test/downloads';page.title=async()=>'Duplicate';page.mainFrame=()=>page;page.locator=()=>({ariaSnapshot:async()=>'- link "Download"'});page.target='target-'+id;return page;});
 ctx.pages=()=>pages;ctx.newCDPSession=async page=>({async send(method){assert.equal(method,'Target.getTargetInfo');proofs.push(page);return {targetInfo:{targetId:page.target}};},async detach(){}});
 browser.contexts=()=>[ctx];browser.isConnected=()=>connected;browser.close=async()=>{connected=false;};
 relay.active=true;relay.context=ctx;relay.browser=browser;
 for(const [index,page] of pages.entries())relay.sessions.set(page.target,relay.newSession(index+11,{targetId:page.target,type:'page'}));
 relay.connectPlaywright=async()=>({browser,context:ctx,downloads:page=>relay.downloadsForPage(page)});
 const provider=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:()=>relay.connectPlaywright()});
 const event=(index,name,data,sessionId)=>relay.event('chrome.debugger.onEvent',[{tabId:index+11,...(sessionId?{sessionId}:{})},name,data]);
 const begin=(index,guid='download-'+index,extra={})=>event(index,'Page.downloadWillBegin',{guid,frameId:'frame-'+index,url:'https://same.test/file',suggestedFilename:'same.txt',...extra});
 const progress=(index,guid='download-'+index,extra={})=>event(index,'Page.downloadProgress',{guid,receivedBytes:16,totalBytes:16,state:'completed',...extra});
 const bind=async(index=0)=>{const page=await relay.pageForTarget(pages[index].target);return provider.bindPage(page,context());};
 const read=tab=>provider.call({operation:'downloads',tab:tab.id},context());
 return {relay,browser,ctx,pages,provider,event,begin,progress,bind,read,proofs,async close(){await provider.close();await relay.close();}};
}
test('download request schema admits only exact tab monitoring, never path or URL controls',()=>{
 assert.deepEqual(validateBrowser({operation:'downloads',tab:'tab'}),{operation:'downloads',tab:'tab'});
 for(const extra of [{path:'/tmp/file'},{url:'https://same.test/file'},{document:'doc'},{cancel:true}])assert.throws(()=>validateBrowser({operation:'downloads',tab:'tab',...extra}));
});
test('download records use exact proved pages, opaque identity and independent same-URL attribution',async t=>{
 const f=fixture();t.after(()=>f.close());const a=await f.bind(0),b=await f.bind(1);f.begin(0,'guid-a');f.begin(1,'guid-b');f.progress(1,'guid-b');
 const one=await f.read(a),two=await f.read(b);assert.equal(one.records.length,1);assert.equal(two.records.length,1);assert.equal(one.records[0].url,two.records[0].url);assert.notEqual(one.records[0].id,two.records[0].id);assert.notEqual(one.records[0].id,'guid-a');assert.equal(one.records[0].state,'inProgress');assert.equal(two.records[0].state,'completed');
 assert.equal(one.attribution,'exact-acquired-tab');assert.equal(one.location,'browser-managed');assert.equal(one.pathUnavailable,true);assert.equal(one.completeness.complete,true);assert.equal(one.completeness.scope,'observed-events-only');assert.ok(!JSON.stringify(one).includes('guid-a'));assert.ok(!('path' in one.records[0]));
 one.records[0].state='canceled';assert.equal((await f.read(a)).records[0].state,'inProgress');
 const foreign={isClosed:()=>false,url:f.pages[0].url};assert.throws(()=>f.relay.downloadsForPage(foreign),/unproved/);assert.ok(f.proofs.length>=3);
});
test('only acquired tabs and debugger-announced child sessions supply download observations',async t=>{
 const f=fixture();t.after(()=>f.close());const a=await f.bind();
 f.relay.event('chrome.debugger.onEvent',[{tabId:99},'Page.downloadWillBegin',{guid:'foreign',frameId:'x',url:'x',suggestedFilename:'x'}]);
 f.event(0,'Page.downloadWillBegin',{guid:'invented',frameId:'x',url:'x',suggestedFilename:'x'},'invented');assert.equal((await f.read(a)).records.length,0);
 f.event(0,'Target.attachedToTarget',{sessionId:'child',targetInfo:{type:'iframe'}});f.event(0,'Page.downloadWillBegin',{guid:'child-guid',frameId:'child-frame',url:'blob:https://same.test/file',suggestedFilename:'child.txt'},'child');f.event(0,'Page.downloadProgress',{guid:'child-guid',receivedBytes:4,totalBytes:4,state:'completed'},'child');
 assert.equal((await f.read(a)).records[0].state,'completed');f.event(0,'Target.detachedFromTarget',{sessionId:'child'});f.event(0,'Page.downloadWillBegin',{guid:'late',frameId:'x',url:'x',suggestedFilename:'x'},'child');assert.equal((await f.read(a)).records.length,1);
});
test('duplicate starts preserve identity; malformed and regressing progress never silently overwrites state',async t=>{
 const f=fixture();t.after(()=>f.close());const a=await f.bind();f.begin(0,'guid');const id=(await f.read(a)).records[0].id;f.begin(0,'guid');f.progress(0,'guid',{receivedBytes:8,totalBytes:16,state:'inProgress'});f.progress(0,'guid',{receivedBytes:2,totalBytes:16,state:'inProgress'});f.progress(0,'guid',{receivedBytes:-1});f.progress(0,'guid',{receivedBytes:NaN});f.progress(0,'guid',{state:'made-up'});
 const snapshot=await f.read(a);assert.equal(snapshot.records.length,1);assert.equal(snapshot.records[0].id,id);assert.equal(snapshot.records[0].receivedBytes,8);assert.equal(snapshot.records[0].state,'inProgress');assert.equal(snapshot.completeness.invalidEvents,true);assert.equal(snapshot.completeness.complete,false);
 f.progress(0,'guid');f.progress(0,'guid',{state:'inProgress'});assert.equal((await f.read(a)).records[0].state,'completed');
});
test('progress without an observed start reports incomplete attribution without inventing a download',async t=>{
 const f=fixture();t.after(()=>f.close());const a=await f.bind();f.progress(0,'old-download');const snapshot=await f.read(a);assert.equal(snapshot.records.length,0);assert.equal(snapshot.completeness.unattributedProgress,true);assert.equal(snapshot.completeness.complete,false);
});
test('128-record bound reports overflow and never evicts or reassigns the retained IDs',async t=>{
 const f=fixture();t.after(()=>f.close());const a=await f.bind(),b=await f.bind(1);for(let n=0;n<128;n++)f.begin(0,'g-'+n);const first=(await f.read(a)).records[0].id;f.begin(0,'overflow-a');f.begin(1,'overflow-b');
 const one=await f.read(a),two=await f.read(b);assert.equal(one.records.length,128);assert.equal(one.records[0].id,first);assert.equal(two.records.length,0);assert.equal(one.completeness.overflow,true);assert.equal(two.completeness.overflow,true);assert.equal(one.completeness.complete,false);assert.equal(f.relay.downloadRecords.size,128);
});
test('same GUID arriving from another tab is reported as invalid rather than reattributed by URL',async t=>{
 const f=fixture();t.after(()=>f.close());const a=await f.bind(),b=await f.bind(1);f.begin(0,'shared');f.begin(1,'shared');assert.equal((await f.read(a)).records.length,1);assert.equal((await f.read(b)).records.length,0);assert.equal((await f.read(a)).completeness.invalidEvents,true);assert.equal((await f.read(b)).completeness.invalidEvents,true);
});
test('retirement and debugger detachment invalidate exact-page monitoring without cancelling downloads',async t=>{
 const f=fixture();t.after(()=>f.close());const a=await f.bind();f.begin(0);f.relay.event('chrome.debugger.onDetach',[{tabId:11},'target_closed']);assert.throws(()=>f.relay.downloadsForPage(f.pages[0]),/detached/);assert.equal(f.relay.downloadRecords.size,0);
 await f.relay.retire();assert.throws(()=>f.relay.downloadsForPage(f.pages[1]),/retired/);assert.equal(f.relay.downloadRecords.size,0);await assert.rejects(f.read(a),/retired/);
});
test('browser and page download behavior overrides explicitly refuse before Chrome forwarding',async t=>{
 const f=fixture();t.after(()=>f.close());for(const method of ['Browser.setDownloadBehavior','Page.setDownloadBehavior'])await assert.rejects(f.relay.cdpCommand({id:1,method,params:{behavior:'allow',downloadPath:'/tmp'}}),/without behavior overrides/);
});
test('provider without an exact-page monitoring hook refuses truthfully',async t=>{
 const f=fixture();t.after(()=>f.close());const provider=new PlaywrightBrowserProvider({id:'chrome',mode:'extension',connect:async()=>({browser:f.browser,context:f.ctx})});t.after(()=>provider.close());const tab=await provider.bindPage(f.pages[0],context());await assert.rejects(provider.call({operation:'downloads',tab:tab.id},context()),/unavailable for this browser provider/);
});
test('persistent facade forwards exact tab downloads and reset retires the old handle',async t=>{
 const f=fixture(),tab=await f.bind(),runtime=new Runtime({async call(){return[];}},undefined,f.provider);t.after(()=>f.relay.close());t.after(()=>runtime.close());f.begin(0);f.progress(0);
 const first=await runtime.execute(`const tab=await cua.getTab(${JSON.stringify(tab.id)},{browser:'chrome'});const saved=await tab.downloads();nodeRepl.write(saved.records[0].state);`);assert.equal(first.isError,undefined);assert.ok(first.content.some(c=>c.type==='text'&&c.text==='completed'));
 const next=await runtime.execute('nodeRepl.write((await tab.downloads()).records[0].id===saved.records[0].id)');assert.equal(next.content[0].text,'true');await runtime.reset();await runtime.settle();const reset=await runtime.execute('nodeRepl.write(typeof tab)');assert.equal(reset.content[0].text,'undefined');
});

test('paired creation rechecks dialog admission after asynchronous readiness before creating a tab',async t=>{
 const f=fixture(),profileId=randomUUID(),browserEpoch=randomUUID();let creates=0;const relay={async start(){},async inventory(){return {profileId,browserEpoch,selectionSequence:0,tabs:[{id:11,windowId:7,url:f.pages[0].url()}],lastFocusedWindowId:7,selectionSource:'focused'};},async acquire(){return {tab:{id:11,windowId:7,url:f.pages[0].url()},targetInfo:{targetId:'target-1'},selection:{source:'focused',sequence:0,observedAt:1}};},connectPlaywright:()=>f.relay.connectPlaywright(),pageForTarget:id=>f.relay.pageForTarget(id),async createTab(){creates++;throw Error('must not create');},retire:()=>f.relay.retire(),close:()=>f.relay.close()};
 const paired=new PairedExtensionBrowserProvider({root:'/private/fixture',extensionId:'a'.repeat(32),profileId},()=>relay);t.after(()=>paired.close());
 await paired.call({operation:'acquire',browser:'chrome',selection:'current'},context());
 const pending=paired.call({operation:'new',browser:'chrome',url:'https://same.test/new'},context());
 queueMicrotask(()=>f.pages[0].emit('dialog',{type:()=> 'alert',message:()=> 'late',defaultValue:()=> ''}));
 await assert.rejects(pending,/suspended/);assert.equal(creates,0);
});
