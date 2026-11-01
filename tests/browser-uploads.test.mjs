import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {IsolatedBrowserProvider,isolatedBrowserId} from '../dist/browser-provider.js';
import {validateBrowser} from '../dist/browser-contract.js';
import {Runtime} from '../dist/runtime.js';
const context=()=>({operationId:'uploads',generation:0,signal:new AbortController().signal});
const text=r=>r.content.filter(c=>c.type==='text').map(c=>c.text).join('\n');
const payload=[{name:'draft-नमस्ते.txt',mimeType:'text/plain',bytes:[0,127,128,255]}];
const request={operation:'locator',tab:'tab',document:'document',steps:[{kind:'locator',value:'input[type=file]'}],action:'setInputFiles',files:payload};
function lab(){
 const browser=new EventEmitter(),ctx=new EventEmitter(),page=new EventEmitter();let connected=true;const calls=[];const frames=[];
 const makeFrame=parent=>{const f={parentFrame:()=>parent,isDetached:()=>false,url:()=>'about:blank',name:()=>parent?'child':'main',disposed:0,resolved:0,
  locator(){const loc={nth(){return loc;},async ariaSnapshot(){return '- button "Upload"';},async elementHandle(){f.resolved++;await f.resolveHook?.();return {async setInputFiles(files,options){calls.push({frame:f,files,options});await f.inputHook?.();},async dispose(){f.disposed++;}};}};return loc;}};frames.push(f);return f;};
 const main=makeFrame(null),child=makeFrame(main);page.mainFrame=()=>main;page.frames=()=>frames;page.isClosed=()=>false;page.url=()=>'about:blank';page.title=async()=>'Upload lab';page.locator=main.locator;
 ctx.pages=()=>[page];ctx.newPage=async()=>page;ctx.setDefaultTimeout=()=>{};ctx.setDefaultNavigationTimeout=()=>{};browser.newContext=async()=>ctx;browser.isConnected=()=>connected;browser.close=async()=>{connected=false;};
 const provider=new IsolatedBrowserProvider({executablePath:'/unused'},async()=>browser);
 return {provider,page,main,child,calls,observe:()=>provider.call({operation:'new',browser:isolatedBrowserId},context()),upload:(tab,view,c=context())=>provider.call({...request,tab:tab.id,document:tab.document,...(view?{frame:view.frame,frameDocument:view.frameDocument}:{})},c)};
}
test('upload contract permits only explicit bounded byte buffers and basenames',()=>{
 assert.equal(validateBrowser(request).files[0].name,payload[0].name);assert.deepEqual(validateBrowser({...request,files:[]}).files,[]);
 const invalid=[{...request,files:undefined},{...request,action:'click'},...['/tmp/draft','../draft','folder/draft','folder\\draft','.','..','bad\nname'].map(name=>({...request,files:[{...payload[0],name}]})),
  ...['text/plain\nHeader:x','\u0000'].map(mimeType=>({...request,files:[{...payload[0],mimeType}]})),
  ...[[-1],[256],[1.5],['1']].map(bytes=>({...request,files:[{...payload[0],bytes}]})),
  {...request,files:[{name:'file.txt',mimeType:'text/plain',path:'/tmp/file.txt',bytes:[]}]},
  {...request,files:Array.from({length:17},()=>payload[0])},
  {...request,files:[{...payload[0],bytes:new Array(524289).fill(1)},{...payload[0],bytes:new Array(524288).fill(1)}]}];
 for(const input of invalid)assert.throws(()=>validateBrowser(input));
});
test('upload pins one exact element and converts only supplied bytes into FilePayload buffers',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();await l.upload(tab);assert.equal(l.calls.length,1);const call=l.calls[0];assert.equal(call.frame,l.main);assert.deepEqual(call.files,[{name:payload[0].name,mimeType:'text/plain',buffer:Buffer.from(payload[0].bytes)}]);assert.equal(call.options.timeout,30000);assert.ok(call.options.signal instanceof AbortSignal);assert.equal(l.main.disposed,1);assert.equal(l.child.resolved,0);
});
test('frame upload preserves exact main and frame document tokens',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.provider.call({operation:'frames',tab:tab.id,document:tab.document},context()),view=await l.provider.call({operation:'frame_snapshot',tab:tab.id,document:tab.document,frame:inv.frames[1].id},context());
 await l.upload(tab,view);assert.equal(l.calls[0].frame,l.child);assert.equal(l.main.resolved,0);assert.equal(l.child.disposed,1);
 l.child.resolveHook=()=>l.page.emit('framenavigated',l.child);await assert.rejects(l.upload(tab,view),/Stale frame document/);assert.equal(l.calls.length,1);assert.equal(l.child.disposed,2);
});
test('main navigation or cancellation during upload resolution sends no file data',async t=>{
 for(const mode of ['navigation','cancel']){
  const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),abort=new AbortController();l.main.resolveHook=()=>mode==='navigation'?l.page.emit('framenavigated',l.main):abort.abort();
  await assert.rejects(l.upload(tab,undefined,{...context(),signal:abort.signal}),mode==='navigation'?/Stale document/:/revoked/);assert.equal(l.calls.length,0);assert.equal(l.main.disposed,1);
 }
});
test('document change after admitted upload reports uncertain effect and never retries',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();l.main.inputHook=()=>l.page.emit('framenavigated',l.main);await assert.rejects(l.upload(tab),/effects may be unknown/);assert.equal(l.calls.length,1);assert.equal(l.main.disposed,1);
});
test('upload change dialogs retain the original task until exact sequential handling',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe();let accepted=0;
 l.main.inputHook=()=>new Promise(resolve=>l.page.emit('dialog',{type:()=>'confirm',message:()=>'Upload?',defaultValue:()=>'',async accept(){accepted++;resolve();},async dismiss(){resolve();}}));
 const receipt=await l.upload(tab);assert.equal(receipt.status,'dialog_pending');assert.equal(l.main.disposed,0);await l.provider.call({operation:'dialog_handle',tab:tab.id,dialog:receipt.dialog.id,accept:true},context());assert.equal(accepted,1);assert.equal(l.calls.length,1);assert.equal(l.main.disposed,1);
});
test('persistent facade sends only explicit upload JSON and preserves timeout options',async t=>{
 const l=lab(),runtime=new Runtime({async call(){return [];}},undefined,l.provider);t.after(()=>runtime.close());
 const result=await runtime.execute(`const b=await cua.getBrowser({id:'${isolatedBrowserId}'});const tab=await b.tabs.new();await tab.playwright.locator('input[type=file]').setInputFiles(${JSON.stringify(payload)},{timeoutMs:777});`);assert.equal(result.isError,undefined,text(result));assert.equal(l.calls.length,1);assert.equal(l.calls[0].options.timeout,30000);assert.ok(l.calls[0].options.signal instanceof AbortSignal);
 const invalid=await runtime.execute(`await tab.playwright.locator('input[type=file]').setInputFiles('/tmp/private-file')`);assert.equal(invalid.isError,true);assert.equal(l.calls.length,1);
 const raw=await runtime.execute(`await tab.playwright.locator('input[type=file]').setInputFiles([{name:'x',mimeType:'text/plain',bytes:[1],path:'/tmp/private-file'}])`);assert.equal(raw.isError,true);assert.equal(l.calls.length,1);
});
