import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {IsolatedBrowserProvider,isolatedBrowserId} from '../dist/browser-provider.js';
import {validateBrowser} from '../dist/browser-contract.js';
import {Runtime} from '../dist/runtime.js';
const context=()=>({operationId:'frames',generation:0,signal:new AbortController().signal});
const text=r=>r.content.filter(c=>c.type==='text').map(c=>c.text).join('\n');
function lab(){
 const browser=new EventEmitter(),ctx=new EventEmitter(),page=new EventEmitter();let connected=true,closed=false;
 const frames=[];
 function frame(name,parent=null){
  const f={name:()=>name,url:()=>name==='main'?'about:blank':'https://same.test/frame',parentFrame:()=>parent,isDetached:()=>f.detached,detached:false,inputs:[],resolutions:0,
   locator(){const loc={nth(){return loc;},first(){return loc;},last(){return loc;},locator(){return loc;},getByRole(){return loc;},
    async ariaSnapshot(){await f.snapshotHook?.();return '- button "'+name+'"';},
    async elementHandle(){f.resolutions++;await f.resolveHook?.();return {async click(){f.inputs.push('click');await f.actionHook?.();},async fill(v){f.inputs.push(v);await f.actionHook?.();},async press(v){f.inputs.push(v);},async dispose(){f.disposals=(f.disposals??0)+1;}};},
    async count(){await f.readHook?.();return 1;}};return loc;},
   getByRole(){return f.locator();},getByLabel(){return f.locator();}};
  frames.push(f);return f;
 }
 const main=frame('main'),left=frame('same',main),nested=frame('nested',left),right=frame('same',main);
 page.mainFrame=()=>main;page.frames=()=>frames.filter(f=>!f.detached);page.isClosed=()=>closed;page.url=main.url;page.title=async()=>'Frame lab';page.locator=main.locator;page.close=async()=>{closed=true;page.emit('close');};
 ctx.pages=()=>closed?[]:[page];ctx.newPage=async()=>page;ctx.setDefaultTimeout=()=>{};ctx.setDefaultNavigationTimeout=()=>{};
 browser.newContext=async()=>ctx;browser.isConnected=()=>connected;browser.close=async()=>{connected=false;};
 const provider=new IsolatedBrowserProvider({executablePath:'/unused'},async()=>browser);
 const observe=()=>provider.call({operation:'new',browser:isolatedBrowserId},context());
 const inventory=tab=>provider.call({operation:'frames',tab:tab.id,document:tab.document},context());
 const snapshot=(tab,id)=>provider.call({operation:'frame_snapshot',tab:tab.id,document:tab.document,frame:id},context());
 const input=(tab,view,action='click',c=context())=>provider.call({operation:'locator',tab:tab.id,document:tab.document,frame:view.frame,frameDocument:view.frameDocument,steps:[{kind:'getByRole',value:'button'}],action,...(action==='fill'?{value:'frame text'}:{})},c);
 return {provider,page,frames,main,left,nested,right,frame,observe,inventory,snapshot,input};
}
test('frame selectors require paired opaque document identity and strict frame observation',()=>{
 const base={operation:'locator',tab:'tab',document:'doc',steps:[{kind:'locator',value:'button'}],action:'click'};
 for(const r of [{...base,frame:'f'},{...base,frameDocument:'d'},{operation:'frame_snapshot',tab:'t',document:'d',frame:'f',url:'https://same.test'}])assert.throws(()=>validateBrowser(r));
 assert.equal(validateBrowser({...base,frame:'f',frameDocument:'fd'}).frame,'f');
});
test('frame inventory records exact hierarchy and duplicate metadata never selects a target',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.inventory(tab);
 assert.equal(inv.mainDocument,tab.document);assert.equal(inv.frames.length,4);assert.equal(new Set(inv.frames.map(f=>f.id)).size,4);
 assert.equal(inv.frames[1].url,inv.frames[3].url);assert.equal(inv.frames[1].name,inv.frames[3].name);assert.notEqual(inv.frames[1].id,inv.frames[3].id);
 assert.equal(inv.frames[2].parent,inv.frames[1].id);assert.equal(inv.frames[0].main,true);
 const view=await l.snapshot(tab,inv.frames[2].id);assert.match(view.state,/nested/);await l.input(tab,view,'fill');
 assert.deepEqual(l.nested.inputs,['frame text']);assert.deepEqual(l.main.inputs,[]);assert.deepEqual(l.left.inputs,[]);assert.deepEqual(l.right.inputs,[]);
 await assert.rejects(l.snapshot(tab,l.nested.url()),/detached or foreign/);
});
test('child navigation expires its document and descendants while preserving sibling locators',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.inventory(tab),left=await l.snapshot(tab,inv.frames[1].id),nested=await l.snapshot(tab,inv.frames[2].id),right=await l.snapshot(tab,inv.frames[3].id);
 l.page.emit('framenavigated',l.left);
 await assert.rejects(l.input(tab,left),/Stale frame document/);await assert.rejects(l.input(tab,nested),/detached or foreign/);await l.input(tab,right);
 assert.deepEqual(l.right.inputs,['click']);assert.equal(l.left.resolutions,0);assert.equal(l.nested.resolutions,0);
 const fresh=await l.snapshot(tab,left.frame);assert.notEqual(fresh.frameDocument,left.frameDocument);await l.input(tab,fresh);
 const next=await l.inventory(tab);assert.notEqual(next.frames[2].id,nested.frame);assert.equal(next.mainDocument,tab.document);
});
test('main navigation expires every frame ID and main token before lookup',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.inventory(tab),view=await l.snapshot(tab,inv.frames[1].id);
 l.page.emit('framenavigated',l.main);await assert.rejects(l.input(tab,view),/Stale document/);assert.equal(l.left.resolutions,0);
 const fresh=await l.provider.call({operation:'snapshot',tab:tab.id},context());assert.notEqual(fresh.document,tab.document);
 await assert.rejects(l.snapshot(fresh,view.frame),/detached or foreign/);const next=await l.inventory(fresh);assert.ok(next.frames.every(f=>!inv.frames.some(old=>old.id===f.id)));
});
test('detached frame never rebinds to a replacement with the same URL and name',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.inventory(tab),view=await l.snapshot(tab,inv.frames[1].id);
 l.left.detached=true;l.page.emit('framedetached',l.left);const replacement=l.frame('same',l.main);assert.equal(replacement.url(),l.left.url());
 await assert.rejects(l.input(tab,view),/detached or foreign/);await assert.rejects(l.snapshot(tab,view.frame),/detached or foreign/);assert.deepEqual(replacement.inputs,[]);
});
test('child navigation or cancellation during resolution sends no input and disposes the resolved node',async t=>{
 for(const mode of ['navigation','cancel']){
  const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.inventory(tab),view=await l.snapshot(tab,inv.frames[1].id),abort=new AbortController();
  l.left.resolveHook=()=>mode==='navigation'?l.page.emit('framenavigated',l.left):abort.abort();
  await assert.rejects(l.input(tab,view,'click',{...context(),signal:abort.signal}),mode==='navigation'?/Stale frame document/:/revoked/);
  assert.deepEqual(l.left.inputs,[]);assert.equal(l.left.disposals,1);
 }
});
test('frame snapshot and reads reject observations crossing a frame navigation',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.inventory(tab);
 l.left.snapshotHook=()=>l.page.emit('framenavigated',l.left);await assert.rejects(l.snapshot(tab,inv.frames[1].id),/Stale frame document/);l.left.snapshotHook=undefined;
 const view=await l.snapshot(tab,inv.frames[1].id);l.left.readHook=()=>l.page.emit('framenavigated',l.left);await assert.rejects(l.input(tab,view,'count'),/Stale frame document/);
});
test('a navigation after admitted frame input is uncertain and never replayed',async t=>{
 const l=lab();t.after(()=>l.provider.close());const tab=await l.observe(),inv=await l.inventory(tab),view=await l.snapshot(tab,inv.frames[1].id);
 l.left.actionHook=()=>l.page.emit('framenavigated',l.left);await assert.rejects(l.input(tab,view),/effects may be unknown/);assert.deepEqual(l.left.inputs,['click']);assert.equal(l.left.disposals,1);
});
test('persistent facade frame views refresh their frame token without renewing old locators',async t=>{
 const calls=[];let token='frame-doc-1';const browser={async call(r){calls.push(r);if(r.operation==='select')return {id:isolatedBrowserId,capabilities:{}};if(r.operation==='new')return {id:'tab',browserId:isolatedBrowserId,document:'main-doc',state:'main'};if(r.operation==='frames')return {tab:'tab',mainDocument:'main-doc',frames:[{id:'frame'}]};if(r.operation==='frame_snapshot')return {tab:'tab',document:'main-doc',frame:'frame',frameDocument:token,state:'frame body'};},async revoke(){},async close(){}};
 const runtime=new Runtime({async call(){return [];}},undefined,browser);t.after(()=>runtime.close());
 const result=await runtime.execute(`const b=await cua.getBrowser({id:'${isolatedBrowserId}'});const tab=await b.tabs.new();const frames=await tab.frames();const frame=await tab.frame(frames.frames[0].id);const old=frame.playwright.getByRole('button');await old.count();`);assert.equal(result.isError,undefined,text(result));
 token='frame-doc-2';const next=await runtime.execute(`await frame.playwright.domSnapshot();await frame.playwright.getByRole('button').count();await old.count();`);assert.equal(next.isError,undefined,text(next));
 const locators=calls.filter(c=>c.operation==='locator');assert.equal(locators.length,3);assert.deepEqual(locators.map(c=>c.frameDocument),['frame-doc-1','frame-doc-2','frame-doc-1']);assert.ok(locators.every(c=>c.frame==='frame'&&c.document==='main-doc'));
});
