/** Benchmark run importer (dashboard plan, slice 8).
 *
 * Reads checked-in benchmark result files (`docs/oko-harness/benchmark/results/<run>/results.json`)
 * and projects each benchmark turn into the same `TurnDetail` and `TurnTextResult` shapes used by
 * live journal turns, tagged with `source: 'benchmark'`.
 */
import { createHash } from 'node:crypto';
import { lstat, readdir, readFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { recordedAgentSettings } from './harness.ts';
import type {
  TurnCall, TurnCommand, TurnDetail, TurnEventRow, TurnKind, TurnOutcome, TurnTextResult, TurnTokens,
} from '../src/types.ts';

type Row = Record<string, unknown>;

const obj = (v: unknown): Row => (v !== null && typeof v === 'object' && !Array.isArray(v) ? v as Row : {});
const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);
const int = (v: unknown): number | null => (Number.isSafeInteger(v) && (v as number) >= 0 ? v as number : null);
const str = (v: unknown): string | null => (typeof v === 'string' && v.trim() ? v.trim() : null);

/** Deterministic UUIDv4-formatted ID for a benchmark turn so `#/turn/<id>` and `/api/turns/<id>` work cleanly. */
function stableUuid(seed: string): string {
  const h = createHash('sha256').update(seed).digest('hex');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;
}

function tokensOf(v: unknown): TurnTokens | null {
  const t = obj(v);
  const res: TurnTokens = {
    input: int(t.input),
    cached: int(t.cachedInput),
    cacheWrite: int(t.cacheWriteInput),
    output: int(t.output),
    reasoning: int(t.reasoningOutput),
  };
  return Object.values(res).every(x => x === null) ? null : res;
}

export interface BenchmarkImport {
  turns: TurnDetail[];
  questions: Record<string, string>;
  texts: Map<string, TurnTextResult>;
}

const MAX_RESULTS_BYTES = 16 * 1024 * 1024;
const cache = new Map<string, { mtimeMs: number; size: number; turns: TurnDetail[]; questions: Record<string, string>; texts: Map<string, TurnTextResult> }>();

export function defaultBenchmarkDir(): string {
  if (process.env.P4_BENCHMARK_DIR) return resolve(process.env.P4_BENCHMARK_DIR);
  return resolve(import.meta.dirname, '../../../docs/oko-harness/benchmark/results');
}

function projectBenchmarkRun(runName: string, raw: Row): {
  turns: TurnDetail[];
  questions: Record<string, string>;
  texts: Map<string, TurnTextResult>;
} {
  const runner = obj(raw.runner);
  const conditions = obj(raw.conditions);
  const startedAtMS = Date.parse(str(raw.startedAt) ?? '');
  const baseAt = Number.isFinite(startedAtMS) ? startedAtMS : Date.now();
  const build = str(runner.commit) ?? runName;
  const launchID = stableUuid(`benchmark-launch:${runName}`);
  const list = Array.isArray(raw.turns) ? raw.turns : [];

  const turns: TurnDetail[] = [];
  const questions: Record<string, string> = {};
  const texts = new Map<string, TurnTextResult>();

  let offsetMS = 0;
  list.forEach((entry, idx) => {
    const item = obj(entry);
    const task = str(item.task) ?? `T${idx + 1}`;
    const round = int(item.round) ?? 0;
    const turnNum = int(item.turn) ?? 1;
    const setup = str(item.setup) ?? 'harness';
    const id = stableUuid(`benchmark-turn:${runName}:${setup}:${round}:${task}:${turnNum}:${idx}`);

    const summary = obj(item.summary);
    const settings = recordedAgentSettings(summary);
    const sTurn = obj(summary.turn);
    const timing = obj(item.timing);
    const timeline = Array.isArray(item.timeline) ? item.timeline.map(obj) : [];
    const rawCalls = Array.isArray(item.calls) ? item.calls.map(obj) : [];

    const totalMS = int(timing.finishedMS) ?? int(summary.durationMS);
    const firstWordMS = int(timing.firstWordMS) ?? int(sTurn.firstAnswerMS);
    const prepMS = int(sTurn.preparationMS) ?? int(timing.turnStartedMS);

    const calls: TurnCall[] = rawCalls.map((rc, ci) => {
      const c = obj(rc.call);
      const conn = obj(c.connection);
      const transport = conn.transport === 'socket' || conn.transport === 'http' ? conn.transport : null;
      return {
        index: int(c.index) ?? ci + 1,
        outcome: str(rc.outcome) ?? 'completed',
        startMS: int(c.startedAtTurnMS),
        connectMS: int(c.connectedMS),
        sentMS: int(c.sentMS),
        createdMS: int(c.createdMS),
        firstTextMS: int(c.firstTextMS),
        lastTextMS: int(c.lastTextMS),
        finishedMS: int(c.finishedMS) ?? int(rc.durationMS),
        transport,
        reused: typeof conn.reused === 'boolean' ? conn.reused : null,
        waitMS: int(conn.waitMS),
        fallback: str(conn.fallback),
        retries: int(c.retries),
        images: int(c.images),
        imageBytes: int(c.imageBytes),
        requestBytes: int(c.requestBytes),
        composition: null,
        inputItems: int(c.inputItems),
        toolResults: int(c.toolResults),
        functionCalls: int(c.functionCalls),
        webSearches: int(c.webSearches),
        webSearchIntervals: null,
        planUsage: null,
        tokens: tokensOf(c.tokens),
      };
    });

    // Reconstruct commands from benchmark timeline events.
    const commands: TurnCommand[] = [];
    let openStart: number | null = null;
    for (const ev of timeline) {
      const name = str(ev.event);
      const ms = int(ev.ms);
      if (name === 'harnessCommandSpawned') {
        openStart = ms;
      } else if (name === 'harnessCommandEnded') {
        const dur = int(ev.durationMS);
        const startMS = openStart ?? (ms != null && dur != null ? Math.max(0, ms - dur) : ms);
        const endMS = ms ?? (startMS != null && dur != null ? startMS + dur : null);
        const callIndex = calls.filter(c => c.startMS != null && c.finishedMS != null && startMS != null && c.startMS + c.finishedMS <= startMS + 10).at(-1)?.index ?? null;
        commands.push({
          id: stableUuid(`benchmark-cmd:${id}:${commands.length}`),
          callIndex,
          consent: null,
          startMS,
          endMS,
          exitCode: 0,
          outcome: str(ev.outcome) ?? 'completed',
          outputBytes: null,
          outputTruncated: null,
        });
        openStart = null;
      }
    }

    const rawOutcome = str(item.outcome) ?? str(summary.outcome);
    const outcome: TurnOutcome = rawOutcome === 'completed' ? 'completed'
      : rawOutcome === 'failed' ? 'failed'
      : rawOutcome === 'cancelled' || rawOutcome === 'stopped' ? 'cancelled' : 'unknown';

    const tools = obj(sTurn.tools);
    const kind: TurnKind = commands.length > 0 || (int(tools.command) ?? 0) > 0 ? 'command'
      : calls.some(c => (c.webSearches ?? 0) > 0) || (int(tools.webSearch) ?? 0) > 0 ? 'search'
      : 'answer';

    const at = new Date(baseAt + offsetMS).toISOString();
    offsetMS += Math.max(1_000, (totalMS ?? 2_000) + 1_500);

    const events: TurnEventRow[] = timeline.map((ev, ei) => ({
      sequence: ei + 1,
      event: str(ev.event) ?? 'event',
      atMS: int(ev.ms),
      outcome: str(ev.outcome),
    }));

    const model = settings.model ?? str(conditions.model);
    const effort = settings.effort ?? str(conditions.effort);
    const runtime: 'harness' | 'codex' = setup.includes('codex') && !calls.length ? 'codex' : 'harness';
    const turnTokens = tokensOf(sTurn.tokens);
    const inputObj = obj(sTurn.input);

    const detail: TurnDetail = {
      id,
      launchID,
      at,
      source: 'benchmark',
      sourceReason: `Benchmark ${runName} (${setup}, ${task} r${round})`,
      build,
      runtime,
      input: 'typed',
      model,
      effort,
      outcome,
      kind,
      lastStage: str(obj(sTurn.harness).lastStage),
      failure: outcome === 'failed' ? str(sTurn.failure) ?? 'benchmarkFailed' : null,
      cancelReason: null,
      stopped: false,
      totalMS,
      firstWordMS,
      voice: null,
      prep: prepMS != null ? { startMS: 0, durationMS: prepMS, captureStartMS: null, captureMS: null } : null,
      calls,
      commands,
      steers: [],
      answer: firstWordMS != null ? { shownMS: firstWordMS } : null,
      actions: [],
      speech: null,
      tokens: turnTokens,
      images: int(inputObj.images) ?? (calls.length ? Math.max(...calls.map(c => c.images ?? 0)) : null),
      evidence: { expected: [], missing: [] },
      events,
    };

    turns.push(detail);
    const say = str(item.say);
    const answer = str(item.answer);
    const label = say ? `[${task}] ${say}` : `[${task}] Benchmark turn`;
    questions[id] = label.length > 160 ? `${label.slice(0, 159)}…` : label;
    texts.set(id, {
      id,
      question: label,
      questionTruncated: false,
      answer,
      answerTruncated: false,
      steps: [],
      searchQueries: [],
      commands: [],
    });
  });

  return { turns, questions, texts };
}

/** Load all top-level benchmark runs under `dir` (cached by file mtime & size). */
export async function readBenchmarks(dir = defaultBenchmarkDir()): Promise<BenchmarkImport> {
  const turns: TurnDetail[] = [];
  const questions: Record<string, string> = {};
  const texts = new Map<string, TurnTextResult>();

  let entries: string[] = [];
  try {
    entries = await readdir(dir);
  } catch {
    return { turns, questions, texts };
  }

  for (const name of entries.sort()) {
    const file = join(dir, name, 'results.json');
    try {
      const info = await lstat(file);
      if (!info.isFile() || info.isSymbolicLink() || info.size > MAX_RESULTS_BYTES) continue;
      const cached = cache.get(file);
      if (cached && cached.mtimeMs === info.mtimeMs && cached.size === info.size) {
        turns.push(...cached.turns);
        Object.assign(questions, cached.questions);
        for (const [k, v] of cached.texts) texts.set(k, v);
        continue;
      }
      const parsed = obj(JSON.parse(await readFile(file, 'utf8')));
      const projected = projectBenchmarkRun(name, parsed);
      cache.set(file, { mtimeMs: info.mtimeMs, size: info.size, ...projected });
      turns.push(...projected.turns);
      Object.assign(questions, projected.questions);
      for (const [k, v] of projected.texts) texts.set(k, v);
    } catch {
      /* skip unreadable or non-benchmark folders */
    }
  }

  turns.sort((a, b) => (b.at ?? '').localeCompare(a.at ?? ''));
  return { turns, questions, texts };
}
