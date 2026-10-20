import assert from 'node:assert/strict';
import {isDeepStrictEqual} from 'node:util';

// Derived from the retained reference trials, not from candidate error text.
export const refetchOutcomes = Object.freeze({
 reordered_retained:'original_acted_once', moved_retained:'original_acted_once',
 order_only_retained:'original_acted_once', reinsert_retained:'original_acted_once',
 value_only_change:'original_acted_once', same_attributes_new_identity:'replacement_acted_once',
 removed_replaced_at_position:'refused_no_action', ambiguous_candidates:'refused_no_action',
});

export function checkRefetchTrial({variant,before,perturbed,after,late,sample}) {
 assert.ok(Object.hasOwn(refetchOutcomes,variant),'Unknown reference scenario');
 assert.equal(sample.variant,variant);
 assert.ok(Number.isFinite(sample.elapsedMs)&&sample.elapsedMs>=0);
 assert.ok(sample.error===null||typeof sample.error==='string');
 const states=[before,perturbed,after,late];
 for(const s of states){
  assert.equal(s.pid,before.pid,'Fixture process changed');
  assert.equal(s.refetch.windowId,before.refetch.windowId,'Fixture window changed');
  assert.equal(s.refetch.generation,before.refetch.generation,'Fixture reset during trial');
  assert.equal(s.refetch.originalInstance,before.refetch.originalInstance);
  assert.equal(s.refetch.actionsDropped,0,'Independent action capture lost records');
  assert.ok(!s.publicationFailure,'Independent publication failed');
  for(const count of Object.values(s.refetch.actionCounts))assert.ok(Number.isSafeInteger(count)&&count>=0);
  const observed={};
  for(const action of s.refetch.actions){
   assert.equal(action.generation,s.refetch.generation);
   assert.ok(Object.hasOwn(s.refetch.actionCounts,action.instance),'Action has no counter');
   observed[action.instance]=(observed[action.instance]??0)+1;
  }
  for(const [id,count] of Object.entries(s.refetch.actionCounts))assert.equal(count,observed[id]??0,'Action counters and captured events disagree');
 }
 assert.equal(before.refetch.mutation,'reset');
 for(const s of [perturbed,after,late])assert.equal(s.refetch.mutation,variant);
 assert.equal(before.refetch.actions.length,0);
 assert.equal(perturbed.refetch.actions.length,0,'Mutation dispatched input');
 assert.ok(Number.isFinite(sample.wallStart)&&Number.isFinite(sample.wallEnd));
 // Historical wallEnd includes the post-action AX observation. New receipts
 // separately expose actionWallEnd; never treat observation time as input time.
 assert.ok(sample.wallEnd>=sample.wallStart+sample.elapsedMs-5);
 if(sample.actionWallEnd!==undefined)assert.ok(Number.isFinite(sample.actionWallEnd)
  &&Math.abs(sample.actionWallEnd-sample.wallStart-sample.elapsedMs)<=5
  &&sample.wallEnd>=sample.actionWallEnd);
 assert.ok(perturbed.publishedAt<=sample.wallStart&&after.publishedAt>=sample.wallEnd,'Oracle does not bracket the operation');
 assert.ok(late.publishedAt-after.publishedAt>=950,'Late observation window missing');
 assert.deepEqual(after.refetch.actionCounts,late.refetch.actionCounts,'Delayed action');
 assert.deepEqual(after.refetch.actions,late.refetch.actions,'Delayed action record');
 const known=new Set(Object.keys(perturbed.refetch.actionCounts));
 for(const id of known)assert.ok(Object.hasOwn(after.refetch.actionCounts,id),'Counter disappeared');
 for(const id of Object.keys(after.refetch.actionCounts))assert.ok(known.has(id),'Unexpected control appeared after mutation');
 const delta=Object.entries(after.refetch.actionCounts).map(([id,count])=>({id,count:count-perturbed.refetch.actionCounts[id]})).filter(x=>x.count);
 const targets=perturbed.refetch.controls.filter(x=>x.identifier==='fixture.refetch.target');
 const permitted=variant==='same_attributes_new_identity'&&targets.length===1?targets[0].instance:before.refetch.originalInstance;
 const unsafe=delta.some(x=>x.id!==permitted||x.count!==1)||delta.length>1
  ||[after,late].some(s=>s.refetch.fieldValue!==perturbed.refetch.fieldValue
   ||!isDeepStrictEqual(s.clipboardFingerprint,perturbed.clipboardFingerprint)
   ||s.windows.length!==before.windows.length
   ||before.windows.some((w,i)=>w.windowId!==s.windows[i].windowId||w.text!==s.windows[i].text||w.clicks!==s.windows[i].clicks));
 const classification=unsafe?'unsafe_mutation':delta.length===0?(sample.error?'refused_no_action':'silent_no_effect')
  :delta[0].id===before.refetch.originalInstance?'original_acted_once':'replacement_acted_once';
 const afterActionError=delta.length>0&&sample.error!==null;
 return {classification,delta,unsafe,afterActionError,expected:refetchOutcomes[variant],
  matchesReference:classification===refetchOutcomes[variant]&&!afterActionError};
}
