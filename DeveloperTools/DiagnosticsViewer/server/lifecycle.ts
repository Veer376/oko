import { toolBoundary } from './tool-events.ts';
import type { InteractionLifecycle, LifecycleStage, LifecycleStageID, LifecycleStep } from '../src/types.ts';

type EventRow = Record<string, unknown>;
const asObject = (value: unknown): EventRow =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as EventRow : {};
const str = (value: unknown): string | null => typeof value === 'string' ? value : null;
const finite = (value: unknown): value is number => typeof value === 'number' && Number.isFinite(value);
const safeDuration = (start: number | null, end: number | null): number | null =>
  start !== null && end !== null && end >= start && end - start <= 86_400_000 ? end - start : null;
const UUID = /^[a-f0-9]{8}-[a-f0-9-]{27,}$/i;

/**
 * A compact semantic projection over the existing allowlisted, private app events.
 * Never invent a duration, concatenate unrelated clock domains or double-count a
 * parent (agent) and its child (tool). A voice recording is user-controlled time.
 */
export function deriveLifecycle(input: readonly unknown[]): InteractionLifecycle {
  const rows = input.map(asObject).filter(row => typeof row.event === 'string');
  const useMonotonic = rows.length > 0 && rows.every(row =>
    finite(row.elapsedMilliseconds) && row.elapsedMilliseconds >= 0);
  const wallClock = rows.length > 0 && rows.every(row => {
    const ms = Date.parse(str(row.timestamp) ?? '');
    return Number.isFinite(ms);
  });
  const clock: InteractionLifecycle['clock'] = useMonotonic ? 'monotonic' :
    wallClock ? 'wall-clock' : 'unavailable';
  const when = (row: EventRow): number | null => clock === 'monotonic'
    ? (row.elapsedMilliseconds as number)
    : clock === 'wall-clock' ? Date.parse(str(row.timestamp)!) : null;
  const chronological = [...rows].sort((a,b) => (when(a) ?? Infinity)-(when(b) ?? Infinity));
  const events = (names: string[]): EventRow[] =>
    chronological.filter(row => names.includes(str(row.event) ?? ''));
  const first = (...names:string[]): EventRow | undefined => events(names)[0];
  const last = (...names:string[]): EventRow | undefined => events(names).at(-1);
  const time = (row: EventRow | undefined): number | null => row ? when(row) : null;
  const chosenOrigin = first('interactionStarted','shortcutPressed','manualStart','submissionAccepted') ?? chronological[0];
  const origin = time(chosenOrigin);
  const rel = (row: EventRow | undefined): number | null => {
    const value = time(row);
    return value !== null && origin !== null && value >= origin && value-origin <= 86_400_000 ?
      value-origin : null;
  };
  const date = str(chosenOrigin?.timestamp);
  const originAt = date && Number.isFinite(Date.parse(date)) ? date : null;
  const warnings: string[] = [];
  if (clock === 'unavailable') warnings.push('No single complete timing clock for this interaction');
  else if (clock === 'wall-clock') warnings.push('Only wall-clock timestamps available; system clock changes may affect durations');

  const completion = last('interactionCompleted','runCompleted','runFailed','interactionFailed','interactionCancelled');
  // One interaction ID can be reused when the user later replays the spoken
  // response. PlaybackID distinguishes the original spoken reply from replay.
  // Never turn a 30-minute gap before a manual replay into 30 minutes of Output.
  const allSpeechStarts = events(['synthesisStarted','speechPlaybackStarted','playbackStarted']);
  const initialSpeechStart = allSpeechStarts.find(row =>
    !completion || (time(row)! <= time(completion)!));
  const playbackID = str(asObject(initialSpeechStart?.context).playbackID);
  const initialSpeechEvent = (...names:string[]): EventRow | undefined => {
    if (!initialSpeechStart) return undefined;
    return events(names).find(row =>
      time(row)! >= time(initialSpeechStart)! &&
      (!playbackID || str(asObject(row.context).playbackID) === playbackID));
  };
  const speechTerminal = initialSpeechEvent('speechPlaybackCompleted','playbackCompleted');
  if (events(['synthesisStarted']).some(row => row !== initialSpeechStart &&
      (!playbackID || str(asObject(row.context).playbackID) !== playbackID))) {
    warnings.push('Later speech replay omitted from initial interaction latency');
  }
  // A spoken reply can outlast the Codex turn. Include observed, completed
  // playback in the end-to-end interaction duration, never an ongoing prefix.
  const sessionEnd = [completion,speechTerminal].filter((row):row is EventRow=>Boolean(row))
    .sort((a,b)=>(time(a)??-Infinity)-(time(b)??-Infinity)).at(-1);
  const totalMs = safeDuration(rel(chosenOrigin), rel(sessionEnd));

  const part = (id:string,label:string,begin:EventRow|undefined,end?:EventRow,
                kind:LifecycleStep['kind']='interval',note?:string,toolCallID?:string):LifecycleStep => {
    const startMs = rel(begin), endMs = rel(end);
    const durationMs = kind === 'step' ? null : safeDuration(startMs,endMs);
    return {id,label,startMs,endMs:kind==='step'?null:endMs,durationMs,kind,
      status: durationMs !== null || (kind==='step' && startMs!==null) ? 'complete' :
        startMs!==null || endMs!==null ? 'incomplete':'unavailable',...(note?{note}:{}),...(toolCallID?{toolCallID}:{})};
  };
  const stage = (id:LifecycleStageID,label:string,begin:EventRow|undefined,end:EventRow|undefined,
                 children:LifecycleStep[],note?:string):LifecycleStage => {
    const startMs=rel(begin), endMs=rel(end);
    const durationMs=safeDuration(startMs,endMs);
    return {id,label,startMs,endMs,durationMs,children:children.filter(child=>child.status!=='unavailable'),
      status:durationMs!==null?'complete':startMs!==null||endMs!==null||children.some(c=>c.status!=='unavailable')?'incomplete':'unavailable',
      ...(note?{note}:{})};
  };
  const pushIf = (steps:LifecycleStep[],child:LifecycleStep) => {
    if (child.status!=='unavailable') steps.push(child);
  };

  // Activation is short: it stops when input preparation starts, not when the
  // user finishes speaking. Typed requests have no microphone branch.
  const shortcut = first('shortcutPressed','manualStart');
  const voiceBegin = first('voicePreparing','microphonePermissionChecking','microphoneEngineStarting');
  const submitted = first('submissionAccepted','codexSubmitted');
  const activationStart = shortcut ?? first('interactionStarted') ?? submitted;
  const activationEnd = voiceBegin ?? submitted;
  const activationSteps:LifecycleStep[]=[];
  pushIf(activationSteps,part('shortcut','Shortcut detected',shortcut,undefined,'step'));
  pushIf(activationSteps,part('prepare','Input preparation',activationStart,activationEnd));

  // Voice capture includes intentionally user-controlled recording time.
  const engineStarting=first('microphoneEngineStarting');
  const engineReady=first('microphoneEngineStarted');
  const micStopped=last('microphoneEngineStopped','microphoneCaptureDrained');
  const release=first('shortcutReleased','manualStop');
  const recordingEnd=release ?? micStopped;
  const voiceSteps:LifecycleStep[]=[];
  pushIf(voiceSteps,part('permission','Microphone permission check',
    first('microphonePermissionChecking'),first('microphonePermissionGranted','microphonePermissionDenied')));
  pushIf(voiceSteps,part('engine','Mic engine startup',engineStarting,engineReady));
  pushIf(voiceSteps,part('first-audio','First audio frames',first('microphoneFirstFrames','microphoneFramesReceived'),undefined,'step'));
  pushIf(voiceSteps,part('record','Recording · user controlled',engineReady ?? voiceBegin,recordingEnd,
    'interval','User speaking duration is not microphone startup latency.'));
  pushIf(voiceSteps,part('mic-stop','Microphone stopped',micStopped,undefined,'step'));
  const voiceEnd=micStopped ?? recordingEnd;

  const sttStart=first('transcriptionConnecting','transcriptionClipSubmitted','transcriptionFirstAudioSent',
    'transcriptionFinalizing','transcriptionFirstInterim');
  const sttConnected=first('transcriptionConnected');
  const sttFinalStart=first('transcriptionFinalizing');
  const sttFinished=last('transcriptionCompleted','transcriptionNoSpeech','transcriptionFallbackFailed');
  const sttSteps:LifecycleStep[]=[];
  pushIf(sttSteps,part('connect','Speech provider connection',first('transcriptionConnecting'),sttConnected));
  pushIf(sttSteps,part('sent','First audio submitted',first('transcriptionFirstAudioSent','transcriptionClipSubmitted'),undefined,'step'));
  pushIf(sttSteps,part('interim','First interim transcript',first('transcriptionFirstInterim'),undefined,'step'));
  pushIf(sttSteps,part('final','Transcription finalization',sttFinalStart,sttFinished));
  pushIf(sttSteps,part('transcribed','Transcript ready',first('transcriptionCompleted'),undefined,'step'));

  const handoffStart = submitted ?? first('inputDispatched');
  const dispatched=first('inputDispatched');
  const acknowledged=first('turnAcknowledged');
  const handoffSteps:LifecycleStep[]=[];
  pushIf(handoffSteps,part('accepted','Request accepted',submitted,undefined,'step'));
  pushIf(handoffSteps,part('dispatch','Submission dispatch',handoffStart,dispatched));
  pushIf(handoffSteps,part('ack','Turn acknowledgment',dispatched ?? handoffStart,acknowledged));

  const agentStart=acknowledged ?? first('codexWorking');
  const agentEnd=last('runCompleted','runFailed','interactionCompleted','interactionFailed','interactionCancelled');
  const agentSteps:LifecycleStep[]=[];
  const signalRows=events(['firstReasoningEvent','firstToolActivity','firstAnswerReceived','codexFirstToken']);
  const firstSignal=signalRows.length?signalRows.reduce((current,row)=>{
    const a=asObject(current.details).observedElapsedMS, b=asObject(row.details).observedElapsedMS;
    const aTime=clock==='monotonic'&&finite(a)?a:time(current);
    const bTime=clock==='monotonic'&&finite(b)?b:time(row);
    return bTime!==null&&(aTime===null||bTime<aTime)?row:current;
  }):undefined;
  // The persisted observation timestamp may precede journal flush time.
  const observedSignal = firstSignal ? asObject(firstSignal.details).observedElapsedMS : undefined;
  let firstSignalOffset=rel(firstSignal);
  if (clock==='monotonic' && finite(observedSignal) && origin!==null && observedSignal>=origin) {
    firstSignalOffset=observedSignal-origin;
  }
  if (firstSignalOffset!==null) agentSteps.push({id:'first-signal',label:'First model / tool signal',
    startMs:firstSignalOffset,endMs:null,durationMs:null,kind:'step',status:'complete',
    note:'Provider activity observed; not a measurement of thinking.'});

  const grouped = new Map<string,EventRow[]>();
  for (const row of chronological) {
    const id=str(asObject(row.context).toolCallID);
    if (!id||!UUID.test(id)) continue;
    const list=grouped.get(id) ?? [];
    list.push(row);grouped.set(id,list);
  }
  let counter=0;
  for (const [id, group] of grouped) {
    const state = (row: EventRow) => toolBoundary(row.event, asObject(row.details).outcome);
    const start = group.find(row => state(row) === 'started');
    const end = [...group].reverse().find(row => state(row) !== undefined && state(row) !== 'started');
    if(!start&&!end) continue;
    const kind = group.some(row => String(row.event).startsWith('harness')) ? 'Command' : str(asObject(end?.details).method) ?? 'Tool';
    pushIf(agentSteps,part(`tool-${++counter}`,`${kind === 'Tool'?'Tool call':kind} · ${counter}`,
      start,end,'tool',end?'Tap to inspect code, result, or failure.':'Tool has not recorded a completion.',id));
  }
  pushIf(agentSteps,part('agent-done','Agent finished',agentEnd,undefined,'step'));

  // Output is a received response milestone, *not* proof the user saw a
  // rendered frame. Speech is optional and only shown when explicitly observed.
  const firstAnswer=first('firstAnswerReceived','codexFirstToken');
  const outputSteps:LifecycleStep[]=[];
  pushIf(outputSteps,part('answer-start','First response received',firstAnswer,undefined,'step',
    'This records agent output, not UI paint.'));
  pushIf(outputSteps,part('answer-finish','Response stream',firstAnswer,agentEnd,'interval',
    'No first/last visible-paint markers are yet instrumented.'));
  const synthesisStart=initialSpeechEvent('synthesisStarted');
  const firstAudio=initialSpeechEvent('speechFirstAudio');
  const playbackStart=initialSpeechEvent('speechPlaybackStarted','playbackStarted');
  const playbackEnd=speechTerminal;
  pushIf(outputSteps,part('speech-prep','Speech preparation',synthesisStart,firstAudio));
  pushIf(outputSteps,part('speech-audio','First synthesized audio',firstAudio,undefined,'step'));
  pushIf(outputSteps,part('playback','Speech playback',playbackStart,playbackEnd));
  const outputStart=firstAnswer??synthesisStart??playbackStart;
  const outputEnd=[agentEnd,playbackEnd].filter((row):row is EventRow=>Boolean(row))
    .sort((a,b)=>(time(a)??-Infinity)-(time(b)??-Infinity)).at(-1);

  const stages:LifecycleStage[]=[
    stage('activation','Activation',activationStart,activationEnd,activationSteps),
    stage('voice','Voice capture',voiceBegin??engineStarting,voiceEnd,voiceSteps,
      'Recording is intentional user time; startup and interruptions are separate.'),
    stage('stt','Speech recognition',sttStart,sttFinished,sttSteps,
      'Streaming transcription can overlap with recording.'),
    stage('handoff','Agent handoff',handoffStart,acknowledged,handoffSteps),
    stage('agent','Agent execution',agentStart,agentEnd,agentSteps,
      'Tool calls are nested and may overlap; do not add their times to agent runtime.'),
    stage('output','Output',outputStart,outputStart?outputEnd:undefined,outputSteps,
      'First output received is not verified screen rendering.'),
  ];
  return {clock,originAt,totalMs,stages,warnings};
}
