/** What the Turns screens derive from turn records: timeline segments, stage times, usual
 * times and why-chips. Pure functions over `TurnRecord`, ported from the design study
 * (Design/observability/model.js) to the fields Oko records today.
 *
 * A voice turn with one command, as segments (ms from key-down):
 *
 *   Voice          you 0–1500 · transcribe 1500–1700
 *   Screen capture 1712–1952
 *   Preparation    prepare 1710–1760
 *   Model call 1   connect 1760–1800 · send –2160 · thinking, then the command –2760
 *   Command 1      consent 2770–4770 · run 4780–4820
 *   Model call 2   connect · send · think · write (the answer)
 *   Speech         preparing (overlaps writing) · speaking until the end
 *
 * A call's milestones are relative to its own start, as Oko records them. Oko does not
 * record when a request finished uploading, so uploading and OpenAI accepting are one
 * "send" segment. Gaps of 80 ms or more between steps become "unaccounted" segments.
 */
import type { TurnCall, TurnKind, TurnRecord, TurnSocketTiming, TurnTokens } from '../types';
import pricingTable from '../../pricing.json' with { type: 'json' };

export interface ModelPrice {
  input: number;
  output: number;
  cachedReadRate: number;
  cacheWriteRate: number;
  source: string;
  checkedAt: string;
}

export const PRICING: {
  currency: string;
  unit: string;
  checkedAt: string;
  source: string;
  note: string;
  models: Record<string, ModelPrice>;
} = pricingTable;

/** Published API rates for a recorded model slug, or null when unpriced/unknown. */
export function priceFor(model: string | null | undefined): ModelPrice | null {
  if (!model || !Object.prototype.hasOwnProperty.call(PRICING.models, model)) return null;
  return PRICING.models[model];
}

/** API-equivalent USD cost for one token usage block, or null if model or required token counts are unknown. */
export function tokensCost(tokens: TurnTokens | null | undefined, model: string | null | undefined): number | null {
  const price = priceFor(model);
  if (!price || !tokens || tokens.input == null || tokens.output == null) return null;
  const cached = tokens.cached ?? 0;
  const cacheWrite = tokens.cacheWrite ?? 0;
  const fresh = Math.max(0, tokens.input - cached - cacheWrite);
  return (
    fresh * price.input +
    cached * price.input * price.cachedReadRate +
    cacheWrite * price.input * price.cacheWriteRate +
    tokens.output * price.output
  ) / 1_000_000;
}

/** API-equivalent USD cost for one model call, or null when unknown. */
export const callCost = (call: TurnCall, model: string | null | undefined): number | null =>
  tokensCost(call.tokens, model);

/** API-equivalent USD cost for one turn, and whether any call omitted tokens. Unknown is null, never zero. */
export function turnCost(t: TurnRecord): { dollars: number | null; partial: boolean } {
  if (!priceFor(t.model)) return { dollars: null, partial: false };
  if (!t.calls.length) return { dollars: tokensCost(t.tokens, t.model), partial: false };
  const each = t.calls.map(c => callCost(c, t.model));
  const known = each.filter((v): v is number => v !== null);
  if (!known.length) return { dollars: null, partial: false };
  return { dollars: known.reduce((sum, v) => sum + v, 0), partial: known.length < each.length };
}

/** Summed API-equivalent USD cost across turns, keeping unknown turns separate. */
export function totalCost(turns: TurnRecord[]): {
  dollars: number | null;
  knownTurns: number;
  partialTurns: number;
  unknownTurns: number;
} {
  let sum = 0, knownTurns = 0, partialTurns = 0, unknownTurns = 0;
  for (const t of turns) {
    const c = turnCost(t);
    if (c.dollars === null) { unknownTurns++; continue; }
    sum += c.dollars;
    knownTurns++;
    if (c.partial) partialTurns++;
  }
  return { dollars: knownTurns > 0 ? sum : null, knownTurns, partialTurns, unknownTurns };
}

export type Group = 'you' | 'voice' | 'mac' | 'net' | 'ai2' | 'ai3' | 'wait' | 'bad' | 'unknown' | 'gap';
export type Stage = 'you' | 'transcribe' | 'capture' | 'prepare' | 'connect' | 'upload' | 'accept' | 'send' |
  'think' | 'thinkTool' | 'search' | 'write' | 'finish' | 'codex' | 'noResponse' | 'open' | 'consent' | 'run' |
  'action' | 'speechPrep' | 'speech' | 'gap';
/** A stage's key in usual-time comparisons; several timeline stages share one. */
export type Compared = 'transcribe' | 'prepare' | 'send' | 'think' | 'write' | 'run';

export const STAGES: Record<Stage, { label: string; group: Group; compared?: Compared }> = {
  you: { label: 'You speaking', group: 'you' },
  transcribe: { label: 'Transcription finishing', group: 'voice', compared: 'transcribe' },
  capture: { label: 'Screen capture', group: 'mac' },
  prepare: { label: 'Preparing the request', group: 'mac', compared: 'prepare' },
  connect: { label: 'Connecting', group: 'net', compared: 'send' },
  upload: { label: 'Local send', group: 'net', compared: 'send' },
  accept: { label: 'Waiting for response start', group: 'net', compared: 'send' },
  send: { label: 'Sending, OpenAI starting', group: 'net', compared: 'send' },
  think: { label: 'Reading and thinking', group: 'ai2', compared: 'think' },
  thinkTool: { label: 'Thinking, then asking for a command', group: 'ai2', compared: 'think' },
  search: { label: 'Searching the web', group: 'ai2', compared: 'think' },
  write: { label: 'Writing', group: 'ai3', compared: 'write' },
  finish: { label: 'Finishing response', group: 'ai3', compared: 'write' },
  codex: { label: 'Codex working', group: 'ai2' },
  noResponse: { label: 'No response start', group: 'bad' },
  open: { label: 'No end recorded', group: 'unknown' },
  consent: { label: 'Waiting for your consent', group: 'wait' },
  run: { label: 'Running the command', group: 'mac', compared: 'run' },
  action: { label: 'Acting on the Mac', group: 'mac' },
  speechPrep: { label: 'Preparing speech', group: 'voice' },
  speech: { label: 'Speaking', group: 'voice' },
  gap: { label: 'Unaccounted', group: 'gap' },
};

/** The legend, in the order the parts appear in a turn. */
export const GROUPS: { id: Group; label: string }[] = [
  { id: 'voice', label: 'Voice in and out' }, { id: 'mac', label: 'Oko on the Mac' },
  { id: 'net', label: 'Request startup' }, { id: 'ai2', label: 'Reading and thinking' },
  { id: 'ai3', label: 'Writing' }, { id: 'wait', label: 'Waiting on you' },
  { id: 'you', label: 'You speaking' }, { id: 'gap', label: 'Unaccounted' },
  { id: 'bad', label: 'No response' }, { id: 'unknown', label: 'No end recorded' },
];

export const COMPARED: Compared[] = ['transcribe', 'prepare', 'send', 'think', 'write', 'run'];
export const COMPARED_LABEL: Record<Compared, string> = {
  transcribe: 'Transcription', prepare: 'Preparing', send: 'Request startup', think: 'Thinking', write: 'Writing', run: 'Command',
};
export const COMPARED_GROUP: Record<Compared, Group> = {
  transcribe: 'voice', prepare: 'mac', send: 'net', think: 'ai2', write: 'ai3', run: 'mac',
};

export interface Segment {
  lane: string;
  stage: Stage;
  start: number;
  end: number;
  /** The model call's index, for its parts. */
  call?: number;
  /** The command's position in `commands`. */
  command?: number;
  action?: TurnRecord['actions'][number];
  /** Runs alongside other work, so it never decides the total. */
  overlap?: boolean;
}

/** Turns closer together than this are one step after another, not a gap. */
const GAP_MS = 80;

/** The last moment the record knows about; an unfinished part is drawn up to here. */
export function turnEnd(t: TurnRecord): number {
  const ends = [t.totalMS, t.firstWordMS, t.voice?.transcribedMS, t.speech?.endMS, t.speech?.firstAudioMS,
    t.prep?.startMS, ...t.calls.map(c => c.startMS === null ? null : c.startMS + (c.finishedMS ?? c.createdMS ?? c.connectMS ?? 0)),
    ...t.commands.flatMap(c => [c.endMS, c.startMS, c.consent?.answeredMS, c.consent?.askedMS]),
    ...t.actions.map(a => a.endMS)];
  return Math.max(0, ...ends.filter((v): v is number => typeof v === 'number'));
}

export function segments(t: TurnRecord): Segment[] {
  const out: Segment[] = [];
  const add = (lane: string, stage: Stage, start: number | null | undefined, end: number | null | undefined,
    extra: Partial<Segment> = {}) => {
    if (start != null && end != null && end > start) out.push({ lane, stage, start, end, ...extra });
  };
  const end = t.outcome === 'running' ? turnEnd(t) : t.totalMS ?? turnEnd(t);
  if (t.voice) {
    add('Voice', 'you', 0, t.voice.keyUpMS);
    add('Voice', 'transcribe', t.voice.keyUpMS, t.voice.transcribedMS);
  }
  if (t.prep?.captureStartMS != null && t.prep.captureMS != null) {
    add('Screen capture', 'capture', t.prep.captureStartMS, t.prep.captureStartMS + t.prep.captureMS);
  }
  // The chain of steps the agent took one after another; gaps between them are unaccounted.
  const chain: { start: number; end: number; lane: string }[] = [];
  if (t.prep?.startMS != null && t.prep.durationMS != null) {
    add('Preparation', 'prepare', t.prep.startMS, t.prep.startMS + t.prep.durationMS);
    chain.push({ start: t.prep.startMS, end: t.prep.startMS + t.prep.durationMS, lane: 'Preparation' });
  }
  if (t.runtime === 'codex' && !t.calls.length) {
    const from = t.voice?.transcribedMS ?? 0;
    add('Codex', 'codex', from, t.totalMS ?? t.firstWordMS ?? end);
  }
  for (const c of t.calls) {
    if (c.startMS === null) continue;
    const lane = `Model call ${c.index}`, o = c.startMS, ref = { call: c.index };
    const connected = o + (c.connectMS ?? 0);
    add(lane, 'connect', o, connected, ref);
    if (c.createdMS === null) {
      if (c.sentMS != null && o + c.sentMS > connected) {
        add(lane, 'upload', connected, o + c.sentMS, ref);
        if (c.finishedMS !== null) add(lane, 'noResponse', o + c.sentMS, o + c.finishedMS, ref);
        else add(lane, 'open', o + c.sentMS, end, ref);
      } else if (c.finishedMS !== null) add(lane, 'noResponse', connected, o + c.finishedMS, ref);
      else add(lane, 'open', connected, end, ref);
    } else {
      const created = o + c.createdMS;
      if (c.sentMS != null && c.sentMS >= (c.connectMS ?? 0) && c.sentMS <= c.createdMS) {
        const sent = o + c.sentMS;
        add(lane, 'upload', connected, sent, ref);
        add(lane, 'accept', sent, created, ref);
      } else {
        add(lane, 'send', connected, created, ref);
      }
      if (c.finishedMS === null) add(lane, 'open', created, end, ref);
      else if (c.firstTextMS !== null) {
        const firstText = o + c.firstTextMS;
        const lastText = c.lastTextMS != null && c.lastTextMS >= c.firstTextMS && c.lastTextMS <= c.finishedMS
          ? o + c.lastTextMS : o + c.finishedMS;
        if (c.webSearchIntervals?.length) {
          let cursor = created;
          for (const ws of c.webSearchIntervals) {
            const wsStart = Math.max(cursor, o + ws.startedMS);
            const wsEnd = Math.min(firstText, o + (ws.finishedMS ?? c.firstTextMS));
            add(lane, 'think', cursor, wsStart, ref);
            add(lane, 'search', wsStart, wsEnd, ref);
            cursor = Math.max(cursor, wsEnd);
          }
          add(lane, 'think', cursor, firstText, ref);
        } else {
          add(lane, 'think', created, firstText, ref);
        }
        add(lane, 'write', firstText, lastText, ref);
        add(lane, 'finish', lastText, o + c.finishedMS, ref);
      } else if (c.webSearchIntervals?.length) {
        let cursor = created;
        const callEnd = o + c.finishedMS;
        for (const ws of c.webSearchIntervals) {
          const wsStart = Math.max(cursor, o + ws.startedMS);
          const wsEnd = Math.min(callEnd, o + (ws.finishedMS ?? c.finishedMS));
          add(lane, 'think', cursor, wsStart, ref);
          add(lane, 'search', wsStart, wsEnd, ref);
          cursor = Math.max(cursor, wsEnd);
        }
        add(lane, (c.functionCalls ?? 0) > 0 ? 'thinkTool' : 'think', cursor, callEnd, ref);
      } else add(lane, (c.functionCalls ?? 0) > 0 ? 'thinkTool' : 'think', created, o + c.finishedMS, ref);
    }
    chain.push({ start: o, end: c.finishedMS === null ? end : o + c.finishedMS, lane });
  }
  t.commands.forEach((cmd, i) => {
    const lane = `Command ${i + 1}`, ref = { command: i };
    if (cmd.consent?.askedMS != null) add(lane, 'consent', cmd.consent.askedMS, cmd.consent.answeredMS ?? end, ref);
    add(lane, 'run', cmd.startMS, cmd.endMS ?? (cmd.startMS === null ? null : end), ref);
    const start = cmd.consent?.askedMS ?? cmd.startMS;
    if (start !== null) chain.push({ start, end: cmd.endMS ?? end, lane });
  });
  // An action shorter than 40 ms is drawn 40 ms wide so it can be seen and pointed at.
  for (const a of t.actions) {
    if (a.atMS !== null) add('On the Mac', 'action', a.atMS, Math.max(a.endMS ?? a.atMS, a.atMS + 40), { action: a });
  }
  if (t.speech) {
    add('Speech', 'speechPrep', t.speech.startMS, t.speech.firstAudioMS, { overlap: true });
    add('Speech', 'speech', t.speech.firstAudioMS, t.speech.endMS);
  }
  chain.sort((a, b) => a.start - b.start);
  for (let i = 1; i < chain.length; i++) {
    const previous = Math.max(...chain.slice(0, i).map(step => step.end));
    if (chain[i].start - previous >= GAP_MS) add(chain[i].lane, 'gap', previous, chain[i].start);
  }
  if (t.voice?.transcribedMS != null && chain[0] && chain[0].start - t.voice.transcribedMS >= GAP_MS) {
    add(chain[0].lane, 'gap', t.voice.transcribedMS, chain[0].start);
  }
  return out;
}

/** Lanes in the order they first appear in time. */
export function lanes(segs: Segment[]): string[] {
  const first = new Map<string, number>();
  for (const s of segs) first.set(s.lane, Math.min(first.get(s.lane) ?? Infinity, s.start));
  const fixed = ['Voice', 'Screen capture', 'Preparation'];
  return [...first.keys()].sort((a, b) => {
    const fa = fixed.indexOf(a), fb = fixed.indexOf(b);
    if (fa >= 0 || fb >= 0) return (fa < 0 ? 99 : fa) - (fb < 0 ? 99 : fb) || first.get(a)! - first.get(b)!;
    if (a === 'Speech' || b === 'Speech') return a === 'Speech' ? 1 : -1;
    return first.get(a)! - first.get(b)!;
  });
}

type Times = Partial<Record<Compared, number>>;

function sumStages(segs: Segment[]): Times {
  const sum: Times = {};
  for (const s of segs) {
    const key = STAGES[s.stage].compared;
    if (key) sum[key] = (sum[key] ?? 0) + (s.end - s.start);
  }
  return sum;
}

/** Milliseconds per compared stage for one turn. A stage that didn't happen is absent, not zero. */
export const stageTimes = (t: TurnRecord): Times => sumStages(segments(t));

/** Milliseconds per compared stage inside one model call. */
export const callTimes = (t: TurnRecord, index: number): Times =>
  sumStages(segments(t).filter(s => s.call === index));

/** Turns compared with each other: same runtime, input and tools. Builds can't be told
 * apart for past launches until Oko records them (plan, slice 5). */
export const shapeOf = (t: TurnRecord) => `${t.runtime}/${t.input}/${t.kind}`;
/** Fewer similar turns than this and there is no usual time. */
export const MIN_SAMPLE = 4;

export const median = (values: (number | null | undefined)[]): number | null => {
  const v = values.filter((x): x is number => typeof x === 'number' && Number.isFinite(x)).sort((a, b) => a - b);
  if (!v.length) return null;
  const m = v.length >> 1;
  return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2;
};

export const p90 = (values: (number | null | undefined)[]): number | null => {
  const v = values.filter((x): x is number => typeof x === 'number' && Number.isFinite(x)).sort((a, b) => a - b);
  if (!v.length) return null;
  return v[Math.min(v.length - 1, Math.ceil(0.9 * v.length) - 1)];
};

export interface Usual {
  /** Per shape: sample size, first word and each stage's median. */
  turns: Record<string, Times & { n: number; firstWord: number | null }>;
  /** Per shape and call number. */
  calls: Record<string, Times & { n: number }>;
}

/** Usual times from completed turns. Pass turns of one source only. */
export function usualTimes(turns: TurnRecord[]): Usual {
  const byShape = new Map<string, TurnRecord[]>();
  for (const t of turns) {
    if (t.outcome !== 'completed') continue;
    byShape.set(shapeOf(t), [...(byShape.get(shapeOf(t)) ?? []), t]);
  }
  const usual: Usual = { turns: {}, calls: {} };
  for (const [shape, list] of byShape) {
    if (list.length < MIN_SAMPLE) continue;
    const times = list.map(stageTimes);
    usual.turns[shape] = { n: list.length, firstWord: median(list.map(t => t.firstWordMS)),
      ...Object.fromEntries(COMPARED.map(key => [key, median(times.map(x => x[key]))]).filter(([, v]) => v !== null)) };
    const byCall = new Map<number, Times[]>();
    for (const t of list) for (const c of t.calls) byCall.set(c.index, [...(byCall.get(c.index) ?? []), callTimes(t, c.index)]);
    for (const [index, rows] of byCall) {
      if (rows.length < MIN_SAMPLE) continue;
      usual.calls[`${shape}#${index}`] = { n: rows.length,
        ...Object.fromEntries(COMPARED.map(key => [key, median(rows.map(x => x[key]))]).filter(([, v]) => v !== null)) };
    }
  }
  return usual;
}

/** More than twice the usual time, and at least half a second longer. */
export const isSlow = (value: number, usual: number | null | undefined) =>
  usual != null && value > 2 * usual && value - usual >= 500;

export type Tone = 'bad' | 'evidence' | 'neutral' | 'wait' | 'slow' | 'cost';
export interface Chip { tone: Tone; text: string; stage?: Compared }

export const consentWait = (t: TurnRecord) => t.commands.reduce((sum, c) =>
  sum + (c.consent?.askedMS != null && c.consent.answeredMS != null ? c.consent.answeredMS - c.consent.askedMS : 0), 0);
const biggest = (calls: TurnCall[]) => calls.reduce<TurnCall | null>((best, c) =>
  (c.requestBytes ?? 0) > (best?.requestBytes ?? -1) ? c : best, null);

/** Short reasons a turn stands out, most important first. Each names the stage, its time and the usual time. */
export function chips(t: TurnRecord, usual: Usual): Chip[] {
  const out: Chip[] = [];
  if (t.outcome === 'failed') out.push({ tone: 'bad', text: t.failure ? `Failed: ${friendly(t.failure)}` : 'Failed' });
  if (t.outcome === 'unknown') out.push({ tone: 'evidence', text: 'No end recorded' });
  if (t.outcome === 'cancelled') {
    const label = t.cancelReason === 'userStop' || t.stopped ? 'Stopped by you'
      : t.cancelReason === 'newTurn' ? 'Replaced by new turn'
      : t.cancelReason === 'accessRevoked' ? 'Access revoked'
      : t.cancelReason === 'error' ? 'Cancelled after error' : 'Cancelled';
    out.push({ tone: 'neutral', text: label });
  }
  const consent = consentWait(t);
  if (consent >= 1_500) out.push({ tone: 'wait', text: `Waited ${seconds(consent)} for your consent` });
  const mine = stageTimes(t), base = usual.turns[shapeOf(t)];
  if (base) {
    const slow = COMPARED.map(key => ({ key, value: mine[key], usual: base[key] }))
      .filter((x): x is { key: Compared; value: number; usual: number } => x.value != null && isSlow(x.value, x.usual))
      .sort((a, b) => (b.value - b.usual) - (a.value - a.usual));
    for (const { key, value, usual: u } of slow) {
      const big = biggest(t.calls);
      let why = '';
      if (key === 'send' && big?.requestBytes != null) {
        why = ` · ${bytes(big.requestBytes)}${big.images ? `, ${plural(big.images, 'image')}` : ''}`;
      } else if (key === 'think') {
        const cmdBytes = t.commands.reduce((sum, c) => sum + (c.outputBytes ?? 0), 0);
        if (cmdBytes > 16_000) why = ` · ${bytes(cmdBytes)} of command output`;
      }
      out.push({ tone: 'slow', stage: key, text: `${COMPARED_LABEL[key]} ${seconds(value)}, usual ${seconds(u)}${why}` });
    }
  }
  const cold = t.calls.find(c => c.tokens?.input != null && c.tokens.cached != null && c.tokens.input > 4_000 &&
    c.tokens.cached / c.tokens.input < 0.2);
  if (cold?.tokens) out.push({ tone: 'cost', text: `Cache miss: ${percent(cold.tokens.cached! / cold.tokens.input!)} cached` });
  const images = Math.max(0, ...t.calls.map(c => c.images ?? 0));
  if (images > 1) out.push({ tone: 'cost', text: `${images} screenshots in one request` });
  if (t.calls.length >= 3) out.push({ tone: 'neutral', text: `${t.calls.length} model calls` });
  if (t.steers.length) out.push({ tone: 'neutral', text: `${plural(t.steers.length, 'question')} steered in` });
  if (t.evidence.missing.length) out.push({ tone: 'evidence', text: `${plural(t.evidence.missing.length, 'event')} missing` });
  return out;
}

// ── Overview aggregations (dashboard plan, slice 6) ──────────────────────────

export interface OverviewSummary {
  turns: number;
  completed: number;
  stopped: number;
  failed: number;
  unknown: number;
  running: number;
  firstWord: number | null;
  firstWord90: number | null;
  total: number | null;
  total90: number | null;
  cost: ReturnType<typeof totalCost>;
  costPerTurn: number | null;
  cachedShare: number | null;
  missing: number;
}

export function overviewSummary(turns: TurnRecord[]): OverviewSummary {
  const done = turns.filter(t => t.outcome === 'completed');
  const costs = turns.map(t => turnCost(t).dollars);
  let inputSum = 0, cachedSum = 0;
  for (const t of turns) {
    if (t.tokens?.input != null && t.tokens.input > 0 && t.tokens.cached != null) {
      inputSum += t.tokens.input;
      cachedSum += t.tokens.cached;
    }
  }
  return {
    turns: turns.length,
    completed: done.length,
    stopped: turns.filter(t => t.outcome === 'cancelled').length,
    failed: turns.filter(t => t.outcome === 'failed').length,
    unknown: turns.filter(t => t.outcome === 'unknown').length,
    running: turns.filter(t => t.outcome === 'running').length,
    firstWord: median(done.map(t => t.firstWordMS)),
    firstWord90: p90(done.map(t => t.firstWordMS)),
    total: median(done.map(t => t.totalMS)),
    total90: p90(done.map(t => t.totalMS)),
    cost: totalCost(turns),
    costPerTurn: median(costs),
    cachedShare: inputSum > 0 ? cachedSum / inputSum : null,
    missing: turns.filter(t => t.evidence.missing.length > 0).length,
  };
}

export type OverviewStageKey = Compared | 'consent';

export interface TimeByKindRow {
  kind: TurnKind;
  label: string;
  n: number;
  parts: { key: OverviewStageKey; label: string; group: Group; ms: number }[];
}

const OVERVIEW_STAGE_KEYS: OverviewStageKey[] = ['transcribe', 'prepare', 'send', 'think', 'write', 'run', 'consent'];
const OVERVIEW_STAGE_LABEL: Record<OverviewStageKey, string> = { ...COMPARED_LABEL, consent: 'Waiting for consent' };
const OVERVIEW_STAGE_GROUP: Record<OverviewStageKey, Group> = { ...COMPARED_GROUP, consent: 'wait' };

/** Median of each stage per kind of completed turn, for "Where the time goes". */
export function overviewTimeByKind(turns: TurnRecord[]): TimeByKindRow[] {
  const out: TimeByKindRow[] = [];
  for (const kind of ['answer', 'search', 'command'] as const) {
    const done = turns.filter(t => t.outcome === 'completed' && t.kind === kind);
    if (!done.length) continue;
    const rows = done.map(t => {
      const s = stageTimes(t);
      const c = consentWait(t);
      return { ...s, consent: c > 0 ? c : undefined };
    });
    const parts: TimeByKindRow['parts'] = [];
    for (const key of OVERVIEW_STAGE_KEYS) {
      const ms = median(rows.map(r => r[key]));
      if (ms != null && ms > 0) {
        parts.push({ key, label: OVERVIEW_STAGE_LABEL[key], group: OVERVIEW_STAGE_GROUP[key], ms });
      }
    }
    if (parts.length) out.push({ kind, label: KIND_LABEL[kind], n: done.length, parts });
  }
  return out;
}

export interface OverviewSpend {
  money: { fresh: number; cached: number; cacheWrite: number; output: number };
  pricedCalls: number;
  unpricedCalls: number;
  made: { screenshots: number; instructions: number; history: number; commandOutput: number; other: number };
  compositionCalls: number;
  fallbackCalls: number;
}

/** Where API-equivalent cost went by token type, and what requests carried by bytes. */
export function overviewSpend(turns: TurnRecord[]): OverviewSpend {
  const money = { fresh: 0, cached: 0, cacheWrite: 0, output: 0 };
  const made = { screenshots: 0, instructions: 0, history: 0, commandOutput: 0, other: 0 };
  let pricedCalls = 0, unpricedCalls = 0, compositionCalls = 0, fallbackCalls = 0;

  for (const t of turns) {
    const price = priceFor(t.model);
    for (const c of t.calls) {
      if (c.composition) {
        compositionCalls++;
        made.screenshots += c.composition.screenshotBytes;
        made.instructions += c.composition.instructionsBytes;
        made.history += c.composition.historyTextBytes;
        made.commandOutput += c.composition.commandOutputBytes;
      } else if (c.requestBytes != null || c.imageBytes != null) {
        fallbackCalls++;
        const imgs = c.imageBytes ?? 0;
        const req = c.requestBytes ?? imgs;
        made.screenshots += imgs;
        made.other += Math.max(0, req - imgs);
      }

      if (price && c.tokens && c.tokens.input != null && c.tokens.output != null) {
        pricedCalls++;
        const cached = c.tokens.cached ?? 0;
        const cacheWrite = c.tokens.cacheWrite ?? 0;
        const fresh = Math.max(0, c.tokens.input - cached - cacheWrite);
        money.fresh += (fresh * price.input) / 1_000_000;
        money.cached += (cached * price.input * price.cachedReadRate) / 1_000_000;
        money.cacheWrite += (cacheWrite * price.input * price.cacheWriteRate) / 1_000_000;
        money.output += (c.tokens.output * price.output) / 1_000_000;
      } else {
        unpricedCalls++;
      }
    }
  }
  return { money, pricedCalls, unpricedCalls, made, compositionCalls, fallbackCalls };
}

export interface DailyPoint {
  day: string;
  at: number;
  firstWord: number | null;
  cost: number | null;
  n: number;
}

/** Daily median first-word latency and API-equivalent cost per turn. */
export function overviewDaily(turns: TurnRecord[]): DailyPoint[] {
  const byDay = new Map<string, TurnRecord[]>();
  for (const t of turns) {
    if (!t.at) continue;
    const d = new Date(t.at);
    if (Number.isNaN(d.getTime())) continue;
    const key = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    const list = byDay.get(key) ?? [];
    list.push(t);
    byDay.set(key, list);
  }
  return [...byDay.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([day, list]) => ({
    day,
    at: Date.parse(`${day}T12:00:00`),
    firstWord: median(list.filter(t => t.outcome === 'completed').map(t => t.firstWordMS)),
    cost: median(list.map(t => turnCost(t).dollars)),
    n: list.length,
  }));
}

export interface BuildMarker {
  build: string;
  label: string;
  at: number;
}

/** First-seen timestamp for each distinct recorded build (excluding the baseline build if multiple exist). */
export function buildMarkers(turns: TurnRecord[]): BuildMarker[] {
  const firstSeen = new Map<string, number>();
  for (const t of turns) {
    if (!t.build || !t.at) continue;
    const ms = Date.parse(t.at);
    if (!Number.isFinite(ms)) continue;
    const prev = firstSeen.get(t.build);
    if (prev == null || ms < prev) firstSeen.set(t.build, ms);
  }
  const ordered = [...firstSeen.entries()]
    .sort(([, a], [, b]) => a - b)
    .map(([build, at]) => ({ build, label: build.slice(0, 8), at }));
  return ordered.length >= 2 ? ordered.slice(1) : [];
}

/** Most recent recorded build and its first turn timestamp, for the "Since build" period picker. */
export function latestBuild(turns: TurnRecord[], writerBuildID?: string | null): BuildMarker | null {
  const seen = new Map<string, { first: number; last: number }>();
  for (const t of turns) {
    if (!t.build || !t.at) continue;
    const ms = Date.parse(t.at);
    if (!Number.isFinite(ms)) continue;
    const cur = seen.get(t.build);
    if (!cur) seen.set(t.build, { first: ms, last: ms });
    else {
      if (ms < cur.first) cur.first = ms;
      if (ms > cur.last) cur.last = ms;
    }
  }
  if (!seen.size) return null;
  if (writerBuildID && seen.has(writerBuildID)) {
    return { build: writerBuildID, label: writerBuildID.slice(0, 8), at: seen.get(writerBuildID)!.first };
  }
  const [build, range] = [...seen.entries()].sort(([, a], [, b]) => b.last - a.last)[0];
  return { build, label: build.slice(0, 8), at: range.first };
}

/** Clean human-readable axis ticks from 0 up to >= max. */
export function niceTicks(max: number, target = 5): { step: number; list: number[]; top: number } {
  const safeMax = Number.isFinite(max) && max > 0 ? max : 1;
  const raw = safeMax / Math.max(1, target);
  const mag = 10 ** Math.floor(Math.log10(raw));
  const step = ([1, 2, 2.5, 5, 10].map(m => m * mag).find(st => st >= raw) ?? 10 * mag);
  const list: number[] = [];
  for (let v = 0; list.length < 20; v += step) {
    list.push(+v.toFixed(10));
    if (v >= safeMax - step * 1e-6) break;
  }
  return { step, list, top: list[list.length - 1] || safeMax };
}

export const KIND_LABEL: Record<TurnKind, string> = { answer: 'Answer only', search: 'With web search', command: 'With commands' };
export const searches = (t: TurnRecord) => t.calls.reduce((sum, c) => sum + (c.webSearches ?? 0), 0);

/** "Voice · 1 command · web search" */
export function shape(t: TurnRecord): string {
  const n = searches(t);
  return [t.input === 'voice' ? 'Voice' : 'Typed', t.runtime === 'codex' ? 'Codex' : null,
    t.commands.length ? plural(t.commands.length, 'command') : null,
    n ? plural(n, 'web search', 'web searches') : null].filter(Boolean).join(' · ');
}

export const plural = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
export const friendly = (value: string) => value.replace(/([a-z])([A-Z])/g, '$1 $2').toLowerCase();
export const seconds = (ms: number | null | undefined) => ms == null ? '—' : ms < 1_000 ? `${Math.round(ms)} ms` :
  `${(ms / 1_000).toFixed(ms < 10_000 ? 1 : 0)} s`;

export function socketTimingLines(timing: TurnSocketTiming | null | undefined): string[] {
  if (!timing) return [];
  const offsets: [string, number | null][] = [
    ['local send', timing.sentMS], ['first frame', timing.firstFrameMS], ['provider metadata', timing.metadataMS],
    ['last frame before creation', timing.lastFrameBeforeCreatedMS === timing.firstFrameMS ||
      timing.lastFrameBeforeCreatedMS === timing.metadataMS ? null : timing.lastFrameBeforeCreatedMS],
    ['response.created', timing.createdMS],
  ];
  const parts = offsets.flatMap(([label, ms]) => ms === null ? [] : [`${label} +${seconds(ms)}`]);
  const provider = timing.provider;
  return [
    ...(parts.length ? [`WebSocket offsets · ${parts.join(' · ')}`] : []),
    ...(provider ? [[
      'Provider durations',
      provider.preInferenceMS !== null ? `pre-inference ${seconds(provider.preInferenceMS)}` : null,
      provider.totalMS !== null ? `total ${seconds(provider.totalMS)}` : null,
    ].filter(Boolean).join(' · ')] : []),
  ];
}

export const dollars = (d: number | null | undefined) => d == null ? '—' : d === 0 ? '$0' :
  d < 0.01 ? `$${d.toFixed(4)}` : d < 10 ? `$${d.toFixed(2)}` : `$${Math.round(d)}`;
export const count = (n: number | null | undefined) => n == null ? '—' : n >= 10_000 ? `${(n / 1_000).toFixed(0)}k` :
  n >= 1_000 ? `${(n / 1_000).toFixed(1)}k` : `${n}`;
export const percent = (x: number | null | undefined) => x == null || !Number.isFinite(x) ? '—' : `${Math.round(x * 100)}%`;
export const bytes = (b: number) => b >= 1_000_000 ? `${(b / 1_000_000).toFixed(1)} MB` : b >= 1_000 ? `${Math.round(b / 1_000)} KB` : `${b} B`;

/** "Today, 3:42 pm", "Yesterday, …", or "Wed 18 Nov, …" in local time. */
export function when(at: string | null, now = Date.now()): string {
  if (!at) return 'Time unknown';
  const d = new Date(at), midnight = new Date(now);
  midnight.setHours(0, 0, 0, 0);
  const day = d.getTime() >= midnight.getTime() ? 'Today' : d.getTime() >= midnight.getTime() - 86_400_000 ? 'Yesterday' :
    d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' });
  return `${day}, ${d.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' }).toLowerCase()}`;
}

// ── Live running-turn state (dashboard plan, slice 7) ────────────────────────

export interface LiveTurnState {
  stage: string;
  step: string | null;
  elapsedMS: number;
}

/** Current stage, step, and elapsed time for an in-flight turn (`outcome === 'running'`). */
export function liveTurnState(t: TurnRecord, now = Date.now()): LiveTurnState {
  const startedAt = t.at ? Date.parse(t.at) : NaN;
  const wallMS = Number.isFinite(startedAt) ? Math.max(0, now - startedAt) : 0;
  const elapsedMS = Math.max(turnEnd(t), wallMS);

  const pendingConsentIdx = t.commands.findIndex(c => c.consent?.askedMS != null && c.consent.answeredMS == null);
  if (pendingConsentIdx >= 0) {
    return { stage: 'Waiting for your consent', step: `Command ${pendingConsentIdx + 1}`, elapsedMS };
  }
  const runningCmdIdx = t.commands.findIndex(c => c.startMS != null && c.endMS == null);
  if (runningCmdIdx >= 0) {
    return { stage: 'Running a command', step: `Command ${runningCmdIdx + 1}`, elapsedMS };
  }
  const openCall = [...t.calls].reverse().find(c => c.finishedMS == null);
  if (openCall) {
    const step = `Model call ${openCall.index}`;
    if (openCall.firstTextMS != null) return { stage: 'Writing the answer', step, elapsedMS };
    if (openCall.webSearchIntervals?.some(w => w.finishedMS == null)) return { stage: 'Searching the web', step, elapsedMS };
    if (openCall.createdMS != null) return { stage: 'Reading and thinking', step, elapsedMS };
    if (openCall.sentMS != null) return { stage: 'Waiting for response start', step, elapsedMS };
    return { stage: 'Sending request', step, elapsedMS };
  }
  if (t.speech && t.speech.endMS == null) {
    return {
      stage: t.speech.firstAudioMS != null ? 'Speaking the answer' : 'Preparing speech',
      step: t.calls.length ? `After ${plural(t.calls.length, 'call')}` : null,
      elapsedMS,
    };
  }
  if (t.answer) {
    return { stage: 'Finishing up', step: t.calls.length ? plural(t.calls.length, 'call') : null, elapsedMS };
  }
  if (t.prep && t.prep.durationMS == null) {
    return { stage: 'Preparing request', step: null, elapsedMS };
  }
  if (t.voice && t.voice.transcribedMS == null) {
    return { stage: t.voice.keyUpMS != null ? 'Transcribing' : 'Listening', step: null, elapsedMS };
  }
  if (t.runtime === 'codex') {
    return { stage: t.lastStage ? friendly(t.lastStage) : 'Working', step: 'Codex', elapsedMS };
  }
  return {
    stage: t.lastStage ? friendly(t.lastStage) : 'Working',
    step: t.calls.length ? `Model call ${t.calls.length}` : null,
    elapsedMS,
  };
}

/** Newest in-flight turn for the selected source, if any. */
export function findRunningTurn(turns: TurnRecord[], source: TurnRecord['source']): TurnRecord | null {
  let best: TurnRecord | null = null;
  let bestAt = -Infinity;
  for (const t of turns) {
    if (t.source !== source || t.outcome !== 'running') continue;
    const ms = t.at ? Date.parse(t.at) : 0;
    const score = Number.isFinite(ms) ? ms : 0;
    if (!best || score >= bestAt) {
      best = t;
      bestAt = score;
    }
  }
  return best;
}

// ── History & Comparison (dashboard plan, slice 8) ──────────────────────────

export interface BuildCohort {
  build: string;
  label: string;
  n: number;
  completed: number;
  firstAt: number;
  lastAt: number;
}

/** Distinct recorded builds for a turn list, newest build first. */
export function availableBuilds(turns: TurnRecord[]): BuildCohort[] {
  const map = new Map<string, BuildCohort>();
  for (const t of turns) {
    if (!t.build) continue;
    const ms = t.at ? Date.parse(t.at) : NaN;
    const ts = Number.isFinite(ms) ? ms : 0;
    const existing = map.get(t.build);
    if (!existing) {
      map.set(t.build, {
        build: t.build,
        label: t.build.slice(0, 8),
        n: 1,
        completed: t.outcome === 'completed' ? 1 : 0,
        firstAt: ts,
        lastAt: ts,
      });
    } else {
      existing.n++;
      if (t.outcome === 'completed') existing.completed++;
      if (ts && (!existing.firstAt || ts < existing.firstAt)) existing.firstAt = ts;
      if (ts && ts > existing.lastAt) existing.lastAt = ts;
    }
  }
  return [...map.values()].sort((a, b) => b.lastAt - a.lastAt || b.n - a.n);
}

export interface MetricDelta {
  base: number | null;
  next: number | null;
  diff: number | null;
  pct: number | null;
  tone: 'ok' | 'bad' | 'neutral';
}

export function metricDelta(
  base: number | null,
  next: number | null,
  lowerIsBetter: boolean,
  minSignificantPct = 0.03,
): MetricDelta {
  if (base == null || next == null || !Number.isFinite(base) || !Number.isFinite(next)) {
    return { base, next, diff: null, pct: null, tone: 'neutral' };
  }
  const diff = next - base;
  const pct = base !== 0 ? diff / Math.abs(base) : null;
  const rel = pct != null ? Math.abs(pct) : Math.abs(diff);
  if (diff === 0 || rel < minSignificantPct) {
    return { base, next, diff, pct, tone: 'neutral' };
  }
  const improved = lowerIsBetter ? diff < 0 : diff > 0;
  return { base, next, diff, pct, tone: improved ? 'ok' : 'bad' };
}

export interface StageComparison {
  key: OverviewStageKey;
  label: string;
  group: Group;
  base: number | null;
  next: number | null;
  delta: MetricDelta;
}

export interface KindComparison {
  kind: TurnKind;
  label: string;
  baseN: number;
  nextN: number;
  firstWord: MetricDelta;
  total: MetricDelta;
}

export interface CohortComparison {
  base: OverviewSummary;
  next: OverviewSummary;
  completionRate: MetricDelta;
  firstWord: MetricDelta;
  firstWord90: MetricDelta;
  total: MetricDelta;
  total90: MetricDelta;
  costPerTurn: MetricDelta;
  totalCost: MetricDelta;
  cachedShare: MetricDelta;
  stages: StageComparison[];
  byKind: KindComparison[];
}

function stageMedians(turns: TurnRecord[]): Record<OverviewStageKey, number | null> {
  const done = turns.filter(t => t.outcome === 'completed');
  const rows = done.map(t => {
    const s = stageTimes(t);
    const c = consentWait(t);
    return { ...s, consent: c > 0 ? c : undefined };
  });
  return Object.fromEntries(
    OVERVIEW_STAGE_KEYS.map(key => [key, median(rows.map(r => r[key]))]),
  ) as Record<OverviewStageKey, number | null>;
}

/** Side-by-side comparison of two cohorts (two builds or two time periods). */
export function compareCohorts(baseTurns: TurnRecord[], nextTurns: TurnRecord[]): CohortComparison {
  const base = overviewSummary(baseTurns);
  const next = overviewSummary(nextTurns);
  const baseRate = base.turns > 0 ? base.completed / base.turns : null;
  const nextRate = next.turns > 0 ? next.completed / next.turns : null;

  const baseStages = stageMedians(baseTurns);
  const nextStages = stageMedians(nextTurns);
  const stages: StageComparison[] = OVERVIEW_STAGE_KEYS
    .map(key => ({
      key,
      label: OVERVIEW_STAGE_LABEL[key],
      group: OVERVIEW_STAGE_GROUP[key],
      base: baseStages[key],
      next: nextStages[key],
      delta: metricDelta(baseStages[key], nextStages[key], true),
    }))
    .filter(row => row.base != null || row.next != null);

  const byKind: KindComparison[] = (['answer', 'search', 'command'] as const)
    .map(kind => {
      const b = baseTurns.filter(t => t.outcome === 'completed' && t.kind === kind);
      const n = nextTurns.filter(t => t.outcome === 'completed' && t.kind === kind);
      return {
        kind,
        label: KIND_LABEL[kind],
        baseN: b.length,
        nextN: n.length,
        firstWord: metricDelta(median(b.map(t => t.firstWordMS)), median(n.map(t => t.firstWordMS)), true),
        total: metricDelta(median(b.map(t => t.totalMS)), median(n.map(t => t.totalMS)), true),
      };
    })
    .filter(row => row.baseN > 0 || row.nextN > 0);

  return {
    base,
    next,
    completionRate: metricDelta(baseRate, nextRate, false, 0.01),
    firstWord: metricDelta(base.firstWord, next.firstWord, true),
    firstWord90: metricDelta(base.firstWord90, next.firstWord90, true),
    total: metricDelta(base.total, next.total, true),
    total90: metricDelta(base.total90, next.total90, true),
    costPerTurn: metricDelta(base.costPerTurn, next.costPerTurn, true),
    totalCost: metricDelta(base.cost.dollars, next.cost.dollars, true),
    cachedShare: metricDelta(base.cachedShare, next.cachedShare, false, 0.01),
    stages,
    byKind,
  };
}

