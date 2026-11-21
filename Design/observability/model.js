// What the dashboard derives from turn records: timeline segments, costs, usual times and why-chips.
// Pure functions, so the viewer port can reuse them unchanged.
//
// A voice turn with one command, as segments (ms from key-down):
//
//   Voice         you 0–2100 · transcribe 2100–2480
//   Preparation   capture 2480–2720 · encode 2720–2760 · build 2760–2780
//   Model call 1  connect · upload 2780–3600 · accept –3900 · think –5400 · write (the command) –5600
//   Command 1     consent 5620–9620 · run 9630–11450
//   Model call 2  upload · accept · think · write (the answer)
//   Speech        preparing (overlaps writing) · speaking until the end
//
// Gaps of 80 ms or more between consecutive steps become "unaccounted" segments.

import { PRICES } from './data.js';

export const STAGES = {
  you: { label: 'You speaking', group: 'you' },
  transcribe: { label: 'Transcription finishing', group: 'voice' },
  capture: { label: 'Screen capture', group: 'mac', stage: 'prep' },
  encode: { label: 'Encoding the screenshot', group: 'mac', stage: 'prep' },
  assemble: { label: 'Building the request', group: 'mac', stage: 'prep' },
  connect: { label: 'Connecting', group: 'net', stage: 'upload' },
  upload: { label: 'Local send', group: 'net' },
  accept: { label: 'Waiting for response start', group: 'ai1' },
  think: { label: 'Reading and thinking', group: 'ai2' },
  search: { label: 'Searching the web', group: 'search' },
  write: { label: 'Writing', group: 'ai3' },
  consent: { label: 'Waiting for your consent', group: 'wait' },
  run: { label: 'Running the command', group: 'mac' },
  action: { label: 'Acting on the Mac', group: 'mac' },
  speechPrep: { label: 'Preparing speech', group: 'voice' },
  speech: { label: 'Speaking', group: 'voice' },
  retry: { label: 'Offline, retrying', group: 'bad' },
  open: { label: 'No end recorded', group: 'unknown' },
  gap: { label: 'Unaccounted', group: 'gap' },
};

/** The legend, in the order the parts appear in a turn. */
export const GROUPS = [
  { id: 'voice', label: 'Voice in and out' }, { id: 'mac', label: 'Oko on the Mac' }, { id: 'net', label: 'Connection and local send' },
  { id: 'ai1', label: 'Waiting for response start' }, { id: 'ai2', label: 'Reading and thinking' }, { id: 'ai3', label: 'Writing' },
  { id: 'search', label: 'Web search' }, { id: 'wait', label: 'Waiting on you' },
];

/** The stages compared against usual times, with what to say about a slow one. */
export const COMPARED = ['transcribe', 'prep', 'upload', 'accept', 'think', 'search', 'write', 'run', 'speechStart'];
const COMPARED_LABEL = { prep: 'Preparing', upload: 'Local send', accept: 'Waiting for response start', think: 'Thinking', search: 'Web search',
  write: 'Writing', run: 'Command', transcribe: 'Transcription', speechStart: 'Speech start' };

export const kindOf = t => t.commands.length ? 'command' : t.calls.some(c => c.searches.length) ? 'search' : 'answer';
export const KIND_LABEL = { answer: 'Answer only', search: 'With web search', command: 'With commands' };
/** Turns compared with each other: same build and the same tools. A new build gets its own baseline. */
export const shapeOf = t => `${t.build}/${kindOf(t)}`;
/** Fewer similar turns than this and there is no usual time: a turn would mostly be compared with itself. */
export const MIN_SAMPLE = 4;

export function segments(t) {
  const out = [];
  const add = (lane, stage, start, end, extra = {}) => { if (end != null && start != null && end > start) out.push({ lane, stage, start, end, ...extra }); };
  if (t.voice) { add('Voice', 'you', 0, t.voice.keyUpMS); add('Voice', 'transcribe', t.voice.keyUpMS, t.voice.transcribedMS); }
  const p = t.prep; let at = p.startMS;
  add('Preparation', 'capture', at, at += p.captureMS); add('Preparation', 'encode', at, at += p.encodeMS); add('Preparation', 'assemble', at, at += p.buildMS);
  const chain = [[p.startMS, at, 'Preparation']];
  t.calls.forEach((c, i) => {
    const lane = `Model call ${c.index}`; const o = c.startMS; const ref = { call: i };
    add(lane, 'connect', o, o + c.connectMS, ref); add(lane, 'upload', o + c.connectMS, o + c.sentMS, ref);
    if (c.createdMS == null) {
      if (c.finishedMS != null) add(lane, 'retry', o + c.sentMS, o + c.finishedMS, ref);
      else add(lane, 'open', o + c.sentMS, o + c.endHintMS, ref);
    } else {
      add(lane, 'accept', o + c.sentMS, o + c.createdMS, ref);
      let think = o + c.createdMS;
      for (const s of c.searches) { add(lane, 'think', think, o + s.startMS, ref); add(lane, 'search', o + s.startMS, o + s.endMS, { ...ref, query: s.query }); think = o + s.endMS; }
      if (c.finishedMS == null) add(lane, 'open', think, o + c.endHintMS, ref);
      else if (c.firstTextMS != null) { add(lane, 'think', think, o + c.firstTextMS, ref); add(lane, 'write', o + c.firstTextMS, o + c.finishedMS, ref); }
      else { add(lane, 'think', think, o + c.firstOutputMS, ref); add(lane, 'write', o + c.firstOutputMS, o + c.finishedMS, { ...ref, command: true }); }
    }
    chain.push([o, o + (c.finishedMS ?? c.endHintMS), lane]);
    const cmd = t.commands.find(x => x.callIndex === c.index);
    if (cmd) {
      const lane2 = `Command ${t.commands.indexOf(cmd) + 1}`; const ref2 = { command: t.commands.indexOf(cmd) };
      if (cmd.consent) add(lane2, 'consent', cmd.consent.askedMS, cmd.consent.answeredMS, ref2);
      add(lane2, 'run', cmd.startMS, cmd.endMS, ref2);
      chain.push([cmd.consent?.askedMS ?? cmd.startMS, cmd.endMS, lane2]);
    }
  });
  for (const a of t.actions) add('On the Mac', 'action', a.atMS - 40, a.atMS, { action: a });
  if (t.speech) { add('Speech', 'speechPrep', t.speech.startMS, t.speech.firstAudioMS, { overlap: true }); add('Speech', 'speech', t.speech.firstAudioMS, t.speech.endMS); }
  for (let i = 1; i < chain.length; i += 1) {
    const [, prevEnd] = chain[i - 1]; const [start, , lane] = chain[i];
    if (start - prevEnd >= 80) add(lane, 'gap', prevEnd, start);
  }
  if (t.voice && p.startMS - t.voice.transcribedMS >= 80) add('Preparation', 'gap', t.voice.transcribedMS, p.startMS);
  return out;
}

export const LANES = t => [...new Set(segments(t).map(s => s.lane))];

/** Milliseconds per compared stage for one turn. Missing stages are absent, not zero. */
export function stageTimes(t) {
  const sum = {};
  for (const s of segments(t)) {
    const key = STAGES[s.stage].stage ?? s.stage;
    if (s.stage === 'you' || s.stage === 'gap' || s.stage === 'speech' || s.stage === 'speechPrep') continue;
    sum[key] = (sum[key] ?? 0) + (s.end - s.start);
  }
  if (t.speech && t.answer) sum.speechStart = t.speech.firstAudioMS - t.answer.shownMS;
  return sum;
}

export function callCost(c, model) {
  const price = PRICES[model]; if (!c.tokens || !price) return null;
  const { input, cached, cacheWrite, output } = c.tokens; const fresh = input - cached - cacheWrite;
  return (fresh * price.input + cached * price.input * price.cachedRate + cacheWrite * price.input * price.writeRate + output * price.output) / 1e6;
}

/** Cost of a turn and whether every call reported its tokens. */
export function turnCost(t) {
  const each = t.calls.map(c => callCost(c, t.model));
  const known = each.filter(x => x != null);
  return { dollars: known.length ? known.reduce((a, b) => a + b, 0) : null, partial: known.length < each.length };
}

export function tokens(t) {
  const sum = { input: 0, cached: 0, cacheWrite: 0, output: 0, reasoning: 0, known: true };
  for (const c of t.calls) { if (!c.tokens) { sum.known = false; continue; } for (const k of Object.keys(c.tokens)) sum[k] += c.tokens[k]; }
  return sum;
}

export const median = xs => { const v = xs.filter(x => x != null).sort((a, b) => a - b); if (!v.length) return null; const m = v.length >> 1; return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2; };
export const p90 = xs => { const v = xs.filter(x => x != null).sort((a, b) => a - b); return v.length ? v[Math.ceil(0.9 * v.length) - 1] : null; };

/** The median of each stage for each shape of turn. Completed turns only. */
export function usualTimes(turns) {
  const by = {};
  for (const t of turns) { if (t.outcome !== 'completed') continue; const k = shapeOf(t); (by[k] ??= []).push(stageTimes(t)); }
  const out = {};
  for (const [k, rows] of Object.entries(by)) { if (rows.length < MIN_SAMPLE) continue; out[k] = { n: rows.length }; for (const s of COMPARED) out[k][s] = median(rows.map(r => r[s])); }
  return out;
}

/** Milliseconds per stage inside one model call. */
export function callTimes(t, c) {
  const sum = {};
  for (const s of segments(t)) if (s.lane === `Model call ${c.index}` && s.stage !== 'gap') { const k = STAGES[s.stage].stage ?? s.stage; sum[k] = (sum[k] ?? 0) + s.end - s.start; }
  return sum;
}

/** The median of each stage for the Nth call of turns of the same kind, so call 2 is compared with other second calls. */
export function usualCallTimes(turns) {
  const by = {};
  for (const t of turns) { if (t.outcome !== 'completed') continue; for (const c of t.calls) (by[`${shapeOf(t)}#${c.index}`] ??= []).push(callTimes(t, c)); }
  const out = {};
  for (const [k, rows] of Object.entries(by)) { if (rows.length < MIN_SAMPLE) continue; out[k] = { n: rows.length }; for (const s of ['upload', 'accept', 'think', 'search', 'write']) out[k][s] = median(rows.map(r => r[s])); }
  return out;
}

/** Short reasons a turn stands out, most important first. Each names the stage, its time and the usual time. */
export function chips(t, usual) {
  const out = [];
  if (t.outcome === 'failed') out.push({ tone: 'bad', icon: 'alert', text: `Failed: ${t.failure}` });
  if (t.outcome === 'unknown') out.push({ tone: 'evidence', icon: 'help', text: `${t.evidence.missing.length} events missing` });
  if (t.outcome === 'stopped') out.push({ tone: 'neutral', icon: 'stop', text: 'Stopped by you' });
  const consent = t.commands.reduce((a, c) => a + (c.consent ? c.consent.answeredMS - c.consent.askedMS : 0), 0);
  if (consent >= 1_500) out.push({ tone: 'wait', icon: 'hand', text: `Waited ${seconds(consent)} for your consent`, stage: 'consent' });
  const mine = stageTimes(t); const base = usual[shapeOf(t)] ?? {};
  const slow = COMPARED.map(s => ({ s, v: mine[s], u: base[s] })).filter(x => x.v != null && x.u != null && x.v > 2 * x.u && x.v - x.u >= 500)
    .sort((a, b) => (b.v - b.u) - (a.v - a.u));
  for (const { s, v, u } of slow) {
    let why = '';
    const big = t.calls.reduce((m, c) => (sentBytes(c) > sentBytes(m) ? c : m), t.calls[0]);
    if (s === 'upload') why = ` · ${bytes(sentBytes(big))}, ${big.images} ${big.images === 1 ? 'image' : 'images'}`;
    if (s === 'think') { const out2 = t.commands.reduce((a, c) => a + c.outputBytes, 0); if (out2 > 16_000) why = ` · ${bytes(out2)} of command output`; }
    out.push({ tone: 'slow', icon: 'clock', text: `${COMPARED_LABEL[s]} ${seconds(v)}, usual ${seconds(u)}${why}`, stage: s });
  }
  const cold = t.calls.find(c => c.tokens && c.tokens.input > 4_000 && c.tokens.cached / c.tokens.input < 0.2);
  if (cold) out.push({ tone: 'cost', icon: 'coin', text: `Cache miss: ${percent(cold.tokens.cached / cold.tokens.input)} cached` });
  const many = Math.max(...t.calls.map(c => c.images));
  if (many > 1) out.push({ tone: 'cost', icon: 'photo', text: `${many} screenshots in one request` });
  if (t.calls.length >= 3) out.push({ tone: 'neutral', icon: 'steps', text: `${t.calls.length} model calls` });
  if (t.outcome !== 'unknown' && t.evidence.missing.length) out.push({ tone: 'evidence', icon: 'help', text: `${t.evidence.missing.length} events missing` });
  return out;
}

export const sentBytes = c => c.sent.instructions + c.sent.history + c.sent.screenshots + c.sent.commandOutput;

export function summary(turns) {
  const done = turns.filter(t => t.outcome === 'completed');
  const costs = turns.map(t => turnCost(t).dollars);
  const tk = turns.map(tokens).filter(x => x.known);
  const input = tk.reduce((a, b) => a + b.input, 0);
  return {
    turns: turns.length, completed: done.length,
    stopped: turns.filter(t => t.outcome === 'stopped').length, failed: turns.filter(t => t.outcome === 'failed').length,
    unknown: turns.filter(t => t.outcome === 'unknown').length,
    firstWord: median(done.map(t => t.firstWordMS)), firstWord90: p90(done.map(t => t.firstWordMS)),
    total: median(done.map(t => t.totalMS)), total90: p90(done.map(t => t.totalMS)),
    cost: costs.reduce((a, b) => a + (b ?? 0), 0), costPerTurn: median(costs),
    cachedShare: input ? tk.reduce((a, b) => a + b.cached, 0) / input : null,
    missing: turns.filter(t => t.evidence.missing.length).length,
  };
}

/** Median of each stage across turns of one kind, for the "where the time goes" bars. */
export function composition(turns) {
  const out = {};
  for (const kind of ['answer', 'search', 'command']) {
    const rows = turns.filter(t => t.outcome === 'completed' && kindOf(t) === kind).map(t => {
      const s = stageTimes(t);
      const consent = t.commands.reduce((a, c) => a + (c.consent ? c.consent.answeredMS - c.consent.askedMS : 0), 0);
      return { ...s, consent: consent || undefined };
    });
    if (!rows.length) continue;
    const keys = ['transcribe', 'prep', 'upload', 'accept', 'think', 'search', 'write', 'run', 'consent'];
    out[kind] = { n: rows.length, parts: keys.map(k => ({ key: k, ms: median(rows.map(r => r[k] ?? (k === 'search' || k === 'run' || k === 'consent' || k === 'transcribe' ? null : 0))) })).filter(p => p.ms) };
  }
  return out;
}

/** Where a period's money went, by token type, and what its requests were made of, by bytes. */
export function spend(turns) {
  const money = { fresh: 0, cached: 0, cacheWrite: 0, output: 0 }; const made = { screenshots: 0, instructions: 0, history: 0, commandOutput: 0 };
  for (const t of turns) for (const c of t.calls) {
    for (const k of Object.keys(made)) made[k] += c.sent[k];
    const price = PRICES[t.model]; if (!c.tokens || !price) continue;
    const { input, cached, cacheWrite, output } = c.tokens;
    money.fresh += (input - cached - cacheWrite) * price.input / 1e6; money.cached += cached * price.input * price.cachedRate / 1e6;
    money.cacheWrite += cacheWrite * price.input * price.writeRate / 1e6; money.output += output * price.output / 1e6;
  }
  return { money, made };
}

export function daily(turns) {
  const days = new Map();
  for (const t of turns) { const k = new Date(t.at).toLocaleDateString('en-CA'); (days.get(k) ?? days.set(k, []).get(k)).push(t); }
  return [...days.entries()].sort().map(([day, list]) => ({ day, at: Date.parse(`${day}T12:00:00`),
    firstWord: median(list.filter(t => t.outcome === 'completed').map(t => t.firstWordMS)),
    cost: median(list.map(t => turnCost(t).dollars)), n: list.length }));
}

export const seconds = ms => ms == null ? '—' : ms < 1_000 ? `${Math.round(ms)} ms` : `${(ms / 1_000).toFixed(ms < 10_000 ? 1 : 0)} s`;
export const dollars = d => d == null ? '—' : d === 0 ? '$0' : d < 0.01 ? `$${d.toFixed(4)}` : d < 10 ? `$${d.toFixed(2)}` : `$${Math.round(d)}`;
export const count = n => n == null ? '—' : n >= 10_000 ? `${(n / 1_000).toFixed(0)}k` : n >= 1_000 ? `${(n / 1_000).toFixed(1)}k` : `${n}`;
export const percent = x => x == null ? '—' : `${Math.round(x * 100)}%`;
export const bytes = b => b >= 1_000_000 ? `${(b / 1_000_000).toFixed(1)} MB` : b >= 1_000 ? `${Math.round(b / 1_000)} KB` : `${b} B`;
