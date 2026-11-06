import { test } from 'node:test';
import assert from 'node:assert/strict';
import { deriveLifecycle } from '../server/lifecycle.ts';

const TOOL = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const base = Date.parse('2026-11-06T12:00:00Z');
const event = (time:number, name:string, extras:Record<string,unknown>={}) =>
  ({event:name,elapsedMilliseconds:time,timestamp:new Date(base+time).toISOString(),...extras});
const stage = (data:ReturnType<typeof deriveLifecycle>, id:string) =>
  data.stages.find(stage=>stage.id===id)!;
const child = (data:ReturnType<typeof deriveLifecycle>, id:string, name:string) =>
  stage(data,id).children.find(child=>child.id===name)!;

test('six-stage waterfall preserves overlap and distinguishes mic setup from recording',()=>{
  const result=deriveLifecycle([
    event(0,'interactionStarted'),
    event(20,'shortcutPressed'),event(50,'voicePreparing'),
    event(60,'microphonePermissionChecking'),event(90,'microphonePermissionGranted'),
    event(100,'microphoneEngineStarting'),
    event(250,'transcriptionConnecting'),event(280,'microphoneEngineStarted'),
    event(310,'transcriptionConnected'),
    event(360,'microphoneFirstFrames'),event(700,'transcriptionFirstInterim'),
    event(2200,'shortcutReleased'),event(2300,'microphoneEngineStopped'),
    event(2300,'transcriptionFinalizing'),event(2900,'transcriptionCompleted'),
    event(3000,'submissionAccepted'),event(3100,'inputDispatched'),
    event(3500,'turnAcknowledged'),event(4000,'firstReasoningEvent'),
    event(4600,'toolReceived',{context:{toolCallID:TOOL}}),
    event(5700,'firstAnswerReceived'),event(5900,'toolCompleted',{context:{toolCallID:TOOL}}),
    event(7200,'runCompleted'),
  ]);
  assert.deepEqual(result.stages.map(s=>s.id),['activation','voice','stt','handoff','agent','output']);
  assert.equal(result.clock,'monotonic');
  assert.equal(result.totalMs,7200);
  assert.equal(child(result,'voice','engine').durationMs,180);
  assert.equal(child(result,'voice','record').durationMs,1920);
  assert.equal(child(result,'voice','record').note?.includes('not microphone startup'),true);
  assert.equal(stage(result,'voice').durationMs,2250);
  assert.equal(stage(result,'stt').durationMs,2650);
  assert.ok(stage(result,'stt').startMs! < stage(result,'voice').endMs!,
    'Live transcription overlaps with microphone recording');
  assert.equal(stage(result,'handoff').durationMs,500);
  assert.equal(stage(result,'agent').durationMs,3700);
  assert.equal(child(result,'agent','tool-1').durationMs,1300);
  assert.equal(child(result,'agent','tool-1').toolCallID,TOOL);
  assert.equal(stage(result,'output').startMs,5700);
  assert.equal(stage(result,'output').durationMs,1500);
  assert.equal(result.stages.reduce((sum,s)=>sum+(s.durationMs??0),0)>result.totalMs!,
    true,'Overlapping stage durations must not be presented as additive total');
});

test('typed interaction does not invent microphone or transcription or playback',()=>{
  const result=deriveLifecycle([
    event(0,'interactionStarted'),event(40,'submissionAccepted'),
    event(100,'inputDispatched'),event(170,'turnAcknowledged'),
    event(290,'firstAnswerReceived'),event(1000,'runCompleted'),
  ]);
  assert.equal(result.totalMs,1000);
  assert.equal(stage(result,'voice').status,'unavailable');
  assert.equal(stage(result,'stt').status,'unavailable');
  assert.equal(stage(result,'handoff').durationMs,130);
  assert.equal(stage(result,'output').status,'complete');
  assert.equal(stage(result,'output').children.some(c=>c.id==='playback'),false);
});

test('incomplete microphone and tool intervals remain unavailable, never zero',()=>{
  const result=deriveLifecycle([
    event(0,'shortcutPressed'),event(200,'microphoneEngineStarting'),
    event(310,'transcriptionConnecting'),
    event(600,'toolReceived',{context:{toolCallID:TOOL}}),
  ]);
  assert.equal(result.totalMs,null);
  assert.equal(child(result,'voice','engine').durationMs,null);
  assert.equal(child(result,'voice','engine').status,'incomplete');
  assert.equal(child(result,'agent','tool-1').status,'incomplete');
  assert.equal(stage(result,'agent').durationMs,null);
});

test('wall-clock fallback is explicit; broken mixed clocks do not synthesize durations',()=>{
  const rows=[event(0,'interactionStarted'),event(300,'submissionAccepted'),event(700,'runCompleted')];
  const mixed=deriveLifecycle(rows.map((row,index)=>index===1?{...row,elapsedMilliseconds:undefined}:row));
  assert.equal(mixed.clock,'wall-clock');
  assert.equal(mixed.totalMs,700);
  assert.ok(mixed.warnings.some(w=>w.includes('wall-clock')));
  const bad=deriveLifecycle(rows.map((row,index)=>index===1?
    {...row,elapsedMilliseconds:undefined,timestamp:'bad'}:row));
  assert.equal(bad.clock,'unavailable');
  assert.equal(bad.totalMs,null);
  assert.ok(bad.stages.every(s=>s.durationMs===null));
});

test('first signal uses original monotonic observation instead of delayed journal flush',()=>{
  const result=deriveLifecycle([
    event(1000,'submissionAccepted'),event(2000,'turnAcknowledged'),
    event(6000,'firstReasoningEvent',{details:{observedElapsedMS:2800}}),
    event(4000,'firstAnswerReceived',{details:{observedElapsedMS:3300}}),
    event(8000,'runCompleted'),
  ]);
  assert.equal(child(result,'agent','first-signal').startMs,1800);
});

test('optional synthesized speech appears only when observed and may outlast agent completion',()=>{
  const result=deriveLifecycle([
    event(0,'interactionStarted'),event(100,'submissionAccepted'),event(200,'turnAcknowledged'),
    event(500,'firstAnswerReceived'),event(650,'synthesisStarted'),
    event(900,'speechFirstAudio'),event(1000,'playbackStarted'),
    event(1400,'runCompleted'),event(1800,'speechPlaybackCompleted'),
  ]);
  assert.equal(child(result,'output','speech-prep').durationMs,250);
  assert.equal(child(result,'output','playback').durationMs,800);
  assert.equal(stage(result,'output').endMs,1800);
  assert.equal(stage(result,'output').durationMs,1300);
  assert.equal(result.totalMs,1800, 'Total session includes completed speech playback after the agent turn');
});

test('late manual speech replay with the same interaction ID does not inflate original latency',()=>{
  const originalPlayback='aaaaaaaa-0000-0000-0000-000000000001';
  const replayPlayback='bbbbbbbb-0000-0000-0000-000000000002';
  const speech=(at:number,name:string,id:string)=>
    event(at,name,{context:{playbackID:id}});
  const result=deriveLifecycle([
    event(0,'interactionStarted'),event(100,'submissionAccepted'),event(200,'turnAcknowledged'),
    speech(200,'synthesisStarted',originalPlayback),event(500,'firstAnswerReceived'),
    speech(610,'speechFirstAudio',originalPlayback),speech(650,'playbackStarted',originalPlayback),
    event(1000,'runCompleted'),speech(1400,'speechPlaybackCompleted',originalPlayback),
    speech(90_000,'synthesisStarted',replayPlayback),
    speech(90_050,'speechFirstAudio',replayPlayback),speech(90_100,'playbackStarted',replayPlayback),
    speech(94_000,'speechPlaybackCompleted',replayPlayback),
  ]);
  assert.equal(result.totalMs,1400);
  assert.equal(child(result,'output','speech-prep').durationMs,410);
  assert.equal(child(result,'output','playback').durationMs,750);
  assert.equal(stage(result,'output').durationMs,900);
  assert.ok(result.warnings.some(w=>w.includes('Later speech replay')));
});
