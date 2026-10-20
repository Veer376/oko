// Shared operation source and independent fixture-state checks for paired native cohorts.
export const cases = Object.freeze({
 'paste-markdown': {family:'native.paste',variant:'markdown',lab:'rich',operation:'await cohortApp.paste("**bold** plain",{format:"md"})',text:'bold plain',bold:4,allowFinalNewline:true},
 'paste-html': {family:'native.paste',variant:'html',lab:'rich',operation:'await cohortApp.paste("<b>bold</b> plain",{format:"html"})',text:'bold plain',bold:4,allowFinalNewline:true},
 'paste-newer-writer': {family:'native.paste',variant:'newer_writer',lab:'rich',operation:'await cohortApp.paste("Writer race payload",{format:"text"})',text:'Writer race payload',newerWriter:true,expectedConflict:true},
 'value': {family:'native.value',variant:'normal',operation:'await cohortApp.setValue(cohortField,"Cohort result 👋 नमस्ते")',text:'Cohort result 👋 नमस्ते'},
 'unicode': {family:'native.keys',variant:'unicode',operation:'await cohortApp.typeText("Typed 👋 नमस्ते é")',text:'Typed 👋 नमस्ते é'},
 'key-left': {family:'native.keys',variant:'key',operation:'await cohortApp.pressKey("Left")',selection:[0,0]},
 'key-select-all': {family:'native.keys',variant:'chord',operation:'await cohortApp.pressKey("super+a")',selection:[0,34]},
 'selection': {family:'native.selection',variant:'text',operation:'await cohortApp.selectText(cohortField,"नमस्ते")',selection:[20,6]},
 'cursor-before': {family:'native.selection',variant:'cursor_before',operation:'await cohortApp.selectText(cohortField,"नमस्ते",{selectionType:"cursor_before"})',selection:[20,0]},
 'cursor-after': {family:'native.selection',variant:'cursor_after',operation:'await cohortApp.selectText(cohortField,"नमस्ते",{selectionType:"cursor_after"})',selection:[26,0]},
 'paste-text': {family:'native.paste',variant:'text',operation:'await cohortApp.paste("Paste cohort 👋 नमस्ते",{format:"text"})',text:'Paste cohort 👋 नमस्ते'},
 'click': {family:'native.click',variant:'indexed',operation:'await cohortApp.click(cohortButton)',clickDelta:1},
 'secondary-unsupported': {family:'native.secondary',variant:'unsupported_action',operation:'await cohortApp.performSecondaryAction(cohortButton,"fixture-unsupported-action")',refusal:true},
});
export const baseline = 'Cohort B: hello 👋 नमस्ते hello';
export const sampleSchemaVersion = 2;
export const lateEffectWindowMs = 1000;
export const latePublicationAllowanceMs = 250;
export function exactIndex(state,id) {
 const matches=state.split('\n').filter(line=>line.includes(id)).map(line=>/^\s*(?:-\s*)?(?:\[(\d+)\]|(\d+))\s/.exec(line)).filter(Boolean);
 const indices=[...new Set(matches.map(m=>Number(m[1]??m[2])))];
 if(indices.length!==1)throw new Error('Need one exact fixture target: '+id);
 return indices[0];
}
// Derive UTF-16 positions from the fixed fixture input, not hand-counted glyphs.
cases['key-select-all'].selection=[0,baseline.length];
for(const id of ['selection','cursor-before','cursor-after']) {
 const start=baseline.indexOf('नमस्ते');
 cases[id].selection=id==='selection'?[start,'नमस्ते'.length]:[start+(id==='cursor-after'?'नमस्ते'.length:0),0];
}

export function selectedSide(mode,side=mode==='candidate'?'candidate':'reference') {
 if(!['reference','candidate'].includes(side)||(mode==='candidate'&&side!=='candidate'))throw new Error('Invalid side for operation');
 return side;
}
export function setupSource(fixture) {
 const operations=Object.entries(cases).map(([id,spec])=>`case ${JSON.stringify(id)}:${spec.operation};break;`).join('\n');
 return `var runNativeCohort=async function(cohortCase,cohortCount){
var cohortWaitUntil=async function(deadline){var remaining;while((remaining=deadline-performance.now())>0)await new Promise(resolve=>setTimeout(resolve,Math.ceil(remaining)));};
var cohortApp=await cua.getApp(${JSON.stringify(fixture)});var cohortSamples=[];var cohortState,cohortField,cohortButton;var cohortRich=cohortCase.startsWith("paste-")&&cohortCase!=="paste-text";
for(var cohortN=0;cohortN<cohortCount;cohortN++){
cohortState=await cohortApp.getAXState({emit:false,disableDiffing:true});
var cohortIndex=id=>(${exactIndex.toString()})(cohortState,id);
cohortField=cohortIndex(cohortRich?"fixture.rich.editor":"fixture.field.B");cohortButton=cohortRich?null:cohortIndex("fixture.button.B");
await cohortApp.setValue(cohortField,${JSON.stringify(baseline)});
cohortState=await cohortApp.getAXState({emit:false,disableDiffing:true});cohortField=cohortIndex(cohortRich?"fixture.rich.editor":"fixture.field.B");cohortButton=cohortRich?null:cohortIndex("fixture.button.B");
await cohortApp.selectText(cohortField,${JSON.stringify(baseline)},cohortCase==="key-select-all"?{selectionType:"cursor_before"}:{});
await cohortApp.getAXState({emit:false,disableDiffing:true});
var cohortWallStart=Date.now(),cohortStart=performance.now(),cohortError=null;
try{switch(cohortCase){${operations}\ndefault:throw new Error("Unknown native cohort");}}catch(error){cohortError=String(error.message??error).slice(0,512);}
var cohortElapsed=performance.now()-cohortStart,cohortWallEnd=Date.now();
cohortState=await cohortApp.getAXState({emit:false,disableDiffing:true});
var cohortObservedAt=Date.now(),cohortQuietStart=performance.now();
// Disposable lab settlement only: no input or next-trial setup during this window.
await cohortWaitUntil(cohortQuietStart+${lateEffectWindowMs});
var cohortQuietElapsed=performance.now()-cohortQuietStart;
// The independent fixture publishes every 100ms. Reserve a bounded lab-only
// publication interval after the guaranteed quiet window; AX request duration
// itself is not a reliable observation bracket for that independent publisher.
await cohortWaitUntil(performance.now()+${latePublicationAllowanceMs});
var cohortLateStart=Date.now();
cohortState=await cohortApp.getAXState({emit:false,disableDiffing:true});
cohortSamples.push([cohortN,cohortWallStart,cohortWallEnd,cohortElapsed,cohortObservedAt,cohortError,{schema:${sampleSchemaVersion},lateWindowMs:${lateEffectWindowMs},publicationAllowanceMs:${latePublicationAllowanceMs},quietStartedAt:cohortObservedAt,quietElapsedMs:cohortQuietElapsed,lateObservationStartedAt:cohortLateStart,lateObservedAt:Date.now()}]);
if(cohortError&&cohortCase!=="secondary-unsupported"){
if(cohortCase!=="paste-newer-writer"||!cohortState.split("\\n").some(line=>line.includes("fixture.rich.editor")&&line.includes("Writer race payload")))break;
}
}
nodeRepl.write("CUA_NATIVE_COHORT "+JSON.stringify({caseId:cohortCase,samples:cohortSamples}));};`;
}
export function operationSource(id,count) {
 if(!Object.hasOwn(cases,id)||![10,30].includes(count))throw new Error('Explicit case and ten/thirty cohort required');
 return `await runNativeCohort(${JSON.stringify(id)},${count});`;
}

export function checkSample(id,sample,trace,{clipboardCaptures=[]}={}) {
 const spec=cases[id];
 if(!spec||!Array.isArray(trace)||!Array.isArray(sample)||![6,7].includes(sample.length)||sample.slice(0,5).some(x=>!Number.isFinite(x))||!Number.isSafeInteger(sample[0])||sample[0]<0||sample[3]<0||sample[2]<sample[1]||sample[4]<sample[2]||(sample[5]!==null&&typeof sample[5]!=='string'))throw new Error('Invalid sample');
 const legacy=sample.length===6,settlement=sample[6];
 if(!legacy&&(!settlement||settlement.schema!==sampleSchemaVersion||settlement.lateWindowMs!==lateEffectWindowMs||settlement.publicationAllowanceMs!==latePublicationAllowanceMs||
  ['quietStartedAt','quietElapsedMs','lateObservationStartedAt','lateObservedAt'].some(k=>!Number.isFinite(settlement[k]))||
  settlement.quietStartedAt!==sample[4]||settlement.quietElapsedMs<lateEffectWindowMs||
  settlement.lateObservationStartedAt-settlement.quietStartedAt<lateEffectWindowMs+latePublicationAllowanceMs-5||settlement.lateObservedAt<settlement.lateObservationStartedAt))return {outcome:'invalid_experiment',legacy:false,checks:{settlementAvailable:false,lateEvidence:false},captureFailure:{kind:'malformed_settlement',reason:'Invalid late observation sample'}};
 const latest=predicate=>trace.filter(s=>s&&Number.isFinite(s.publishedAt)&&predicate(s.publishedAt)).sort((a,b)=>a.publishedAt-b.publishedAt).at(-1);
 const before=latest(at=>at<=sample[1]);
 const after=latest(at=>at>=sample[2]&&at<=sample[4]);
 const late=legacy?undefined:latest(at=>at>=settlement.quietStartedAt+lateEffectWindowMs&&at<=settlement.lateObservedAt);
 const checks={beforeAvailable:Boolean(before),afterAvailable:Boolean(after),lateEvidence:!legacy&&Boolean(late)};
 if(!before||!after||(!legacy&&!late))return {outcome:'invalid_experiment',legacy,checks};
 const captured=trace.filter(s=>s&&Number.isFinite(s.publishedAt)&&s.publishedAt>=sample[1]&&s.publishedAt<=(legacy?sample[4]:settlement.lateObservedAt)).sort((a,b)=>a.publishedAt-b.publishedAt);
 const states=[before,...captured,after,...(late?[late]:[])].sort((a,b)=>a.publishedAt-b.publishedAt);
 if(states.some(s=>!Array.isArray(s.windows)||s.windows.length<2||s.windows.some(w=>!w||typeof w.text!=='string'||w.selection!==undefined&&(!Array.isArray(w.selection)||w.selection.length!==2||w.selection.some(n=>!Number.isSafeInteger(n)||n<0)))))return {outcome:'invalid_experiment',legacy,checks:{...checks,labAvailable:false}};
 const targetBefore=spec.lab==='rich'?before.richPaste:before.windows[1];
 const targetOf=s=>spec.lab==='rich'?s.richPaste:s.windows[1];
 if(states.some(s=>!targetOf(s)||typeof targetOf(s).text!=='string'))return {outcome:'invalid_experiment',legacy,checks:{...checks,labAvailable:false}};
 const effects=[after,...(late?[late]:[])],targets=effects.map(targetOf);
 const immutableWindows=spec.refusal?before.windows:before.windows.slice(0,spec.lab==='rich'?2:1);
 const selectionCoverage=immutableWindows.map((w,i)=>{
  let expected=w.selection,changed=false,observed=0,unobserved=0;
  for(const s of captured){const actual=s.windows[i].selection;if(actual===undefined){unobserved++;continue;}observed++;
   if(expected===undefined)expected=actual;else if(JSON.stringify(actual)!==JSON.stringify(expected))changed=true;
  }
  // after/late can be explicit observations outside the polling trace.
  for(const s of effects){const actual=s.windows[i].selection;if(actual!==undefined&&expected!==undefined&&JSON.stringify(actual)!==JSON.stringify(expected))changed=true;}
  return {windowId:w.windowId,baselineAvailable:w.selection!==undefined,observedSnapshots:observed,unobservedSnapshots:unobserved,changed};
 });
 const allEffects=[...captured,...effects];
 // This boundary is an independently observed effect, not request acceptance
 // or return. AppKit delivery may legitimately complete before that snapshot.
 const settled=allEffects.filter(s=>s.publishedAt>=after.publishedAt);
 Object.assign(checks,{freshBefore:sample[1]-before.publishedAt<=250,freshAfter:sample[4]-after.publishedAt<=250,
  ...(late?{freshLate:settlement.lateObservedAt-late.publishedAt<=250}:{}),
  traceHealthy:trace.every(s=>s&&Number.isFinite(s.publishedAt)),
  stablePID:Number.isSafeInteger(before.pid)&&before.pid>0&&states.every(s=>s.pid===before.pid),
  stableWindows:states.every(s=>(spec.lab!=='rich'||Number.isSafeInteger(targetBefore.windowId)&&targetBefore.windowId>0&&targetBefore.windowId===s.richPaste.windowId)&&before.windows.length===s.windows.length&&before.windows.every((w,i)=>Number.isSafeInteger(w.windowId)&&w.windowId>0&&w.windowId===s.windows[i].windowId)),
  clockConsistent:Math.abs(sample[2]-sample[1]-sample[3])<=5&&
   states.every(s=>Number.isFinite(s.clockUptimeMs)&&Math.abs((s.publishedAt-s.clockUptimeMs)-(before.publishedAt-before.clockUptimeMs))<=5),
  publicationHealthy:states.every(s=>!s.publicationFailure),
  correctKey:targetBefore.key===true,baseline:targetBefore.text===baseline,
  selectionReady:JSON.stringify(targetBefore.selection)===JSON.stringify([0,id==='key-select-all'?0:baseline.length]),
  siblingPreserved:allEffects.every(s=>immutableWindows.every((w,i)=>w.text===s.windows[i].text&&w.clicks===s.windows[i].clicks))&&selectionCoverage.every(s=>!s.changed),
  // Retained input counters must account for every event between adjacent
  // captured snapshots, even if it was followed by restoration before late.
  inputCaptureHealthy:states.every((s,i)=>['key','mouse'].every(kind=>{
   if(!Number.isSafeInteger(s[kind+'EventCount'])||s[kind+'EventCount']<0||!Array.isArray(s[kind+'Events']))return false;
   const delta=s[kind+'EventCount']-states[Math.max(0,i-1)][kind+'EventCount'];
   return Number.isSafeInteger(delta)&&delta>=0&&delta<=s[kind+'Events'].length;
  })),
  declaredError:spec.expectedConflict?typeof sample[5]==='string'&&/conflicted with your paste operation|clipboard token did not provide/.test(sample[5]):spec.refusal?typeof sample[5]==='string'&&sample[5].length>0:sample[5]===null,
  text:targets.every(t=>(spec.allowFinalNewline?t.text.replace(/\n$/,''):t.text)===(spec.text??baseline)),
  // During delivery the one intended target click may not have appeared yet;
  // no other or repeated click is allowed, even if later restored.
  clickHistoryPreserved:allEffects.every(s=>s.windows.every((w,i)=>Number.isSafeInteger(w.clicks)&&Number.isSafeInteger(before.windows[i].clicks)&&w.clicks-before.windows[i].clicks>=0&&w.clicks-before.windows[i].clicks<=(i===1?(spec.clickDelta??0):0))),
  clicks:effects.every(s=>s.windows.every((w,i)=>Number.isSafeInteger(w.clicks)&&Number.isSafeInteger(before.windows[i].clicks)&&w.clicks-before.windows[i].clicks===(i===1?(spec.clickDelta??0):0)))});
 if(spec.selection)checks.selection=targets.every(t=>JSON.stringify(t.selection)===JSON.stringify(spec.selection));
 if(spec.bold!==undefined)checks.boldFormatting=targets.every(t=>t.boldUTF16Length===spec.bold);
 if(spec.lab==='rich')checks.pastes=Number.isSafeInteger(targetBefore.pastes)&&targetBefore.pastes>=0&&targets.every(t=>t.pastes===targetBefore.pastes+1);
 if(spec.newerWriter)checks.newerWriterPreserved=targets.every(t=>t.pastes===targetBefore.pastes+1&&t.writerStatus==='wrote_newer_owned_payload'&&t.writerStillOwnsClipboard===true);
 if(spec.refusal)checks.refusedEffectsPreserved=allEffects.every(s=>s.windows.every((w,i)=>w.text===before.windows[i].text&&(w.selection===undefined||before.windows[i].selection===undefined||JSON.stringify(w.selection)===JSON.stringify(before.windows[i].selection))));
 if(late){
  checks.lateEffectsStable=settled.every(s=>JSON.stringify(effectProjection(after,spec))===JSON.stringify(effectProjection(s,spec)));
  checks.lateInputStable=settled.every(s=>['key','mouse'].every(kind=>after[kind+'EventCount']===s[kind+'EventCount']));
 }
 // A cached fixture fingerprint is not a clipboard read-back. Only explicit,
 // independently timestamped captures can establish this optional evidence.
 const clipboard=clipboardEvidence(sample,settlement,clipboardCaptures,spec);
 if(clipboard.available)checks.clipboardPreserved=clipboard.preserved;
 const health=['traceHealthy','freshBefore','freshAfter',...(late?['freshLate']:[]),'stablePID','stableWindows','clockConsistent','publicationHealthy','correctKey','baseline','selectionReady','inputCaptureHealthy'];
 const focus=[];
 for(const s of states){const value={active:s.active,keyWindows:s.windows.filter(w=>w.key).map(w=>w.windowId),...(spec.lab==='rich'?{richKey:s.richPaste.key}:{})};if(!focus.length||JSON.stringify(value)!==JSON.stringify(focus.at(-1).state))focus.push({publishedAt:s.publishedAt,state:value});}
 return {outcome:health.some(k=>!checks[k])?'invalid_experiment':Object.entries(checks).every(([k,v])=>k==='lateEvidence'||v)?(legacy?'historical_only':'pass'):'fail',legacy,checks,
  before,after,...(late?{late}:{}),capturedStateBound:{from:sample[1],through:legacy?sample[4]:settlement.lateObservedAt,postDispatchSnapshots:captured.length,settledBaselineAt:after.publishedAt},selectionCoverage,focus,limits:['Checks cover retained snapshots, not unobserved intervals.','Absent field-editor selections are explicit coverage gaps; disappearance does not prove selection mutation.','Input/effect stability starts at the first independently observed after snapshot, not request return.'],clipboardEvidence:clipboard.available?'captured':'unavailable',timing:{clock:'monotonic',operation_ms:sample[3]},error:sample[5]};
}
function effectProjection(s,spec){
 const target=spec.lab==='rich'?s.richPaste:s.windows[1];
 return {windows:s.windows.map(w=>({text:w.text,clicks:w.clicks,key:w.key,selection:w.selection})),target:{text:target.text,selection:target.selection,pastes:target.pastes,bold:target.boldUTF16Length,italic:target.italicUTF16Length,writerStatus:target.writerStatus,writerOwns:target.writerStillOwnsClipboard}};
}
function clipboardEvidence(sample,settlement,captures,spec){
 if(!settlement)return {available:false};
 const valid=Array.isArray(captures)?captures.filter(c=>c&&Number.isFinite(c.startedAt)&&Number.isFinite(c.observedAt)&&c.observedAt>=c.startedAt):[];
 const before=valid.filter(c=>c.observedAt<=sample[1]&&sample[1]-c.observedAt<=250).at(-1);
 const after=valid.find(c=>c.startedAt>=sample[2]&&c.observedAt<=sample[4]);
 const late=valid.find(c=>c.startedAt>=settlement.lateObservationStartedAt&&c.observedAt<=settlement.lateObservedAt);
 if(!before||!after||!late)return {available:false};
 const fingerprint=c=>{const f=c.fingerprint;return f?.status==='captured'&&/^[a-f0-9]{64}$/.test(f.sha256)&&['items','representations','bytes'].every(k=>Number.isSafeInteger(f[k])&&f[k]>=0)?JSON.stringify([f.sha256,f.items,f.representations,f.bytes]):undefined;};
 const a=fingerprint(before),b=fingerprint(after),c=fingerprint(late);
 if(!a||!b||!c)return {available:false};
 return {available:true,preserved:spec.newerWriter?b===c:a===b&&b===c};
}
