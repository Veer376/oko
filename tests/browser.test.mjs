import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {IsolatedBrowserProvider,isolatedBrowserId} from '../dist/browser-provider.js';
import {validateBrowser} from '../dist/browser-contract.js';
import {Runtime} from '../dist/runtime.js';
import {NoDispatchError} from '../dist/contract.js';
const context=()=>({operationId:'test',generation:0,signal:new AbortController().signal});
const text=result=>result.content.filter(x=>x.type==='text').map(x=>x.text).join('\n');
function fakeBrowser(){
 const browser=new EventEmitter();let connected=true;const pages=[];
 const context=new EventEmitter();context.setDefaultTimeout=()=>{};context.setDefaultNavigationTimeout=()=>{};context.pages=()=>pages;
 context.newPage=async()=>{
  const page=new EventEmitter();let closed=false;const frame={};page.mainFrame=()=>frame;page.isClosed=()=>closed;
  page.title=async()=>'Lab';page.url=()=>'about:blank';page.locator=()=>({ariaSnapshot:async()=>'- button "Add"'});
  page.close=async()=>{closed=true;page.emit('close');};
  pages.push(page);context.emit('page',page);return page;
 };
 browser.newContext=async()=>context;browser.isConnected=()=>connected;browser.close=async()=>{connected=false;for(const page of pages)await page.close();};
 return {browser,pages,context};
}
test('browser schema rejects unknown/raw operations, lost options and unbounded waits',()=>{
 for(const input of [
  ...['iframe >> internal:control=enter-frame >> button','xpath=//button','//iframe'].map(value=>({operation:'locator',tab:'t',document:'d',steps:[{kind:'locator',value}],action:'click'})),
  {operation:'evaluate',code:'1'},
  {operation:'select',id:'x',extra:true},
  {operation:'goto',tab:'t',document:'d'},
  {operation:'reload',tab:'t',document:'d',url:'https://example.com'},
  {operation:'locator',tab:'t',document:'d',steps:[{kind:'locator',value:'x',options:{exact:true}}],action:'count'},
  {operation:'locator',tab:'t',document:'d',steps:[{kind:'getByText',value:'x',options:{name:'x'}}],action:'count'},
  {operation:'locator',tab:'t',document:'d',steps:[{kind:'locator',value:'x'}],action:'click',options:{timeoutMs:0}},
  {operation:'locator',tab:'t',document:'d',steps:[{kind:'locator',value:'x'}],action:'fill'},
 ])assert.throws(()=>validateBrowser(input),JSON.stringify(input));
});
test('configured inventory and invalid requests never launch; no foreign browser fallback',async t=>{
 let launches=0;const p=new IsolatedBrowserProvider({executablePath:'/unused'},async()=>{launches++;throw new Error('unexpected launch');});t.after(()=>p.close());
 assert.equal((await p.call({operation:'list'},context()))[0].id,isolatedBrowserId);
 assert.deepEqual(await p.call({operation:'tabs',browser:isolatedBrowserId},context()),[]);
 for(const request of [{operation:'select',id:'chrome'},{operation:'new',browser:isolatedBrowserId,url:'file:///etc/passwd'},{operation:'bind',tab:'foreign'}])await assert.rejects(p.call(request,context()),NoDispatchError);
 assert.equal(launches,0);
});
test('browser retirement during launch owns late process and closes it before replacement',async t=>{
 const fake=fakeBrowser();let release,started;const entered=new Promise(r=>started=r);let launches=0,closes=0;
 const original=fake.browser.close;fake.browser.close=async()=>{closes++;await original();};
 const p=new IsolatedBrowserProvider({executablePath:'/unused'},()=>{launches++;started();return new Promise(r=>release=r);});t.after(()=>p.close());
 const pending=p.call({operation:'new',browser:isolatedBrowserId},context());const failed=assert.rejects(pending);await entered;
 const retirement=p.revoke();
 await assert.rejects(p.call({operation:'select',id:isolatedBrowserId},context()),NoDispatchError);
 release(fake.browser);await failed;await retirement;
 assert.equal(closes,1);assert.equal(launches,1);assert.equal(fake.pages.length,0);
 assert.equal((await p.call({operation:'select',id:isolatedBrowserId},context())).id,isolatedBrowserId);
});
test('unconfirmed owned-browser close stays fenced, retries exact process, preserves other provider',async t=>{
 const a=fakeBrowser(),b=fakeBrowser();const p=new IsolatedBrowserProvider({executablePath:'/a'},async()=>a.browser),q=new IsolatedBrowserProvider({executablePath:'/b'},async()=>b.browser);
 t.after(()=>q.close());
 const first=await p.call({operation:'new',browser:isolatedBrowserId},context()),second=await q.call({operation:'new',browser:isolatedBrowserId},context());
 let closes=0;const close=a.browser.close;a.browser.close=async()=>{closes++;if(closes===1)throw new Error('close lost');await close();};
 await assert.rejects(p.revoke(),/close lost/);await assert.rejects(p.call({operation:'list'},context()),NoDispatchError);
 assert.equal(b.browser.isConnected(),true);await p.revoke();assert.equal(closes,2);
 await assert.rejects(p.call({operation:'bind',tab:first.id},context()),NoDispatchError);
 assert.equal((await q.call({operation:'bind',tab:second.id},context())).id,second.id);await p.close();
});
test('old document token refuses before locator resolution, closed tab never rebinds',async t=>{
 const fake=fakeBrowser(),p=new IsolatedBrowserProvider({executablePath:'/unused'},async()=>fake.browser);t.after(()=>p.close());
 const tab=await p.call({operation:'new',browser:isolatedBrowserId},context());
 fake.pages[0].emit('framenavigated',fake.pages[0].mainFrame());
 await assert.rejects(p.call({operation:'locator',tab:tab.id,document:tab.document,steps:[{kind:'locator',value:'button'}],action:'click'},context()),/Stale document/);
 await fake.pages[0].close();await assert.rejects(p.call({operation:'bind',tab:tab.id},context()),/closed or foreign/);
});
test('navigation during element resolution refuses without sending pinned input',async t=>{
 const fake=fakeBrowser(),p=new IsolatedBrowserProvider({executablePath:'/unused'},async()=>fake.browser);t.after(()=>p.close());
 const tab=await p.call({operation:'new',browser:isolatedBrowserId},context());let inputs=0,disposed=0;
 const page=fake.pages[0];page.locator=()=>({nth(){},async elementHandle(){page.emit('framenavigated',page.mainFrame());return {async click(){inputs++;},async dispose(){disposed++;}};}});
 await assert.rejects(p.call({operation:'locator',tab:tab.id,document:tab.document,steps:[{kind:'locator',value:'button'}],action:'click'},context()),/Stale document/);
 assert.equal(inputs,0);assert.equal(disposed,1);
});
test('browser facade uses JSON plans, tracks images, rejects unsupported options without native calls',async t=>{
 const calls=[],native=[];const browser={async call(r){calls.push(r);if(r.operation==='select')return {id:isolatedBrowserId,capabilities:{}};if(r.operation==='new'||r.operation==='bind')return {id:'tab',browserId:isolatedBrowserId,document:'doc',state:'lab snapshot'};if(r.operation==='screenshot')return {bytes:[137,80,78,71,13,10,26,10]};if(r.operation==='locator')return r.action==='count'?1:undefined;},async revoke(){},async close(){}};
 const runtime=new Runtime({async call(m){native.push(m);return [];}},undefined,browser);t.after(()=>runtime.close());
 const result=await runtime.execute(`let browser=await cua.getBrowser({id:${JSON.stringify(isolatedBrowserId)}});let tab=await browser.tabs.new();let field=tab.playwright.getByLabel('Draft',{exact:true});await field.fill('x');nodeRepl.write(await field.count());await nodeRepl.emitImage(await tab.screenshot({}));`);
 assert.equal(result.isError,undefined,text(result));assert.equal(result.structuredContent.browserPending,0);assert.equal(result.structuredContent.browserCalls.length,5);assert.equal(native.length,0);
 assert.equal(result.content.filter(x=>x.type==='image').length,1);assert.deepEqual(calls[2].steps,[{kind:'getByLabel',value:'Draft',options:{exact:true}}]);
 const before=calls.length;
 for(const code of [`await tab.playwright.getByRole('button').click({force:true})`,`await tab.playwright.getByText(/regex/).count()`,`await cua.getBrowser({url:'https://example.com'})`,`await cua.createBrowserTab('chromium-isolated','about:blank',{visible:true})`])assert.equal((await runtime.execute(code)).isError,true,code);
 assert.equal(calls.length,before);
});
test('runtime reset interrupts browser work, reports browser pending separately, fences both providers',async t=>{
 let release,entered,cleanup;const started=new Promise(r=>entered=r);let revokes=0,calls=0;
 const browser={async call(){calls++;entered();await new Promise(r=>release=r);return [];},revoke(){return new Promise(r=>cleanup=r);},async close(){}};
 const runtime=new Runtime({async call(){return [];},async revoke(){revokes++;}},undefined,browser);t.after(()=>runtime.close());
 const running=runtime.execute('await cua.listBrowsers();await cua.listApps()');await started;await runtime.reset();
 const result=await running;assert.equal(result.structuredContent.outcome,'unknown');assert.equal(result.structuredContent.browserPending,1);assert.equal(result.structuredContent.nativePending,0);assert.equal(revokes,1);
 assert.equal((await runtime.execute('await cua.listApps()')).isError,true);release();cleanup();await new Promise(r=>setTimeout(r,10));
 assert.equal((await runtime.execute('await cua.listApps()')).isError,undefined);assert.equal(calls,1);browser.revoke=async()=>{};
});
test('failed native cleanup still closes browser; failed browser cleanup fences native dispatch until reset',async t=>{
 let nativeCloses=0,browserCloses=0,fail=true;
 const browser={async call(){return [];},async revoke(){if(fail)throw new Error('browser cleanup');},async close(){browserCloses++;}};
 const runtime=new Runtime({async call(){return [];},async revoke(){},async close(){nativeCloses++;throw new Error('native close');}},undefined,browser);
 await runtime.reset();await new Promise(r=>setTimeout(r,10));assert.equal((await runtime.execute('await cua.listApps()')).isError,true);
 fail=false;await runtime.reset();await new Promise(r=>setTimeout(r,10));assert.equal((await runtime.execute('await cua.listApps()')).isError,undefined);
 await assert.rejects(runtime.close(),/close unconfirmed/);assert.equal(nativeCloses,1);assert.equal(browserCloses,1);
});
