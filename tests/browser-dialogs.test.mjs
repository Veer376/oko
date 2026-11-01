import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {IsolatedBrowserProvider,isolatedBrowserId} from '../dist/browser-provider.js';
import {validateBrowser} from '../dist/browser-contract.js';
import {Runtime} from '../dist/runtime.js';
const context=()=>({operationId:'dialogs',generation:0,signal:new AbortController().signal});
const text=r=>r.content.filter(c=>c.type==='text').map(c=>c.text).join('\n');
function deferred(){let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b;});return {promise,resolve,reject};}
function lab(){
 const browser=new EventEmitter(),ctx=new EventEmitter(),page=new EventEmitter();let connected=true;const main={};let input=0,disposed=0,released=0,prepare=0;const running=new Set();
 const start=async()=>{input++;const pending=deferred();running.add(pending);l.current=pending;l.open('confirm','Continue?','',()=>pending.resolve());await pending.promise;running.delete(pending);};
 const locator={nth(){return locator;},async ariaSnapshot(){return '- button "Open"';},async elementHandle(){await l.resolveHook?.();return {async click(options){await l.inputHook(options);},async dispose(){disposed++;}};}};
 page.mainFrame=()=>main;page.isClosed=()=>false;page.url=()=>'about:blank';page.title=async()=>'Dialog lab';page.locator=()=>locator;page.goto=async()=>{await l.inputHook();return null;};
 ctx.pages=()=>[page];ctx.newPage=async()=>page;ctx.setDefaultTimeout=()=>{};ctx.setDefaultNavigationTimeout=()=>{};
 browser.newContext=async()=>ctx;browser.isConnected=()=>connected;browser.close=async()=>{connected=false;for(const p of running)p.reject(new Error('transport closed'));};
 const provider=new IsolatedBrowserProvider({executablePath:'/unused'},async()=>browser);
 const l={provider,page,main,inputHook:start,current:undefined,resolveHook:undefined,dialogs:[],get input(){return input;},get disposed(){return disposed;},get released(){return released;},
  open(type,message,defaultValue='',handle=()=>{}){const d={accepted:[],dismissed:0,type:()=>type,message:()=>message,defaultValue:()=>defaultValue,async accept(value){d.accepted.push(value);await handle(true,value);},async dismiss(){d.dismissed++;await handle(false);}};l.dialogs.push(d);page.emit('dialog',d);return d;},
  async observe(){return provider.call({operation:'new',browser:isolatedBrowserId},context());},
  call(r,c=context()){return provider.call(r,c);},
  click(tab,c=context(),options){return provider.call({operation:'locator',tab:tab.id,document:tab.document,steps:[{kind:'locator',value:'button'}],action:'click',...(options?{options}:{})},c);},
  inspect(tab){return provider.call({operation:'dialog',tab:tab.id},context());},
  handle(tab,id,accept,promptText){return provider.call({operation:'dialog_handle',tab:tab.id,dialog:id,accept,...(promptText===undefined?{}:{promptText})},context());}};
 return l;
}
test('dialog schema closes raw operations and requires explicit decision',()=>{
 for(const request of [{operation:'dialog_handle',tab:'t',dialog:'d'},{operation:'dialog_handle',tab:'t',dialog:'d',accept:true,extra:1},{operation:'dialog',tab:'t',url:'https://x.test'}])assert.throws(()=>validateBrowser(request));
 assert.equal(validateBrowser({operation:'dialog_handle',tab:'t',dialog:'d',accept:false}).accept,false);
});
test('dialog-producing input returns pending receipt and a later call settles the original task',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),receipt=await l.click(tab);
 assert.equal(receipt.status,'dialog_pending');assert.equal(receipt.dialog.type,'confirm');assert.equal(receipt.dialog.message,'Continue?');assert.equal(l.disposed,0);assert.equal(l.input,1);
 assert.deepEqual(await l.inspect(tab),receipt.dialog);
 await assert.rejects(l.click(tab),/suspended/);assert.equal(l.input,1);
 const done=await l.handle(tab,receipt.dialog.id,true);assert.equal(done.status,'completed');assert.equal(l.disposed,1);assert.equal(l.dialogs[0].accepted.length,1);assert.equal(await l.inspect(tab),null);
 l.inputHook=async()=>{};await l.click(tab);assert.equal(l.disposed,2);
});
test('chained dialogs retain one original input task and require each exact dialog token',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();let completion;
 l.inputHook=async()=>{const wait=deferred();completion=wait;l.open('confirm','First','',()=>l.open('prompt','Second','draft',()=>wait.resolve()));await wait.promise;};
 const first=await l.click(tab),second=await l.handle(tab,first.dialog.id,true);assert.equal(second.status,'dialog_pending');assert.notEqual(second.dialog.id,first.dialog.id);assert.equal(second.dialog.defaultValue,'draft');assert.equal(l.disposed,0);
 await assert.rejects(l.handle(tab,first.dialog.id,true),/missing or stale/);assert.equal(l.dialogs[1].accepted.length,0);
 const done=await l.handle(tab,second.dialog.id,true,'answer');assert.equal(done.status,'completed');assert.deepEqual(l.dialogs[1].accepted,['answer']);assert.equal(l.disposed,1);assert.ok(completion);
});
test('external dialogs are inspected without dismissal; exact handling validates prompt semantics',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),dialog=l.open('alert','External');const info=await l.inspect(tab);
 assert.equal(info.type,'alert');assert.equal(dialog.dismissed,0);await assert.rejects(l.handle(tab,info.id,true,'invalid'),/promptText/);assert.equal(dialog.accepted.length,0);
 const done=await l.handle(tab,info.id,false);assert.equal(done.status,'completed');assert.equal(dialog.dismissed,1);
 const prompt=l.open('prompt','Name','default');const p=await l.inspect(tab);await assert.rejects(l.handle(tab,p.id,false,'invalid'),/promptText/);await l.handle(tab,p.id,true,'value');assert.deepEqual(prompt.accepted,['value']);
});
test('navigation invalidates dialog token and failed handling is uncertain instead of replayed',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),dialog=l.open('confirm','Pending');const info=await l.inspect(tab);l.page.emit('framenavigated',l.main);
 await assert.rejects(l.handle(tab,info.id,true),/document is stale/);assert.equal(dialog.accepted.length,0);
 const next=l.open('confirm','New','',()=>{throw new Error('ack lost');});const fresh=await l.inspect(tab);
 await assert.rejects(l.handle(tab,fresh.id,true),/ack lost/);assert.equal((await l.inspect(tab)).state,'uncertain');await assert.rejects(l.handle(tab,fresh.id,true),/uncertain/);assert.equal(next.accepted.length,1);
});
test('Stop owns and drains the suspended action and disposes input resources',async()=>{
 const l=lab(),tab=await l.observe(),receipt=await l.click(tab);assert.equal(receipt.status,'dialog_pending');await l.provider.revoke();assert.equal(l.disposed,1);await assert.rejects(l.inspect(tab),/closed or foreign/);await l.provider.close();
});
test('a failed original action stays observable after dialog resolution and is never replayed',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();l.inputHook=async()=>{const wait=deferred();l.open('confirm','Fail afterward','',()=>wait.reject(new Error('input outcome lost')));await wait.promise;};
 const receipt=await l.click(tab);await assert.rejects(l.handle(tab,receipt.dialog.id,true),/input outcome lost/);assert.equal(l.disposed,1);assert.equal(await l.inspect(tab),null);
});
test('navigation input can hand off its dialog and returns its new document after settlement',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();l.inputHook=async()=>{const wait=deferred();l.open('confirm','Navigate','',()=>wait.resolve());await wait.promise;l.page.emit('framenavigated',l.main);};
 const receipt=await l.call({operation:'goto',tab:tab.id,document:tab.document,url:'https://lab.test'});assert.equal(receipt.status,'dialog_pending');const done=await l.handle(tab,receipt.dialog.id,true);assert.notEqual(done.document,tab.document);
});
test('dialog that appears during element resolution refuses input and disposes the element',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();l.resolveHook=()=>l.open('alert','Before dispatch');await assert.rejects(l.click(tab),/suspended/);assert.equal(l.input,0);assert.equal(l.disposed,1);
});
test('persistent REPL emits dialog handoff even when the caller discards an action return',async t=>{
 const l=lab(),runtime=new Runtime({async call(){return [];}},undefined,l.provider);t.after(()=>runtime.close());
 const first=await runtime.execute(`const b=await cua.getBrowser({id:'${isolatedBrowserId}'});const tab=await b.tabs.new();await tab.playwright.locator('button').click();`);assert.equal(first.isError,undefined,text(first));assert.match(text(first),/dialog_pending/);assert.equal(first.structuredContent.browserPending,0);
 const blocked=await runtime.execute(`await tab.playwright.locator('button').click()`);assert.equal(blocked.isError,true);assert.match(text(blocked),/suspended/);assert.equal(l.input,1);
 const done=await runtime.execute(`const dialog=await tab.getJsDialog();nodeRepl.write(await tab.handleJsDialog(dialog.id,{accept:true}));`);assert.equal(done.isError,undefined,text(done));assert.match(text(done),/completed/);assert.equal(l.disposed,1);
});
test('dialogclosed clears only the exact object and preserves a newer chained dialog',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),old=l.open('alert','Old'),oldInfo=await l.inspect(tab),next=l.open('confirm','New');
 l.page.emit('dialogclosed',old);assert.notEqual((await l.inspect(tab)).id,oldInfo.id);assert.equal((await l.inspect(tab)).message,'New');l.page.emit('dialogclosed',next);assert.equal(await l.inspect(tab),null);
});
test('manual dialog closure waits for original completion before permitting new input',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),receipt=await l.click(tab);l.page.emit('dialogclosed',l.dialogs[0]);assert.equal(await l.inspect(tab),null);
 assert.throws(()=>l.provider.assertCanMutate(context()),/suspended/);l.current.resolve();await new Promise(r=>setImmediate(r));l.provider.assertCanMutate(context());l.inputHook=async()=>{};await l.click(tab);assert.equal(l.disposed,2);
});
test('manual closure retains a failed original action for truthful admission before new input',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();await l.click(tab);l.page.emit('dialogclosed',l.dialogs[0]);l.current.reject(new Error('original action lost'));await new Promise(r=>setImmediate(r));
 assert.throws(()=>l.provider.assertCanMutate(context()),/Fresh exact-tab observation required/);assert.throws(()=>l.provider.assertCanMutate(context()),/Fresh exact-tab observation required/);assert.equal(l.disposed,1);l.inputHook=async()=>{};const fresh=await l.call({operation:'snapshot',tab:tab.id});assert.notEqual(fresh.document,tab.document);await assert.rejects(l.click(tab),/Stale document/);await l.click(fresh);assert.equal(l.disposed,2);
});

test('exact dialog pauses the active budget and resumes it after manual closure',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();let signal,dialog,finish;
 l.inputHook=async options=>{
  signal=options.signal;assert.equal(options.timeout,30000);
  await new Promise((resolve,reject)=>{finish=resolve;dialog=l.open('prompt','Paused budget');signal.addEventListener('abort',()=>reject(signal.reason),{once:true});});
 };
 const receipt=await l.click(tab,context(),{timeoutMs:80});assert.equal(receipt.status,'dialog_pending');assert.equal(receipt.action.deadline.activeTimeoutMs,80);assert.equal(receipt.action.deadline.absoluteTimeoutMs,30000);
 await new Promise(r=>setTimeout(r,160));assert.equal(signal.aborted,false);assert.ok(receipt.action.deadline.activeRemainingMs>0);
 l.page.emit('dialogclosed',dialog);await new Promise(r=>setTimeout(r,110));assert.equal(signal.aborted,true);assert.match(signal.reason.message,/active-time budget expired/);
 assert.throws(()=>l.provider.assertCanMutate(context()),/Fresh exact-tab observation/);
 const fresh=await l.call({operation:'snapshot',tab:tab.id});assert.notEqual(fresh.document,tab.document);await assert.rejects(l.click(tab),/Stale document/);finish();
});
test('finite absolute ceiling expires a paused modal but leaves exact dialog handling possible',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();let signal;
 l.inputHook=async options=>{
  signal=options.signal;
  await new Promise((resolve,reject)=>{l.open('prompt','Absolute budget','draft',()=>resolve());signal.addEventListener('abort',()=>reject(signal.reason),{once:true});});
 };
 t.mock.timers.enable({apis:['setTimeout']});
 const receipt=await l.click(tab);t.mock.timers.tick(29999);assert.equal(signal.aborted,false);t.mock.timers.tick(1);assert.equal(signal.aborted,true);
 await new Promise(r=>setImmediate(r));assert.match(signal.reason.message,/absolute 30000 ms ceiling/);assert.throws(()=>l.provider.assertCanMutate(context()),/Fresh exact-tab observation/);
 // The observation token expired; the actual navigation did not. Only the exact
 // existing dialog can still be resolved, and its original input remains failed.
 const pending=await l.inspect(tab);assert.equal(pending.id,receipt.dialog.id);
 await assert.rejects(l.handle(tab,pending.id,true,'after deadline'),/absolute 30000 ms ceiling/);
 assert.equal(l.dialogs[0].accepted.length,1);assert.equal(await l.inspect(tab),null);
 const fresh=await l.call({operation:'snapshot',tab:tab.id});assert.notEqual(fresh.document,tab.document);l.inputHook=async()=>{};await l.click(fresh);
});
test('uncertain dialog response invalidates observation tokens even without an original action',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();const d=l.open('confirm','External','',()=>{throw Error('dialog acknowledgement lost');});const info=await l.inspect(tab);
 await assert.rejects(l.handle(tab,info.id,true),/acknowledgement lost/);assert.throws(()=>l.provider.assertCanMutate(context()),/Fresh exact-tab observation/);
 l.page.emit('dialogclosed',d);const fresh=await l.call({operation:'snapshot',tab:tab.id});assert.notEqual(fresh.document,tab.document);l.inputHook=async()=>{};await assert.rejects(l.click(tab),/Stale document/);await l.click(fresh);
});

test('active budget expiry during pointer preparation restores the lease without dispatching later input',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),events=[];
 l.provider.current.preparePointerInput=async()=>{events.push('prepare');await new Promise(r=>setTimeout(r,90));return async()=>events.push('restore');};
 await assert.rejects(l.click(tab,context(),{timeoutMs:25}),/active-time budget expired/);assert.equal(l.input,0);assert.deepEqual(events,['prepare','restore']);assert.equal(l.disposed,1);
 assert.throws(()=>l.provider.assertCanMutate(context()),/Fresh exact-tab observation/);
});
