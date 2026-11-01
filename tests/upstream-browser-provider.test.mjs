import test from 'node:test';
import assert from 'node:assert/strict';
import {UpstreamBrowserProvider,UpstreamBrowserRefusal,UpstreamBrowserUncertainError} from '../dist/upstream-browser-provider.js';
import {NoDispatchError} from '../dist/contract.js';

const context=(controller=new AbortController(),generation=0)=>({operationId:'browser-test',generation,signal:controller.signal});
const ok=value=>({content:[],structuredContent:value});
function fixture(){
  let sequence=0,windows=[{pid:9,window_id:11,title:'Same title - Google Chrome',layer:0},{pid:9,window_id:12,title:'Same title - Google Chrome',layer:0},{pid:10,window_id:15,title:'Other browser',layer:0}];
  let intercept;
  const calls=[];
  const client={
    async call(tool,args,signal){
      calls.push({tool,args,signal});
      const intercepted=await intercept?.(tool,args);if(intercepted)return intercepted;
      if(tool==='list_apps')return ok({apps:[{pid:9,bundle_id:'com.google.Chrome',running:true},{pid:10,bundle_id:'com.apple.Safari',running:true}]});
      if(tool==='list_windows')return ok({windows});
      if(tool==='get_browser_state'&&args.pid)return ok({status:'ok',mode:'bind',target_id:'target-'+args.window_id,binding_quality:'exact',mutation_allowed:true,tabs:[{tab_id:'tab-'+args.window_id,title:'Same title',url:'https://fixture.test/same',active:null}]});
      if(tool==='get_browser_state'){
        const snapshot='p'+(++sequence);
        const result=ok({status:'ok',mode:'snapshot',target_id:args.target_id,tab_id:args.tab_id,snapshot:{id:snapshot,format:'semantic_v2',complete:true,selected_nodes:2,total_nodes:2,continuation:null},page:{url:'https://fixture.test/same',title:'Same title'},outline:`[${snapshot}:1] textbox "Name"\n[${snapshot}:2] button "Save"`,refs:[{ref:snapshot+':1',role:'textbox',name:'Name',value:'',actions:['type'],states:{disabled:false},frame:'main',visibility:'in_viewport'},{ref:snapshot+':2',role:'button',name:'Save',value:null,actions:['click'],states:{},frame:'main',visibility:'in_viewport'}],content_refs:[],oopif:{status:'attached',frames:0}});
        if(args.include_screenshot)result.content.push({type:'image',mimeType:'image/png',data:'iVBORw0KGgo='});
        return result;
      }
      return ok({status:'ok',effect:'unverifiable',route:'trusted_input'});
    },
    async revoke(){calls.push({tool:'REVOKE'});},
    async close(){calls.push({tool:'CLOSE'});},
  };
  const provider=new UpstreamBrowserProvider(client);
  return {provider,client,calls,setWindows(value){windows=value;},intercept(value){intercept=value;}};
}
async function observed(f,windowId=11){
  const window=await f.provider.call({action:'bind',pid:9,windowId},context());
  const tab=window.tabs[0];const observation=await f.provider.call({action:'observe',tab:tab.id},context());
  return {window,tab,observation};
}
const actions=f=>f.calls.filter(call=>call.tool.startsWith('browser_'));

test('Driver browser inventory is Chrome-only and performs no preparation or launch',async()=>{
  const f=fixture();
  assert.deepEqual(await f.provider.call({action:'windows'},context()),[{pid:9,windowId:11,title:'Same title - Google Chrome'},{pid:9,windowId:12,title:'Same title - Google Chrome'}]);
  await assert.rejects(f.provider.call({action:'bind',pid:10,windowId:15},context()),NoDispatchError);
  assert.ok(f.calls.every(call=>['list_apps','list_windows'].includes(call.tool)));
});

test('exact bind and semantic observation mint document/ref aliases and preserve images',async()=>{
  const f=fixture(),{window,tab}=await observed(f);
  assert.match(window.window,/^ubw:/);assert.match(tab.id,/^ubt:/);assert.equal(tab.active,null);
  const observedState=await f.provider.call({action:'observe',tab:tab.id,includeScreenshot:true},context());
  assert.match(observedState.document,/^ubd:/);assert.equal(observedState.state.complete,true);
  assert.equal(observedState.state.refs[0].name,'Name');assert.deepEqual(observedState.state.refs[0].states,{disabled:false});
  assert.match(observedState.state.refs[0].ref,/^ubr:/);assert.ok(observedState.state.outline.includes(observedState.state.refs[0].ref));
  assert.ok(!/\bp\d+:\d+\b/.test(observedState.state.outline));assert.ok(observedState.screenshotBytes.length>0);
  const reads=f.calls.filter(call=>call.tool==='get_browser_state');assert.equal(reads.at(-1).args.include_screenshot,true);
  assert.equal(reads.at(-1).args.snapshot_format,'semantic_v2');
});

test('typed actions use only the exact target/tab and current opaque ref namespace',async()=>{
  const f=fixture(),{tab,observation:o}=await observed(f);
  await f.provider.call({action:'click',tab:tab.id,document:o.document,ref:o.state.refs[1].ref},context());
  await f.provider.call({action:'type',tab:tab.id,document:o.document,ref:o.state.refs[0].ref,text:'नमस्ते',replace:true},context());
  await f.provider.call({action:'select',tab:tab.id,document:o.document,ref:o.state.refs[0].ref,label:'Example'},context());
  assert.deepEqual(actions(f).map(({tool,args})=>({tool,args})),[
    {tool:'browser_click',args:{target_id:'target-11',tab_id:'tab-11',ref:'p1:2',delivery_mode:'background',input_route:'trusted'}},
    {tool:'browser_type',args:{target_id:'target-11',tab_id:'tab-11',ref:'p1:1',text:'नमस्ते',replace:true,mode:'insert_text'}},
    {tool:'browser_select',args:{target_id:'target-11',tab_id:'tab-11',ref:'p1:1',label:'Example'}},
  ]);
});

test('same-URL tabs in different windows cannot exchange documents or refs',async()=>{
  const f=fixture(),a=await observed(f,11),b=await observed(f,12);
  assert.equal(a.tab.url,b.tab.url);assert.notEqual(a.tab.id,b.tab.id);
  await assert.rejects(f.provider.call({action:'click',tab:b.tab.id,document:a.observation.document,ref:a.observation.state.refs[1].ref},context()),/Stale browser document/);
  await assert.rejects(f.provider.call({action:'click',tab:b.tab.id,document:b.observation.document,ref:a.observation.state.refs[1].ref},context()),/foreign browser reference/);
  assert.equal(actions(f).length,0);
  await f.provider.call({action:'click',tab:b.tab.id,document:b.observation.document,ref:b.observation.state.refs[1].ref},context());
  assert.equal(actions(f)[0].args.target_id,'target-12');assert.equal(actions(f)[0].args.tab_id,'tab-12');
});

test('new observation and explicit navigation invalidate old documents before input',async()=>{
  const f=fixture(),{tab,observation:old}=await observed(f);
  const fresh=await f.provider.call({action:'observe',tab:tab.id},context());
  await assert.rejects(f.provider.call({action:'click',tab:tab.id,document:old.document,ref:old.state.refs[1].ref},context()),/Stale browser document/);
  await assert.rejects(f.provider.call({action:'click',tab:tab.id,ref:fresh.state.refs[1].ref},context()),/fresh browser document/);
  await f.provider.call({action:'navigate',tab:tab.id,document:fresh.document,url:'https://fixture.test/next'},context());
  await assert.rejects(f.provider.call({action:'click',tab:tab.id,document:fresh.document,ref:fresh.state.refs[1].ref},context()),/Stale browser document/);
  assert.equal(actions(f).length,1);assert.equal(actions(f)[0].tool,'browser_navigate');
  const next=await f.provider.call({action:'observe',tab:tab.id},context());
  await f.provider.call({action:'click',tab:tab.id,document:next.document,ref:next.state.refs[1].ref},context());
  assert.equal(actions(f).length,2);
});

test('closed exact window and cross-generation handles refuse before browser input',async()=>{
  const f=fixture(),{tab,observation:o}=await observed(f);
  await assert.rejects(f.provider.call({action:'click',tab:tab.id,document:o.document,ref:o.state.refs[1].ref},context(new AbortController(),1)),/foreign browser tab/);
  f.setWindows([{pid:9,window_id:12,title:'Sibling',layer:0}]);
  await assert.rejects(f.provider.call({action:'click',tab:tab.id,document:o.document,ref:o.state.refs[1].ref},context()),/closed or process changed/);
  assert.equal(actions(f).length,0);
});

test('profile refusal exposes stable safe code/reason without raw profile diagnostics',async()=>{
  const f=fixture();f.intercept((tool,args)=>tool==='get_browser_state'?ok({status:'refused',refusal:{code:'browser_route_unavailable',message:'could not read /Users/private/Chrome/DevToolsActivePort: Operation not permitted (os error 1)',detail:{path:'/Users/private/Chrome'}}}):undefined);
  await assert.rejects(f.provider.call({action:'bind',pid:9,windowId:11},context()),error=>error instanceof UpstreamBrowserRefusal&&error.code==='browser_route_unavailable'&&/macOS privacy/.test(error.reason)&&!error.message.includes('/Users/'));
  assert.equal(actions(f).length,0);
});

test('stale Driver ref invalidates its document while retaining the exact tab; partial input remains uncertain',async()=>{
  const f=fixture(),a=await observed(f);
  f.intercept(tool=>tool==='browser_click'?ok({status:'refused',refusal:{code:'browser_ref_stale',message:'stale'}}):undefined);
  await assert.rejects(f.provider.call({action:'click',tab:a.tab.id,document:a.observation.document,ref:a.observation.state.refs[1].ref},context()),UpstreamBrowserRefusal);
  await assert.rejects(f.provider.call({action:'click',tab:a.tab.id,document:a.observation.document,ref:a.observation.state.refs[1].ref},context()),/Stale browser document/);
  f.intercept(undefined);const recovered=await f.provider.call({action:'observe',tab:a.tab.id},context());assert.ok(recovered.document);
  const b=await observed(f);
  f.intercept(tool=>tool==='browser_type'?ok({status:'refused',refusal:{code:'browser_input_incomplete',message:'only prefix delivered'}}):undefined);
  await assert.rejects(f.provider.call({action:'type',tab:b.tab.id,document:b.observation.document,ref:b.observation.state.refs[0].ref,text:'text'},context()),error=>error instanceof UpstreamBrowserUncertainError&&error.code==='browser_input_incomplete'&&/unknown/.test(error.message));
  await assert.rejects(f.provider.call({action:'click',tab:b.tab.id,document:b.observation.document,ref:b.observation.state.refs[1].ref},context()),/Stale browser document/);
});

test('revocation during a suspended observation suppresses old output and invalidates tabs',async()=>{
  const f=fixture(),a=await observed(f);let enter,release;
  const entered=new Promise(resolve=>enter=resolve),held=new Promise(resolve=>release=resolve);
  f.intercept(async(tool,args)=>{if(tool==='get_browser_state'&&args.target_id){enter();await held;}});
  const pending=f.provider.call({action:'observe',tab:a.tab.id},context());await entered;
  await f.provider.revoke();release();await assert.rejects(pending,/retired execution/);
  await assert.rejects(f.provider.call({action:'observe',tab:a.tab.id},context()),/foreign browser tab/);
  assert.equal(actions(f).length,0);await f.provider.close();
  await assert.rejects(f.provider.call({action:'windows'},context()),/retired/);
});

test('authorization loss after an await prevents observation or input dispatch',async()=>{
  const f=fixture(),a=await observed(f);let allowed=true;
  f.intercept(tool=>{if(tool==='list_windows')allowed=false;});
  const c={...context(),authorize(){if(!allowed)throw new NoDispatchError('Authority retired');}};
  await assert.rejects(f.provider.call({action:'click',tab:a.tab.id,document:a.observation.document,ref:a.observation.state.refs[1].ref},c),/Authority retired/);
  assert.equal(actions(f).length,0);
});

test('rebind retires old wrappers and malformed snapshot identities do not mint usable documents',async()=>{
  const f=fixture(),a=await observed(f);
  const b=await f.provider.call({action:'bind',pid:9,windowId:11},context());
  await assert.rejects(f.provider.call({action:'observe',tab:a.tab.id},context()),/foreign browser tab/);
  f.intercept((tool,args)=>tool==='get_browser_state'&&args.target_id?ok({status:'ok',mode:'snapshot',target_id:'foreign',tab_id:args.tab_id,snapshot:{id:'p2',format:'semantic_v2'},refs:[],content_refs:[]}):undefined);
  await assert.rejects(f.provider.call({action:'observe',tab:b.tabs[0].id},context()),/snapshot identity/);
  assert.equal(actions(f).length,0);
});

test('a delayed old snapshot cannot publish after the same window is rebound',async()=>{
  const f=fixture(),a=await observed(f);let enter,release;
  const entered=new Promise(resolve=>enter=resolve),held=new Promise(resolve=>release=resolve);
  f.intercept(async(tool,args)=>{if(tool==='get_browser_state'&&args.target_id){enter();await held;}});
  const pending=f.provider.call({action:'observe',tab:a.tab.id},context());await entered;
  const replacement=await f.provider.call({action:'bind',pid:9,windowId:11},context());
  assert.notEqual(replacement.tabs[0].id,a.tab.id);
  release();await assert.rejects(pending,/retired execution or target/);
  assert.equal(actions(f).length,0);
});

test('a screenshot request does not report success when Driver omits its image',async()=>{
  const f=fixture(),a=await observed(f);
  f.intercept((tool,args)=>tool==='get_browser_state'&&args.target_id?ok({status:'ok',mode:'snapshot',target_id:args.target_id,tab_id:args.tab_id,snapshot:{id:'p9',format:'semantic_v2'},refs:[],content_refs:[]}):undefined);
  await assert.rejects(f.provider.call({action:'observe',tab:a.tab.id,includeScreenshot:true},context()),/screenshot is unavailable/);
  await assert.rejects(f.provider.call({action:'click',tab:a.tab.id,document:a.observation.document,ref:a.observation.state.refs[1].ref},context()),/Stale browser document/);
  assert.equal(actions(f).length,0);
});
