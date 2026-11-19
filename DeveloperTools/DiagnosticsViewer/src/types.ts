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
