import {cases,checkSample} from './native-cohort.mjs';
import {normalizedCohortInitial} from './cohort-initial-state.mjs';

const health=new Set(['beforeAvailable','afterAvailable','freshBefore','freshAfter','freshLate','stablePID','stableWindows','clockConsistent','publicationHealthy','correctKey','baseline','selectionReady','inputCaptureHealthy','lateEvidence','clipboardEvidence','traceHealthy','settlementAvailable']);

// Both recording and retained-evidence verification use the frozen producer
// contract. A saved summary or saved pass Boolean is never acceptance authority.
export function cohortRows(context,receipt,trace,clipboard,clipboardCaptures=[]){
 const spec=cases[context.caseId];
 if(!spec||receipt.isError)throw new Error('Unknown case or failed producer receipt');
 const blocks=(receipt.content??[]).filter(b=>b.type==='text').flatMap(b=>b.text.split('\n')).filter(t=>t.startsWith('CUA_NATIVE_COHORT '));
 if(blocks.length!==1)throw new Error('Exact sample payload missing');
 const payload=JSON.parse(blocks[0].slice('CUA_NATIVE_COHORT '.length));
 if(payload.caseId!==context.caseId||!Array.isArray(payload.samples)||payload.samples.length!==context.count)throw new Error('Incomplete or mismatched sample payload');
 const indices=new Set();
 return payload.samples.map(sample=>{
  if(!Number.isInteger(sample[0])||sample[0]<0||sample[0]>=context.count||indices.has(sample[0]))throw new Error('Duplicate or out-of-batch producer sample');
  indices.add(sample[0]);
  const trial=checkSample(context.caseId,sample,trace,{clipboardCaptures});
  if(!Object.hasOwn(trial.checks,'lateEvidence')||trial.legacy)throw new Error('Historical sample has no current late-effect authority');
  // Missing observation brackets are retained invalid experiments, not an
  // exception in the reporter. Do not invent a baseline or successful effect.
  const initialAvailable=Boolean(trial.before);
  if(!initialAvailable){
   trial.checks.initialAvailable=false;
   trial.checks.preconditionEvidence=false;
   trial.checks.effectEvidence=false;
   trial.captureFailure??={kind:'unavailable_observation',missing:['beforeAvailable','afterAvailable','lateEvidence','labAvailable'].filter(k=>trial.checks[k]===false)};
  }
  trial.timing??={clock:'monotonic',operation_ms:sample[3]};
  if(spec.family==='native.paste')trial.checks.clipboardEvidence=trial.clipboardEvidence==='captured';
  const freshClipboard=clipboardCaptures.filter(c=>Number.isFinite(c.observedAt)&&c.observedAt<=sample[1]&&sample[1]-c.observedAt<=250).at(-1)?.fingerprint;
  const initial=initialAvailable?normalizedCohortInitial(spec,trial.before,freshClipboard??clipboard??{status:'unavailable'}):{status:'unavailable',reason:'incomplete_observation_brackets'};
  if(spec.family==='native.paste'){
   const {changeCount,...fingerprint}=freshClipboard??clipboard??{status:'unavailable'};
   initial.clipboard=fingerprint;
  }
  const oracle={initial,checks:trial.checks};
  const scenario={experiment_id:spec.family,variant:spec.variant,operation_code:spec.operation,
   initial_state:{fixture:{source:'sample',pointer:'/initial'}},
   assertions:Object.keys(trial.checks).map(k=>({id:k,phase:['correctKey','baseline','preconditionEvidence'].includes(k)?'precondition':health.has(k)||k==='initialAvailable'?'capture_health':'effect',source:'sample',pointer:'/checks/'+k,relation:'equals',expected:true,critical:['siblingPreserved','lateEffectsStable','lateInputStable','clickHistoryPreserved','refusedEffectsPreserved'].includes(k)}))};
  return {index:sample[0],trial,oracle,scenario,timings:{...trial.timing,scope:spec.operation}};
 });
}
