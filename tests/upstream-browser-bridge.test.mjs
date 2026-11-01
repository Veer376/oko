import test from 'node:test';
import assert from 'node:assert/strict';
import {UpstreamBrowserBridge} from '../dist/upstream-browser-bridge.js';
import {Runtime} from '../dist/runtime.js';
import {validateBrowser} from '../dist/browser-contract.js';
const context=()=>({operationId:'bridge-test',generation:0,signal:new AbortController().signal});
function fixture(){
 let serial=0;const calls=[];
 const ok=value=>({content:[],structuredContent:value});
 const client={async call(tool,args){calls.push({tool,args});
  if(tool==='list_apps')return ok({apps:[{pid:9,bundle_id:'com.google.Chrome',running:true}]});
  if(tool==='list_windows')return ok({windows:[{pid:9,window_id:11,title:'Fixture',layer:0}]});
  if(tool==='get_browser_state'&&args.pid)return ok({status:'ok',mode:'bind',target_id:'target-11',binding_quality:'exact',mutation_allowed:true,tabs:[{tab_id:'tab-11',title:'Fixture',url:'https://fixture.test',active:null}]});
  if(tool==='get_browser_state'){
   const id='p'+(++serial);const result=ok({status:'ok',mode:'snapshot',target_id:'target-11',tab_id:'tab-11',snapshot:{id,format:'semantic_v2',complete:true,selected_nodes:1,total_nodes:1},page:{url:'https://fixture.test',title:'Fixture'},outline:'['+id+':1] button Save',refs:[{ref:id+':1',role:'button',name:'Save',actions:['click']}],content_refs:[],oopif:{status:'attached',frames:0}});
   if(args.include_screenshot)result.content.push({type:'image',mimeType:'image/png',data:'iVBORw0KGgo='});return result;
  }
  return ok({status:'ok',effect:'unverifiable'});
 },async revoke(){calls.push({tool:'REVOKE'});},async close(){calls.push({tool:'CLOSE'});}};
 const browser=new UpstreamBrowserBridge(client);return {browser,calls,client};
}
test('persistent facade binds Driver windows/tabs, observes refs and routes exact clicks',async()=>{
 const f=fixture();const native={async call(){return[];},async revoke(){},async close(){}};const runtime=new Runtime(native,undefined,f.browser);
 try{
  const first=await runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var windows=await browser.windows();var connected=await browser.connect(windows[0]);var tab=await connected.getTab(connected.tabs[0].id);var state=await tab.getState({emit:false});nodeRepl.write(state.refs[0].name);');
  assert.equal(first.isError,undefined);assert.equal(first.content.at(-1).text,'Save');
  const next=await runtime.execute('await tab.click(state.refs[0].ref);nodeRepl.write(typeof tab.playwright);');assert.equal(next.isError,undefined);assert.equal(next.content.at(-1).text,'undefined');
  const click=f.calls.find(c=>c.tool==='browser_click');assert.equal(click.args.target_id,'target-11');assert.equal(click.args.tab_id,'tab-11');assert.equal(click.args.ref,'p2:1');
  const screenshot=await runtime.execute('await nodeRepl.emitImage(await tab.screenshot())');assert.equal(screenshot.isError,undefined);assert.ok(screenshot.content.some(c=>c.type==='image'));
  await runtime.reset();await runtime.settle();assert.equal((await runtime.execute('nodeRepl.write(typeof tab)')).content[0].text,'undefined');
 }finally{await runtime.close();}
});
test('unconnected tab inventory refuses, restricted Chrome and unsupported new tabs never dispatch',async()=>{
 const f=fixture();await assert.rejects(f.browser.call({operation:'tabs',browser:'chrome'},context()),/No browser window connected/);
 await assert.rejects(f.browser.call({operation:'new',browser:'chrome'},context()),/unsupported_capability/);
 const scoped=new UpstreamBrowserBridge(f.client,['com.apple.TextEdit']);assert.deepEqual(await scoped.call({operation:'list'},context()),[]);await assert.rejects(scoped.call({operation:'select',id:'chrome'},context()),/outside/);assert.equal(f.calls.length,0);
});
test('Driver browser boundary validates identity, one select criterion and refuses unknown fields',()=>{
 assert.throws(()=>validateBrowser({operation:'upstream',request:{action:'bind',pid:9,windowId:0}}));
 assert.throws(()=>validateBrowser({operation:'upstream',request:{action:'click',tab:'a',ref:'r'}}));
 assert.throws(()=>validateBrowser({operation:'upstream',request:{action:'select',tab:'a',document:'d',ref:'r',label:'a',value:'b'}}));
 assert.throws(()=>validateBrowser({operation:'upstream',request:{action:'windows',grant:true}}));
});
test('attached-tab inventory has one owner and removes rebound or closed targets',async()=>{
 const f=fixture(),bind={operation:'upstream',request:{action:'bind',pid:9,windowId:11}};
 const old=await f.browser.call(bind,context());const next=await f.browser.call(bind,context());
 const tabs=await f.browser.call({operation:'tabs',browser:'chrome'},context());assert.equal(tabs.length,1);assert.equal(tabs[0].id,next.tabs[0].id);assert.notEqual(tabs[0].id,old.tabs[0].id);
 const original=f.client.call;f.client.call=async(tool,args)=>tool==='list_windows'?{content:[],structuredContent:{windows:[]}}:original(tool,args);
 await assert.rejects(f.browser.call({operation:'bind',tab:next.tabs[0].id},context()),/closed/);
 await assert.rejects(f.browser.call({operation:'tabs',browser:'chrome'},context()),/No browser window connected/);
});
test('discovery followed by an attachment refusal does not claim input was dispatched',async()=>{
 const f=fixture();const original=f.client.call;f.client.call=async(tool,args)=>tool==='get_browser_state'?{isError:true,content:[],structuredContent:{status:'refused',refusal:{code:'browser_consent_required'}}}:original(tool,args);
 const runtime=new Runtime({async call(){return[];},async revoke(){},async close(){}},undefined,f.browser);
 try{
  const result=await runtime.execute('var browser=await cua.getBrowser({id:"chrome"});var windows=await browser.windows();await browser.connect(windows[0]);');
  assert.equal(result.isError,true);assert.equal(result.structuredContent.error.delivery,'not_dispatched');assert.ok(result.content.some(c=>c.type==='text'&&c.text.includes('browser_consent_required')));
 }finally{await runtime.close();}
});
