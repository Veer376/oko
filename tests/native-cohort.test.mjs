import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {baseline,cases,exactIndex,operationSource,setupSource,checkSample,selectedSide} from '../scripts/lib/native-cohort.mjs';
const state=(at,text=baseline)=>({pid:1,publishedAt:at,clockUptimeMs:at-500,keyEventsDropped:0,mouseEventsDropped:0,keyEventCount:0,mouseEventCount:0,keyEvents:[],mouseEvents:[],
 windows:[{windowId:1,text:'sibling',clicks:0,selection:[0,0]},{windowId:2,key:true,text,clicks:0,selection:[0,baseline.length]}]});
const sample=(error=null)=>[0,1000,1100,100,1250,error,{schema:2,lateWindowMs:1000,publicationAllowanceMs:250,quietStartedAt:1250,quietElapsedMs:1000,lateObservationStartedAt:2500,lateObservedAt:2650}];
const trace=(before,after,late=undefined)=>[before,after,late??{...structuredClone(after),publishedAt:2550,clockUptimeMs:2050}];
test('cohort target parser ignores focused descriptions, handles both index forms and refuses ambiguity',()=>{
 assert.equal(exactIndex('2 text field ID: fixture.field.B\nThe focused UI element is 2 text field ID: fixture.field.B','fixture.field.B'),2);
 assert.equal(exactIndex(' - [12] text field fixture.field.B','fixture.field.B'),12);
 assert.throws(()=>exactIndex('2 text field fixture.field.B\n3 text field fixture.field.B','fixture.field.B'),/one exact/);
 assert.throws(()=>exactIndex('The focused UI element is 2 text field fixture.field.B','fixture.field.B'),/one exact/);
});
test('cohort source observes changed value before dependent text selection and restricts counts',()=>{
 const code=setupSource('/fixture.app');
 assert.ok(code.indexOf('await cohortApp.setValue')<code.indexOf('cohortState=await cohortApp.getAXState',code.indexOf('await cohortApp.setValue')));
 assert.ok(code.indexOf('cohortState=await cohortApp.getAXState',code.indexOf('await cohortApp.setValue'))<code.indexOf('await cohortApp.selectText'));
 assert.throws(()=>operationSource('value',9,'/fixture.app'));
 assert.throws(()=>operationSource('missing',10,'/fixture.app'));
 assert.equal(operationSource('value',10),'await runNativeCohort("value",10);');
 assert.equal(selectedSide('candidate'),'candidate');
 assert.throws(()=>selectedSide('candidate','reference'));
});
test('cohort requires fresh independent before, after and late observations with exact effects',()=>{
 const receipt=sample();
 const before=state(950),after=state(1150,cases.value.text);
 assert.equal(checkSample('value',receipt,trace(before,after)).outcome,'pass');
 assert.equal(checkSample('value',receipt,[before,after]).outcome,'invalid_experiment');
 assert.equal(checkSample('value',receipt,[before]).outcome,'invalid_experiment');
 assert.equal(checkSample('value',receipt,trace(state(700),after)).outcome,'invalid_experiment');
 assert.equal(checkSample('value',receipt,trace(before,{...after,pid:2})).outcome,'invalid_experiment');
 const wrongWindow=structuredClone(after);wrongWindow.windows[1].windowId=3;
 assert.equal(checkSample('value',receipt,trace(before,wrongWindow)).outcome,'invalid_experiment');
 assert.equal(checkSample('value',receipt,trace(before,{...after,clockUptimeMs:1})).outcome,'invalid_experiment');
 const wrongSelection=structuredClone(before);wrongSelection.windows[1].selection=[0,0];
 assert.equal(checkSample('value',receipt,trace(wrongSelection,after)).outcome,'invalid_experiment');
 const wrongDuration=sample();wrongDuration[3]=50;
 assert.equal(checkSample('value',wrongDuration,trace(before,after)).outcome,'invalid_experiment');
 assert.equal(checkSample('value',receipt,trace(before,state(1150,'wrong effect'))).outcome,'fail');
 const wrongSibling=structuredClone(after);wrongSibling.windows[0].text='wrong target';
 assert.equal(checkSample('value',receipt,trace(before,wrongSibling)).checks.siblingPreserved,false);
 const wrongSiblingSelection=structuredClone(after);wrongSiblingSelection.windows[0].selection=[0,1];
 assert.equal(checkSample('value',receipt,trace(before,wrongSiblingSelection)).checks.siblingPreserved,false,'Sibling-only selection must not disappear behind unchanged text');
 const lost=structuredClone(after);lost.keyEventCount=129;lost.keyEvents=Array(128).fill({});
 assert.equal(checkSample('value',receipt,trace(before,lost)).outcome,'invalid_experiment');
 const wrappedBefore=structuredClone(before);wrappedBefore.keyEventCount=200;wrappedBefore.keyEventsDropped=72;
 const wrappedAfter=structuredClone(after);wrappedAfter.keyEventCount=202;wrappedAfter.keyEventsDropped=74;wrappedAfter.keyEvents=Array(128).fill({});
 assert.equal(checkSample('value',receipt,trace(wrappedBefore,wrappedAfter)).outcome,'pass');
});
test('cohort selection positions use UTF-16 and refused actions need a declared error',()=>{
 assert.deepEqual(cases['key-select-all'].selection,[0,baseline.length]);
 assert.deepEqual(cases.selection.selection,[baseline.indexOf('नमस्ते'),'नमस्ते'.length]);
 const unselected=state(950);unselected.windows[1].selection=[0,0];
 assert.equal(checkSample('key-select-all',sample(),trace(unselected,state(1150))).outcome,'pass');
 assert.equal(checkSample('key-select-all',sample(),trace(state(950),state(1150))).outcome,'invalid_experiment','Already-selected text cannot prove a select-all chord');
 assert.equal(checkSample('secondary-unsupported',sample('Not supported'),trace(state(950),state(1150))).outcome,'pass');
 assert.equal(checkSample('secondary-unsupported',sample(),trace(state(950),state(1150))).outcome,'fail');
 const clicked=state(1150);clicked.windows[1].clicks=1;
 assert.equal(checkSample('secondary-unsupported',sample('Not supported'),trace(state(950),clicked)).outcome,'fail','Refusal after a real target click must never pass');
 assert.equal(checkSample('value',sample(),trace(state(950),{...clicked,windows:[clicked.windows[0],{...clicked.windows[1],text:cases.value.text}]})).outcome,'fail','Non-click operations cannot mutate click counters');
});
test('rich paste requires target formatting, sibling preservation and newer writer ownership',()=>{
 const before=state(950),after=state(1150);before.windows[1].key=false;after.windows[1].key=false;
 before.richPaste={windowId:3,key:true,text:baseline,selection:[0,baseline.length],pastes:2};
 after.richPaste={windowId:3,key:true,text:'bold plain\n',selection:[11,0],pastes:3,boldUTF16Length:4};
 assert.equal(checkSample('paste-markdown',sample(),trace(before,after)).outcome,'pass');
 const repeatedPaste=structuredClone(after);repeatedPaste.richPaste.pastes=4;
 assert.equal(checkSample('paste-markdown',sample(),trace(before,repeatedPaste)).outcome,'fail','Same final text does not excuse multiple rich-paste dispatches');
 after.richPaste.boldUTF16Length=0;
 assert.equal(checkSample('paste-markdown',sample(),trace(before,after)).outcome,'fail');
 after.richPaste.text=cases['paste-newer-writer'].text;after.richPaste.writerStatus='wrote_newer_owned_payload';after.richPaste.writerStillOwnsClipboard=true;
 assert.equal(checkSample('paste-newer-writer',sample('clipboard token did not provide proof'),trace(before,after)).outcome,'pass');
 after.richPaste.writerStillOwnsClipboard=false;
 assert.equal(checkSample('paste-newer-writer',sample('clipboard token did not provide proof'),trace(before,after)).outcome,'fail');
});
test('legacy receipts retain historical effects without late-proof or acceptance credit',()=>{
 const result=checkSample('value',sample().slice(0,6),[state(950),state(1150,cases.value.text)]);
 assert.equal(result.outcome,'historical_only');assert.equal(result.legacy,true);assert.equal(result.checks.lateEvidence,false);
 assert.equal(result.clipboardEvidence,'unavailable');
});
test('late observation rejects delayed target, sibling, input and capture failure',()=>{
 const before=state(950),after=state(1150,cases.value.text),good=trace(before,after).at(-1);
 const delayed=structuredClone(good);delayed.windows[1].text='late mutation';
 assert.equal(checkSample('value',sample(),trace(before,after,delayed)).outcome,'fail');
 const sibling=structuredClone(good);sibling.windows[0].clicks++;
 assert.equal(checkSample('value',sample(),trace(before,after,sibling)).checks.siblingPreserved,false);
 const input=structuredClone(good);input.keyEventCount=1;input.keyEvents=[{}];
 assert.equal(checkSample('value',sample(),trace(before,after,input)).checks.lateInputStable,false);
 assert.equal(checkSample('value',sample(),trace(before,after,{...good,publicationFailure:'write failed'})).outcome,'invalid_experiment');
 assert.equal(checkSample('value',sample(),trace(before,after,{...good,windows:[good.windows[0],null]})).outcome,'invalid_experiment');
 const short=sample();short[6].quietElapsedMs=999;
 assert.equal(checkSample('value',short,trace(before,after)).outcome,'invalid_experiment');
 const stale=sample();stale[6].lateObservedAt=2900;
 assert.equal(checkSample('value',stale,trace(before,after)).outcome,'invalid_experiment');
});
test('clipboard equality requires three fresh timed captures rather than cached fixture fields',()=>{
 const before=state(950),after=state(1150,cases.value.text);
 before.clipboardFingerprint=after.clipboardFingerprint={status:'captured',sha256:'a'.repeat(64),items:1,representations:1,bytes:5};
 const evidence=trace(before,after),fingerprint=before.clipboardFingerprint;
 const captures=[{startedAt:900,observedAt:940,fingerprint},{startedAt:1110,observedAt:1200,fingerprint},{startedAt:2510,observedAt:2600,fingerprint}];
 const check=clipboardCaptures=>checkSample('value',sample(),evidence,{clipboardCaptures});
 assert.equal(check().clipboardEvidence,'unavailable');assert.equal(check().checks.clipboardPreserved,undefined);
 assert.equal(check(captures).checks.clipboardPreserved,true);
 const changed=captures.map(c=>structuredClone(c));changed[1].fingerprint.sha256='b'.repeat(64);
 assert.equal(check(changed).outcome,'fail');
 assert.equal(check(captures.slice(0,2)).clipboardEvidence,'unavailable');
 const stale=structuredClone(captures);stale[0].observedAt=700;
 assert.equal(check(stale).clipboardEvidence,'unavailable');
 const failed=structuredClone(captures);failed[2].fingerprint.status='unavailable';
 assert.equal(check(failed).clipboardEvidence,'unavailable');
});
test('generated runner waits and observes each late state before next setup while excluding wait from action duration',async()=>{
 let clock=1000;const events=[],receipts=[];
 const app={getAXState:async()=>{events.push('observe');clock+=50;return '1 text field fixture.field.B\n2 button fixture.button.B';},
  setValue:async(_index,text)=>{events.push(text===baseline?'setup':'action');clock+=text===baseline?3:17;},selectText:async()=>{events.push('select');clock+=3;}};
 const context=vm.createContext({cua:{getApp:async()=>app},Date:{now:()=>clock},performance:{now:()=>clock},
  setTimeout:(resolve,ms)=>{events.push('wait:'+ms);clock+=ms;resolve();},nodeRepl:{write:text=>receipts.push(JSON.parse(text.slice('CUA_NATIVE_COHORT '.length)))}});
 vm.runInContext(setupSource('/fixture.app'),context);await context.runNativeCohort('value',2);
 assert.equal(receipts[0].samples.length,2);
 for(const receipt of receipts[0].samples){assert.equal(receipt[3],17);assert.equal(receipt[6].quietElapsedMs,1000);assert.ok(receipt[6].lateObservedAt>=receipt[4]+1050);}
 const firstAction=events.indexOf('action'),nextSetup=events.indexOf('setup',firstAction);
 assert.deepEqual(events.slice(firstAction,nextSetup),['action','observe','wait:1000','wait:250','observe','observe']);
});
test('late oracle uses exact quiet cutoff plus bounded publication allowance, retaining freshness',()=>{
 const before=state(950),after=state(1150,cases.value.text);
 const late=state(2475,cases.value.text); // before AX request, 1225ms after quiet start
 assert.equal(checkSample('value',sample(),[before,after,late]).outcome,'pass');
 const tooEarly=state(2249,cases.value.text);
 assert.equal(checkSample('value',sample(),[before,after,tooEarly]).outcome,'invalid_experiment','A publication before the full second cannot prove late state');
 const stale=state(2250,cases.value.text);
 assert.equal(checkSample('value',sample(),[before,after,stale]).outcome,'invalid_experiment','A late snapshot still must be at most250ms old');
 const noAllowance=sample();noAllowance[6].lateObservationStartedAt=2250;
 assert.equal(checkSample('value',noAllowance,[before,after,late]).outcome,'invalid_experiment');
});

test('generated quiet wait uses a monotonic deadline when a timer wakes early',async()=>{
 let clock=1000,first=true;const waits=[],receipts=[];
 const app={getAXState:async()=>{clock+=50;return '1 text field fixture.field.B\n2 button fixture.button.B';},setValue:async()=>{clock+=17;},selectText:async()=>{clock+=3;}};
 const context=vm.createContext({cua:{getApp:async()=>app},Date:{now:()=>clock},performance:{now:()=>clock},setTimeout:(resolve,ms)=>{waits.push(ms);clock+=first?(first=false,ms-0.1):ms;resolve();},nodeRepl:{write:text=>receipts.push(JSON.parse(text.slice('CUA_NATIVE_COHORT '.length)))}});
 vm.runInContext(setupSource('/fixture.app'),context);await context.runNativeCohort('value',1);
 assert.deepEqual(waits,[1000,1,250]);
 assert.ok(receipts[0].samples[0][6].quietElapsedMs>=1000);
 assert.equal(receipts[0].samples[0][3],17);
});
test('every retained transient sibling text click and available selection mutation fails despite restoration',()=>{
 const before=state(950),after=state(1150,cases.value.text),late=trace(before,after).at(-1);
 for(const change of [s=>{s.windows[0].text='transient';},s=>{s.windows[0].clicks++;},s=>{s.windows[0].selection=[0,1];}]){
  const during=state(1050);change(during);
  const report=checkSample('value',sample(),[before,during,after,late]);
  assert.equal(report.outcome,'fail');assert.equal(report.checks.siblingPreserved,false);assert.equal(report.capturedStateBound.postDispatchSnapshots,3);
 }
});
test('target effects and input remain stable across all snapshots after independent after observation',()=>{
 const before=state(950),after=state(1150,cases.value.text),late=trace(before,after).at(-1);
 const changed=state(1600,'transient target effect');
 assert.equal(checkSample('value',sample(),[before,after,changed,late]).checks.lateEffectsStable,false);
 const input=state(1600,cases.value.text);input.keyEventCount=1;input.keyEvents=[{}];const final=structuredClone(late);final.keyEventCount=1;final.keyEvents=[{}];
 assert.equal(checkSample('value',sample(),[before,after,input,final]).checks.lateInputStable,false);
 // Input may finish after native return but before the independently observed
 // after snapshot. Accepted and delivered are separate phases.
 const delivering=state(1110);delivering.keyEventCount=1;delivering.keyEvents=[{}];const delivered=structuredClone(after);delivered.keyEventCount=1;delivered.keyEvents=[{}];const settled=structuredClone(late);settled.keyEventCount=1;settled.keyEvents=[{}];
 assert.equal(checkSample('value',sample(),[before,delivering,delivered,settled]).outcome,'pass');
});
test('transient foreign lifetime and publication failures invalidate the capture',()=>{
 const before=state(950),after=state(1150,cases.value.text),late=trace(before,after).at(-1);
 for(const change of [s=>{s.pid=99;},s=>{s.windows[0].windowId=99;},s=>{s.publicationFailure='failed';}]){
  const during=state(1050);change(during);
  assert.equal(checkSample('value',sample(),[before,during,after,late]).outcome,'invalid_experiment');
 }
});
