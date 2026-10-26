import test from 'node:test';
import assert from 'node:assert/strict';
import {UpstreamNativeProvider} from '../dist/upstream-provider.js';
import {Runtime} from '../dist/runtime.js';
import {NoDispatchError} from '../dist/contract.js';
const context=()=>({operationId:'test',generation:0,signal:new AbortController().signal});
function fixture(){
 let epoch=0,windows=[{pid:9,window_id:11,title:'A',layer:0},{pid:9,window_id:12,title:'B',layer:0}],apps=[{pid:9,bundle_id:'fixture',name:'Fixture',running:true}];const calls=[];
 const client={async call(tool,args){calls.push({tool,args});let value={};
  if(tool==='list_apps')value={apps};else if(tool==='list_windows')value={windows};
  else if(tool==='get_window_state')value={pid:args.pid,window_id:args.window_id,snapshot_id:'s'+(++epoch).toString(16).padStart(8,'0'),capture_id:args.include_screenshot?'capture-'+epoch:undefined,tree_markdown:'- [1] AXTextField "Field"\n- [2] AXButton "Increment"',elements:[{element_index:1},{element_index:2}]};
  return {content:args.include_screenshot?[{type:'image',mimeType:'image/png',data:'iVBORw0KGgo='}]:[],structuredContent:value};
 },async revoke(){calls.push({tool:'REVOKE'});},async close(){calls.push({tool:'CLOSE'});}};
 const provider=new UpstreamNativeProvider({command:'/unused'},client);
 return {provider,calls,client,setWindows(v){windows=v;},setApps(v){apps=v;}};
}
test('persistent evaluator holds an exact app across cells and maps indices to current tokens',async()=>{
 const f=fixture(),runtime=new Runtime(f.provider);try{
  assert.equal((await runtime.execute('let app=await cua.getApp({pid:9,windowId:11});let data={answer:41};')).isError,undefined);
  const r=await runtime.execute('nodeRepl.write(data.answer+1);await app.click(2);');assert.equal(r.isError,undefined);assert.equal(r.content[0].text,'42');
  assert.deepEqual(f.calls.find(c=>c.tool==='click').args,{element_token:'s00000001:2',button:'left',count:1,delivery_mode:'background'});
  const image=await runtime.execute('await app.getAXStateAndScreenshot();');assert.equal(image.isError,undefined);assert.ok(image.content.some(c=>c.type==='image'));
  await runtime.reset();await runtime.settle();assert.equal((await runtime.execute('nodeRepl.write(typeof app+":"+typeof data)')).content[0].text,'undefined:undefined');
 }finally{await runtime.close();}
});
test('ambiguous names refuse instead of silently selecting the first window',async()=>{
 const f=fixture();await assert.rejects(f.provider.call('get_app_state',{app:'fixture'},context()),NoDispatchError);assert.equal(f.calls.filter(c=>c.tool==='get_window_state').length,0);await f.provider.close();
});
test('a duplicate helper name resolves only the unique running window owner',async()=>{
 const f=fixture();f.setApps([{pid:9,bundle_id:'fixture',name:'SharedName',running:true},{pid:10,bundle_id:'fixture.cli',name:'SharedName',running:true}]);f.setWindows([{pid:9,window_id:11,title:'A',layer:0}]);
 const state=await f.provider.call('get_app_state',{app:'SharedName'},context());assert.match(state.text,/Pinned upstream window 11/);await f.provider.call('click',{app:state.app,element_index:2},context());assert.equal(f.calls.find(c=>c.tool==='click').args.element_token,'s00000001:2');await f.provider.close();
});
test('a duplicate name with two actual window owners remains ambiguous',async()=>{
 const f=fixture();f.setApps([{pid:9,bundle_id:'fixture',name:'SharedName',running:true},{pid:10,bundle_id:'fixture.other',name:'SharedName',running:true}]);f.setWindows([{pid:9,window_id:11,title:'A',layer:0},{pid:10,window_id:12,title:'B',layer:0}]);
 await assert.rejects(f.provider.call('get_app_state',{app:'SharedName'},context()),/ambiguous/);assert.equal(f.calls.filter(c=>c.tool==='get_window_state').length,0);await f.provider.close();
});
test('a closed window is not replaced by its sibling',async()=>{
 const f=fixture();const state=await f.provider.call('get_app_state',{app:{pid:9,windowId:11}},context());f.setWindows([{pid:9,window_id:12,title:'B',layer:0}]);
 await assert.rejects(f.provider.call('click',{app:state.app,element_index:2},context()),/closed/);assert.equal(f.calls.filter(c=>c.tool==='click').length,0);await f.provider.close();
});
test('observation in a sibling wrapper invalidates its prior index map',async()=>{
 const f=fixture();const a=await f.provider.call('get_app_state',{app:{pid:9,windowId:11}},context());await f.provider.call('get_app_state',{app:{pid:9,windowId:11}},context());
 await assert.rejects(f.provider.call('click',{app:a.app,element_index:2},context()),/latest snapshot/);await f.provider.close();
});
test('unsupported paste/selection reject before any provider operation, without weak typing substitute',async()=>{
 const f=fixture();for(const method of ['paste','select_text'])await assert.rejects(f.provider.call(method,{app:'fixture',text:'x'},context()),/unsupported_capability/);assert.equal(f.calls.length,0);await f.provider.close();
});
test('coordinate actions require observation and configured coordinate permission',async()=>{
 const f=fixture();const a=await f.provider.call('get_app_state',{app:{pid:9,windowId:11}},context());await assert.rejects(f.provider.call('click',{app:a.app,x:1,y:2},context()),/fresh screenshot/);
 const b=await f.provider.call('get_app_state',{app:a.app,includeScreenshot:true},context());await f.provider.call('click',{app:b.app,x:1,y:2},context());assert.equal(f.calls.find(c=>c.tool==='click').args.capture_id,'capture-2');await f.provider.close();
});
test('revocation invalidates app handles and admission after a suspended observation',async()=>{
 const f=fixture();const a=await f.provider.call('get_app_state',{app:{pid:9,windowId:11}},context());await f.provider.revoke();await assert.rejects(f.provider.call('click',{app:a.app,element_index:2},context()),/Stale upstream target/);
 let entered,release;const started=new Promise(r=>entered=r),held=new Promise(r=>release=r);const original=f.client.call;
 f.client.call=async(tool,args)=>{if(tool==='list_apps'){entered();await held;}return original(tool,args);};
 const read=f.provider.call('get_app_state',{app:{pid:9,windowId:11}},context());await started;await f.provider.revoke();release();await assert.rejects(read,/retired execution/);assert.equal(f.calls.filter(c=>c.tool==='click').length,0);await f.provider.close();
});
test('upstream application allowlist is checked before observation or launch',async()=>{
 const f=fixture(),p=new UpstreamNativeProvider({command:'/unused',selectedApps:['different']},f.client);await assert.rejects(p.call('get_app_state',{app:{pid:9,windowId:11}},context()),/outside/);assert.equal(f.calls.filter(c=>['launch_app','get_window_state'].includes(c.tool)).length,0);await p.close();
});
test('diff preference never installs a partial row map as the persistent token map',async()=>{
 const f=fixture();const a=await f.provider.call('get_app_state',{app:{pid:9,windowId:11}},context());await f.provider.call('get_app_state',{app:a.app,disableDiff:false},context());
 assert.ok(f.calls.filter(c=>c.tool==='get_window_state').every(c=>c.args.since===undefined));await f.provider.call('click',{app:a.app,element_index:2},context());assert.equal(f.calls.find(c=>c.tool==='click').args.element_token,'s00000002:2');await f.provider.close();
});
