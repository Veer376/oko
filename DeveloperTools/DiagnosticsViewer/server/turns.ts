/** Turn records: one per interaction that reached the agent, with its evidence check.
 *
 * Every time comes from one launch's monotonic clock (`elapsedMilliseconds`) and is
 * measured from the turn's start (key-down for voice, interaction start for typed):
 *
 *   key-down ─ key-up ─ transcribed ─ run start ─ call 1 ─ command ─ call 2 ─ run end ─ speech end
 *      0                               R = turnSummary − durationMS
 *                                      call start = R + startedAtTurnMS
 *
 * A real two-call voice turn, in milliseconds from key-down:
 *
 *   key-up 5825 · transcribed 5977 · run start 5992 (preparation 61)
 *   call 1 starts 6053, finishes 6988 later and asks for a command
 *   command 13049 → 13090 · call 2 starts 13105 · answer shown 18576
 *   run end 19899 (totalMS) · speech ends 34518
 *
 * Mac actions (open, insert, copy) carry `interactionID` directly from slice 5 onward;
 * older records join the turn whose agent block forwarded them a moment before. Screen
 * captures join through the scene ID the turn's first events carry. A question accepted
 * while another turn's run is open becomes a steer of that run (CodexAppServer.submit):
 * it gets no run of its own, so it joins the running turn's `steers` instead of becoming a turn.
 *
 * The evidence check lists the events each kind of turn must have. A missing one gets
 * the likeliest of four causes, tested in this order:
 *
 *   retention    the turn began before the oldest retained record of its launch
 *   dropped      its launch skipped sequence numbers nearby, or writer health shows drops
 *   quit         it never finished and its launch fell silent
 *   notRecorded  none of those: this code path does not write the event
 */
import type { Journal, Launch, Row } from './journal.ts';
import { projectSocketTiming } from './harness.ts';
import type {
  GapCause, TurnAction, TurnCall, TurnCommand, TurnDetail, TurnEventRow, TurnKind,
  TurnOutcome, TurnRecord, TurnSource, TurnTokens, UnsentInteraction,
} from '../src/types.ts';

/** An unfinished turn this recent may still be running; Oko ends a stuck one sooner. */
export const RUNNING_WINDOW_MS = 10 * 60_000;
/** An action is written when it finishes, a moment after the block that asked for it. */
const ACTION_WINDOW_MS = 5_000;
const ACTION_OF: Record<string, TurnAction['kind']> = {
  open: 'open', insert_here: 'insertHere', copy_to_clipboard: 'copyToClipboard',
};
const ACTION_EVENTS = new Set(Object.values(ACTION_OF));
const SCENE_EVENTS = new Set(['sceneCaptureStarted', 'sceneCaptureEnded']);
const START_ROWS = ['interactionStarted', 'shortcutPressed', 'manualStart'];
const SUBMITTED = ['submissionAccepted', 'codexSubmitted', 'runStarted', 'turnSummary', 'harnessModelCall'];
const TERMINAL = ['turnSummary', 'runCompleted', 'runEnded', 'preparationFailed',
  'interactionCompleted', 'interactionCancelled', 'interactionFailed'];
const NOT_SENT = ['transcriptionNoSpeech', 'transcriptionTooShort', 'transcriptionFallbackFailed',
  'interactionCancelled', 'interactionFailed'];
/** Events that come before the first model call. Only these can be lost to retention. */
const START_EVENTS = new Set(['interactionStarted', 'shortcutReleased', 'transcriptionCompleted',
  'submissionAccepted', 'runStarted', 'codexSubmitted']);
/** Per-frame and layout records; kept out of a turn's event list. */
const NOISE = new Set(['audioSent', 'uiState', 'playbackBuffered', 'playbackBufferDrained',
  'notchReaderLayoutStarted', 'notchReaderLayoutEnded', 'slashComposerLayoutStarted',
  'slashComposerLayoutEnded', 'conversationLayout', 'voicePhase']);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TOKEN = /^[A-Za-z0-9_.:-]{1,80}$/;

const obj = (value: unknown): Row =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Row : {};
const token = (value: unknown): string | null => typeof value === 'string' && TOKEN.test(value) ? value : null;
const uuid = (value: unknown): string | null => typeof value === 'string' && UUID.test(value) ? value.toLowerCase() : null;
const count = (value: unknown): number | null => Number.isSafeInteger(value) && (value as number) >= 0 ? value as number : null;
const integer = (value: unknown): number | null => Number.isSafeInteger(value) ? value as number : null;
const elapsed = (row: Row | undefined): number | null =>
  typeof row?.elapsedMilliseconds === 'number' && Number.isFinite(row.elapsedMilliseconds) ? row.elapsedMilliseconds : null;
const sequenceOf = (row: Row): number | null => Number.isSafeInteger(row.sequence) ? row.sequence as number : null;
const context = (row: Row | undefined): Row => obj(row?.context);
const details = (row: Row | undefined): Row => obj(row?.details);
const outcomeLabel = (value: unknown): 'completed' | 'failed' | 'cancelled' | null =>
  value === 'completed' || value === 'failed' || value === 'cancelled' ? value : null;
const stamp = (row: Row | undefined): number | null => {
  const value = typeof row?.timestamp === 'string' ? Date.parse(row.timestamp) : NaN;
  return Number.isFinite(value) ? value : null;
};

/** Which launches are people's use. Uses explicit launchKind from captureStarted when present, falling back to heuristics. */
export function launchSource(launch: Launch): { source: TurnSource; reason: string } {
  const explicit = launch.rows.find(row => row.event === 'captureStarted' && typeof details(row).launchKind === 'string');
  if (explicit) {
    const kind = details(explicit).launchKind;
    if (kind === 'testHost') return { source: 'test', reason: 'Recorded as testHost' };
    if (kind === 'benchmark') return { source: 'benchmark', reason: 'Recorded as benchmark' };
    if (kind === 'app') return { source: 'mine', reason: 'App launch' };
  }
  const fixture = launch.rows.some(row => {
    const d = details(row);
    return obj(d.composerInsert).bundleID === 'fixture.app' || obj(d.open).bundleID === 'fixture.app';
  });
  if (fixture) return { source: 'test', reason: 'Acted on the test fixture app' };
  const names = new Set(launch.rows.map(row => row.event));
  // A person's shortcut press always starts the microphone; a scripted one does not.
  if (names.has('shortcutPressed') && !names.has('microphoneEngineStarting')) {
    return { source: 'test', reason: 'Shortcut presses without the microphone: scripted' };
  }
  // The XCTest host never registers the shortcut or starts audio ducking (AppCoordinator).
  if (!names.has('shortcutPressed') && !names.has('audioDucking_initialized')) {
    return { source: 'test', reason: 'No shortcut or audio start: likely a test host' };
  }
  return { source: 'mine', reason: 'App launch' };
}

function launchBuild(launch: Launch): string | null {
  const capture = launch.rows.find(row => row.event === 'captureStarted' && obj(details(row).build).imageUUID !== undefined);
  if (!capture) return null;
  const b = obj(details(capture).build);
  return token(b.imageUUID) ?? token(b.version);
}

function tokensOf(value: unknown): TurnTokens | null {
  const t = obj(value);
  const result = { input: count(t.input), cached: count(t.cachedInput), cacheWrite: count(t.cacheWriteInput),
    output: count(t.output), reasoning: count(t.reasoningOutput) };
  return Object.values(result).every(v => v === null) ? null : result;
}

function sumTokens(list: (TurnTokens | null)[]): TurnTokens | null {
  if (!list.length || list.some(t => t === null)) return null;
  const add = (key: keyof TurnTokens) => list.some(t => t![key] === null) ? null : list.reduce((sum, t) => sum + t![key]!, 0);
  return { input: add('input'), cached: add('cached'), cacheWrite: add('cacheWrite'), output: add('output'), reasoning: add('reasoning') };
}

/** Rows per interaction, with scene captures and Mac actions joined to their turn. */
function groupInteractions(launch: Launch): Map<string, Row[]> {
  const groups = new Map<string, Row[]>();
  const scenes = new Map<string, string>();
  const blocks: { sequence: number; at: number; kind: string; id: string }[] = [];
  const loose: Row[] = [];
  for (const row of launch.rows) {
    const id = uuid(context(row).interactionID);
    const name = String(row.event);
    if (!id) {
      if (SCENE_EVENTS.has(name) || ACTION_EVENTS.has(name as TurnAction['kind'])) loose.push(row);
      continue;
    }
    const list = groups.get(id) ?? [];
    list.push(row);
    groups.set(id, list);
    const scene = uuid(context(row).sceneID);
    if (scene && !scenes.has(scene)) scenes.set(scene, id);
    if (name === 'agentBlock') {
      const block = obj(details(row).agentBlock);
      const kind = typeof block.kind === 'string' ? ACTION_OF[block.kind] : undefined;
      const sequence = sequenceOf(row), at = elapsed(row);
      if (kind && block.disposition === 'forwarded' && sequence !== null && at !== null) blocks.push({ sequence, at, kind, id });
    }
  }
  for (const row of loose) {
    let id: string | undefined;
    if (SCENE_EVENTS.has(String(row.event))) {
      id = scenes.get(uuid(context(row).sceneID) ?? '');
    } else {
      const sequence = sequenceOf(row) ?? -1, at = elapsed(row) ?? -Infinity;
      const index = blocks.findLastIndex(block => block.kind === row.event && block.sequence < sequence &&
        at - block.at >= 0 && at - block.at <= ACTION_WINDOW_MS);
      if (index >= 0) { id = blocks[index].id; blocks.splice(index, 1); }
    }
    if (id) groups.get(id)?.push(row);
  }
  for (const list of groups.values()) list.sort((a, b) => (sequenceOf(a) ?? 0) - (sequenceOf(b) ?? 0));
  return groups;
}

interface Placement {
  launch: Launch;
  /** The runtime the launch had selected when the turn began, if it recorded one. */
  runtime: TurnRecord['runtime'] | null;
  source: TurnSource;
  sourceReason: string;
  build: string | null;
  /** Sequence numbers of the neighbouring interactions, bounding where this turn's records can sit. */
  lo: number;
  hi: number;
  firstInLaunch: boolean;
  lastInLaunch: boolean;
  /** No record in the launch for longer than the running window. */
  launchSilent: boolean;
  writerDrops: boolean;
  /** Questions that steered this turn's run, by their absolute clock time. */
  steers: { id: string; submissionID: string | null; at: number | null }[];
  now: number;
}

function compositionOf(value: unknown): TurnCall['composition'] {
  const c = obj(value);
  const instructionsBytes = count(c.instructionsBytes);
  const historyTextBytes = count(c.historyTextBytes);
  const screenshotBytes = count(c.screenshotBytes);
  const commandOutputBytes = count(c.commandOutputBytes);
  if (instructionsBytes === null && historyTextBytes === null && screenshotBytes === null && commandOutputBytes === null) return null;
  return {
    instructionsBytes: instructionsBytes ?? 0,
    historyTextBytes: historyTextBytes ?? 0,
    screenshotBytes: screenshotBytes ?? 0,
    commandOutputBytes: commandOutputBytes ?? 0,
  };
}

function webSearchIntervalsOf(value: unknown): TurnCall['webSearchIntervals'] {
  if (!Array.isArray(value) || value.length === 0) return null;
  const list = value.map(item => {
    const row = obj(item);
    const startedMS = count(row.startedMS);
    if (startedMS === null) return null;
    return { startedMS, finishedMS: count(row.finishedMS) };
  }).filter((item): item is { startedMS: number; finishedMS: number | null } => item !== null);
  return list.length ? list : null;
}

function planUsageOf(value: unknown): TurnCall['planUsage'] {
  const p = obj(value);
  const pct = (v: unknown) => typeof v === 'number' && Number.isFinite(v) && v >= 0 && v <= 100 ? v : null;
  const primaryUsedPercent = pct(p.primaryUsedPercent);
  const secondaryUsedPercent = pct(p.secondaryUsedPercent);
  return primaryUsedPercent === null && secondaryUsedPercent === null ? null : { primaryUsedPercent, secondaryUsedPercent };
}

function projectCall(row: Row, runStart: number | null, position: number): TurnCall {
  const d = details(row), call = obj(d.modelCall), connection = obj(call.connection);
  const startedAt = count(call.startedAtTurnMS);
  const transport = connection.transport === 'socket' || connection.transport === 'http' ? connection.transport : null;
  const socketTiming = projectSocketTiming(call.socketTiming);
  const activeSocket = transport === 'socket' ? socketTiming : null;
  return {
    index: count(call.index) ?? position + 1, outcome: outcomeLabel(d.outcome),
    startMS: runStart !== null && startedAt !== null ? runStart + startedAt : null,
    connectMS: count(call.connectedMS), sentMS: activeSocket?.sentMS ?? count(call.sentMS),
    createdMS: activeSocket?.createdMS ?? count(call.createdMS),
    firstTextMS: count(call.firstTextMS), lastTextMS: count(call.lastTextMS), finishedMS: count(call.finishedMS),
    transport, reused: typeof connection.reused === 'boolean' ? connection.reused : null,
    waitMS: count(connection.waitMS), fallback: token(connection.fallback), retries: count(call.retries),
    images: count(call.images), imageBytes: count(call.imageBytes), requestBytes: count(call.requestBytes),
    composition: compositionOf(call.composition),
    inputItems: count(call.inputItems), toolResults: count(call.toolResults),
    functionCalls: count(call.functionCalls), webSearches: count(call.webSearches),
    webSearchIntervals: webSearchIntervalsOf(call.webSearchIntervals),
    planUsage: planUsageOf(call.planUsage),
    socketTiming,
    tokens: tokensOf(call.tokens),
  };
}

const CONSENT_ANSWER: Record<string, string> = {
  completed: 'allowed', rejected: 'refused', timedOut: 'timedOut', cancelled: 'cancelled', failed: 'failed',
};

function projectCommands(rows: Row[], rel: (row: Row | undefined) => number | null, calls: TurnCall[]): TurnCommand[] {
  const byTool = new Map<string, Row[]>();
  for (const row of rows) {
    const name = String(row.event);
    const id = uuid(context(row).toolCallID);
    if (!id || !(name.startsWith('harnessConsent') || name.startsWith('harnessCommand'))) continue;
    const list = byTool.get(id) ?? [];
    list.push(row);
    byTool.set(id, list);
  }
  return [...byTool].map(([id, list]) => {
    const find = (...names: string[]) => list.find(row => names.includes(String(row.event)));
    const asked = find('harnessConsentRequested'), answered = find('harnessConsentResolved');
    const spawned = find('harnessCommandSpawned');
    const ended = find('harnessCommandEnded', 'harnessCommandNotStarted', 'harnessCommandSignalled', 'harnessCommandStatusUnavailable');
    const explicitIndex = list.map(row => count(details(row).modelCallIndex)).find(v => v !== null) ?? null;
    const begin = rel(asked ?? spawned ?? ended);
    const asker = explicitIndex !== null ? undefined : begin === null ? undefined : calls.filter(call => call.startMS !== null && call.finishedMS !== null &&
      call.startMS + call.finishedMS <= begin + 5).at(-1);
    const answer = token(details(answered).outcome);
    const endedDetails = details(ended);
    return {
      id, callIndex: explicitIndex ?? asker?.index ?? null,
      consent: asked || answered ? { askedMS: rel(asked), answeredMS: rel(answered),
        answer: answer ? CONSENT_ANSWER[answer] ?? answer : null } : null,
      startMS: rel(spawned), endMS: rel(ended),
      exitCode: integer(endedDetails.code), outcome: token(endedDetails.outcome) ?? (ended ? token(ended.event) : null),
      outputBytes: count(endedDetails.byteCount),
      outputTruncated: typeof endedDetails.outputTruncated === 'boolean' ? endedDetails.outputTruncated : null,
    };
  });
}

interface Expectation { event: string; anyOf?: string[] }

function contract(f: { runtime: TurnRecord['runtime']; input: TurnRecord['input']; outcome: TurnOutcome;
                       lastStage: string | null }): Expectation[] {
  const list: Expectation[] = [{ event: 'interactionStarted' }];
  if (f.input === 'voice') {
    list.push({ event: 'shortcutReleased', anyOf: ['shortcutReleased', 'manualStop'] }, { event: 'transcriptionCompleted' });
  }
  const ended = f.outcome !== 'running';
  if (f.runtime === 'codex') {
    list.push({ event: 'codexSubmitted' });
    if (f.outcome === 'completed') list.push({ event: 'codexCompleted' }, { event: 'interactionCompleted' });
    return list;
  }
  list.push({ event: 'submissionAccepted' }, { event: 'runStarted' });
  if (!ended) return list;
  list.push({ event: 'turnSummary' }, { event: 'runCompleted or runEnded', anyOf: ['runCompleted', 'runEnded'] });
  if (f.outcome === 'completed' || ['model', 'tools', 'answer'].includes(f.lastStage ?? '')) list.push({ event: 'harnessModelCall' });
  if (f.outcome === 'completed') list.push({ event: 'firstTimelineAnswerPublished' }, { event: 'interactionCompleted' });
  if (f.outcome === 'failed') list.push({ event: 'interactionFailed' });
  return list;
}

type Projected = { turn: TurnDetail } | { unsent: UnsentInteraction } | null;

function projectTurn(id: string, rows: Row[], place: Placement): Projected {
  const names = new Set(rows.map(row => String(row.event)));
  const first = (...events: string[]) => rows.find(row => events.includes(String(row.event)));
  const last = (...events: string[]) => rows.findLast(row => events.includes(String(row.event)));
  const startRow = rows.filter(row => START_ROWS.includes(String(row.event)))
    .sort((a, b) => (elapsed(a) ?? Infinity) - (elapsed(b) ?? Infinity))[0] ?? rows[0];
  const t0 = elapsed(startRow);
  const rel = (row: Row | undefined): number | null => {
    const at = elapsed(row);
    return at !== null && t0 !== null && at >= t0 ? at - t0 : null;
  };
  const at = typeof startRow?.timestamp === 'string' ? startRow.timestamp : null;
  const lastRow = rows.at(-1);
  const lastAge = place.now - (stamp(lastRow) ?? 0);
  const terminalRow = last(...TERMINAL);

  if (!SUBMITTED.some(name => names.has(name))) {
    if (!terminalRow && place.lastInLaunch && lastAge < RUNNING_WINDOW_MS) return null; // still speaking
    const reasonRow = last(...NOT_SENT);
    const failure = token(reasonRow?.failure);
    return { unsent: { id, launchID: place.launch.id, at, source: place.source,
      reason: reasonRow ? `${reasonRow.event}${failure ? ` (${failure})` : ''}` : 'noSubmission' } };
  }

  const summary = last('turnSummary');
  const sd = details(summary), turn = obj(sd.turn), harness = obj(turn.harness), settings = obj(sd.codex);
  // Harness turns also write the older codexSubmitted, so it only decides when nothing else does.
  const runtime: TurnRecord['runtime'] = names.has('harnessModelCall') || 'harness' in turn ||
    rows.some(row => row.event === 'contextReady' && obj(details(row).codex).model === 'oko-harness') ? 'harness' :
    place.runtime ?? (names.has('codexSubmitted') && !names.has('runStarted') ? 'codex' : 'harness');
  // Voice means someone spoke: the microphone started. A scripted press sends text.
  const input: TurnRecord['input'] = names.has('voicePreparing') || names.has('microphoneEngineStarting') ||
    names.has('transcriptionCompleted') ? 'voice' : 'typed';

  const summaryAt = elapsed(summary), duration = count(sd.durationMS);
  const runStartAbsolute = summaryAt !== null && duration !== null ? summaryAt - duration : elapsed(first('runStarted'));
  const runStart = runStartAbsolute !== null && t0 !== null && runStartAbsolute >= t0 ? runStartAbsolute - t0 : null;

  const calls = rows.filter(row => row.event === 'harnessModelCall')
    .map((row, position) => projectCall(row, runStart, position)).sort((a, b) => a.index - b.index);
  const commands = projectCommands(rows, rel, calls);
  const shown = rel(first('firstTimelineAnswerPublished', 'firstCompactAnswerPublished'));

  const actions: TurnAction[] = rows.filter(row => ACTION_EVENTS.has(String(row.event) as TurnAction['kind'])).map(row => {
    const d = details(row), kind = String(row.event) as TurnAction['kind'];
    const inner = obj(d[kind]);
    const finished = rel(row), took = count(d.durationMS);
    const outcome = token(d.outcome);
    return { kind, atMS: finished !== null && took !== null && finished >= took ? finished - took : finished, endMS: finished,
      ok: outcome === null ? null : outcome === 'completed' && (inner.disposition === undefined || inner.disposition === 'ran'),
      app: kind === 'open' ? token(inner.bundleID) : null };
  });

  const synthesis = first('synthesisStarted');
  const playback = uuid(context(synthesis).playbackID);
  const speechRow = (...events: string[]) => synthesis ? rows.find(row => events.includes(String(row.event)) &&
    (elapsed(row) ?? -1) >= (elapsed(synthesis) ?? 0) && (!playback || uuid(context(row).playbackID) === playback)) : undefined;
  const speechEnd = speechRow('playbackStopped', 'speechPlaybackCompleted', 'speechCancelled');
  const speech = synthesis ? {
    startMS: rel(synthesis), firstAudioMS: rel(speechRow('speechFirstAudio')), endMS: rel(speechEnd),
    end: speechRow('speechPlaybackCompleted') ? 'completed' as const : speechRow('speechCancelled') ? 'cancelled' as const :
      speechEnd ? 'stopped' as const : null,
  } : null;

  const runEnd = last('runCompleted', 'runEnded');
  let outcome: TurnOutcome = outcomeLabel(sd.outcome) ?? outcomeLabel(details(runEnd).outcome) ??
    (names.has('interactionFailed') || names.has('preparationFailed') ? 'failed' :
      names.has('interactionCancelled') ? 'cancelled' : names.has('interactionCompleted') ? 'completed' : 'unknown');
  if (outcome === 'unknown' && !terminalRow && place.lastInLaunch && lastAge < RUNNING_WINDOW_MS) outcome = 'running';

  const tools = obj(turn.tools);
  const kind: TurnKind = commands.length || (count(tools.command) ?? 0) > 0 ? 'command' :
    calls.some(call => (call.webSearches ?? 0) > 0) || (count(tools.webSearch) ?? 0) > 0 ? 'search' : 'answer';
  const lastStage = token(harness.lastStage);
  const failureRow = rows.findLast(row => token(row.failure) !== null);

  // Evidence: the fixed contract, then one expectation per call number and command step.
  const present = (expectation: Expectation) => (expectation.anyOf ?? [expectation.event]).some(name => names.has(name));
  const expected = contract({ runtime, input, outcome, lastStage });
  const missing: string[] = expected.filter(expectation => !present(expectation)).map(expectation => expectation.event);
  const indexes = calls.map(call => call.index);
  for (let index = 1; index < Math.max(0, ...indexes); index++) {
    if (!indexes.includes(index)) missing.push(`harnessModelCall ${index}`);
  }
  if (outcome !== 'running') {
    for (const command of commands) {
      if (command.consent && command.consent.askedMS !== null && command.consent.answeredMS === null) missing.push('harnessConsentResolved');
      if (command.startMS !== null && command.endMS === null) missing.push('harnessCommandEnded');
    }
  }
  const trimmedStart = place.launch.removedBefore !== null && place.firstInLaunch && !names.has('interactionStarted');
  const dropped = place.writerDrops || place.launch.gaps.some(gap => gap.after < place.hi && gap.before > place.lo);
  const unfinished = !terminalRow && outcome !== 'running';
  const causeOf = (event: string): GapCause =>
    trimmedStart && START_EVENTS.has(event) ? 'retention' :
      dropped ? 'dropped' :
        unfinished && place.lastInLaunch && place.launchSilent && !START_EVENTS.has(event) ? 'quit' : 'notRecorded';

  const steerOutcomes = new Map<string, 'sent' | 'queued' | 'dropped'>();
  for (const row of rows) {
    if (row.event !== 'turnSteered') continue;
    const subID = uuid(context(row).submissionID);
    const so = details(row).steerOutcome;
    if (subID && (so === 'sent' || so === 'queued' || so === 'dropped')) steerOutcomes.set(subID, so);
  }
  const totalMS = terminalRow ? rel(terminalRow) : null;
  const cancelReason = token(turn.cancelReason);
  const record: TurnRecord = {
    id, launchID: place.launch.id, at, source: place.source, sourceReason: place.sourceReason, build: place.build,
    runtime, input, model: token(settings.model), effort: token(settings.effort), outcome, kind, lastStage,
    failure: token(turn.failure) ?? token(failureRow?.failure), cancelReason,
    stopped: names.has('stopRequested') || cancelReason === 'userStop',
    totalMS, firstWordMS: shown,
    voice: input === 'voice' ? { keyUpMS: rel(first('shortcutReleased', 'manualStop')), transcribedMS: rel(first('transcriptionCompleted')) } : null,
    prep: runtime === 'harness' ? { startMS: runStart, durationMS: count(turn.preparationMS),
      captureStartMS: rel(first('sceneCaptureStarted')), captureMS: count(details(first('sceneCaptureEnded')).durationMS),
      imageEncodeMS: count(turn.imageEncodeMS), encodedImageBytes: count(turn.encodedImageBytes),
      requestBuildMS: count(turn.requestBuildMS) } : null,
    calls, commands, steers: place.steers.map(steer => {
      const bySub = steer.submissionID ? steerOutcomes.get(steer.submissionID) ?? null : null;
      return { id: steer.id,
        atMS: steer.at !== null && t0 !== null && steer.at >= t0 ? steer.at - t0 : null,
        outcome: bySub };
    }),
    answer: shown === null ? null : { shownMS: shown }, actions, speech,
    tokens: tokensOf(turn.tokens) ?? sumTokens(calls.map(call => call.tokens)),
    images: count(obj(turn.input).images),
    evidence: {
      expected: [...expected.map(expectation => expectation.event), ...missing.filter(event => !expected.some(e => e.event === event))],
      missing: missing.map(event => ({ event, cause: causeOf(event.split(' ')[0]) })),
    },
  };
  const events: TurnEventRow[] = rows.filter(row => !NOISE.has(String(row.event))).map(row => ({
    sequence: sequenceOf(row), event: String(row.event), atMS: rel(row),
    outcome: token(details(row).outcome),
  }));
  return { turn: { ...record, events } };
}

const RUN_EVENTS = ['runStarted', 'codexSubmitted', 'turnSummary', 'harnessModelCall'];
const RUN_ENDS = ['runCompleted', 'runEnded', 'turnSummary'];

/** Questions accepted during another turn's open run, which became steers of that run. */
function foldSteers(groups: [string, Row[]][]) {
  const windows = groups.flatMap(([id, rows]) => {
    const start = elapsed(rows.find(row => row.event === 'runStarted'));
    const end = elapsed(rows.findLast(row => RUN_ENDS.includes(String(row.event))));
    return start === null ? [] : [{ id, start, end: end ?? Infinity }];
  });
  const folded = new Set<string>();
  const byHost = new Map<string, { id: string; submissionID: string | null; at: number | null }[]>();
  for (const [id, rows] of groups) {
    if (rows.some(row => RUN_EVENTS.includes(String(row.event)))) continue;
    const acceptedRow = rows.find(row => row.event === 'submissionAccepted');
    const accepted = elapsed(acceptedRow);
    if (accepted === null) continue;
    const host = windows.find(window => window.id !== id && window.start <= accepted && accepted <= window.end);
    if (!host) continue;
    folded.add(id);
    byHost.set(host.id, [...byHost.get(host.id) ?? [], { id, submissionID: uuid(context(acceptedRow).submissionID), at: accepted }]);
  }
  return { folded, byHost };
}

export interface Projection {
  turns: TurnDetail[];
  unsent: UnsentInteraction[];
}

/** Every turn in the journal, newest first. */
export function projectTurns(journal: Journal, now = Date.now()): Projection {
  const turns: TurnDetail[] = [], unsent: UnsentInteraction[] = [];
  for (const launch of journal.launches) {
    const { source, reason } = launchSource(launch);
    const current = journal.status.launchID === launch.id;
    const recordedBuild = launchBuild(launch);
    const groups = [...groupInteractions(launch)]
      .sort((a, b) => (sequenceOf(a[1][0]) ?? 0) - (sequenceOf(b[1][0]) ?? 0));
    const lastAt = launch.lastAt ? Date.parse(launch.lastAt) : 0;
    const steersOf = foldSteers(groups);
    groups.forEach(([id, rows], index) => {
      if (steersOf.folded.has(id)) return;
      const previous = groups[index - 1]?.[1], next = groups[index + 1]?.[1];
      const begin = sequenceOf(rows[0]) ?? 0;
      const selected = launch.rows.findLast(row => (sequenceOf(row) ?? Infinity) < begin &&
        (row.event === 'harnessRuntimeSelected' || row.event === 'codexRuntimeSelected'));
      const projected = projectTurn(id, rows, {
        launch, runtime: !selected ? null : selected.event === 'harnessRuntimeSelected' ? 'harness' : 'codex', source, sourceReason: reason, build: recordedBuild ?? (current ? journal.status.buildID : null),
        lo: (previous ? sequenceOf(previous.at(-1)!) : null) ?? (launch.firstSequence ?? 1) - 1,
        hi: (next ? sequenceOf(next[0]) : null) ?? (launch.lastSequence ?? 0) + 1,
        firstInLaunch: index === 0, lastInLaunch: index === groups.length - 1,
        launchSilent: now - lastAt > RUNNING_WINDOW_MS,
        writerDrops: current && (journal.status.health.droppedRecords ?? 0) > 0,
        steers: steersOf.byHost.get(id) ?? [], now,
      });
      if (projected && 'turn' in projected) turns.push(projected.turn);
      else if (projected) unsent.push(projected.unsent);
    });
  }
  const newest = (a: { at: string | null }, b: { at: string | null }) => (b.at ?? '').localeCompare(a.at ?? '');
  return { turns: turns.sort(newest), unsent: unsent.sort(newest) };
}

/** The list view drops the raw events; the turn page keeps them. */
export const summaryOf = ({ events: _events, ...record }: TurnDetail): TurnRecord => record;
