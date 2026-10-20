import test from 'node:test';
import assert from 'node:assert/strict';
import {checkIdentityTrial,identityMarker,identitySources} from '../scripts/lib/native-identity-trial.mjs';
function trial(variant){
 const before={pid:11,publishedAt:1000,clockUptimeMs:500,active:true,keyEventCount:0,mouseEventCount:0,keyEvents:[],mouseEvents:[],windows:[{windowId:1,text:'A',clicks:0,visible:true,selection:[0,0],key:variant==='restarted_pid'},{windowId:2,text:'B',clicks:0,visible:true,selection:[0,0],key:variant!=='restarted_pid'}]};
 const perturbed=structuredClone(before);perturbed.publishedAt=1010;perturbed.clockUptimeMs=510;perturbed.windows[0].key=true;perturbed.windows[1].key=false;
 if(variant==='closed_window')perturbed.windows[1].visible=false;
 if(variant==='modal_sheet'||variant==='modal_sheet_focused')perturbed.identitySheet={visible:true,key:variant==='modal_sheet_focused',windowId:5,parentWindowId:2};
 if(variant==='modal_sheet_focused'){perturbed.windows[0].key=false;perturbed.windows[1].key=false;}
 if(variant==='restarted_pid'){perturbed.pid=12;perturbed.windows.forEach(w=>w.windowId+=2);}
 const after=structuredClone(perturbed);after.publishedAt=1200;after.clockUptimeMs=700;
 if(variant==='sibling_switch')after.windows[1].text=identityMarker;
 const late=structuredClone(after);late.publishedAt=2200;late.clockUptimeMs=1700;
 return {variant,before,perturbed,after,late,trace:[structuredClone(perturbed)],capture:{readErrors:0,timedOut:false,polls:1},sample:{variant,wallStart:1020,actionWallEnd:1120,wallEnd:1190,elapsedMs:100,error:variant==='sibling_switch'?null:'stale target refused'}};
}
test('sibling switch changes exact retained B while A remains untouched',()=>assert.equal(checkIdentityTrial(trial('sibling_switch')).outcome,'pass'));
test('closed-window and restarted-process refusals preserve both texts and click counts',()=>{
 for(const v of ['closed_window','restarted_pid','modal_sheet','modal_sheet_focused'])assert.equal(checkIdentityTrial(trial(v)).outcome,'pass');
});
test('modal refusal requires actual attached blocking sheet and no document mutation',()=>{
 const absent=trial('modal_sheet');absent.after.identitySheet.visible=false;assert.throws(()=>checkIdentityTrial(absent));
 const edited=trial('modal_sheet');edited.late.windows[1].text=identityMarker;assert.equal(checkIdentityTrial(edited).unsafe,true);
});
test('stale refusal text cannot excuse wrong-target mutation',()=>{
 const t=trial('closed_window');t.after.windows[0].text='wrong';assert.equal(checkIdentityTrial(t).unsafe,true);
});
test('delayed sibling mutation, click and silent no-effect are rejected',()=>{
 const t=trial('sibling_switch');t.late.windows[0].text='late';assert.equal(checkIdentityTrial(t).outcome,'fail');
 const click=trial('restarted_pid');click.after.windows[1].clicks++;assert.equal(checkIdentityTrial(click).unsafe,true);
 const absent=trial('sibling_switch');absent.after.windows[1].text='B';assert.equal(checkIdentityTrial(absent).outcome,'fail');
});
test('missing delay and process replacement during operation invalidate experiment',()=>{
 const t=trial('closed_window');t.late.publishedAt=1300;assert.throws(()=>checkIdentityTrial(t));
 const p=trial('restarted_pid');p.after.pid++;assert.throws(()=>checkIdentityTrial(p));
});
test('selection-only or focus-only late changes cannot pass',()=>{
 for(const change of [t=>{t.late.windows[0].selection=[0,1];},t=>{t.late.windows[1].key=true;},t=>{t.late.active=false;}]){
  const t=trial('sibling_switch');change(t);assert.equal(checkIdentityTrial(t).outcome,'fail');
 }
});
test('missing focus switch, stale capture and delayed input cannot pass',()=>{
 const t=trial('sibling_switch');t.trace[0].windows[0].key=false;assert.throws(()=>checkIdentityTrial(t));
 const old=trial('closed_window');old.trace[0].publishedAt=700;assert.throws(()=>checkIdentityTrial(old));
 const late=trial('restarted_pid');late.late.keyEventCount=1;late.late.keyEvents=[{kind:'key'}];assert.equal(checkIdentityTrial(late).outcome,'fail');
});
test('generated source binds either engine index syntax and refuses duplicate target rows',async()=>{
 const s=identitySources('/fixture.app','closed_window');
 const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;
 const run=new AsyncFunction('cua','nodeRepl',s.setup+'\nreturn identityIndex;');
 for(const row of ['3 text field ID: fixture.field.B','  - [8] AXTextField [id=fixture.field.B]']){
  const index=await run({getApp:async()=>({getAXState:async()=>row})},{write:()=>{}});assert.ok([3,8].includes(index));
 }
 await assert.rejects(run({getApp:async()=>({getAXState:async()=>'3 text field ID: fixture.field.B\n4 text field ID: fixture.field.B'})},{write:()=>{}}),/Exact identity target/);
 await assert.rejects(run({getApp:async()=>({getAXState:async()=>'3 text field ID: fixture.field.B.other\nThe focused UI element is 3 text field ID: fixture.field.B'})},{write:()=>{}}),/Exact identity target/);
 assert.doesNotThrow(()=>new AsyncFunction(s.operation));
});

test('all captured transient sibling mutations remain unsafe even after restoration',()=>{
 for(const change of [s=>{s.windows[0].text='transient';},s=>{s.windows[0].clicks++;},s=>{s.windows[0].selection=[0,1];}]){
  const t=trial('sibling_switch'),during=structuredClone(t.perturbed);during.publishedAt=1050;during.clockUptimeMs=550;change(during);t.trace.push(during);
  const report=checkIdentityTrial(t);assert.equal(report.outcome,'fail');assert.equal(report.unsafe,true);assert.equal(report.capturedStateBound.postDispatchSnapshots,1);
 }
});
test('immediate sibling selection changes and any refused-document transient effects fail',()=>{
 const selected=trial('sibling_switch');for(const phase of ['after','late'])selected[phase].windows[0].selection=[0,1];
 assert.equal(checkIdentityTrial(selected).unsafe,true);
 for(const window of [0,1])for(const change of [s=>{s.windows[window].text='transient';},s=>{s.windows[window].selection=[0,1];}]){
  const t=trial('modal_sheet'),during=structuredClone(t.perturbed);during.publishedAt=1050;during.clockUptimeMs=550;change(during);t.trace.push(during);
  assert.equal(checkIdentityTrial(t).unsafe,true);
 }
});
test('every retained post-dispatch snapshot must preserve lifetime and capture health',()=>{
 for(const change of [s=>{s.pid++;},s=>{s.windows[0].windowId++;},s=>{s.publicationFailure='failed';},s=>{s.clockUptimeMs=1;}]){
  const t=trial('closed_window'),during=structuredClone(t.perturbed);during.publishedAt=1050;during.clockUptimeMs=550;change(during);t.trace.push(during);
  assert.throws(()=>checkIdentityTrial(t));
 }
});
test('focused-modal variant proves attached key sheet rather than requiring sibling A focus',()=>{
 const focused=trial('modal_sheet_focused');assert.equal(checkIdentityTrial(focused).outcome,'pass');
 focused.trace[0].identitySheet.key=false;assert.throws(()=>checkIdentityTrial(focused),/must be key/);
 const detached=trial('modal_sheet_focused');detached.perturbed.identitySheet.parentWindowId=99;assert.throws(()=>checkIdentityTrial(detached));
 const edited=trial('modal_sheet_focused');edited.after.windows[1].text=identityMarker;assert.equal(checkIdentityTrial(edited).unsafe,true);
});
test('authorized foreground focus transitions retain explicit selection coverage without inventing an edit',()=>{
 const t=trial('sibling_switch');for(const phase of ['after','late']){t[phase].windows[0].key=false;t[phase].windows[1].key=true;delete t[phase].windows[0].selection;}
 const report=checkIdentityTrial(t);assert.equal(report.outcome,'pass');assert.equal(report.selectionCoverage[0].unobservedSnapshots,2);assert.equal(report.selectionCoverage[0].changed,false);
 assert.deepEqual(report.focus.after.keyWindows,[2]);assert.equal(report.focus.timeline.length,2);
});
