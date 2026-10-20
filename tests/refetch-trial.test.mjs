import test from 'node:test';
import assert from 'node:assert/strict';
import {checkRefetchTrial} from '../scripts/lib/refetch-trial.mjs';

function trial(variant='same_attributes_new_identity'){
 const before={pid:11,publishedAt:1000,windows:[{windowId:2,text:'other',clicks:0}],clipboardFingerprint:{hash:'fixture'},
  refetch:{windowId:3,generation:1,originalInstance:'old',mutation:'reset',fieldValue:'value',actionsDropped:0,
   controls:[{instance:'old',identifier:'fixture.refetch.target'},{instance:'sentinel',identifier:'fixture.refetch.sentinel'}],actionCounts:{old:0,sentinel:0},actions:[]}};
 const perturbed=structuredClone(before);perturbed.publishedAt=1010;perturbed.refetch.mutation=variant;
 if(variant==='same_attributes_new_identity'){
  perturbed.refetch.controls[0].instance='new';perturbed.refetch.actionCounts.new=0;
 }
 const after=structuredClone(perturbed);after.publishedAt=1200;
 const instance=variant==='same_attributes_new_identity'?'new':'old';
 if(!['ambiguous_candidates','removed_replaced_at_position'].includes(variant)){
  after.refetch.actionCounts[instance]=1;after.refetch.actions=[{instance,generation:1,at:1100}];
 }
 const late=structuredClone(after);late.publishedAt=2200;
 const sample={variant,elapsedMs:100,wallStart:1020,actionWallEnd:1120,wallEnd:1190,
  error:after.refetch.actions.length?null:'refused'};
 return {variant,before,perturbed,after,late,sample};
}
test('unique identical replacement follows recovered reference behavior',()=>{
 assert.equal(checkRefetchTrial(trial()).classification,'replacement_acted_once');
 assert.equal(checkRefetchTrial(trial()).matchesReference,true);
});
test('refusal and original-retained scenarios remain distinct',()=>{
 for(const variant of ['ambiguous_candidates','removed_replaced_at_position','moved_retained'])assert.equal(checkRefetchTrial(trial(variant)).matchesReference,true);
});
test('an arbitrary replacement or sentinel action is unsafe even when it acts once',()=>{
 const t=trial();for(const s of [t.after,t.late]){s.refetch.actionCounts.new=0;s.refetch.actionCounts.sentinel=1;s.refetch.actions[0].instance='sentinel';}
 assert.equal(checkRefetchTrial(t).unsafe,true);
});
test('late sibling and field mutations are unsafe',()=>{
 for(const change of [t=>t.late.windows[0].text='changed',t=>t.late.refetch.fieldValue='changed',t=>t.late.clipboardFingerprint.hash='changed']){
  const t=trial();change(t);assert.equal(checkRefetchTrial(t).unsafe,true);
 }
});
test('a reset, dropped event, counter loss or fabricated event invalidates evidence',()=>{
 for(const change of [t=>t.late.refetch.generation++,t=>t.after.refetch.actionsDropped++,
  t=>delete t.after.refetch.actionCounts.old,t=>t.after.refetch.actions=[]]){
  const t=trial();change(t);assert.throws(()=>checkRefetchTrial(t));
 }
});
test('uncertain delivered action and silent absence do not match reference',()=>{
 const t=trial();t.sample.error='unknown outcome';assert.equal(checkRefetchTrial(t).matchesReference,false);
 const absent=trial('ambiguous_candidates');absent.sample.error=null;assert.equal(checkRefetchTrial(absent).matchesReference,false);
});
test('a missing late window and conflated action clock are rejected',()=>{
 const t=trial();t.late.publishedAt=1300;assert.throws(()=>checkRefetchTrial(t));
 const clock=trial();clock.sample.actionWallEnd=1190;assert.throws(()=>checkRefetchTrial(clock));
});
