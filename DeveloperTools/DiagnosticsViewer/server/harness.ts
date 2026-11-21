// Project only the fields needed to review a harness run. Imported diagnostic
// bundles can be incomplete or older than the viewer.
import type { TurnSocketTiming } from '../src/types.ts';

type Row = Record<string, unknown>;
const object = (value: unknown): Row =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Row : {};
const integer = (value: unknown): number | null => Number.isSafeInteger(value) ? value as number : null;
const count = (value: unknown): number | null => (integer(value) ?? -1) >= 0 ? value as number : null;
const label = (value: unknown, allowed: readonly string[]) =>
  typeof value === 'string' && allowed.includes(value) ? value : null;
const outcomes = ['completed', 'failed', 'cancelled'];
const modelLabel = /^(?:gpt-[0-9]+(?:\.[0-9]+)?(?:-[a-z][a-z0-9]{0,15})?|openai-native|oko-harness)$/;

/** Native journals use `agent`. Older journals and benchmark exports use `codex`. */
export function recordedAgentSettings(details: Row): { model: string | null; effort: string | null } {
  const settings = object(details.agent ?? details.codex);
  const model = settings.model;
  return {
    model: typeof model === 'string' && model.length <= 32 && modelLabel.test(model) ? model : null,
    effort: label(settings.effort, ['none','minimal','low','medium','high','xhigh','max','ultra']),
  };
}

export function projectSocketTiming(value: unknown): TurnSocketTiming | null {
  const timing = object(value), provider = object(timing.provider);
  const duration = (v: unknown) => typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null;
  const preInferenceMS = duration(provider.preInferenceMS), totalMS = duration(provider.totalMS);
  const projected = {
    sentMS: count(timing.sentMS), firstFrameMS: count(timing.firstFrameMS), metadataMS: count(timing.metadataMS),
    lastFrameBeforeCreatedMS: count(timing.lastFrameBeforeCreatedMS), createdMS: count(timing.createdMS),
    provider: preInferenceMS === null && totalMS === null ? null : { preInferenceMS, totalMS },
  };
  return Object.values(projected).every(v => v === null) ? null : projected;
}

function modelCall(details: Row) {
  const call = object(details.modelCall);
  const connection = object(call.connection);
  return {
    index: count(call.index), outcome: label(details.outcome, outcomes),
    startMs: count(call.startedAtTurnMS), durationMs: count(call.finishedMS),
    createdMs: count(call.createdMS), firstTextMs: count(call.firstTextMS),
    socketTiming: projectSocketTiming(call.socketTiming),
    transport: label(connection.transport, ['socket', 'http']),
    fallback: label(connection.fallback, ['busy','coolingDown','openFailed','invalidRequest','rejected','dropped','headersRequested']),
    reused: typeof connection.reused === 'boolean' ? connection.reused : null, waitMs: count(connection.waitMS),
    fallbackCode: integer(connection.failureCode), images: count(call.images), toolResults: count(call.toolResults), inputTokens: count(object(call.tokens).input),
    functionCalls: count(call.functionCalls), unsupportedFunctions: count(call.unsupportedFunctionCalls), webSearches: count(call.webSearches),
  };
}

function turnSummary(details: Row) {
  const turn = object(details.turn), harness = object(turn.harness);
  return {
    outcome: label(details.outcome, outcomes),
    durationMs: count(details.durationMS), firstAnswerMs: count(turn.firstAnswerMS),
    stage: label(harness.lastStage, ['configuration','input','workspace','request','model','tools','answer']),
    answer: label(harness.answer, ['text', 'blocks', 'textAndBlocks']),
    ...recordedAgentSettings(details),
    networkCode: turn.failure === 'httpConnectionFailed' ? integer(details.code) : null,
    httpStatus: count(turn.httpStatus),
    failure: label(turn.failure, ['httpConnectionFailed','responseStreamDisconnected','clientSignInRequired',
      'unauthorized','clientInvalidResponse','badRequest','internalServerError','rateLimitExceeded',
      'usageLimitExceeded','clientTimedOut','clientRequestRejected','clientRequestFailed','uncategorized','other']),
    imageCount: count(object(turn.input).images), skills: count(object(turn.input).skills),
    unavailableScenes: count(harness.unavailableScenes),
    images: Array.isArray(harness.images) ? harness.images.slice(0,8).map(value => {
      const img = object(value);
      return { width: count(img.width), height: count(img.height), detail: label(img.detail, ['auto']),
        source: label(img.source, ['scene','window','attachment']) };
    }) : null,
  };
}

export interface HarnessRun {
  calls: ReturnType<typeof modelCall>[];
  summary: ReturnType<typeof turnSummary> | null;
}

/** Correlate by local run ID, never by proximity to another turn. */
export function harnessRuns(events: readonly Row[]): HarnessRun[] {
  const runs = new Map<string, HarnessRun>();
  for (const row of events) {
    const details = object(row.details);
    if (row.event !== 'harnessModelCall' && row.event !== 'turnSummary') continue;
    const id = object(row.context).runID;
    if (typeof id !== 'string' || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id)) continue;
    const key = id.toLowerCase();
    const run = runs.get(key) ?? {calls: [], summary: null};
    if (row.event === 'harnessModelCall') {
      run.calls.push(modelCall(details));
    } else if (object(details.turn).harness || runs.has(key)) {
      run.summary = turnSummary(details);
    } else {
      continue;
    }
    runs.set(key, run);
  }
  return [...runs.values()];
}
