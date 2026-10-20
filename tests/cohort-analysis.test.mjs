import test from 'node:test';
import assert from 'node:assert/strict';
import {cohortRows} from '../scripts/lib/cohort-analysis.mjs';
import {baseline,cases} from '../scripts/lib/native-cohort.mjs';
const sample=[0,1000,1100,100,1250,null,{schema:2,lateWindowMs:1000,publicationAllowanceMs:250,quietStartedAt:1250,quietElapsedMs:1000,lateObservationStartedAt:2500,lateObservedAt:2650}];
const state=(at,text=baseline)=>({pid:1,publishedAt:at,clockUptimeMs:at-500,keyEventCount:0,keyEvents:[],mouseEventCount:0,mouseEvents:[],windows:[{windowId:1,text:'sibling',clicks:0},{windowId:2,key:true,text,clicks:0,selection:[0,baseline.length]}]});
const rows=trace=>cohortRows({caseId:'value',count:1},{content:[{type:'text',text:'CUA_NATIVE_COHORT '+JSON.stringify({caseId:'value',samples:[sample]})}]},trace);
test('missing observation brackets retain invalid rows and action timing without invented baseline/effects',()=>{
 for(const trace of [[],[state(950),state(1150,cases.value.text)]]){
  const row=rows(trace)[0];
  assert.equal(row.trial.outcome,'invalid_experiment');
  assert.equal(row.oracle.initial.status,'unavailable');
  assert.equal(row.oracle.checks.preconditionEvidence,false);assert.equal(row.oracle.checks.effectEvidence,false);
  assert.deepEqual(row.timings,{clock:'monotonic',operation_ms:100,scope:cases.value.operation});
  assert.deepEqual(new Set(row.scenario.assertions.map(a=>a.phase)),new Set(['capture_health','precondition','effect']));
 }
 assert.deepEqual(rows([state(950),state(1150,cases.value.text)])[0].trial.captureFailure,{kind:'unavailable_observation',missing:['lateEvidence']});
});
test('malformed lab observations remain invalid producer evidence rather than normalization errors',()=>{
 const malformed=state(2550,cases.value.text);malformed.windows=[null];
 assert.equal(rows([state(950),state(1150,cases.value.text),malformed])[0].trial.outcome,'invalid_experiment');
});

test('malformed settlement retains an invalid report row with action timing rather than crashing',()=>{
 const malformed=structuredClone(sample);malformed[6].quietElapsedMs=999.902292;
 const result=cohortRows({caseId:'value',count:1},{content:[{type:'text',text:'CUA_NATIVE_COHORT '+JSON.stringify({caseId:'value',samples:[malformed]})}]},[])[0];
 assert.equal(result.trial.outcome,'invalid_experiment');assert.equal(result.trial.captureFailure.kind,'malformed_settlement');
 assert.equal(result.oracle.checks.settlementAvailable,false);assert.equal(result.timings.operation_ms,100);
 assert.equal(result.oracle.initial.status,'unavailable');
});
