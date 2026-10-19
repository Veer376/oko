import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {OpenSky,OpenSkyError} from 'opensky-cua';
import {DispatchDriver} from '../dist/dispatch-driver.js';
const keys=['role','subrole','roleDescription','title','description','value','valueDescription','help','identifier','url','placeholderValue'];
const identity=()=>({version:1,attributes:Object.fromEntries(keys.map(key=>[key,['role','title','identifier'].includes(key)?{state:'value',kind:'string',value:({role:'AXButton',title:'Target',identifier:'fixture.target'})[key]}:{state:'unsupported'}]))});
async function fixture(t,change=()=>{},options={}){
 const dir=await mkdtemp(join(tmpdir(),'refetch-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 const calls=[],decisions=[];let reads=0,clicks=0;
 const window={pid:123,window_id:1,title:'Fixture',is_on_screen:true,on_current_space:true,is_main:true,frame:{x:0,y:0,width:500,height:300}};
 const target=()=>({element_index:2,element_token:'current:2',native_object_id:'original',role:'AXButton',label:'Target',label_source:'title',identifier:'fixture.target',actions:['AXPress'],enabled:true,frame:{x:10,y:10,w:100,h:30},refetch_identity:identity()});
 const driver={sessionOwnership:{kind:'cli-explicit'},async status(){return {running:true,text:''};},async call(tool,args){
  calls.push({tool,args});let value;
  if(tool==='start_session')value={session:args.session,active:true};
  else if(tool==='end_session')value={session:args.session,active:false};
  else if(tool==='list_apps')value=[{name:'Fixture',bundle_id:'fixture.app',pid:123,running:true}];
  else if(tool==='list_windows')value={windows:[window]};
  else if(tool==='get_window_state'&&args.probe_only)value={pid:123,window_id:1,probe_only:true,window_matched:true};
  else if(tool==='get_window_state'){
   const elements=[target()];if(reads++)await change(elements);
   options.extraRows?.(elements,reads);
   value={pid:123,window_id:1,snapshot_id:'snapshot-'+reads,tree_markdown:options.tree?.(elements)??elements.map(e=>`[${e.element_index}] AXButton "${e.label}"`).join('\n'),elements,total_element_count:elements.length,returned_element_count:elements.length,nodes_pending:0,...options.captureMetadata};
  }else if(tool==='click'){
   ++clicks;if(clicks===1)throw options.firstError??new OpenSkyError('Cannot select current click route: current element role unavailable; no input was sent');
   if(options.secondError)throw options.secondError;
   value={route:'accessibility',effect:'confirmed'};
  }else throw new Error('Unexpected tool '+tool);
  return {structured:value,text:'',raw:value};
 }};
 const dispatch=new DispatchDriver(driver);
 const sdk=new OpenSky({target:'mac',driver:dispatch,homeDir:dir,autoLaunch:false,settleDelayMs:0,onRecovery:event=>{decisions.push(event);options.onRecovery?.(event);}});
 t.after(async()=>{dispatch.beginClose();await sdk.close();});
 const run=(code,signal=new AbortController().signal)=>dispatch.run({operationId:'test',generation:1,signal},code);
 const state=await run(()=>sdk.get_app_state({app:'Fixture',includeScreenshot:false}));
 return {calls,decisions,sdk,run,state};
}
test('complete typed identity follows a recreated button across geometry and driver index changes',async t=>{
 const f=await fixture(t,e=>{e[0].frame.x=200;e[0].element_index=7;e[0].element_token='current:7';e[0].native_object_id='replacement';});
 await f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:2}));
 const clicks=f.calls.filter(c=>c.tool==='click');assert.equal(clicks.length,2);assert.equal(clicks[1].args.element_index,7);assert.equal(clicks[1].args.element_token,'current:7');assert.deepEqual(f.decisions,[{decision:'rebound',moved:true}]);
});
test('a changed matching attribute refuses even when fallback label and identifier are unchanged',async t=>{
 const f=await fixture(t,e=>{e[0].refetch_identity.attributes.help={state:'value',kind:'string',value:'different private help'};});
 await assert.rejects(f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:2})),/role unavailable/);
 assert.equal(f.calls.filter(c=>c.tool==='click').length,1);assert.deepEqual(f.decisions,[{decision:'identity_changed',changedFields:['help']}]);
});
test('missing, failed, malformed and oversized metadata never grant replacement authority',async t=>{
 for(const change of [e=>delete e[0].refetch_identity,e=>e[0].refetch_identity.attributes.url={state:'unavailable',code:-25204},e=>delete e[0].refetch_identity.attributes.help,e=>e[0].refetch_identity.attributes.title.value='x'.repeat(4097)]){
  const f=await fixture(t,change);await assert.rejects(f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:2})),/role unavailable/);assert.equal(f.calls.filter(c=>c.tool==='click').length,1);assert.equal(f.decisions.at(-1).decision,'identity_unavailable');
 }
});
test('duplicate candidates and missing identifiers refuse with no second click',async t=>{
 for(const change of [e=>e.push({...e[0],element_index:3,element_token:'current:3'}),e=>{e[0].identifier='different';}]){
  const f=await fixture(t,change);await assert.rejects(f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:2})),/role unavailable/);assert.equal(f.calls.filter(c=>c.tool==='click').length,1);assert.equal(f.decisions.at(-1).decision,'ambiguous_identifier');
 }
});
test('an uncertain first or second dispatch is never replayed',async t=>{
 const uncertain=new OpenSkyError('lost reply');
 const a=await fixture(t,()=>{},{firstError:uncertain});await assert.rejects(a.run(()=>a.sdk.click({app:a.state.targetHandle,element_index:2})),/lost reply/);assert.equal(a.calls.filter(c=>c.tool==='click').length,1);assert.equal(a.decisions.length,0);
 const b=await fixture(t,()=>{},{secondError:uncertain});await assert.rejects(b.run(()=>b.sdk.click({app:b.state.targetHandle,element_index:2})),/lost reply/);assert.equal(b.calls.filter(c=>c.tool==='click').length,2);
});
test('cancellation after the recovery observation fences the second native dispatch',async t=>{
 const controller=new AbortController();const f=await fixture(t,()=>controller.abort());
 await assert.rejects(f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:2}),controller.signal),/revoked/);assert.equal(f.calls.filter(c=>c.tool==='click').length,1);
});
test('diagnostic callback failure cannot cause an extra input or hide a successful binding',async t=>{
 const f=await fixture(t,()=>{},{onRecovery(){throw new Error('logger unavailable');}});await f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:2}));assert.equal(f.calls.filter(c=>c.tool==='click').length,2);
});

const menuTree=elements=>`- [2] AXButton "Target"\n- [10] AXMenuBar\n  - [11] AXMenuBarItem "Fixture"\n    - [12] AXMenu\n      - [13] AXButton "Hidden"`;
function hiddenRows(elements,duplicate){
 elements.push({element_index:10,role:'AXMenuBar'},{element_index:11,role:'AXMenuBarItem'},{element_index:12,role:'AXMenu',frame:{x:0,y:0,w:0,h:0}},
 {...elements[0],element_index:13,element_token:'hidden:13',identifier:duplicate?'fixture.target':'other.target'});
}
test('presentation filtering does not make a complete native collection incomplete',async t=>{
 const f=await fixture(t,()=>{},{extraRows:e=>hiddenRows(e,false),tree:menuTree});
 assert.ok(!f.state.text.includes('Hidden'));
 await f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:Number(/\[(\d+)\] AXButton "Target"/.exec(f.state.text)[1])}));
 assert.equal(f.calls.filter(c=>c.tool==='click').length,2);assert.equal(f.decisions.at(-1).decision,'rebound');
});
test('a hidden duplicate in either original or refreshed collection cannot authorize recovery',async t=>{
 for(const duplicateRead of [1,2]){
  const f=await fixture(t,()=>{},{extraRows:(e,read)=>hiddenRows(e,read===duplicateRead),tree:menuTree});
  assert.ok(!f.state.text.includes('Hidden'));
  await assert.rejects(f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:Number(/\[(\d+)\] AXButton "Target"/.exec(f.state.text)[1])})),/role unavailable/);
  assert.equal(f.calls.filter(c=>c.tool==='click').length,1);assert.equal(f.decisions.at(-1).decision,duplicateRead===1?'ineligible_target':'ambiguous_identifier');
 }
});
test('incomplete original collection never establishes identifier uniqueness',async t=>{
 const f=await fixture(t,()=>{},{captureMetadata:{total_element_count:20}});
 await assert.rejects(f.run(()=>f.sdk.click({app:f.state.targetHandle,element_index:2})),/role unavailable/);
 assert.equal(f.calls.filter(c=>c.tool==='click').length,1);assert.equal(f.decisions.at(-1).decision,'ineligible_target');
});
