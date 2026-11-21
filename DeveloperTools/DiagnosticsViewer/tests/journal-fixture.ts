// Fixture journals in Oko's on-disk shape, for the turn projection tests.
// Each script writes the events one kind of turn produces, in the order the app writes them.
import { mkdtemp, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

export type Row = Record<string, unknown>;
export const BASE = Date.parse('2026-11-20T10:00:00Z');
export const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

/** One launch's records. `at` is the launch clock in milliseconds. */
export class Launch {
  rows: Row[] = [];
  readonly id: string;
  private sequence = 0;
  constructor(launchID: string) { this.id = launchID; }

  add(at: number, event: string, context: Row = {}, details: Row = {}, extra: Row = {}): this {
    this.rows.push({
      schemaVersion: 2, sequence: ++this.sequence, elapsedMilliseconds: at, event, subsystem: 'fixture',
      timestamp: new Date(BASE + at).toISOString().replace(/\.\d{3}Z$/, 'Z'),
      context: { launchID: this.id.toUpperCase(), ...context }, details, ...extra,
    });
    return this;
  }

  /** Records that were numbered but never written. */
  lose(count: number): this { this.sequence += count; return this; }

  /** Write as segment files; `from` drops the segments retention removed. */
  async write(root: string, perSegment = Infinity, from = 0): Promise<void> {
    const segments: Row[][] = [];
    for (let i = 0; i < this.rows.length; i += perSegment === Infinity ? this.rows.length || 1 : perSegment) {
      segments.push(this.rows.slice(i, i + (perSegment === Infinity ? this.rows.length : perSegment)));
    }
    for (const [index, rows] of segments.entries()) {
      if (index < from) continue;
      await writeFile(join(root, `events-${this.id.toUpperCase()}-${String(index).padStart(5, '0')}.jsonl`),
        rows.map(row => JSON.stringify(row)).join('\n') + '\n');
    }
  }
}

export async function tempRoot(): Promise<string> {
  return mkdtemp(join(tmpdir(), 'oko-turns-'));
}

export async function writeStatus(root: string, launchID: string, health: Row = {}): Promise<void> {
  await writeFile(join(root, 'status.json'), JSON.stringify({
    schemaVersion: 2, launchID: launchID.toUpperCase(), writerHeartbeat: new Date(BASE).toISOString(),
    build: { imageUUID: 'AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE' },
    health: { droppedRecords: 0, encodingFailures: 0, writeFailures: 0, rotationFailures: 0, omissions: 0, droppedContentBytes: 0, ...health },
  }));
}

/** The harness turn scripts. Each returns the clock time it ended at. */
interface Turn { interaction: string; run: string; at: number }

const tokens = (input: number, cached: number, output: number) =>
  ({ input, cachedInput: cached, cacheWriteInput: 0, output, reasoningOutput: 0, total: input + output });

export function modelCall(l: Launch, t: Turn, at: number, index: number, startedAtTurnMS: number,
                          call: Row = {}): void {
  l.add(at, 'harnessModelCall', { interactionID: t.interaction, runID: t.run }, {
    outcome: 'completed', durationMS: call.finishedMS ?? 1000,
    modelCall: { index, startedAtTurnMS, connectedMS: 40, createdMS: 400, firstTextMS: 900, finishedMS: 1000,
      connection: { transport: 'socket', reused: true }, images: 1, imageBytes: 300_000, requestBytes: 320_000,
      inputItems: 4, toolResults: 0, functionCalls: 0, webSearches: 0, retries: 0,
      tokens: tokens(9000, 4000, 30), prompt: 'SECRET PROMPT', ...call },
  });
}

/** Key-down, speech, transcription and submission. Returns the clock time of submission. */
export function speak(l: Launch, t: Turn, scene?: string): number {
  const c = { interactionID: t.interaction };
  l.add(t.at, 'interactionStarted', c)
    .add(t.at, 'shortcutPressed', { ...c, ...(scene ? { sceneID: scene } : {}) })
    .add(t.at, 'voicePreparing', c)
    .add(t.at + 100, 'microphoneEngineStarting', c)
    .add(t.at + 1500, 'shortcutReleased', c)
    .add(t.at + 1700, 'transcriptionCompleted', c, { transcript: 'SECRET QUESTION' });
  l.add(t.at + 1705, 'submissionAccepted', c, { outcome: 'started', queueCount: 0 });
  return t.at + 1705;
}

export function type(l: Launch, t: Turn): number {
  l.add(t.at, 'interactionStarted', { interactionID: t.interaction })
    .add(t.at + 1, 'submissionAccepted', { interactionID: t.interaction }, { outcome: 'started' });
  return t.at + 1;
}

export function summary(l: Launch, t: Turn, at: number, runStart: number, outcome: string, turn: Row = {}): void {
  l.add(at, 'turnSummary', { interactionID: t.interaction, runID: t.run }, {
    outcome, durationMS: at - runStart, codex: { model: 'gpt-6.2-sol', effort: 'low' },
    turn: { preparationMS: 50, firstAnswerMS: 1200, input: { images: 1 }, tokens: tokens(9000, 4000, 30),
      tools: { command: 0, webSearch: 0 }, harness: { lastStage: 'answer', answer: 'text' }, ...turn },
  });
}

/** A complete answer-only voice turn with speech. Ends 6 s after key-down. */
export function voiceAnswer(l: Launch, t: Turn, scene?: string): void {
  const run = speak(l, t, scene) + 5;
  const r = { interactionID: t.interaction, runID: t.run };
  l.add(run, 'runStarted', r, { outcome: 'started' })
    .add(run + 1, 'synthesisStarted', { ...r, playbackID: id(900 + t.at % 97) }, { outcome: 'started' });
  if (scene) {
    l.add(run + 2, 'sceneCaptureStarted', { sceneID: scene }, { outcome: 'started' })
      .add(run + 242, 'sceneCaptureEnded', { sceneID: scene }, { outcome: 'completed', durationMS: 240 });
  }
  l.add(run + 960, 'firstTimelineAnswerPublished', r);
  modelCall(l, t, run + 1050, 1, 50);
  l.add(run + 1100, 'speechFirstAudio', { ...r, playbackID: id(900 + t.at % 97) });
  summary(l, t, run + 1060, run, 'completed');
  l.add(run + 1062, 'runCompleted', r, { outcome: 'completed' })
    .add(run + 1062, 'interactionCompleted', { interactionID: t.interaction })
    .add(run + 4000, 'speechPlaybackCompleted', { ...r, playbackID: id(900 + t.at % 97) }, { outcome: 'completed' });
}

/** A typed turn: call 1 asks for a command, consent, the command runs, call 2 answers and opens a file. */
export function typedCommand(l: Launch, t: Turn, tool: string): void {
  const run = type(l, t) + 1;
  const r = { interactionID: t.interaction, runID: t.run }, c = { ...r, toolCallID: tool };
  l.add(run, 'runStarted', r, { outcome: 'started' });
  modelCall(l, t, run + 1050, 1, 50, { functionCalls: 1, firstTextMS: null });
  l.add(run + 1060, 'harnessConsentRequested', c, { outcome: 'started', pendingCount: 1 })
    .add(run + 3060, 'harnessConsentResolved', c, { outcome: 'completed' })
    .add(run + 3070, 'harnessCommandSpawned', c, { outcome: 'started', pid: 4242, command: 'SECRET COMMAND' })
    .add(run + 3110, 'harnessCommandEnded', c, { outcome: 'completed', code: 0, durationMS: 40 });
  l.add(run + 4000, 'firstTimelineAnswerPublished', r);
  modelCall(l, t, run + 4200, 2, 3120);
  l.add(run + 4210, 'agentBlock', r, { agentBlock: { kind: 'open', disposition: 'forwarded', closed: true } })
    .add(run + 4290, 'open', {}, { outcome: 'completed', durationMS: 80, open: { bundleID: 'com.apple.Preview', disposition: 'ran', opened: true } });
  summary(l, t, run + 4300, run, 'completed', { tools: { command: 1, webSearch: 0 } });
  l.add(run + 4301, 'runCompleted', r, { outcome: 'completed' })
    .add(run + 4301, 'interactionCompleted', { interactionID: t.interaction });
}

/** A typed turn whose single call ran two web searches. */
export function typedSearch(l: Launch, t: Turn): void {
  const run = type(l, t) + 1;
  const r = { interactionID: t.interaction, runID: t.run };
  l.add(run, 'runStarted', r, { outcome: 'started' })
    .add(run + 5000, 'firstTimelineAnswerPublished', r);
  modelCall(l, t, run + 5100, 1, 50, { webSearches: 2, firstTextMS: 4900, finishedMS: 5000 });
  summary(l, t, run + 5110, run, 'completed', { tools: { command: 0, webSearch: 2 } });
  l.add(run + 5111, 'runCompleted', r, { outcome: 'completed' })
    .add(run + 5111, 'interactionCompleted', { interactionID: t.interaction });
}

/** Three model calls in one run; `skip` leaves a call number out. */
export function threeCalls(l: Launch, t: Turn, skip?: number): void {
  const run = type(l, t) + 1;
  const r = { interactionID: t.interaction, runID: t.run };
  l.add(run, 'runStarted', r, { outcome: 'started' });
  for (const index of [1, 2, 3]) {
    if (index !== skip) modelCall(l, t, run + index * 1100, index, 50 + (index - 1) * 1100);
  }
  l.add(run + 3300, 'firstTimelineAnswerPublished', r);
  summary(l, t, run + 3400, run, 'completed');
  l.add(run + 3401, 'runCompleted', r, { outcome: 'completed' })
    .add(run + 3401, 'interactionCompleted', { interactionID: t.interaction });
}

/** The person pressed Stop during the first call. */
export function stopped(l: Launch, t: Turn): void {
  const run = speak(l, t) + 5;
  const r = { interactionID: t.interaction, runID: t.run };
  l.add(run, 'runStarted', r, { outcome: 'started' })
    .add(run + 700, 'codexInterrupted', { interactionID: t.interaction })
    .add(run + 701, 'stopRequested', r, { queueCount: 0 });
  modelCall(l, t, run + 720, 1, 50, { finishedMS: 670, firstTextMS: null });
  summary(l, t, run + 730, run, 'cancelled', { harness: { lastStage: 'model' } });
  l.add(run + 731, 'runEnded', r, { outcome: 'cancelled' });
}

/** OpenAI refused the request. */
export function failed(l: Launch, t: Turn): void {
  const run = type(l, t) + 1;
  const r = { interactionID: t.interaction, runID: t.run };
  l.add(run, 'runStarted', r, { outcome: 'started' });
  summary(l, t, run + 300, run, 'failed', { failure: 'rateLimitExceeded', harness: { lastStage: 'request' } });
  l.add(run + 301, 'runEnded', r, { outcome: 'failed' })
    .add(run + 301, 'interactionFailed', { interactionID: t.interaction }, {}, { failure: 'rateLimitExceeded' });
}
