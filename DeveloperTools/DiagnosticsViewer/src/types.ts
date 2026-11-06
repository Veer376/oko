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
  durationKind: 'fixture effect' | 'app terminal' | 'app observed' | 'unknown';
  timestamp: string | null;
  toolCount: number;
  summary: string;
}

export interface TraceEvent {
  name: string;
  source: 'Companion' | 'CUA';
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

export interface TraceDetail {
  trace: TraceListItem;
  interpretation: string;
  stages: TraceStage[];
  tools: TraceTool[];
  reasons: string[];
  evidence: { label: string; value: string }[];
  independentEffect: boolean;
  clockNote: string;
  liveActivity?: {
    phase: string;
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
    source: 'Companion app journal';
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
  source: 'opt-in Companion diagnostic capture';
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
