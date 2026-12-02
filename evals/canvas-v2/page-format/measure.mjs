// Scores the runs of the format test from their recorded replies. It reads only what the model
// wrote and when each piece of it arrived; nothing is drawn.
//
//   node measure.mjs <run folder>… [--json out.json] [--list]
//
// A run's format decides how its block is read (a run named "before" is read as "app"):
//
//   raw events (ms, text) ──► the reply as one string, with the time each character arrived
//        │
//        ├─► the oko block ──► app   statements, checked against spec.json
//        │                     say   the same, and an element may carry its sentence as `say="…"`
//        │                     bare  call lines checked against spec.json; the lines between them
//        │                           are tags, going into the canvas opened last
//        │                     page  tags, checked against the page rules in language.md
//        │                     all:  the same checks on what is inside a canvas, and on every
//        │                           name a mark or an add points at
//        └─► each sentence: when it was complete, and when everything it brings in was complete
//
// A fault is "skipped" when a piece would not appear or would swallow what follows, and "ignored"
// when Oko would drop one detail and draw the rest. An answer is valid when nothing is skipped.
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseBlock, validate } from '../../../Design/present/canvas/spec.js';

const here = dirname(fileURLToPath(import.meta.url));
const spec = JSON.parse(readFileSync(join(here, '..', '..', '..', 'Design', 'present', 'canvas', 'spec.json'), 'utf8'));

const RAW = new Set(['style', 'say', 'chart', 'diagram', 'equation', 'script']);
const VOID = new Set(['br', 'hr', 'img', 'input', 'meta', 'link', 'source', 'col', 'wbr', 'stat', 'icon']);
/** Left open, these swallow what follows them. */
const MUST_CLOSE = new Set(['card', 'steps', 'step', 'note', 'button', 'a', 'table', 'svg', 'add', 'canvas']);
const REMOVED = new Set(['script', 'form', 'input', 'select', 'textarea', 'iframe', 'object', 'embed', 'foreignobject', 'link', 'meta']);
const MARKS = new Set(['ring', 'highlight', 'point_cursor', 'dot', 'line', 'arrow', 'clear', 'text']);
const SHOWN = ['stat', 'card', 'steps', 'note', 'table', 'chart', 'diagram', 'svg', 'img', 'icon', 'button', 'a', 'equation'];
const CALL_LINE = /^\s*(?:wait_for|click|type_text|press_key|open|copy_to_clipboard|insert_here)\(.*\)\s*$/;
const NAME = /^([\w-]+)\.([\w-]+)(?::(.+))?$/;
const PARTS = ['html', 'chart', 'diagram', 'image', 'card'];
/** In the bare format a line that opens with a call's name is a call; every other line is tags. */
const CALL_START = new RegExp(`^\\s*(?:${Object.keys(spec.functions).join('|')})\\(`);
/** How each run's block is written. A run not listed is written the way it is named. */
const FAMILY = { before: 'app' };
/** Speech runs at about this many characters a second; used only to estimate a sentence's length. */
const SPOKEN_CHARS_PER_SECOND = 15;

function parseAttrs(inner) {
  const out = {};
  for (const m of inner.matchAll(/([^\s=\/"']+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g)) out[m[1].toLowerCase()] = m[2] ?? m[3] ?? m[4] ?? '';
  return out;
}

/** Text, open tags and close tags, in order. A raw element comes as one open tag with its content. */
function* tokens(src) {
  const lower = src.toLowerCase();
  let i = 0;
  while (i < src.length) {
    const lt = src.indexOf('<', i);
    if (lt < 0) { yield { type: 'text', text: src.slice(i), at: i }; return; }
    if (lt > i) yield { type: 'text', text: src.slice(i, lt), at: i };
    if (src.startsWith('<!--', lt)) { const e = src.indexOf('-->', lt); i = e < 0 ? src.length : e + 3; continue; }
    const m = /^<(\/?)([a-zA-Z][\w-]*)/.exec(src.slice(lt, lt + 64));
    if (!m) { yield { type: 'text', text: '<', at: lt }; i = lt + 1; continue; }
    let j = lt + m[0].length;
    for (let quote = null; j < src.length; j++) {
      const c = src[j];
      if (quote) { if (c === quote) quote = null; } else if (c === '"' || c === "'") quote = c; else if (c === '>') break;
    }
    const name = m[2].toLowerCase();
    if (j >= src.length) { yield { type: 'unfinished', name, at: lt }; return; }
    if (m[1]) { yield { type: 'close', name, at: lt, end: j + 1 }; i = j + 1; continue; }
    const inner = src.slice(lt + m[0].length, j);
    const selfClosed = /\/\s*$/.test(inner);
    const attrs = parseAttrs(inner);
    if (RAW.has(name) && !selfClosed) {
      const close = lower.indexOf(`</${name}>`, j + 1);
      if (close < 0) { yield { type: 'open', name, attrs, at: lt, end: src.length, raw: src.slice(j + 1), unclosed: true }; return; }
      yield { type: 'open', name, attrs, at: lt, end: close + name.length + 3, raw: src.slice(j + 1, close) };
      i = close + name.length + 3;
      continue;
    }
    yield { type: 'open', name, attrs, selfClosed, at: lt, end: j + 1 };
    i = j + 1;
  }
}

/** The labels a mark can name in a chart: the first column of each row that carries a number. */
function chartRows(csv) {
  return new Set(csv.split('\n').map((l) => l.split(',').map((c) => c.trim())).filter((c) => c.length > 1 && c[0]).map((c) => c[0]));
}
const chartHasNumbers = (csv) => csv.split('\n').some((l) => l.split(',').slice(1).some((c) => c.trim() !== '' && Number.isFinite(Number(c.trim()))));

class Answer {
  constructor() {
    this.faults = [];
    this.canvases = new Map(); // id → { ids: Set, charts: Map id → Set rows, parts: Map id → kind }
    this.shown = Object.fromEntries(SHOWN.map((k) => [k, 0]));
    this.markdownCards = 0;
    this.seen = new Set(); // parts already written once, so a second write is an update
    this.current = null; // the canvas opened last (bare format)
  }

  fault(level, kind, detail) { this.faults.push({ level, kind, detail: String(detail).slice(0, 120) }); }
  canvas(id) { return this.canvases.get(id) ?? this.canvases.set(id, { ids: new Set(), charts: new Map(), parts: new Map() }).get(id); }

  /** A name a mark or an add points at: the canvas, then the element or part, then a chart row. */
  resolve(value, where, { app = false } = {}) {
    const m = NAME.exec(value);
    if (!m) return;
    const [, c, second, sub] = m;
    const canvas = this.canvases.get(c);
    if (!canvas) return this.fault('skipped', 'names a canvas that is not there', `${where} ${value}`);
    const known = app ? canvas.parts.has(second) : canvas.ids.has(second) || canvas.charts.has(second);
    if (!known) return this.fault('skipped', 'names something not written yet', `${where} ${value}`);
    if (!sub) return;
    if (sub.startsWith('#')) {
      if (!canvas.ids.has(sub.slice(1))) this.fault('skipped', 'names an id not written yet', `${where} ${value}`);
    } else if (canvas.charts.has(second) && !canvas.charts.get(second).has(sub)) {
      this.fault('skipped', 'names a chart row that is not there', `${where} ${value}`);
    }
  }

  /**
   * What sits inside a canvas: one html() or add() string (app, say), one run of tag lines
   * (bare), or a whole <canvas> (page). The format decides which tags exist: <add> in bare and
   * page; <say>, <canvas>, marks and data tags in page only; the `say` attribute in say only.
   */
  content(src, canvasId, { family = 'app', unit = 'part' } = {}) {
    const page = family === 'page';
    const adds = page || family === 'bare';
    const canvas = this.canvas(canvasId);
    const stack = [];
    const reveals = [];
    const inSvg = () => stack.includes('svg');
    for (const t of tokens(src)) {
      if (t.type === 'unfinished') { this.fault('skipped', 'a tag is never finished', `<${t.name}`); break; }
      if (t.type === 'text') {
        if (/\\"/.test(t.text)) this.fault('ignored', 'escaped quotes left in the text', t.text.trim());
        if (page && !stack.length) for (const line of t.text.split('\n')) if (/^\s*(?:say|canvas|html|add|chart|diagram|card|image)\(/.test(line)) this.fault('skipped', 'a call written inside a page', line.trim());
        continue;
      }
      if (t.type === 'close') {
        const at = stack.lastIndexOf(t.name);
        if (at < 0) { if (MUST_CLOSE.has(t.name) || RAW.has(t.name)) this.fault('ignored', 'a closing tag with nothing open', `</${t.name}>`); continue; }
        for (const left of stack.slice(at + 1)) if (MUST_CLOSE.has(left)) this.fault('skipped', 'a tag is left open', `<${left}> inside <${t.name}>`);
        stack.length = at;
        continue;
      }
      const { name, attrs } = t;
      if (t.unclosed) this.fault('skipped', 'a tag is left open', `<${name}>`);
      if (attrs.id) canvas.ids.add(attrs.id);
      if (attrs.say !== undefined) {
        if (family !== 'say') this.fault('skipped', 'a sentence on an element, which this format does not speak', `<${name} say>`);
        else if (!attrs.say.trim()) this.fault('skipped', 'an empty sentence', `<${name} say="">`);
      }
      if (Object.keys(attrs).some((k) => /^on[a-z]+$/.test(k) && k !== 'on')) this.fault('ignored', 'a script handler Oko removes', `<${name}>`);
      if (REMOVED.has(name)) { this.fault('ignored', 'a tag Oko removes', `<${name}>`); continue; }
      if (name in this.shown && !(inSvg() && (name === 'a' || name === 'svg'))) this.shown[name]++;

      if (page && name === 'say') {
        if (!t.raw.trim()) this.fault('skipped', 'an empty sentence', '<say>');
        if (/<[a-zA-Z]/.test(t.raw)) this.fault('ignored', 'tags inside a sentence', t.raw);
        continue;
      }
      if (page && name === 'canvas') { this.fault('skipped', 'a canvas inside a canvas', attrs.id ?? ''); continue; }
      if (!page && name === 'say') { this.fault('skipped', 'a sentence written as a tag', (t.raw ?? '').trim()); continue; }
      if (!page && name === 'canvas') { this.fault('skipped', 'a canvas written as a tag', attrs.id ?? ''); continue; }
      if (!page && MARKS.has(name) && name !== 'text' && name !== 'line' && !stack.length) { this.fault('skipped', 'a mark written as a tag', `<${name}>`); continue; }
      // <text> and <line> are also SVG's own; a mark is one written straight into the canvas, not inside an element.
      if (page && MARKS.has(name) && !stack.length) { this.mark(name, attrs); if (name === 'text' && !t.selfClosed) stack.push(name); continue; }
      if (name === 'add') {
        const to = attrs.to ?? '';
        if (!adds) this.fault('skipped', 'an add written as a tag', `to="${to}"`);
        else if (!/^#[\w-]+$/.test(to)) this.fault('skipped', 'an add with no place to go', `to="${to}"`);
        else if (!canvas.ids.has(to.slice(1)) && !canvas.charts.has(to.slice(1))) this.fault('skipped', 'names an id not written yet', `<add to="${to}">`);
        if (!t.selfClosed) stack.push(name);
        continue;
      }
      if (name === 'chart' || name === 'diagram' || name === 'equation') {
        if (!page) { this.fault('skipped', 'data written as a tag', `<${name}>`); continue; }
        if (name === 'chart') {
          const isNew = !attrs.id || !canvas.charts.has(attrs.id);
          const rows = t.raw ?? '';
          if (isNew && !['bar', 'line'].includes(attrs.kind)) this.fault('skipped', 'a chart with no kind', `kind="${attrs.kind ?? ''}"`);
          if (isNew && !chartHasNumbers(rows)) this.fault('skipped', 'a chart with no numbers', rows.trim());
          if (attrs.id && (isNew || rows.trim())) canvas.charts.set(attrs.id, chartRows(rows));
        } else if (!(t.raw ?? '').trim() && !t.selfClosed) this.fault('skipped', `an empty ${name}`, `<${name}>`);
        continue;
      }
      if (name === 'style') {
        if (/@keyframes|\btransition\s*:|\banimation\s*:/.test(t.raw ?? '')) this.fault('ignored', 'motion Oko removes', (t.raw ?? '').trim());
        continue;
      }
      if (name === 'stat' && !attrs.value) this.fault('ignored', 'a stat with no value', JSON.stringify(attrs));
      if (name === 'icon' && !attrs.name) this.fault('ignored', 'an icon with no name', '<icon>');
      if (name === 'button' && !inSvg()) {
        if (attrs.ask === undefined && attrs.reveal === undefined) this.fault('ignored', 'a button that does nothing', '<button>');
        if (attrs.reveal !== undefined) reveals.push(attrs.reveal);
      }
      if (name === 'a' && !inSvg() && !/^https?:\/\/[^\s/]+/.test(attrs.href ?? '')) this.fault('ignored', 'a link with no web address', `href="${attrs.href ?? ''}"`);
      if (!VOID.has(name) && !t.selfClosed) stack.push(name);
    }
    for (const left of stack) if (MUST_CLOSE.has(left)) this.fault('skipped', 'a tag is left open', `<${left}> at the end of the ${unit}`);
    for (const target of reveals) if (!/^#[\w-]+$/.test(target) || !canvas.ids.has(target.slice(1))) this.fault('ignored', 'a reveal button with nothing to show', `reveal="${target}"`);
  }

  /** A mark written as a tag (page arm): its attributes against the call's arguments in spec.json. */
  mark(name, attrs) {
    const fn = spec.functions[name];
    for (const key of Object.keys(attrs)) if (!(key in fn.args)) this.fault('ignored', 'an attribute the mark does not have', `<${name} ${key}>`);
    const has = (k) => attrs[k] !== undefined && attrs[k] !== '';
    if (name === 'text' && !(has('x') && has('y'))) this.fault('skipped', 'a mark with no place', '<text>');
    if (['ring', 'point_cursor', 'dot'].includes(name) && !has('at') && !(has('x') && has('y'))) this.fault('skipped', 'a mark with no place', `<${name}>`);
    if (name === 'highlight' && !has('at') && !(has('from') && has('to')) && !(has('x') && has('y'))) this.fault('skipped', 'a mark with no place', '<highlight>');
    if (name === 'arrow' && !(has('from') && has('to'))) this.fault('skipped', 'a mark with no place', '<arrow>');
    if (name === 'line' && !has('y') && !has('points') && !(has('from') && has('to'))) this.fault('skipped', 'a mark with no place', '<line>');
    for (const key of ['at', 'from', 'to', 'on']) if (has(key)) this.resolve(attrs[key], `<${name} ${key}>`);
  }
}

/** One call: its arguments against spec.json, what it writes into a canvas, the names it points at. */
function statement(a, action, family) {
  const arg = (key) => action.args.find((x) => x.name === key)?.value;
  const text = (key) => (arg(key)?.type === 'string' ? arg(key).value : undefined);
  const bare = family === 'bare';
  const on = text('on');
  const id = text('id');
  const key = on && id ? `${on}|${action.name}|${id}` : null;
  const res = validate(action, spec, 'html', { isUpdate: !!(key && a.seen.has(key)) });
  if (key && !res.skip) a.seen.add(key);
  for (const issue of res.issues) a.fault(issue.level, 'off the spec', `${action.name}(): ${issue.message}`);
  if (res.skip) return;
  if (bare && action.name === 'html') return a.fault('skipped', 'a call this format does not have', 'html()');
  if (action.name === 'canvas') { a.canvas(id); a.current = id; return; }
  if (PARTS.includes(action.name)) {
    if (!a.canvases.has(on)) a.fault('skipped', 'names a canvas that is not there', `${action.name}(on: "${on}")`);
    const canvas = a.canvas(on);
    if (id) canvas.parts.set(id, action.name);
    if (id && bare) canvas.ids.add(id);
    if (action.name === 'html') a.content(text('text') ?? '', on, { family });
    if (action.name === 'chart') { a.shown.chart++; if (id && text('rows')) canvas.charts.set(id, chartRows(text('rows'))); }
    if (action.name === 'diagram') a.shown.diagram++;
    if (action.name === 'image') a.shown.img++;
    if (action.name === 'card') a.markdownCards++;
    return;
  }
  if (action.name === 'add') {
    const to = text('to') ?? '';
    const m = NAME.exec(to);
    a.resolve(to, 'add(to:)', { app: !bare });
    const kind = m && a.canvases.get(m[1])?.parts.get(m[2]);
    if (bare && m && kind !== 'diagram' && a.canvases.get(m[1])?.ids.has(m[2])) {
      a.fault('ignored', 'add() used on an element, where this format has <add>', to);
      a.content(text('text') ?? '', m[1], { family });
    } else if (kind === 'html') a.content(text('text') ?? '', m[1], { family });
    return;
  }
  for (const k of ['at', 'from', 'to', 'on']) {
    const v = text(k);
    if (v && !(k === 'on' && !v.includes('.'))) a.resolve(v, `${action.name}(${k}:)`, { app: !bare });
  }
}

/** App and say: one statement per line, as OkoActionParser reads them. */
function scoreApp(body, family = 'app', a = new Answer()) {
  const parsed = parseBlock(body);
  if (parsed.error) { a.fault('skipped', 'the block does not parse', `${parsed.error.reason} (line ${parsed.error.line})`); return a; }
  for (const action of parsed.actions) statement(a, action, family);
  return a;
}

/**
 * Bare: call lines, and between them runs of tag lines that go into the canvas opened last.
 *
 *   say("…")                 call
 *   canvas(id: "gold", …)    call, and the canvas the next runs go into
 *   <stat …></stat>          ┐ one run: checked as canvas content, every element closed within it
 *   <table id="t">…</table>  ┘
 *   say("…")                 call
 *   <add to="#t">…</add>     a run
 */
function scoreBare(body, a = new Answer()) {
  const lines = body.split('\n');
  let run = [];
  const flush = () => {
    const text = run.join('\n');
    run = [];
    if (!text.trim()) return;
    if (!a.current) return a.fault('skipped', 'content outside a canvas', text.trim());
    a.content(text, a.current, { family: 'bare', unit: 'run of tags' });
  };
  for (let i = 0; i < lines.length; i++) {
    if (!CALL_START.test(lines[i])) { run.push(lines[i]); continue; }
    flush();
    let call = lines[i];
    while ((call.split('"""').length - 1) % 2 === 1 && i + 1 < lines.length) call += `\n${lines[++i]}`;
    const parsed = parseBlock(call);
    if (parsed.error) { a.fault('skipped', 'a call does not parse', `${parsed.error.reason}: ${lines[i].trim()}`); continue; }
    for (const action of parsed.actions) statement(a, action, 'bare');
  }
  flush();
  return a;
}

/** The page arm: sentences, canvases and marks as tags; actions as call lines outside a canvas. */
function scorePage(body, a = new Answer()) {
  for (const t of tokens(body.replace(/<canvas\b[^>]*>[\s\S]*?(?:<\/canvas>|$)/gi, (whole) => whole.replace(/[^\n]/g, ' ')))) {
    if (t.type !== 'text') continue;
    for (const line of t.text.split('\n')) {
      if (!line.trim() || CALL_LINE.test(line)) continue;
      a.fault('skipped', /^\s*[a-z_]+\(/.test(line) ? 'a call where a tag belongs' : 'loose text outside a canvas', line.trim());
    }
  }
  const outer = /<canvas\b((?:"[^"]*"|'[^']*'|[^>"'])*)>([\s\S]*?)(<\/canvas>|$)/gi;
  let last = 0;
  const outside = (chunk) => {
    for (const t of tokens(chunk)) {
      if (t.type === 'unfinished') a.fault('skipped', 'a tag is never finished', `<${t.name}`);
      if (t.type !== 'open') continue;
      if (t.name === 'say') {
        if (t.unclosed) a.fault('skipped', 'a tag is left open', '<say>');
        if (!t.raw.trim()) a.fault('skipped', 'an empty sentence', '<say>');
      } else if (MARKS.has(t.name)) a.mark(t.name, t.attrs);
      else a.fault('skipped', 'content outside a canvas', `<${t.name}>`);
    }
  };
  for (const m of body.matchAll(outer)) {
    outside(body.slice(last, m.index));
    last = m.index + m[0].length;
    const attrs = parseAttrs(m[1]);
    if (!attrs.id) { a.fault('skipped', 'a canvas with no id', m[0].slice(0, 60)); continue; }
    if (!a.canvases.has(attrs.id) && !attrs.title) a.fault('skipped', 'a canvas with no title', `id="${attrs.id}"`);
    for (const key of Object.keys(attrs)) if (!(key in spec.functions.canvas.args)) a.fault('ignored', 'an attribute the canvas does not have', key);
    if (!m[3]) a.fault('skipped', 'a tag is left open', `<canvas id="${attrs.id}">`);
    a.canvas(attrs.id);
    a.content(m[2], attrs.id, { family: 'page', unit: 'canvas' });
  }
  outside(body.slice(last));
  return a;
}

const READ_COMMENTARY = process.argv.includes('--read-commentary');

/** The judged turn's reply as one string, with the time each piece of it arrived. */
function stream(answer) {
  const lastFollowUp = answer.events.map((e) => e.type).lastIndexOf('followUp');
  let text = '';
  const arrivals = [];
  const turn = answer.events.slice(lastFollowUp + 1);
  // `raw` events hold the answer as written; `text` events have the oko block taken out.
  const kind = turn.some((e) => e.type === 'raw') ? 'raw' : 'text';
  for (const e of turn) {
    if (e.type !== kind) continue;
    text += e.text;
    arrivals.push({ end: text.length, ms: e.ms });
  }
  const timeAt = (offset) => (arrivals.find((x) => x.end >= offset) ?? arrivals[arrivals.length - 1])?.ms ?? null;
  // A block the model wrote as commentary is not part of the answer: Oko shows none of it, and
  // the runner keeps only its statements, so it is counted and not scored.
  const blockAsCommentary = !text.includes('```oko')
    && turn.some((e) => (e.type === 'statement' || e.type === 'blockEnd') && e.source === 'commentary');
  // `--read-commentary` asks what would be shown if Oko read such a block: it is rebuilt from the
  // statements the runner kept. Only whether it is valid can be read from it, not when it arrived.
  if (blockAsCommentary && READ_COMMENTARY) {
    const kept = turn.filter((e) => e.type === 'statement' && e.source === 'commentary').map((e) => e.raw);
    text += `\n\`\`\`oko\n${kept.join('\n')}\n\`\`\`\n`;
  }
  return { text, timeAt, start: arrivals[0]?.ms ?? null, asCommentary: blockAsCommentary };
}

/** Every sentence in the order written. In the say format one is a call line or an element's attribute. */
function sentences(body, family) {
  const found = (re, onElement) => [...body.matchAll(re)].map((m) => ({ start: m.index, end: m.index + m[0].length, text: m[1], onElement }));
  if (family === 'page') return found(/<say>([\s\S]*?)<\/say>/g, false);
  const calls = found(/^say\("((?:[^"\\]|\\.)*)"\)[ \t]*$/gm, false);
  if (family !== 'say') return calls;
  return [...calls, ...found(/\bsay="([^"]*)"/g, true)].sort((x, y) => x.start - y.start);
}

const SCORE = { app: (body, a) => scoreApp(body, 'app', a), say: (body, a) => scoreApp(body, 'say', a), bare: scoreBare, page: scorePage };

/**
 * What the turns before the judged one left open, so a follow-up may write into a canvas the
 * first turn opened. Their faults and counts are not this answer's and are dropped.
 */
function carriedOver(answer, family) {
  const a = new Answer();
  const lastFollowUp = answer.events.map((e) => e.type).lastIndexOf('followUp');
  const earlier = answer.events.slice(0, lastFollowUp + 1).filter((e) => e.type === 'raw').map((e) => e.text).join('');
  for (const m of earlier.matchAll(/```oko[ \t]*\n([\s\S]*?)(?:\n```|$)/g)) SCORE[family](m[1], a);
  a.faults = [];
  a.shown = Object.fromEntries(SHOWN.map((k) => [k, 0]));
  a.markdownCards = 0;
  return a;
}

function score(answer, arm) {
  const family = FAMILY[arm] ?? arm;
  if (!SCORE[family]) throw new Error(`No checker for the format "${arm}"`);
  const s = stream(answer);
  const open = /```oko[ \t]*\n/.exec(s.text);
  const row = {
    task: answer.task?.id ?? answer.task, repeat: answer.repeat, arm,
    outputTokens: answer.usage?.outputTokens ?? null, reasoningTokens: answer.usage?.reasoningTokens ?? null,
    requests: (answer.requests ?? []).length, skillReads: answer.events.filter((e) => e.type === 'skillRead').length,
    firstTextMS: s.start, totalMS: answer.totalMS ?? null,
    drew: false, valid: true, faults: [], sentences: 0, firstSentenceMS: null, waits: [], stalls: 0,
    proseBeforeBlock: 0, blockChars: 0, shown: {}, markdownCards: 0,
    sentencesOnElements: 0, spokenTwice: 0, callCloseWaits: [], asCommentary: s.asCommentary,
  };
  if (!open) { row.proseBeforeBlock = Math.max(0, s.text.trim().split(/\n\s*\n/).length - 1); return row; }
  const bodyStart = open.index + open[0].length;
  const close = s.text.indexOf('\n```', bodyStart);
  const body = s.text.slice(bodyStart, close < 0 ? s.text.length : close);
  row.proseBeforeBlock = Math.max(0, s.text.slice(0, open.index).trim().split(/\n\s*\n/).length - 1);
  row.blockChars = body.length;
  const scored = SCORE[family](body, carriedOver(answer, family));
  if (close < 0) scored.fault('skipped', 'the block is never closed', '');
  row.faults = scored.faults;
  row.valid = !scored.faults.some((f) => f.level === 'skipped');
  row.drew = scored.canvases.size > 0; // counts a follow-up that writes into the first turn's canvas
  row.shown = scored.shown;
  row.markdownCards = scored.markdownCards;
  const said = sentences(body, family);
  row.sentences = said.length;
  row.sentencesOnElements = said.filter((x) => x.onElement).length;
  const wording = (x) => x.text.replace(/&quot;/g, '"').replace(/\W+/g, ' ').trim().toLowerCase();
  row.spokenTwice = said.filter((x) => x.onElement && said.some((y) => !y.onElement && wording(y) === wording(x))).length;
  // A sentence on an element sits inside a call's string. Today's reader hears a call only when
  // it closes, so this is the wait a reader that cannot look inside the string would add.
  for (const x of said.filter((y) => y.onElement)) {
    const close = body.indexOf('""")', x.end);
    if (close >= 0) row.callCloseWaits.push(s.timeAt(bodyStart + close + 4) - s.timeAt(bodyStart + x.end));
  }
  said.forEach((sentence, i) => {
    const done = s.timeAt(bodyStart + sentence.end);
    const partsDone = s.timeAt(bodyStart + (said[i + 1]?.start ?? body.length));
    if (i === 0) row.firstSentenceMS = done;
    const wait = partsDone - done;
    row.waits.push(wait);
    if (wait > (sentence.text.length / SPOKEN_CHARS_PER_SECOND) * 1000) row.stalls++;
  });
  return row;
}

const median = (xs) => { const v = xs.filter((x) => x !== null && x !== undefined).sort((a, b) => a - b); return v.length ? (v.length % 2 ? v[(v.length - 1) / 2] : (v[v.length / 2 - 1] + v[v.length / 2]) / 2) : null; };
const sum = (xs) => xs.reduce((a, b) => a + b, 0);
const seconds = (ms) => (ms === null ? '—' : `${(ms / 1000).toFixed(1)} s`);

function summary(rows) {
  const drew = rows.filter((r) => r.drew);
  const withBlock = rows.filter((r) => r.blockChars > 0);
  const waits = withBlock.flatMap((r) => r.waits);
  const kinds = {};
  for (const r of rows) for (const f of r.faults) kinds[`${f.level}: ${f.kind}`] = (kinds[`${f.level}: ${f.kind}`] ?? 0) + 1;
  return {
    answers: rows.length, drewCanvas: drew.length,
    valid: `${withBlock.filter((r) => r.valid).length} of ${withBlock.length}`,
    cleanOfIgnored: `${withBlock.filter((r) => !r.faults.length).length} of ${withBlock.length}`,
    outputTokens: median(drew.map((r) => r.outputTokens)), reasoningTokens: median(drew.map((r) => r.reasoningTokens)),
    blockChars: median(drew.map((r) => r.blockChars)),
    firstText: seconds(median(rows.map((r) => r.firstTextMS))), firstSentence: seconds(median(withBlock.map((r) => r.firstSentenceMS))),
    total: seconds(median(drew.map((r) => r.totalMS))),
    partsAfterSentence: seconds(median(waits)), sentences: waits.length, stalls: sum(withBlock.map((r) => r.stalls)),
    skillReads: sum(rows.map((r) => r.skillReads)), markdownCards: sum(rows.map((r) => r.markdownCards)),
    sentencesOnElements: sum(withBlock.map((r) => r.sentencesOnElements)), spokenTwice: sum(withBlock.map((r) => r.spokenTwice)),
    sentenceToCallClose: seconds(median(withBlock.flatMap((r) => r.callCloseWaits))),
    proseBeforeBlock: rows.filter((r) => r.proseBeforeBlock > 0).length,
    blockWrittenAsCommentary: rows.filter((r) => r.asCommentary).length,
    shown: Object.fromEntries(SHOWN.map((k) => [k, sum(drew.map((r) => r.shown[k] ?? 0))])),
    faultKinds: Object.fromEntries(Object.entries(kinds).sort((a, b) => b[1] - a[1])),
  };
}

const args = process.argv.slice(2);
const folders = args.filter((x, i) => !x.startsWith('--') && args[i - 1] !== '--json');
const jsonOut = args.includes('--json') ? args[args.indexOf('--json') + 1] : null;
if (!folders.length) { console.error('usage: node measure.mjs <run folder>… [--json out.json] [--list]'); process.exit(2); }

const rows = [];
const errored = [];
let errors = 0;
for (const folder of folders) {
  for (const file of readdirSync(join(folder, 'answers')).filter((f) => f.endsWith('.json')).sort()) {
    const answer = JSON.parse(readFileSync(join(folder, 'answers', file), 'utf8'));
    if (answer.error) { errors++; errored.push(`${file}  ${answer.error}`); continue; }
    rows.push({ file, ...score(answer, answer.format) });
  }
}
const arms = [...new Set(rows.map((r) => r.arm))];
const result = { errors, arms: Object.fromEntries(arms.map((arm) => [arm, summary(rows.filter((r) => r.arm === arm))])), rows };
if (jsonOut) writeFileSync(jsonOut, `${JSON.stringify(result, null, 2)}\n`);
for (const arm of arms) { console.log(`\n== ${arm} ==`); console.log(JSON.stringify(result.arms[arm], null, 2)); }
if (errors) console.log(`\n${errors} answers ended in an error and are left out.`);
if (args.includes('--list')) for (const line of errored) console.log(line.slice(0, 200));
if (args.includes('--list')) for (const r of rows) for (const f of r.faults) console.log(`${r.file}  ${f.level}  ${f.kind}  ${f.detail}`);
