/** Bounded, metadata-only readers for existing Oko diagnostics.
 *
 * A source tool's "completed" status is deliberately NOT a task success.
 * Independent fixture postconditions are only available in P3 archives.
 */
import { constants } from 'node:fs';
import { lstat, open, readdir, realpath } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join, resolve, sep } from 'node:path';
import { promisify } from 'node:util';
import { execFile } from 'node:child_process';
import type {
  CaptureHealth, CohortMetrics, Coverage, Outcome, Overview,
  TraceDetail, TraceEvent, TraceListItem, TraceStage, TraceTool,
} from '../src/types.ts';
import { toolBoundary } from './tool-events.ts';
import { harnessRuns } from './harness.ts';
import { observeInteraction } from './observability.ts';
import { deriveLifecycle } from './lifecycle.ts';

const execFileAsync = promisify(execFile);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const EVENT = /^[A-Za-z][A-Za-z0-9_]{0,65}$/;
const SAFE_TOKEN = /^[A-Za-z0-9_.:-]{1,80}$/;
const MAX_JSON_BYTES = 2_000_000;
const MAX_LIVE_ROWS = 18000;
const MAX_LIVE_FILES = 5;
const MAX_ITEMS = 90;
// Sound playback and layout observations can produce hundreds of records per
// turn. They previously consumed the per-interaction limit before the agent's
// tool results or terminal event appeared, leaving active work invisible.
const LIVE_NOISE = new Set([
  'playbackBuffered', 'playbackBufferDrained', 'audioSent',
  'conversationLayout', 'uiState',
]);
const LIVE_RETAINED_PER_INTERACTION = 750;

type RecordLike = Record<string, unknown>;
const obj = (value: unknown): RecordLike =>
  value && typeof value === 'object' && !Array.isArray(value) ? value as RecordLike : {};
const str = (value: unknown): string | null => typeof value === 'string' ? value : null;
const safeToken = (value: unknown): string | null => {
  const result = str(value);
  return result && SAFE_TOKEN.test(result) ? result : null;
};
const uuid = (value: unknown): string | null => {
  const result = str(value);
  return result && UUID.test(result) ? result.toLowerCase() : null;
};
const count = (value: unknown): number | null => Number.isSafeInteger(value) && (value as number) >= 0
  ? value as number : null;
const measured = (value: unknown): number | null => typeof value === 'number' &&
  Number.isFinite(value) && value >= 0 && value <= 3_600_000 ? value : null;

export interface ViewerPaths {
  evidence: string;
  app: string;
  backend: string;
  timelineScript: string;
}

export function defaultPaths(): ViewerPaths {
  const repo = resolve(import.meta.dirname, '../../..');
  return {
    evidence: resolve(process.env.P4_EVIDENCE_ROOT || join(homedir(), '.local-system/scratch/2026-11-04/p3-final')),
    app: resolve(process.env.P4_APP_DIAGNOSTICS || join(homedir(), 'Library/Application Support/MacVoiceCompanion/Diagnostics')),
    backend: resolve(process.env.P4_BACKEND_DIAGNOSTICS || join(homedir(), 'Library/Application Support/CompanionComputerUse/upstream-native/diagnostics')),
    timelineScript: join(repo, 'scripts/computer-use-timeline.py'),
  };
}

/** Enforce path containment even if an archive subdirectory is later replaced by a symlink. */
async function boundedRead(root: string, segments: string[], max = MAX_JSON_BYTES): Promise<string> {
  if (segments.some(segment => !/^[\w.\-]+$/.test(segment) || segment === '.' || segment === '..')) {
    throw new Error('Invalid data path segment');
  }
  const base = await realpath(root);
  let current = base;
  for (const parentComponent of segments.slice(0, -1)) {
    current = join(current, parentComponent);
    const component = await lstat(current);
    if (!component.isDirectory() || component.isSymbolicLink()) {
      throw new Error('Evidence path contains a non-directory or symbolic link');
    }
  }
  const file = resolve(base, ...segments);
  const parent = await realpath(dirname(file));
  if (parent !== base && !parent.startsWith(base + sep)) throw new Error('Evidence path escaped configured root');
  const info = await lstat(file);
  if (!info.isFile() || info.isSymbolicLink() || info.size > max) {
    throw new Error('Evidence file not a bounded regular file');
  }
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const actual = await handle.stat();
    if (actual.size > max || !actual.isFile()) throw new Error('Evidence changed during inspection');
    return await handle.readFile({ encoding: 'utf8' });
  } finally { await handle.close(); }
}

/** Read only recent complete JSONL rows; a growing capture must remain inspectable. */
async function boundedJSONLTail(root: string, segments: string[], max = 3_000_000): Promise<string> {
  if (segments.some(segment => !/^[A-Za-z0-9_.-]+$/.test(segment) || segment === '.' || segment === '..')) {
    throw new Error('Invalid data path segment');
  }
  const base = await realpath(root);
  let current = base;
  for (const component of segments.slice(0, -1)) {
    current = join(current, component);
    const info = await lstat(current);
    if (!info.isDirectory() || info.isSymbolicLink()) throw new Error('Invalid capture directory');
  }
  const file = resolve(base, ...segments);
  const parent = await realpath(dirname(file));
  if (parent !== base && !parent.startsWith(base + sep)) throw new Error('Capture escaped private root');
  const info = await lstat(file);
  if (!info.isFile() || info.isSymbolicLink() || info.size > 64 * 1024 * 1024) {
    throw new Error('Invalid or excessive capture file');
  }
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const actual = await handle.stat();
    if (!actual.isFile() || actual.size > 64 * 1024 * 1024) throw new Error('Capture changed during inspection');
    const size = Math.min(max, actual.size);
    const offset = Math.max(0, actual.size - size);
    const buffer = Buffer.alloc(size);
    let read = 0;
    while (read < size) {
      const next = await handle.read(buffer, read, size - read, offset + read);
      if (next.bytesRead === 0) break;
      read += next.bytesRead;
    }
    const result = buffer.subarray(0, read).toString('utf8');
    // Do not parse the partial JSON row at the beginning of a tail window.
    return offset > 0 ? result.slice(result.indexOf('\n') + 1) : result;
  } finally { await handle.close(); }
}

async function jsonFile(root: string, ...parts: string[]): Promise<RecordLike> {
  return obj(JSON.parse(await boundedRead(root, parts)));
}

async function optionalJson(root: string, ...parts: string[]): Promise<RecordLike | null> {
  try { return await jsonFile(root, ...parts); } catch { return null; }
}

function titleOf(scenario: string): string {
  const titles: Record<string, string> = {
    'click-a': 'Click window A', 'click-b': 'Click window B',
    'set-a': 'Set text · A', 'set-b': 'Set text · B',
    'set-a-unicode': 'Unicode text · A', 'set-b-unicode': 'Unicode text · B',
    'click-both': 'Click both windows', 'set-both': 'Edit both windows',
    'edit-a-then-click-b': 'Edit A → Click B', 'edit-b-then-click-a': 'Edit B → Click A',
    'click-a-then-edit-b': 'Click A → Edit B', 'select-a-substring': 'Select text substring',
    'screenshot-a': 'Capture screenshot · A', 'read-both': 'Read both windows',
  };
  return titles[scenario] || scenario.replaceAll('-', ' ').replace(/^./, s => s.toUpperCase());
}

export function verifiedFixture(result: RecordLike, audit: RecordLike | null): boolean {
  const expected = obj(result.expected), observed = obj(result.observed);
  if (!Object.keys(expected).length) return false;
  if (!Object.entries(expected).every(([key, value]) =>
    (typeof value === 'string' || typeof value === 'number') && observed[key] === value)) return false;
  if (result.verdict === 'passed') return true;
  return result.verdict === 'screenshot_receipt_missing' &&
    audit?.verdict === 'passed_after_audit' && audit.originalVerdict === result.verdict &&
    audit.interactionID === result.interactionID && audit.evidenceCaptureComplete === true;
}

interface ArchiveEntry {
  trace: TraceListItem;
  folder: string[];
  result: RecordLike;
  timeline: RecordLike;
  audit: RecordLike | null;
}

async function loadArchive(paths: ViewerPaths): Promise<{
  entries: ArchiveEntry[]; summary: Overview['summary']; cohorts: CohortMetrics[]; warnings: string[];
}> {
  const entries: ArchiveEntry[] = [];
  const cohorts: CohortMetrics[] = [];
  const warnings: string[] = [];
  const score = await optionalJson(paths.evidence, 'P3_FINAL_SCORECARD.json');
  const summary = score ? {
    attempted: count(score.attemptedTaskTrials) ?? 0,
    passed: count(score.verifiedTaskPasses) ?? 0,
    complete: count(score.completeTaskTraces) ?? 0,
    nativeCompleted: count(score.nativeCompletedOperations) ?? 0,
    nativeFailed: count(score.nativeFailedOperations) ?? 0,
  } : null;
  for (const row of Array.isArray(score?.cohorts) ? score.cohorts : []) {
    const item = obj(row);
    const name = item.name === 'signed-fixed-12' ? 'Repeatability baseline' :
      item.name === 'distinct-12' ? 'Distinct workflows' : null;
    if (!name) continue;
    cohorts.push({ name, attempted: count(item.attempted) ?? 0,
      passed: count(item.passed) ?? 0, complete: count(item.tracesComplete) ?? 0,
      p50: measured(item.p50Seconds) ?? 0, p95: measured(item.p95Seconds) ?? 0,
      latencyEndpoint: item.timing === 'send-to-fixture-effect' ? 'Send → fixture effect' : 'Send → app terminal' });
  }
  for (const [folder, source, prefix] of [
    ['signed-fixed-12', 'repeatability', 'repeat'],
    ['distinct-12', 'workflows', 'workflow'],
  ] as const) {
    for (let n = 1; n <= 12; n++) {
      const trial = `trial-${String(n).padStart(3, '0')}`;
      const [result, timeline, audit] = await Promise.all([
        optionalJson(paths.evidence, folder, trial, 'result.json'),
        optionalJson(paths.evidence, folder, trial, 'timeline.json'),
        optionalJson(paths.evidence, folder, trial, 'screenshot-audit.json'),
      ]);
      if (!result || !timeline) continue;
      const interactionId = uuid(result.interactionID);
      if (!interactionId || uuid(timeline.interactionID) !== interactionId) continue;
      const verified = verifiedFixture(result, audit);
      const complete = obj(result.diagnostics).complete === true && timeline.incomplete === false;
      const scenario = safeToken(result.scenario) || 'unknown';
      const duration = measured(source === 'repeatability' ? result.elapsedToFixtureSeconds : result.elapsedToTerminalSeconds);
      const stamp = str(obj(timeline.appCapture).generatedAt);
      entries.push({
        folder: [folder, trial], result, timeline, audit,
        trace: {
          id: `${prefix}-${n}`, interactionId, title: titleOf(scenario), source,
          outcome: verified ? 'verified' : result.verdict === 'passed' ? 'unverified' : 'failed',
          coverage: complete ? 'complete' : 'incomplete',
          durationMs: duration === null ? null : duration * 1000,
          durationKind: source === 'repeatability' ? 'fixture effect' : 'app terminal',
          timestamp: stamp && !Number.isNaN(Date.parse(stamp)) ? stamp : null,
          toolCount: Array.isArray(timeline.tools) ? timeline.tools.length : 0,
          summary: verified ? 'Independent fixture postcondition verified.' : 'Task result requires review.',
        },
      });
    }
  }
  const recovered = await optionalJson(paths.evidence, 'signed-active-stop-001', 'fresh-result.json');
  const recoveredTimeline = await optionalJson(paths.evidence, 'signed-active-stop-001', 'timeline.json');
  if (recovered && recoveredTimeline) {
    const interactionId = uuid(recovered.freshInteractionID);
    if (interactionId) {
      const complete = recoveredTimeline.incomplete === false && obj(recovered.diagnostics).complete === true;
      entries.push({
        folder: ['signed-active-stop-001'], result: recovered, timeline: recoveredTimeline, audit: null,
        trace: { id: 'recovery-active-stop', interactionId,
          title: 'Stop → same-chat recovery', source: 'recovery',
          outcome: recovered.effectVerified === true ? 'verified' : 'unknown',
          coverage: complete ? 'complete' : 'incomplete',
          durationMs: measured(recovered.elapsedToFixtureSeconds) === null ? null : (recovered.elapsedToFixtureSeconds as number) * 1000,
          durationKind: 'fixture effect', timestamp: str(obj(recoveredTimeline.appCapture).generatedAt),
          toolCount: Array.isArray(recoveredTimeline.tools) ? recoveredTimeline.tools.length : 0,
          summary: 'The requested action was observed after Stop, but retrospective capture is incomplete.',
        },
      });
    }
  }
  if (!summary) warnings.push('P3 scorecard not available at configured archive root.');
  return { entries, summary, cohorts, warnings };
}

interface LiveEntry { trace: TraceListItem; events: RecordLike[]; }

/** This is an *observed phase*, never a diagnosis of what Codex is thinking. */
export function liveActivity(events: RecordLike[]): NonNullable<TraceDetail['liveActivity']> {
  const rows = [...events].sort((a, b) => (count(a.sequence) ?? 0) - (count(b.sequence) ?? 0));
  const startRow = rows.find(e => e.event === 'interactionStarted' || e.event === 'submissionAccepted') || rows[0];
  // Later idle/interrupted phase notifications may reuse a completed run ID.
  const completedRow = [...rows].reverse().find(e => e.event === 'interactionCompleted' || e.event === 'runCompleted');
  const failedRow = [...rows].reverse().find(e => e.event === 'runFailed' || e.event === 'preparationFailed');
  const latestRunEvent = [...rows].reverse().find(row => ['runStarted','harnessModelCall','turnSummary'].includes(String(row.event)));
  const lastDetails = obj(latestRunEvent?.details);
  const outcome = lastDetails.outcome;
  const harnessOutcome = latestRunEvent?.event === 'turnSummary' && obj(lastDetails.turn).harness &&
    (outcome === 'completed' || outcome === 'failed' || outcome === 'cancelled') ? outcome : null;
  const lastRow = completedRow || failedRow || (harnessOutcome ? latestRunEvent : rows[rows.length - 1]);
  const times = (r: RecordLike | undefined) => {
    const value = str(r?.timestamp);
    return value && Number.isFinite(Date.parse(value)) ? value : null;
  };
  const startedAt = times(startRow);
  const lastEventAt = times(lastRow);
  const acknowledgedAt = times(rows.find(e => e.event === 'turnAcknowledged') ||
    rows.find(e => e.event === 'inputDispatched'));
  const firstModelSignalAt = times(rows.find(e => e.event === 'firstReasoningEvent' ||
    e.event === 'codexFirstToken' || e.event === 'firstToolActivity'));
  const gap = acknowledgedAt && firstModelSignalAt ?
    Date.parse(firstModelSignalAt) - Date.parse(acknowledgedAt) : NaN;
  const names = new Set(rows.map(e => e.event));
  const terminal = harnessOutcome !== null || names.has('runCompleted') || names.has('interactionCompleted') ||
    names.has('runFailed') || names.has('preparationFailed') ||
    rows.some(e => e.event === 'agentPhase' && obj(e.details).phase === 'interrupted');
  const tools = new Map<string, { state: NonNullable<ReturnType<typeof toolBoundary>>; startedAt: string | null }>();
  for (const event of rows) {
    const id = uuid(obj(event.context).toolCallID);
    if (!id) continue;
    const state = toolBoundary(event.event, obj(event.details).outcome);
    if (state === 'started' && tools.has(id)) continue;
    if (state) tools.set(id, { state, startedAt: tools.get(id)?.startedAt ?? (state === 'started' ? times(event) : null) });
  }
  const pending = [...tools].reverse().find(([, value]) => value.state === 'started');
  const completedTools = [...tools.values()].filter(v => v.state === 'completed').length;
  const failedTools = [...tools.values()].filter(v => v.state === 'failed').length;
  const interrupted = !completedRow && !failedRow &&
    rows.some(e => e.event === 'agentPhase' && obj(e.details).phase === 'interrupted');
  const failed = names.has('runFailed') || names.has('preparationFailed');
  let phase: string;
  let explanation: string;
  const isHarness = rows.some(row => String(row.event).startsWith('harness') || obj(obj(row.details).codex).model === 'oko-harness');
  if (harnessOutcome) {
    phase = {completed:'Agent completed',failed:'Request failed',cancelled:'Stopped'}[harnessOutcome];
    explanation = 'The harness recorded a ' + harnessOutcome + ' turn.';
  } else if (completedRow) {
    phase = 'Agent completed'; explanation = 'Oko emitted a completed run; individual tool failures may have occurred earlier.';
  } else if (interrupted) {
    phase = 'Stopped'; explanation = 'Oko recorded an interrupted agent run.';
  } else if (failed) {
    phase = 'Request failed'; explanation = 'Oko recorded a failed run; inspect the last tool and event.';
  } else if (terminal) {
    phase = 'Agent completed'; explanation = 'Oko emitted a terminal event; individual tool failures may have occurred earlier.';
  } else if (pending) {
    phase = isHarness ? 'Harness command in progress' : 'Computer Use call in progress';
    explanation = isHarness ? 'Oko observed a command or its access request. Its terminal outcome is still unavailable.' :
      'Oko dispatched a tool call and has not yet recorded its completion or failure.';
  } else if (names.has('turnAcknowledged') || names.has('codexWorking') || names.has('firstReasoningEvent')) {
    phase = isHarness ? 'Oko harness working' : 'Codex working';
    explanation = 'The agent acknowledged the turn. The retained records show no pending local tool call.';
  } else if (names.has('submissionAccepted') || names.has('codexSubmitted')) {
    phase = 'Submission accepted'; explanation = 'The request was accepted; waiting for more agent lifecycle evidence.';
  } else {
    phase = 'State not established'; explanation = 'The retained records do not establish a current execution phase.';
  }
  if (!terminal && lastEventAt && Date.now() - Date.parse(lastEventAt) > 120_000) {
    phase = 'Last observed state is stale';
    explanation = 'No recent lifecycle event was recorded. This does not establish that Codex is stuck or running.';
  }
  return { phase, explanation, harnessOutcome, startedAt, lastEventAt, latestEvent: safeToken(lastRow?.event),
    activeToolId: !terminal ? pending?.[0] || null : null,
    activeToolStartedAt: !terminal ? pending?.[1].startedAt || null : null,
    toolCalls: tools.size, completedTools, failedTools, terminal,
    acknowledgedAt, firstModelSignalAt,
    modelSignalGapMs: Number.isFinite(gap) && gap >= 0 ? gap : null,
    source: 'Oko app journal' };
}

async function loadLive(paths: ViewerPaths): Promise<LiveEntry[]> {
  let names: string[] = [];
  try {
    names = (await readdir(paths.app)).filter(name => /^events-[A-Fa-f0-9-]{36}-\d{5}\.jsonl$/.test(name));
  } catch { return []; }
  const recent: { name: string; mtime: number }[] = [];
  for (const name of names) {
    try {
      const info = await lstat(join(paths.app, name));
      if (info.isFile() && !info.isSymbolicLink() && info.size <= 3_000_000)
        recent.push({ name, mtime: info.mtimeMs });
    } catch { /* source may rotate while reading */ }
  }
  recent.sort((a, b) => b.mtime - a.mtime);
  const byId = new Map<string, RecordLike[]>();
  let readRows = 0;
  for (const file of recent.slice(0, MAX_LIVE_FILES)) {
    let content: string;
    try { content = await boundedRead(paths.app, [file.name], 3_000_000); }
    catch { continue; }
    for (const line of content.split('\n')) {
      if (++readRows > MAX_LIVE_ROWS) break;
      if (!line.trim() || line.length > 16_000) continue;
      let event: RecordLike;
      try { event = obj(JSON.parse(line)); } catch { continue; }
      const id = uuid(obj(event.context).interactionID);
      if (!id || !safeToken(event.event) || LIVE_NOISE.has(String(event.event))) continue;
      const rows = byId.get(id) || [];
      rows.push(event);
      if (rows.length > LIVE_RETAINED_PER_INTERACTION) rows.shift();
      byId.set(id, rows);
    }
    if (readRows > MAX_LIVE_ROWS) break;
  }
  return [...byId].map(([id, events]): LiveEntry => {
    events.sort((a, b) => (count(a.sequence) ?? 0) - (count(b.sequence) ?? 0));
    const activity = liveActivity(events);
    const names = new Set(events.map(row => row.event));
    const phaseInterrupted = events.some(row => row.event === 'agentPhase' && obj(row.details).phase === 'interrupted');
    // A rotated journal may omit an older terminal event; a historical
    // interaction lacking completion is not evidence of a currently running job.
    const newestEventTime = Math.max(0, ...events.map(event => {
      const date = str(event.timestamp);
      const value = date ? Date.parse(date) : NaN;
      return Number.isFinite(value) ? value : 0;
    }));
    const ageMs = Date.now() - newestEventTime;
    const recentlyObserved = newestEventTime > 0 && ageMs >= -60_000 && ageMs < 120_000;
    const outcome: Outcome = activity.harnessOutcome === 'failed' ? 'failed' :
      activity.harnessOutcome === 'cancelled' ? 'interrupted' :
      activity.harnessOutcome === 'completed' || names.has('runCompleted') || names.has('interactionCompleted') ? 'unverified' :
      names.has('preparationFailed') || names.has('runFailed') ? 'failed' :
      phaseInterrupted ? 'interrupted' :
      recentlyObserved && !names.has('runEnded') ? 'running' : 'unknown';
    const stamp = activity.startedAt;
    const hasCUA = events.some(e => String(e.event).startsWith('computerUse') || String(e.event).startsWith('tool'));
    const title = outcome === 'interrupted' ? 'Interrupted interaction' :
      hasCUA ? 'Computer Use interaction' : events.some(row => row.event === 'harnessModelCall' || obj(obj(row.details).turn).harness) ?
        'Oko harness interaction' : 'Oko interaction';
    return {
      events,
      trace: {
        id: `live-${id}`, interactionId: id, title, source: 'live',
        outcome, coverage: 'missing', durationMs: null, durationKind: 'unknown',
        timestamp: stamp && !Number.isNaN(Date.parse(stamp)) ? stamp : null,
        toolCount: activity.toolCalls,
        summary: activity.harnessOutcome ? activity.explanation :
          outcome === 'unverified' ? 'Oko run completed; desktop effect is not independently verified.' :
          phaseInterrupted ? 'The app recorded an interruption.' :
          outcome === 'unknown' ? 'No terminal event in retained records; current execution state is unknown.' :
          activity.explanation,
      },
    };
  }).sort((a, b) => (b.trace.timestamp || '').localeCompare(a.trace.timestamp || '')).slice(0, MAX_ITEMS);
}

function eventProjection(event: unknown, source: TraceEvent['source']): TraceEvent | null {
  const row = obj(event);
  const name = str(row.event);
  if (!name || !EVENT.test(name)) return null;
  const details = obj(row.details);
  const origin = obj(row.failureOrigin);
  const kind = Object.getOwnPropertyDescriptor(origin, 'kind')?.value;
  const stage = Object.getOwnPropertyDescriptor(origin, 'stage')?.value;
  const validOrigins: Record<string, readonly string[]> = {
    source_syntax: ['transform', 'compile'],
    repl_transform: ['transform', 'compile'],
    js_exception: ['execute'],
    js_rejection: ['settle'],
    facade_validation: ['facade'],
    native_refusal: ['native'],
    native_uncertain: ['native'],
    deadline: ['execute', 'worker'],
    worker_failure: ['worker'],
    unclassified: ['unknown'],
  };
  const failureOrigin = source === 'CUA' && typeof kind === 'string' &&
    typeof stage === 'string' && Object.hasOwn(validOrigins, kind) &&
    validOrigins[kind]?.includes(stage) ? { kind, stage } : null;
  return { name, source,
    durationMs: measured(details.durationMS) ?? measured(row.elapsedMs) ?? null,
    outcome: safeToken(row.outcome) || safeToken(details.outcome),
    phase: safeToken(details.phase),
    failureOrigin,
  };
}

export function normalizeDetail(trace: TraceListItem, raw: RecordLike, independentEffect: boolean,
                                provenance: string): TraceDetail {
  const app = (Array.isArray(raw.interactionEvents) ? raw.interactionEvents : [])
    .map(e => eventProjection(e, 'Oko')).filter((v): v is TraceEvent => !!v);
  const rawTools = Array.isArray(raw.tools) ? raw.tools : [];
  const tools: TraceTool[] = rawTools.slice(0, 64).map((rawTool, i) => {
    const item = obj(rawTool), diagnosis = obj(item.diagnosis), coverage = obj(item.coverage);
    const appEvents = (Array.isArray(item.appEvents) ? item.appEvents : [])
      .map(e => eventProjection(e, 'Oko')).filter((e): e is TraceEvent => !!e);
    const backendEvents = (Array.isArray(item.backendEvents) ? item.backendEvents : [])
      .map(e => eventProjection(e, 'CUA')).filter((e): e is TraceEvent => !!e);
    return { id: uuid(item.toolCallID) || `unidentified-${i + 1}`,
      verdict: safeToken(diagnosis.verdict) || 'not_classified',
      category: safeToken(diagnosis.category) || 'unknown',
      explanation: diagnosis.verdict === 'app_tool_failed' ?
        'Oko recorded a failed tool call. Its app journal does not establish the underlying native failure cause.' :
        diagnosis.verdict === 'app_tool_in_progress' ?
          'A tool was dispatched, but its completion or failure has not been observed in retained app records.' :
          diagnosis.verdict === 'app_tool_completed_unverified' || diagnosis.verdict === 'operation_completed_unverified' ?
            'A tool completion was recorded. This alone does not establish that the requested desktop effect occurred.' :
            'Inspect source events and independent task evidence before drawing a conclusion.',
      appObserved: coverage.appObserved === true, backendObserved: coverage.backendObserved === true,
      events: [...appEvents, ...backendEvents].slice(0, 160),
    };
  });
  const backend = tools.flatMap(t => t.events.filter(e => e.source === 'CUA'));
  const stages: TraceStage[] = [
    { id: 'input', label: 'Input & queue', source: 'Oko',
      events: app.filter(e => /^(interaction|submission|queue|recording|transcript|input)/i.test(e.name)), observed: true },
    { id: 'codex', label: 'Agent runtime', source: 'Oko',
      events: app.filter(e => /^(codex|agent|run|rpc|context|preparation|harness|turnSummary)/i.test(e.name)), observed: true },
    { id: 'cua', label: 'Computer Use bridge', source: 'Oko + CUA',
      events: [...app.filter(e => /^(tool|computerUse)/i.test(e.name)),
        ...backend.filter(e => !e.name.startsWith('native'))], observed: true },
    { id: 'native', label: 'Native driver', source: 'CUA',
      events: backend.filter(e => e.name.startsWith('native')), observed: true },
    { id: 'effect', label: 'Desktop effect', source: independentEffect ? 'Fixture oracle' : 'Not independently observed',
      events: [], observed: independentEffect },
  ];
  for (const stage of stages) stage.observed = stage.id === 'effect' ? independentEffect : stage.events.length > 0;
  const rawReasons = Array.isArray(raw.incompleteReasons) ? raw.incompleteReasons : [];
  const reasons = rawReasons.map(safeToken).filter((s): s is string => !!s).slice(0, 16);
  const appCapture = obj(raw.appCapture);
  const evidence = [
    { label: 'Interaction ID', value: trace.interactionId },
    { label: 'Provenance', value: provenance },
    { label: 'App launch', value: uuid(appCapture.launchID) || 'Unavailable' },
    { label: 'App build', value: uuid(appCapture.imageUUID) || 'Unavailable' },
    { label: 'Trace projection', value: safeToken(raw.evaluationProjection) || 'Unverified' },
    { label: 'Desktop verification', value: independentEffect ? 'Independent fixture oracle' : 'Not independently established' },
  ];
  const interpretation = independentEffect
    ? trace.coverage === 'complete'
      ? 'The fixture independently confirmed this task. The joined app/backend trace is complete for the saved snapshot.'
      : 'The requested desktop effect was independently confirmed, but the trace is not completely certifiable.'
    : trace.outcome === 'unverified'
      ? 'Oko reported completion. No independent desktop-effect oracle is available for this interaction.'
      : trace.outcome === 'interrupted' ? 'Oko recorded interruption. Review cleanup and dispatch events before inferring a native effect.'
      : 'Available records do not independently establish a successful desktop effect.';
  return { trace, interpretation, stages, tools, reasons, evidence, independentEffect,
    clockNote: 'Durations are process-local observations. Bars are not synchronized across process clocks and must not be summed.' };
}

export async function captureHealth(paths: ViewerPaths): Promise<CaptureHealth> {
  const status = await optionalJson(paths.app, 'status.json');
  const health = obj(status?.health);
  const names = [
    ['Dropped records', 'droppedRecords'], ['Encoding failures', 'encodingFailures'],
    ['Write failures', 'writeFailures'], ['Rotation failures', 'rotationFailures'],
    ['Omitted records', 'omissions'], ['Dropped content bytes', 'droppedContentBytes'],
  ] as const;
  let backendStatus = 'Unavailable';
  try {
    const dirs = (await readdir(paths.backend, { withFileTypes: true })).filter(d => d.isDirectory());
    backendStatus = dirs.length ? `${dirs.length} recorded run director${dirs.length === 1 ? 'y' : 'ies'}; health not independently certified here`
      : 'No backend run directories';
  } catch { /* absent is explicitly reported */ }
  return {
    available: !!status,
    launchId: uuid(status?.launchID), buildId: uuid(obj(status?.build).imageUUID) || uuid(status?.imageUUID),
    lastUpdated: str(status?.generatedAt), stale: typeof status?.stale === 'boolean' ? status.stale : null,
    counters: names.map(([label, key]) => ({ label, value: count(health[key]) })),
    backendStatus,
    note: 'Capture counters do not certify individual archived traces. Each trace retains its own completeness classification.',
  };
}

export async function overview(paths: ViewerPaths = defaultPaths()): Promise<Overview> {
  const [archived, live, health] = await Promise.all([loadArchive(paths), loadLive(paths), captureHealth(paths)]);
  return {
    generatedAt: new Date().toISOString(),
    traces: [...live.map(x => x.trace), ...archived.entries.map(x => x.trace)],
    cohorts: archived.cohorts, summary: archived.summary, health,
    warnings: archived.warnings,
  };
}

async function liveTrace(paths: ViewerPaths, interactionId: string): Promise<RecordLike> {
  let backendRun: string | null = null;
  try {
    const dirs = (await readdir(paths.backend, { withFileTypes: true }))
      .filter(d => d.isDirectory() && UUID.test(d.name)).slice(0, 16);
    for (const dir of dirs) {
      let journal: string;
      try { journal = await boundedRead(paths.backend, [dir.name, 'events.jsonl'], 3_000_000); }
      catch { continue; }
      if (journal.includes(interactionId)) { backendRun = dir.name; break; }
    }
  } catch { /* backend source unavailable */ }
  const args = ['--interaction', interactionId, '--app-root', paths.app,
    '--backend-directory', paths.backend, '--evaluation-view'];
  if (backendRun) args.push('--backend-run', backendRun);
  try {
    const { stdout } = await execFileAsync('/usr/bin/python3', [paths.timelineScript, ...args], {
      timeout: 12_000, maxBuffer: 1_000_000, windowsHide: true,
    });
    return obj(JSON.parse(stdout));
  } catch {
    return { incomplete: true, incompleteReasons: ['live_reader_unavailable'], tools: [], interactionEvents: [] };
  }
}

/** App-journal projection works even without a matching backend journal. */
export function liveDetail(entry: LiveEntry): TraceDetail {
  const activity = liveActivity(entry.events);
  const grouped = new Map<string, RecordLike[]>();
  for (const row of entry.events) {
    const id = uuid(obj(row.context).toolCallID);
    if (!id) continue;
    const records = grouped.get(id) || [];
    records.push(row);
    grouped.set(id, records);
  }
  const tools = [...grouped].map(([toolCallID, appEvents]) => {
    const terminal = appEvents.map(row => toolBoundary(row.event, obj(row.details).outcome))
      .filter(state => state && state !== 'started').at(-1);
    const verdict = terminal === 'completed' ? 'app_tool_completed_unverified' :
      terminal ? 'app_tool_' + terminal : 'app_tool_in_progress';
    return { toolCallID, diagnosis: { verdict, category: 'app_only' },
      coverage: { appObserved: true, backendObserved: false }, appEvents, backendEvents: [] };
  });
  const start = activity.startedAt ? Date.parse(activity.startedAt) : NaN;
  const observability = observeInteraction(entry.events);
  const lifecycle = deriveLifecycle(entry.events);
  const terminalEvent = [...entry.events].reverse().find(row => row.event === 'runCompleted' ||
    row.event === 'runFailed' || row.event === 'interactionCompleted' || (activity.harnessOutcome && row.event === 'turnSummary'));
  const end = activity.terminal ? Date.parse(str(terminalEvent?.timestamp) || activity.lastEventAt || '') : Date.now();
  const interimElapsed = !activity.terminal && Number.isFinite(start) && Number.isFinite(end) && end >= start
    ? Math.min(end - start, 24 * 60 * 60_000) : null;
  const elapsed = lifecycle.totalMs ?? observability.totalMs ?? interimElapsed;
  const runs = harnessRuns(entry.events);
  const needsBackend = tools.some(tool => !tool.appEvents.some(event => String(event.event).startsWith('harness')));
  const trace: TraceListItem = { ...entry.trace,
    coverage: needsBackend ? 'incomplete' : 'missing', durationMs: elapsed,
    durationKind: elapsed === null ? 'unknown' : lifecycle.totalMs !== null ? 'app lifecycle' :
      observability.totalMs !== null ? 'app terminal' : 'app observed' };
  const raw = { interactionEvents: entry.events, tools,
    incompleteReasons: [needsBackend ? 'live_backend_not_certified' : 'live_app_only'],
    appCapture: { launchID: entry.events.map(row => uuid(obj(row.context).launchID)).find(Boolean) || null },
    evaluationProjection: 'live_app_only' };
  const detail = normalizeDetail(trace, raw, false, 'Oko journal (bounded)');
  if (runs.length) detail.interpretation = 'The harness records whether the run finished. Assess answer quality against the expected answer or observed task result.';
  return { ...detail, liveActivity: activity, observability, lifecycle, harnessRuns: runs };
}

export async function traceDetail(id: string, paths: ViewerPaths = defaultPaths()): Promise<TraceDetail | null> {
  if (!/^(repeat|workflow)-([1-9]|1[0-2])$/.test(id) && id !== 'recovery-active-stop' &&
      !/^live-[0-9a-f-]{36}$/.test(id)) return null;
  if (id.startsWith('live-')) {
    const matching = (await loadLive(paths)).find(x => x.trace.id === id);
    if (!matching) return null;
    return liveDetail(matching);
  }
  const archived = await loadArchive(paths);
  const entry = archived.entries.find(x => x.trace.id === id);
  if (!entry) return null;
  const independentEffect = entry.trace.outcome === 'verified';
  const provenance = entry.folder.join('/') + '/timeline.json';
  return normalizeDetail(entry.trace, entry.timeline, independentEffect, provenance);
}

export const internal = { eventProjection, safeToken, uuid, boundedRead, boundedJSONLTail, loadArchive, loadLive };
