// Replays a recorded answer at Oko's pace. No DOM.
//
//   answer.events (ms since the request)            buildTimeline(answer)
//     text       answer prose, as it streamed  ──►    speech  [{ text, start, end, beat? }]  one queue, in arrival order
//     spoken     what Oko's speech says of it          items   [{ t, kind: 'statement' | 'lift', raw | markdown, beat, index }]
//     statement  one oko statement (answer or          waits   [{ from, to }]  the voice had nothing to say yet
//                commentary; Oko ignores commentary)   facts   first sound, first part, waits, late parts
//
// Pacing follows Oko: each sentence lasts words ÷ 2.5 seconds, clamped to 1.2–4.5 s (StagePacer's
// reading estimate); a say() starts when it has arrived and the sentence before it has finished;
// parts after a say() appear when that sentence starts, a little apart; parts before any say()
// appear as they arrive. A lifted block appears once the voice has reached it. With a recorded
// voice (options.seconds, from a run's voice/index.json), a sentence lasts as long as its clip.
import { parseStatement } from './spec.js';

export const readingSeconds = (text) => Math.min(4.5, Math.max(1.2, String(text).trim().split(/\s+/).filter(Boolean).length / 2.5));
const STAGGER = 0.18;
const WAIT = 0.15; // shorter gaps between sentences aren't heard as waiting

function sayText(raw) {
  const r = parseStatement(raw);
  if (r.error) return null;
  const arg = r.action.args.find((a) => a.name === 'text') || r.action.args.find((a) => a.name === null);
  return arg?.value.type === 'string' ? arg.value.value : null;
}

/** Splits streamed prose into sentences, each timed by the delta that completed it. */
function sentences(events) {
  const out = [];
  let buffer = '', seq = 0;
  for (const e of events) {
    buffer += e.text;
    for (;;) {
      const m = /[.!?…](?=["')\]]*\s)|\n/.exec(buffer);
      if (!m) break;
      const cut = m.index + m[0].length;
      const text = buffer.slice(0, cut).trim();
      buffer = buffer.slice(cut);
      if (text) out.push({ text, arrival: e.ms / 1000, seq: e.seq + (seq++) / 1000 });
    }
  }
  if (buffer.trim() && events.length) out.push({ text: buffer.trim(), arrival: events[events.length - 1].ms / 1000, seq: events[events.length - 1].seq + 0.999 });
  return out;
}

/**
 * @param answer  a recorded answer ({ events })
 * @param options.lift  liftableBlocks from markdown.js, to time code, tables and equations in the prose
 * @param options.seconds  (text) → a sentence's spoken length, or undefined to estimate it
 */
export function buildTimeline(answer, { lift, seconds } = {}) {
  const events = (answer.events || []).map((e, seq) => ({ ...e, seq }));
  const spokenEvents = events.filter((e) => e.type === 'spoken');
  const proseEvents = spokenEvents.length ? spokenEvents : events.filter((e) => e.type === 'text');

  // 1. One speech queue: prose sentences and say() beats, in arrival order.
  const speech = sentences(proseEvents).map((s) => ({ ...s, kind: 'prose' }));
  const statements = [];
  const partials = [];
  let beat = -1;
  for (const e of events) {
    if (e.type === 'partialStatement') {
      if (e.source && e.source !== 'answer') continue;
      partials.push({ ...e, beat: Math.max(0, beat), arrival: e.ms / 1000 });
      continue;
    }
    if (e.type !== 'statement') continue;
    const isSay = /^\s*say\s*\(/.test(e.raw);
    if (e.source && e.source !== 'answer') { statements.push({ ...e, ignored: true, arrival: e.ms / 1000 }); continue; }
    if (isSay) {
      beat++;
      const text = sayText(e.raw);
      if (text) speech.push({ kind: 'say', text, arrival: e.ms / 1000, seq: e.seq, beat });
    }
    statements.push({ ...e, isSay, beat, arrival: e.ms / 1000 });
  }
  speech.sort((a, b) => a.seq - b.seq);

  // 2. Play it: a sentence starts when it has arrived and the one before has finished.
  let cursor = 0;
  const waits = [];
  const beats = [];
  for (const s of speech) {
    const start = Math.max(s.arrival, cursor);
    if (cursor > 0 && start - cursor > WAIT) waits.push({ from: cursor, to: start });
    s.start = start;
    s.end = start + (seconds?.(s.text) ?? readingSeconds(s.text));
    cursor = s.end;
    if (s.kind === 'say') beats[s.beat] = s;
  }

  // 3. When each statement shows.
  const items = [];
  const perBeat = new Map();
  let lateParts = 0;
  for (const st of statements) {
    if (st.ignored) continue;
    let t = st.arrival;
    const owner = beats[st.beat];
    if (st.isSay) t = owner ? owner.start : st.arrival;
    else if (owner) {
      const n = perBeat.get(st.beat) || 0;
      perBeat.set(st.beat, n + 1);
      t = Math.max(st.arrival, owner.start + n * STAGGER);
      if (st.arrival > owner.end) lateParts++;
    }
    items.push({ t, kind: 'statement', raw: st.raw, index: st.index ?? st.seq, beat: Math.max(0, st.beat), isSay: st.isSay, arrival: st.arrival });
  }
  // Attach recorded partial statements before their completed statement arrives,
  // never earlier than the owning beat's say()/canvas() start.
  const completedAt = new Map(items.filter((i) => i.kind === 'statement').map((i) => [i.index, i.t]));
  for (const p of partials) {
    const owner = beats[p.beat];
    const t = Math.max(p.arrival, owner ? owner.start : 0);
    const done = completedAt.get(p.index);
    if (done !== undefined && t >= done) continue;
    items.push({ t, kind: 'partial', raw: p.raw, index: p.index, beat: Math.max(0, p.beat), isSay: false, arrival: p.arrival });
  }

  // 4. Lifted prose blocks appear once the voice has reached them.
  if (lift) {
    const textEvents = events.filter((e) => e.type === 'text');
    let full = '';
    const marks = [];
    for (const e of textEvents) { full += e.text; marks.push({ end: full.length, t: e.ms / 1000 }); }
    lift(full).forEach((b, i) => {
      const arrival = (marks.find((m) => m.end >= b.end) || marks[marks.length - 1] || { t: 0 }).t;
      const before = speech.filter((s) => s.arrival <= arrival);
      const reached = before.length ? before[before.length - 1].end : arrival;
      const beatNow = Math.max(0, beats.filter((s) => s && s.start <= arrival).length - 1);
      items.push({ t: Math.max(arrival, reached), kind: 'lift', markdown: b.markdown, index: `lift-${i}`, beat: beatNow, arrival });
    });
  }
  items.sort((a, b) => a.t - b.t || (a.arrival ?? 0) - (b.arrival ?? 0));

  const parts = items.filter((i) => !i.isSay && i.kind !== 'partial');
  const partialItems = items.filter((i) => i.kind === 'partial');
  const duration = Math.max(cursor, ...items.map((i) => i.t), 0) + 1;
  const facts = {
    firstSound: speech.length ? speech[0].start : null,
    firstPart: parts.length ? parts[0].t : null,
    firstPartial: partialItems.length ? partialItems[0].t : null,
    speechEnd: cursor,
    waits: waits.length,
    waitSeconds: waits.reduce((s, w) => s + (w.to - w.from), 0),
    longestWait: waits.reduce((m, w) => Math.max(m, w.to - w.from), 0),
    lateParts,
    ignored: statements.filter((s) => s.ignored).length,
  };
  return {
    items,
    speech,
    waits,
    duration,
    facts,
    /** The current beat at a time: which say() is playing (0 before the first). */
    beatAt: (t) => Math.max(0, beats.filter((s) => s && s.start <= t).length - 1),
    captionAt: (t) => speech.find((s) => s.start <= t && t < s.end) || null,
  };
}

/** A made-up answer for an example block: the opener, then a statement every 0.45 s. */
export function exampleAnswer(opener, statements) {
  const events = [{ ms: 600, type: 'text', text: `${opener}\n\n` }];
  statements.forEach((raw, i) => events.push({ ms: 900 + i * 450, type: 'statement', raw, source: 'answer', index: i }));
  return { events };
}
