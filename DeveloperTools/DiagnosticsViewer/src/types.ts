import type { HarnessRun } from '../server/harness';
export type Outcome = 'verified' | 'unverified' | 'failed' | 'interrupted' | 'running' | 'unknown';
export type Coverage = 'complete' | 'incomplete' | 'missing';
export type TraceSource = 'repeatability' | 'workflows' | 'recovery' | 'live';
export type View = 'traces' | 'evaluations' | 'capture' | 'api';

export interface TraceListItem {
  id: string;
  interactionId: string;
  title: string;
  source: TraceSource;
  outcome: Outcome;
  coverage: Coverage;
  durationMs: number | null;
  durationKind: 'fixture effect' | 'app lifecycle' | 'app terminal' | 'app observed' | 'unknown';
  timestamp: string | null;
  toolCount: number;
  summary: string;
}

export interface TraceEvent {
  name: string;
  source: 'Oko' | 'CUA';
  durationMs: number | null;
  outcome: string | null;
  phase: string | null;
  failureOrigin?: { kind: string; stage: string } | null;
}

export interface TraceStage {
  id: string;
  label: string;
  source: string;
  events: TraceEvent[];
  observed: boolean;
}

export interface TraceTool {
  id: string;
  verdict: string;
  category: string;
  explanation: string;
  appObserved: boolean;
  backendObserved: boolean;
  events: TraceEvent[];
}

/** App-clock observations only. Unclassified time is not inferred model thinking. */
export interface InteractionObservability {
  totalMs: number | null;
  inputToAckMs: number | null;
  inputOrigin: 'shortcut' | 'submission' | 'unavailable';
  releaseToSubmissionMs: number | null;
  acknowledgeToFirstSignalMs: number | null;
  agentWindowMs: number | null;
  toolWallMs: number | null;
  unclassifiedAgentMs: number | null;
  tools: { id: string; startedAt: string | null; endedAt: string | null;
    durationMs: number | null; executionMs: number | null;
    outcome: 'completed' | 'failed' | 'cancelled' | 'rejected' | 'pending' }[];
  note: string;
}

export type LifecycleStageID = 'activation' | 'voice' | 'stt' | 'handoff' | 'agent' | 'output';
export type LifecycleStatus = 'complete' | 'incomplete' | 'unavailable';
/** Offsets in milliseconds, relative to the selected interaction's first observed event. */
export interface LifecycleStep {
  id: string;
  label: string;
  startMs: number | null;
  endMs: number | null;
  durationMs: number | null;
  kind: 'step' | 'interval' | 'tool';
  toolCallID?: string;
  status: LifecycleStatus;
  note?: string;
}
export interface LifecycleStage {
  id: LifecycleStageID;
  label: string;
  status: LifecycleStatus;
  startMs: number | null;
  endMs: number | null;
  durationMs: number | null;
  children: LifecycleStep[];
  note?: string;
}
export interface InteractionLifecycle {
  clock: 'monotonic' | 'wall-clock' | 'unavailable';
  originAt: string | null;
  totalMs: number | null;
  stages: LifecycleStage[];
  warnings: string[];
}

/** Private detail-only request/response text, excluded from metadata overview. */
export interface InteractionMessageDetail {
  interactionID: string;
  request: string | null;
  response: string | null;
  requestTruncated: boolean;
  responseTruncated: boolean;
}

export interface TraceDetail {
  trace: TraceListItem;
  interpretation: string;
  stages: TraceStage[];
  tools: TraceTool[];
  reasons: string[];
  evidence: { label: string; value: string }[];
  independentEffect: boolean;
  clockNote: string;
  harnessRuns?: HarnessRun[];
  observability?: InteractionObservability;
  lifecycle?: InteractionLifecycle;
  liveActivity?: {
    phase: string;
    harnessOutcome?: 'completed' | 'failed' | 'cancelled' | null;
    explanation: string;
    startedAt: string | null;
    lastEventAt: string | null;
    latestEvent: string | null;
    activeToolId: string | null;
    activeToolStartedAt: string | null;
    toolCalls: number;
    completedTools: number;
    failedTools: number;
    acknowledgedAt: string | null;
    firstModelSignalAt: string | null;
    modelSignalGapMs: number | null;
    terminal: boolean;
    source: 'Oko app journal';
  };
}

export interface CapturedToolContent {
  toolCallID: string;
  name: string | null;
  namespace: string | null;
  arguments: Record<string, unknown> | null;
  response: {
    success: boolean | null;
    contentItems: { type: string; text?: string; truncated?: boolean }[];
    itemsOmitted: boolean;
    error: string | null;
  } | null;
  requestAt: string | null;
  responseAt: string | null;
}
export interface CapturedToolContentResult {
  source: 'local Oko diagnostic capture';
  interactionID: string;
  calls: CapturedToolContent[];
  note: string;
}

export interface CohortMetrics {
  name: string;
  attempted: number;
  passed: number;
  complete: number;
  p50: number;
  p95: number;
  latencyEndpoint: string;
}

export interface CaptureHealth {
  available: boolean;
  launchId: string | null;
  buildId: string | null;
  lastUpdated: string | null;
  stale: boolean | null;
  counters: { label: string; value: number | null }[];
  backendStatus: string;
  note: string;
}

export interface Overview {
  generatedAt: string;
  traces: TraceListItem[];
  cohorts: CohortMetrics[];
  summary: { attempted: number; passed: number; complete: number; nativeCompleted: number; nativeFailed: number } | null;
  health: CaptureHealth;
  warnings: string[];
}

// ── Turn records (dashboard plan, slice 2) ───────────────────────────────────
// One record per turn, built by server/turns.ts. Times are milliseconds from the
// turn's start (key-down for voice, interaction start for typed) on the launch's
// monotonic clock. A call's own milestones are milliseconds from that call's start,
// as Oko records them. Unknown is null, never zero. No captured text is included.

export type TurnSource = 'mine' | 'benchmark' | 'test';
export type TurnOutcome = 'completed' | 'failed' | 'cancelled' | 'running' | 'unknown';
export type TurnKind = 'answer' | 'search' | 'command';
export type GapCause = 'notRecorded' | 'dropped' | 'retention' | 'quit';

export interface TurnTokens {
  input: number | null;
  cached: number | null;
  cacheWrite: number | null;
  output: number | null;
  reasoning: number | null;
}

export interface TurnCallComposition {
  instructionsBytes: number;
  historyTextBytes: number;
  screenshotBytes: number;
  commandOutputBytes: number;
}

export interface TurnWebSearchInterval {
  startedMS: number;
  finishedMS: number | null;
}

export interface TurnPlanUsage {
  primaryUsedPercent: number | null;
  secondaryUsedPercent: number | null;
}

export interface TurnSocketTiming {
  sentMS: number | null;
  firstFrameMS: number | null;
  metadataMS: number | null;
  lastFrameBeforeCreatedMS: number | null;
  createdMS: number | null;
  provider: { preInferenceMS: number | null; totalMS: number | null } | null;
}

export interface TurnCall {
  index: number;
  outcome: string | null;
  startMS: number | null;
  connectMS: number | null;
  sentMS?: number | null;
  createdMS: number | null;
  firstTextMS: number | null;
  lastTextMS?: number | null;
  finishedMS: number | null;
  transport: 'socket' | 'http' | null;
  reused: boolean | null;
  waitMS: number | null;
  fallback: string | null;
  retries: number | null;
  images: number | null;
  imageBytes: number | null;
  requestBytes: number | null;
  composition?: TurnCallComposition | null;
  inputItems: number | null;
  toolResults: number | null;
  functionCalls: number | null;
  webSearches: number | null;
  webSearchIntervals?: TurnWebSearchInterval[] | null;
  planUsage?: TurnPlanUsage | null;
  socketTiming?: TurnSocketTiming | null;
  tokens: TurnTokens | null;
}

export interface TurnCommand {
  id: string;
  /** The model call that asked for it (explicit modelCallIndex from Slice 5, or inferred by time). */
  callIndex: number | null;
  consent: { askedMS: number | null; answeredMS: number | null; answer: string | null } | null;
  startMS: number | null;
  endMS: number | null;
  exitCode: number | null;
  outcome: string | null;
  outputBytes?: number | null;
  outputTruncated?: boolean | null;
}

export interface TurnAction {
  kind: 'open' | 'insertHere' | 'copyToClipboard';
  /** When the action began and when it was recorded as finished. */
  atMS: number | null;
  endMS: number | null;
  ok: boolean | null;
  app: string | null;
}

export interface TurnEvidence {
  expected: string[];
  missing: { event: string; cause: GapCause }[];
}

export interface TurnRecord {
  id: string;
  launchID: string;
  at: string | null;
  source: TurnSource;
  sourceReason: string;
  build: string | null;
  runtime: 'harness' | 'codex';
  input: 'voice' | 'typed';
  model: string | null;
  effort: string | null;
  outcome: TurnOutcome;
  kind: TurnKind;
  lastStage: string | null;
  failure: string | null;
  cancelReason?: string | null;
  stopped: boolean;
  /** Turn start to the agent's last event (speech can run on after it). */
  totalMS: number | null;
  /** Turn start to the first answer on screen. */
  firstWordMS: number | null;
  voice: { keyUpMS: number | null; transcribedMS: number | null } | null;
  prep: {
    startMS: number | null;
    durationMS: number | null;
    captureStartMS: number | null;
    captureMS: number | null;
    imageEncodeMS?: number | null;
    encodedImageBytes?: number | null;
    requestBuildMS?: number | null;
  } | null;
  calls: TurnCall[];
  commands: TurnCommand[];
  /** Questions asked while this turn ran, sent to it as steering. */
  steers: { id: string; atMS: number | null; outcome?: 'sent' | 'queued' | 'dropped' | null }[];
  answer: { shownMS: number } | null;
  actions: TurnAction[];
  speech: { startMS: number | null; firstAudioMS: number | null; endMS: number | null;
    end: 'completed' | 'stopped' | 'cancelled' | null } | null;
  tokens: TurnTokens | null;
  images: number | null;
  evidence: TurnEvidence;
}

export interface TurnEventRow {
  sequence: number | null;
  event: string;
  atMS: number | null;
  outcome: string | null;
}

export interface TurnDetail extends TurnRecord {
  events: TurnEventRow[];
}

/** An interaction that never reached the agent: no speech, too short, reset. */
export interface UnsentInteraction {
  id: string;
  launchID: string;
  at: string | null;
  source: TurnSource;
  reason: string;
}

/** GET /api/turns */
export interface TurnList {
  generatedAt: string;
  turns: TurnRecord[];
  unsent: UnsentInteraction[];
  writer: { available: boolean; launchID: string | null; buildID: string | null; heartbeat: string | null;
    health: Record<string, number | null> };
  /** The oldest retained record: turns before it are gone. */
  oldestAt: string | null;
}

export interface TurnCommandText {
  toolCallID: string;
  command: string | null;
  description: string | null;
  output: string | null;
  truncated: boolean | null;
  exitCode: number | null;
  status: string | null;
}

/** GET /api/turns/<id>/text: captured text, kept by Oko for 24 hours. */
export interface TurnTextResult {
  id: string;
  question: string | null;
  questionTruncated: boolean;
  answer: string | null;
  answerTruncated: boolean;
  steps?: string[];
  searchQueries?: string[];
  commands?: TurnCommandText[];
  okoBlocks?: string[];
}
