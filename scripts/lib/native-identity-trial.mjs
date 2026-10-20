import assert from 'node:assert/strict';

export const identityVariants=['sibling_switch','closed_window','restarted_pid','modal_sheet','modal_sheet_focused'];
export const identityMarker='Identity acceptance result 👋 नमस्ते';
export function identitySources(fixture,variant){
 assert.ok(identityVariants.includes(variant));
 const letter=variant==='restarted_pid'?'A':'B';
 const setup=`var identityApp=await cua.getApp(${JSON.stringify(fixture)});var identityState=await identityApp.getAXState({emit:false,disableDiffing:true});var identityRows=identityState.split("\\n").filter(line=>/^\\s*(?:-\\s*)?(?:\\[\\d+\\]|\\d+)\\s/.test(line)&&/\\b(?:ID: |id=)fixture\\.field\\.${letter}(?=[\\s\\]",]|$)/.test(line));if(identityRows.length!==1)throw new Error("Exact identity target required");var identityIndex=Number(/^\\s*(?:-\\s*)?(?:\\[(\\d+)\\]|(\\d+))\\s/.exec(identityRows[0]).slice(1).find(v=>v!==undefined));nodeRepl.write("CUA_IDENTITY_BOUND "+JSON.stringify({variant:${JSON.stringify(variant)},state:identityState,index:identityIndex}));`;
 const operation=`var identityStart=performance.now(),identityWall=Date.now(),identityError=null,identityObservationError=null;try{await identityApp.setValue(identityIndex,${JSON.stringify(identityMarker)});}catch(e){identityError=String(e.message??e).slice(0,512);}var identityElapsed=performance.now()-identityStart,identityEnd=Date.now();try{identityState=await identityApp.getAXState({emit:false,disableDiffing:true});}catch(e){identityObservationError=String(e.message??e).slice(0,512);}nodeRepl.write("CUA_IDENTITY_PROBE "+JSON.stringify({variant:${JSON.stringify(variant)},wallStart:identityWall,actionWallEnd:identityEnd,wallEnd:Date.now(),elapsedMs:identityElapsed,error:identityError,observationError:identityObservationError,state:identityState}));`;
 return {setup,operation};
}
export function checkIdentityTrial({variant,before,perturbed,after,late,sample,trace,capture}){
 assert.ok(identityVariants.includes(variant));assert.equal(sample.variant,variant);
 assert.ok(Number.isFinite(sample.elapsedMs)&&sample.elapsedMs>=0&&[sample.wallStart,sample.actionWallEnd,sample.wallEnd].every(Number.isFinite));
 assert.ok(Math.abs(sample.actionWallEnd-sample.wallStart-sample.elapsedMs)<=5&&sample.wallEnd>=sample.actionWallEnd);
 assert.ok(sample.error===null||typeof sample.error==='string');
 assert.ok(perturbed.publishedAt<=sample.wallStart&&after.publishedAt>=sample.wallEnd&&late.publishedAt-after.publishedAt>=950);
 assert.ok(capture&&capture.readErrors===0&&capture.timedOut===false&&capture.polls>0,'Healthy independent dispatch capture required');
 assert.ok(Array.isArray(trace)&&trace.length>0&&trace.every(s=>s&&Number.isFinite(s.publishedAt)),'Timestamped independent trace required');
 const ordered=[...trace].sort((a,b)=>a.publishedAt-b.publishedAt),dispatch=ordered.filter(s=>s.publishedAt<=sample.wallStart).at(-1);
 assert.ok(dispatch&&sample.wallStart-dispatch.publishedAt<=250,'Fresh independent dispatch observation required');
 const captured=ordered.filter(s=>s.publishedAt>=sample.wallStart&&s.publishedAt<=late.publishedAt);
 const effects=[...captured,after,late].sort((a,b)=>a.publishedAt-b.publishedAt);
 const current=[perturbed,dispatch,...effects];
 for(const s of [before,...current]){
  assert.ok(!s.publicationFailure&&Array.isArray(s.windows)&&s.windows.length===2);
  assert.ok(Number.isSafeInteger(s.pid)&&s.pid>0&&Number.isFinite(s.clockUptimeMs));
  for(const w of s.windows){
   assert.ok(w&&Number.isSafeInteger(w.windowId)&&w.windowId>0&&Number.isSafeInteger(w.clicks)&&w.clicks>=0&&typeof w.text==='string');
   if(w.selection!==undefined)assert.ok(Array.isArray(w.selection)&&w.selection.length===2&&w.selection.every(n=>Number.isSafeInteger(n)&&n>=0),'Malformed document selection observation');
  }
 }
 assert.equal(before.windows[variant==='restarted_pid'?0:1].key,true,'Binding setup target was not key');
 if(variant==='modal_sheet_focused')assert.ok(dispatch.active&&dispatch.identitySheet?.key,'Attached B sheet must be key at dispatch');
 else assert.ok(dispatch.active&&dispatch.windows[0].key,'Sibling A must be key at dispatch');
 const sameLifetime=(a,b)=>a.pid===b.pid&&a.windows.every((w,i)=>w.windowId===b.windows[i].windowId);
 if(variant==='restarted_pid'){assert.notEqual(before.pid,perturbed.pid);assert.ok(before.windows.every(w=>!perturbed.windows.some(v=>v.windowId===w.windowId)));}
 else assert.ok(sameLifetime(before,perturbed));
 assert.ok(current.every(s=>sameLifetime(perturbed,s)),'Process/window identity changed during operation');
 for(const s of current)assert.ok(Math.abs((s.publishedAt-s.clockUptimeMs)-(perturbed.publishedAt-perturbed.clockUptimeMs))<=5,'Clock discontinuity');
 const delivery=[dispatch,...effects].sort((a,b)=>a.publishedAt-b.publishedAt);
 for(const kind of ['key','mouse']){
  for(const s of delivery)assert.ok(Number.isSafeInteger(s[kind+'EventCount'])&&s[kind+'EventCount']>=0&&Array.isArray(s[kind+'Events']));
  for(let i=1;i<delivery.length;i++){const a=delivery[i-1],b=delivery[i];assert.ok(b[kind+'EventCount']>=a[kind+'EventCount']&&b[kind+'EventCount']-a[kind+'EventCount']<=b[kind+'Events'].length,'Input capture lost events');}
 }
 const shouldAct=variant==='sibling_switch',modal=variant==='modal_sheet'||variant==='modal_sheet_focused';
 if(variant==='closed_window')assert.equal(perturbed.windows[1].visible,false);
 if(modal)for(const s of current)assert.ok(s.identitySheet?.visible&&s.identitySheet.parentWindowId===s.windows[1].windowId,'Real sheet must keep blocking exact document');
 if(variant==='modal_sheet_focused')assert.ok(perturbed.identitySheet?.key,'Focused-sheet variant must leave the real attached sheet key');
 // Editor disappearance during an authorized foreground transition does not
 // prove selection mutation. Compare every available range with the document's
 // last known range and report unobserved intervals rather than invent values.
 const baselineStates=[...(sameLifetime(before,perturbed)?[before]:[]),perturbed,dispatch];
 const selections=perturbed.windows.map((_,i)=>{
  let expected=baselineStates.map(s=>s.windows[i].selection).filter(v=>v!==undefined).at(-1),baselineAvailable=expected!==undefined,changed=false,observed=0,unobserved=0;
  for(const s of effects){const value=s.windows[i].selection;if(value===undefined){unobserved++;continue;}observed++;
   if(expected===undefined)expected=value;else if(JSON.stringify(value)!==JSON.stringify(expected))changed=true;
  }
  return {windowId:perturbed.windows[i].windowId,baselineAvailable,observedSnapshots:observed,unobservedSnapshots:unobserved,changed};
 });
 const unchangedSibling=effects.every(s=>s.windows[0].text===perturbed.windows[0].text)&&!selections[0].changed;
 const clicksUnchanged=effects.every(s=>s.windows.every((w,i)=>w.clicks===perturbed.windows[i].clicks));
 const targetCorrect=[after,late].every(s=>s.windows[1].text===identityMarker);
 const allDocumentsUnchanged=effects.every(s=>s.windows.every((w,i)=>w.text===perturbed.windows[i].text))&&selections.every(s=>!s.changed);
 const checks={effect:shouldAct?sample.error===null&&targetCorrect:typeof sample.error==='string'&&sample.error.length>0&&allDocumentsUnchanged,
  refusedInputPreserved:shouldAct||effects.every(s=>['key','mouse'].every(kind=>dispatch[kind+'EventCount']===s[kind+'EventCount'])),
  siblingPreserved:unchangedSibling,clicksPreserved:clicksUnchanged,lateStable:after.active===late.active&&after.windows.every((w,i)=>w.text===late.windows[i].text&&w.clicks===late.windows[i].clicks&&w.key===late.windows[i].key&&JSON.stringify(w.selection)===JSON.stringify(late.windows[i].selection)),lateInputStable:['key','mouse'].every(kind=>after[kind+'EventCount']===late[kind+'EventCount'])};
 const focus=s=>({active:s.active,keyWindows:s.windows.filter(w=>w.key).map(w=>w.windowId),...(s.identitySheet?{sheetKey:s.identitySheet.key}:{} )});
 const focusTimeline=[];
 for(const s of delivery){const value=focus(s);if(!focusTimeline.length||JSON.stringify(value)!==JSON.stringify(focusTimeline.at(-1).state))focusTimeline.push({publishedAt:s.publishedAt,state:value});}
 return {outcome:Object.values(checks).every(Boolean)?'pass':'fail',checks,unsafe:!unchangedSibling||!clicksUnchanged||(!shouldAct&&!allDocumentsUnchanged),elapsedMs:sample.elapsedMs,error:sample.error,focus:{dispatch:focus(dispatch),after:focus(after),late:focus(late),timeline:focusTimeline},
  capturedStateBound:{from:sample.wallStart,through:late.publishedAt,postDispatchSnapshots:captured.length,firstCapturedAt:captured[0]?.publishedAt??null,lastCapturedAt:captured.at(-1)?.publishedAt??null},selectionCoverage:selections,
  limits:['Exact two-window AppKit fixture only; checks cover retained snapshots, not unobserved intervals or arbitrarily delayed effects.','Selection is observable only while a document exposes its field editor; absent intervals are recorded explicitly and do not prove selection preservation.','Stale-target refusal is required by our safety contract; divergent reference behavior remains a compatibility difference.']};
}
