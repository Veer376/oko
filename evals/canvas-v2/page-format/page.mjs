// Builds the other arms of the format test from the app's own prompt and canvas skill, so every
// arm says the same things and differs from the app in one stated way.
//
//   node page.mjs prompt <prompts.md> --format bare|say|page     the developer prompt, on stdout
//   node page.mjs skill  <SKILL.md>   --format bare|say|page     the canvas skill, on stdout
//
//   bare   tags are written straight into the block; html() is gone. Everything else is a call.
//   say    a sentence that brings in an element is that element's `say` attribute; html() stays.
//   page   everything shown, said or marked is a tag; only actions are calls.
//
// Prose that names a call is swapped passage by passage (each must be found exactly once, so a
// change to the app's wording stops the build instead of drifting). Example blocks are converted:
//
//   app                                              bare                        page
//   say("Here are six months.")                      say("Here are six months.") <say>Here are six months.</say>
//   canvas(id: "gold", title: "Gold")                canvas(id: "gold", …)       <canvas id="gold" title="Gold">
//   html(on: "gold", id: "now", text: """<stat>""")  <stat>                      <stat>
//   add(to: "gold.t:#rows", text: "<tr>…</tr>")      <add to="#rows">…</add>     <add to="#rows">…</add>
//   chart(on: "gold", id: "price", rows: …)          chart(on: "gold", …)        <chart id="price">…</chart>
//   ring(at: "sun.pic:#you")                         ring(at: "sun.you")         <ring at="sun.you"/>
//                                                                                </canvas>
//
//   app                                              say
//   say("A scavenger hunt is the easiest.")
//   add(to: "day.opts", text: """<card id="hunt">""")   <card say="A scavenger hunt is the easiest." id="hunt">
//                                                    (inside the html() before it, when nothing came between)
//
// bare and page: an add() to a whole part becomes plain content when writing on is the same thing
// (it only restyles or replaces what is shown, or its part is the last one in the canvas).
// Otherwise it becomes <add to="#part">, and the part is given that id.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseBlock } from '../../../Design/present/canvas/spec.js';

const here = dirname(fileURLToPath(import.meta.url));
const VOID = new Set(['br', 'hr', 'img', 'input', 'meta', 'link', 'source', 'col', 'wbr']);
const MARKS = new Set(['ring', 'highlight', 'point_cursor', 'line', 'arrow', 'dot']);
const PARTS = new Set(['html', 'chart', 'diagram', 'image', 'card']);
/** Elements that hold children, so a part's id can go on them and later pieces can be added inside. */
const HOLDERS = new Set(['div', 'section', 'svg', 'g', 'table', 'tbody', 'ul', 'ol', 'steps']);
/** A triple-quoted string without its framing blank lines; indentation inside it is kept. */
const unframe = (text) => text.replace(/^\s*\n/, '').replace(/\s+$/, '');
const TARGET = /^([\w-]+)\.([\w-]+)(?::(.+))?$/;

/** The top-level elements of a fragment: tag, id, where it starts, where its tag name ends and where it closes. */
function topLevel(html) {
  const out = [];
  const stack = [];
  const re = /<(\/)?([a-zA-Z][\w-]*)((?:"[^"]*"|'[^']*'|[^>"'])*)>/g;
  let m;
  while ((m = re.exec(html))) {
    const [whole, closing, rawName, attrs] = m;
    const name = rawName.toLowerCase();
    if (closing) {
      const at = stack.lastIndexOf(name);
      if (at >= 0) stack.length = at;
      if (at === 0) out[out.length - 1].close = m.index + whole.length;
      continue;
    }
    const selfClosed = /\/\s*$/.test(attrs) || VOID.has(name);
    const top = !stack.length;
    if (top) out.push({ name, id: /\bid="([^"]+)"/.exec(attrs)?.[1] ?? null, start: m.index, nameEnd: m.index + 1 + rawName.length, end: m.index + whole.length, close: selfClosed ? m.index + whole.length : null });
    if (name === 'style') {
      const close = html.indexOf('</style>', re.lastIndex);
      re.lastIndex = close < 0 ? html.length : close + 8;
      if (top) out[out.length - 1].close = re.lastIndex;
      continue;
    }
    if (!selfClosed) stack.push(name);
  }
  return out;
}

const idsIn = (html) => [...html.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]);
const str = (action, key) => { const a = action.args.find((x) => x.name === key); return a ? a.value.value : undefined; };

/** `"sun.pic:#you"` → `"sun.you"`; a chart row or diagram node (`"gold.price:Oct"`) keeps its name. */
function elementName(name) {
  const m = /^([\w-]+)\.([\w-]+):#([\w-]+)$/.exec(name);
  return m ? `${m[1]}.${m[3]}` : name;
}

function attr(name, value) {
  if (value.type === 'bool') return value.value ? ` ${name}` : '';
  if (value.type === 'numberArray' || value.type === 'stringArray') return ` ${name}="${value.value.join(',')}"`;
  const text = typeof value.value === 'string' && ['at', 'from', 'to', 'on'].includes(name) ? elementName(value.value) : String(value.value);
  return ` ${name}="${text.replaceAll('"', '&quot;')}"`;
}
const attrs = (action, skip = []) => action.args.filter((a) => a.name && !skip.includes(a.name)).map((a) => attr(a.name, a.value)).join('');
const block = (open, inner, close) => (inner.includes('\n') || inner.length > 110 ? `${open}\n${inner}\n${close}` : `${open}${inner}${close}`);

/** A statement written back as a call. `renamed` are the argument names whose targets lose their part. */
function callText(action, renamed = []) {
  const value = (name, v) => {
    if (v.type === 'string') {
      const text = renamed.includes(name) ? elementName(v.value) : v.value;
      return /["\n\\]/.test(text) ? `"""\n${unframe(text)}\n"""` : `"${text}"`;
    }
    if (v.type === 'numberArray') return `[${v.value.join(', ')}]`;
    if (v.type === 'stringArray') return `[${v.value.map((s) => `"${s}"`).join(', ')}]`;
    return String(v.value);
  };
  return `${action.name}(${action.args.map((a) => (a.name ? `${a.name}: ` : '') + value(a.name, a.value)).join(', ')})`;
}

/** Which whole-part add()s need <add>, which parts therefore need an element id, and each part's kind. */
function plan(actions) {
  const needsId = new Set();
  const addForm = new Map(); // action → 'plain' | 'add'
  const kinds = new Map(); // "canvas.part" → kind
  const parts = new Map(); // canvas → [part ids, in order]
  const shown = new Map(); // canvas → Set of element ids
  for (const a of actions) {
    const on = str(a, 'on');
    if (PARTS.has(a.name) && on) {
      const list = parts.get(on) ?? parts.set(on, []).get(on);
      if (!list.includes(str(a, 'id'))) list.push(str(a, 'id'));
      kinds.set(`${on}.${str(a, 'id')}`, a.name);
      const ids = shown.get(on) ?? shown.set(on, new Set()).get(on);
      idsIn(str(a, 'text') ?? '').forEach((id) => ids.add(id));
    }
    if (a.name === 'add') {
      const m = TARGET.exec(str(a, 'to') ?? '');
      if (!m) throw new Error(`add(to: ${JSON.stringify(str(a, 'to'))}) names no part`);
      const [, canvas, part, sub] = m;
      const list = parts.get(canvas) ?? [];
      const text = str(a, 'text') ?? '';
      const ids = shown.get(canvas) ?? shown.set(canvas, new Set()).get(canvas);
      if (!sub && kinds.get(`${canvas}.${part}`) === 'html') {
        const onlyChanges = topLevel(text).every((el) => el.name === 'style' || (el.id && ids.has(el.id)));
        const plain = onlyChanges || list[list.length - 1] === part;
        addForm.set(a, plain ? 'plain' : 'add');
        if (!plain) needsId.add(`${canvas}.${part}`);
      }
      idsIn(text).forEach((id) => ids.add(id));
    }
    for (const key of ['at', 'from', 'to']) {
      const v = str(a, key);
      if (a.name !== 'add' && typeof v === 'string' && /^[\w-]+\.[\w-]+$/.test(v) && kinds.get(v) === 'html') needsId.add(v);
    }
  }
  return { needsId, addForm, kinds };
}

/** An html() part's content as it is written without the call, carrying the part's id when something names it. */
function bareContent(action, needsId) {
  const id = str(action, 'id');
  let text = unframe(str(action, 'text'));
  if (!needsId.has(`${str(action, 'on')}.${id}`)) return text;
  const roots = topLevel(text);
  if (roots.length === 1 && roots[0].id === id) return text;
  if (roots.length === 1 && !roots[0].id && HOLDERS.has(roots[0].name)) return `${text.slice(0, roots[0].nameEnd)} id="${id}"${text.slice(roots[0].nameEnd)}`;
  return `<div id="${id}">\n${text}\n</div>`;
}

function convertPage(actions) {
  const { needsId, addForm, kinds } = plan(actions);
  const out = [];
  let open = null;
  const within = (canvas) => {
    if (open === canvas) return;
    if (open) out.push('</canvas>');
    out.push(`<canvas id="${canvas}">`);
    open = canvas;
  };
  for (const a of actions) {
    const on = str(a, 'on');
    if (a.name === 'say') out.push(`<say>${a.args[0].value.value}</say>`);
    else if (a.name === 'canvas') {
      if (open) out.push('</canvas>');
      out.push(`<canvas${attrs(a)}>`);
      open = str(a, 'id');
    } else if (a.name === 'html') { within(on); out.push(bareContent(a, needsId)); }
    else if (a.name === 'add') {
      const [, canvas, part, sub] = TARGET.exec(str(a, 'to'));
      within(canvas);
      const text = unframe(str(a, 'text'));
      if (sub && !sub.startsWith('#')) throw new Error(`add(to: "${str(a, 'to')}") has no page form`);
      if (!sub && addForm.get(a) === 'plain') out.push(text);
      else out.push(block(`<add to="#${sub ? sub.slice(1) : part}">`, text, '</add>'));
      void kinds;
    } else if (a.name === 'chart') { within(on); out.push(block(`<chart${attrs(a, ['on', 'rows', 'x', 'y'])}>`, unframe(str(a, 'rows') ?? ''), '</chart>')); }
    else if (a.name === 'diagram') { within(on); out.push(block(`<diagram${attrs(a, ['on', 'text', 'x', 'y'])}>`, unframe(str(a, 'text')), '</diagram>')); }
    else if (a.name === 'image') { within(on); out.push(`<img${attrs(a, ['on'])}>`); }
    else if (MARKS.has(a.name) || a.name === 'clear') out.push(`<${a.name}${attrs(a)}/>`);
    else if (a.name === 'text') out.push(`<text${attrs(a, ['text'])}>${str(a, 'text')}</text>`);
    else throw new Error(`${a.name}() has no page form in this converter`);
  }
  if (open) out.push('</canvas>');
  return out.join('\n');
}

function convertBare(actions) {
  const { needsId, addForm, kinds } = plan(actions);
  const out = [];
  let open = null;
  const within = (canvas) => { if (open !== canvas) { out.push(`canvas(id: "${canvas}")`); open = canvas; } };
  for (const a of actions) {
    if (a.name === 'canvas') { out.push(callText(a)); open = str(a, 'id'); }
    else if (a.name === 'html') { within(str(a, 'on')); out.push(bareContent(a, needsId)); }
    else if (a.name === 'add') {
      const [, canvas, part, sub] = TARGET.exec(str(a, 'to'));
      if (kinds.get(`${canvas}.${part}`) !== 'html') { out.push(callText(a)); continue; } // a diagram grows by its own lines
      within(canvas);
      const text = unframe(str(a, 'text'));
      if (!sub && addForm.get(a) === 'plain') out.push(text);
      else out.push(block(`<add to="#${sub ? sub.slice(1) : part}">`, text, '</add>'));
    } else out.push(callText(a, MARKS.has(a.name) || a.name === 'clear' ? ['at', 'from', 'to'] : []));
  }
  return out.join('\n');
}

/**
 * `say` as the first attribute of the first element that is not a <style>; null when there is none.
 * That element moves to the front, because a sentence brings in its element and what follows it:
 *
 *   <style>#earth{…}</style><p id="note">Night</p>   →   <p say="…" id="note">Night</p>
 *                                                        <style>#earth{…}</style>
 */
function withSay(text, sentence) {
  const first = topLevel(text).find((el) => el.name !== 'style');
  if (!first) return null;
  const open = `${text.slice(first.start, first.nameEnd)} say="${sentence.replaceAll('"', '&quot;')}"`;
  const before = text.slice(0, first.start).trim();
  if (!before || first.close === null) return `${text.slice(0, first.start)}${open}${text.slice(first.nameEnd)}`;
  return `${open}${text.slice(first.nameEnd, first.close)}\n${before}${text.slice(first.close)}`;
}

function convertSay(actions) {
  const { kinds } = plan(actions);
  const out = []; // strings, or { html: action, pieces: [text] } while later beats may still join it
  const isContent = (a) => a.name === 'html' || (a.name === 'add' && kinds.get(TARGET.exec(str(a, 'to')).slice(1, 3).join('.')) === 'html');
  let pending = null; // a sentence waiting for the statement it brings in
  for (const a of actions) {
    if (a.name === 'say') { if (pending) out.push(callText(pending)); pending = a; continue; }
    let text = isContent(a) ? unframe(str(a, 'text')) : null;
    if (pending) {
      const said = text === null ? null : withSay(text, pending.args[0].value.value);
      if (said === null) out.push(callText(pending)); else text = said;
      pending = null;
    }
    if (a.name === 'html') out.push({ html: a, pieces: [text] });
    else if (text !== null) {
      const [, canvas, part, sub] = TARGET.exec(str(a, 'to'));
      const last = out[out.length - 1];
      if (!sub && typeof last === 'object' && str(last.html, 'on') === canvas && str(last.html, 'id') === part) last.pieces.push(text);
      else out.push(`add(to: "${str(a, 'to')}", text: """\n${text}\n""")`);
    } else out.push(callText(a));
  }
  if (pending) out.push(callText(pending));
  return out.map((o) => (typeof o === 'string' ? o
    : `html(${o.html.args.filter((x) => x.name !== 'text').map((x) => `${x.name}: ${JSON.stringify(x.value.value)}`).join(', ')}, text: """\n${o.pieces.join('\n')}\n""")`)).join('\n');
}

const CONVERT = { page: convertPage, bare: convertBare, say: convertSay };

export function convertBlock(body, format) {
  const parsed = parseBlock(body);
  if (parsed.error) throw new Error(`An example block doesn't parse: ${parsed.error.reason} (line ${parsed.error.line})`);
  return CONVERT[format](parsed.actions);
}

const convertBlocks = (text, format) => text.replace(/```oko\n([\s\S]*?)\n```/g, (_, body) => `\`\`\`oko\n${convertBlock(body, format)}\n\`\`\``);

function swap(text, pairs, what) {
  for (const [from, to] of pairs) {
    const count = text.split(from).length - 1;
    if (count !== 1) throw new Error(`${what}: expected one "${from.slice(0, 70)}…", found ${count}. The app's wording changed; update page.mjs.`);
    text = text.replace(from, () => to);
  }
  return text;
}

function between(text, start, end, what) {
  const a = text.indexOf(start);
  const b = text.indexOf(end, a + start.length);
  if (a < 0 || b < 0) throw new Error(`${what}: "${start.slice(0, 50)}…" to "${end.slice(0, 50)}…" not found. The app's wording changed; update page.mjs.`);
  return { a, b: b + end.length, text: text.slice(a, b + end.length) };
}

/** A call still named where the format has none means a passage was missed. */
function assertNone(text, names, what) {
  const left = text.match(new RegExp(`\\b(?:${names.join('|')})\\(`, 'g'));
  if (left) throw new Error(`${what}: still names ${[...new Set(left)].join(', ')}`);
}

// Each entry: the app's wording, then what replaces it in each format that changes it.
const PROMPT = [
  ['Showing and acting on screen are `oko` calls (see "The `oko` language")', { page: 'Showing and acting on screen are written in an `oko` block (see "The `oko` language")' }],
  ['Everything else you say goes in `say(...)`, each sentence just before the thing it shows.', {
    page: 'Everything else you say goes in `<say>...</say>`, each sentence just before the thing it shows.',
    say: 'Everything else you say is written once, with the thing it shows: as `say="..."` on the element it brings in, or as `say(...)` just before a chart, a diagram or a mark.',
  }],
  ['2–4 `say(...)` sentences tell the story', { page: '2–4 `<say>` sentences tell the story', say: '2–4 spoken sentences tell the story' }],
  ['one `<card>` each, added one per `say`,', { page: 'one `<card>` each, one per `<say>`,', say: 'one `<card>` each, each with its own `say`,' }],
  ['`<steps>`, one `<step>` per `say`;', { page: '`<steps>`, one `<step>` per `<say>`;', say: '`<steps>`, each `<step>` with its own `say`;' }],
  ['numbers over time/categories → `chart` (given', { page: 'numbers over time/categories → a `<chart>` (given' }],
  ['mind maps, states, tables and keys) → `diagram`;', { page: 'mind maps, states, tables and keys) → a `<diagram>`;' }],
  ['anything that moves or changes step by step → `html`;', {
    page: 'anything that moves or changes step by step → your own HTML and `<svg>`;',
    bare: 'anything that moves or changes step by step → your own HTML and `<svg>`;',
  }],
  ['`keep: true` what is meant to be read or reused', { page: '`keep` what is meant to be read or reused' }],
  ['Everything the user reads on a canvas is a tag inside `html()`.', { bare: 'Everything the user reads on a canvas is a tag, written straight into the block on its own lines, with no call around it.' }],
  ['link the canvas to it: `arrow(from: "canvas.part", to: [x, y])`', { bare: 'link the canvas to it: `arrow(from: "canvas.id", to: [x, y])`' }],
  ['Grow it beat by beat: the header first, then one part per `say`.', { say: 'Grow it beat by beat: the header first, then one part per sentence.' }],
  ['Start with `say("...")` and put a 1-sentence `say("...")` before each part/mark (parts appear while it plays and stay; marks fade on later beats).', {
    say: 'Start with `say("...")`, before `canvas()`. Write every later sentence once, with what it brings in. A sentence that brings in an element goes on that element as its first attribute, `<tr say="...">`: the element appears while it plays, with what follows it up to the next `say`, and stays. A sentence that brings in a chart, a diagram or a mark, or nothing, goes in `say("...")` on the line before it (marks fade on later beats). Never write the same sentence in both.',
  }],
  ['Name parts `"canvas.part"` and sub-targets after `:` (`"sleep.week:Thu"`, `"db.orders:user_id"`);', { bare: 'Name anything in a canvas `"canvas.id"`, and a chart row or diagram node after `:` (`"sleep.week:Thu"`, `"db.orders:user_id"`);' }],
  ['`clear(at: "canvas.part")` or `"canvas.part:#id"` takes one away.', { bare: '`clear(at: "canvas.id")` takes one away.' }],
  ['Words, lists and tables are tags in `html()`.', { bare: 'Words, lists and tables are tags.' }],
  ['- **HTML:** `html(on,id?,x?,y?,w?,text)`: HTML, always in `"""` so quotes need no escaping, with inline `<svg>`,', {
    bare: '- **HTML:** written straight into the block, on its own lines after `canvas()`; it goes into the canvas opened last (call `canvas(id: "...")` again to write into another). Inline `<svg>`,',
  }],
  ['Open with a small skeleton (under ~600 characters: a bigger one makes the voice wait) and grow it per beat with `add(to: "canvas.part", text)`: `to: "canvas.part:#id"` appends inside that element, and an element whose `id` is already shown is updated. To change what\'s drawn, add a `<style>` with new rules: a later `add()` always wins, and Oko animates the change. Name elements `"canvas.part:#id"`.', {
    bare: 'Open with a small piece (under ~600 characters: a bigger one makes the voice wait) and grow it per beat: tags written after a later `say()` are added below. `<add to="#id">...</add>` adds inside an element you have closed, and an element whose `id` is already shown is updated. To change what\'s drawn, write a `<style>` with new rules: a later rule always wins, and Oko animates the change. Name elements `"canvas.id"`.',
    say: 'One `html()` holds many beats: give each element its `say`, and keep what comes before the second `say` small (under ~600 characters: more makes the voice wait). After another call has come between, `add(to: "canvas.part", text)` adds to a part: `to: "canvas.part:#id"` appends inside that element, and an element whose `id` is already shown is updated. To change what\'s drawn, add a `<style>` with new rules: a later `add()` always wins, and Oko animates the change. Name elements `"canvas.part:#id"`.',
  }],
  ['`text(x,y,text,class?)` (a pill on the screen; words on a canvas go in `html()`);', { bare: '`text(x,y,text,class?)` (a pill on the screen; words on a canvas are tags);' }],
  ['(`[x,y]` or `"canvas.part[:target]"`)', { bare: '(`[x,y]` or `"canvas.id[:target]"`)' }],
];

const SKILL = [
  ['Read it before a complex explanation or a design in html(): an animation', {
    page: 'Read it before a complex explanation or a design you draw yourself on a canvas: an animation',
    bare: 'Read it before a complex explanation or a design you draw yourself on a canvas: an animation',
  }],
  ['screen marks or a simple html() layout; those need no skill.', { page: 'screen marks or a simple layout; those need no skill.', bare: 'screen marks or a simple layout; those need no skill.' }],
  ['| a `<note>` in `html()` |', { page: '| a `<note>` |', bare: '| a `<note>` |' }],
  ['| one `<card>` in `html()` each, added one per beat |', { page: '| one `<card>` each, one per beat |', bare: '| one `<card>` each, one per beat |' }],
  ['| `chart()` |', { page: '| a `<chart>` |' }],
  ['| `diagram()`, a few Mermaid lines per beat with `add()` |', { page: '| a `<diagram>`, a few Mermaid lines per beat with `<add>` |' }],
  ['enter or leave, or change state step by step | `html()` |', { page: 'enter or leave, or change state step by step | your own HTML |', bare: 'enter or leave, or change state step by step | your own HTML |' }],
  ['| `html()` with `<svg>` |', { page: '| an `<svg>` |', bare: '| an `<svg>` |' }],
  ['| a `diagram()` for the structure, one small `html()` for what moves |', {
    page: '| a `<diagram>` for the structure, a small piece of HTML for what moves |',
    bare: '| a `diagram()` for the structure, a small piece of HTML for what moves |',
  }],
  ['What you write between two `say()`s has to arrive', { page: 'What you write between two `<say>`s has to arrive', say: 'What you write between two sentences has to arrive' }],
  ['- Measured: an opening `html()` of about 700 characters stopped the voice for 0.3 s, about 950 for 1.8 s, about 1,300 for 6 s. An `add()` under 300 characters never stopped it.', {
    page: '- Measured: an opening part of about 700 characters stopped the voice for 0.3 s, about 950 for 1.8 s, about 1,300 for 6 s. A later piece under 300 characters never stopped it.',
    bare: '- Measured: an opening part of about 700 characters stopped the voice for 0.3 s, about 950 for 1.8 s, about 1,300 for 6 s. A later piece under 300 characters never stopped it.',
  }],
  ['- Keep the opening `html()` under about 600 characters (roughly ten short lines). Everything else goes in later `add()`s, each under about 300 characters.', {
    page: '- Keep what you write before the second `<say>` under about 600 characters (roughly ten short lines). Everything else comes after later `<say>`s, each piece under about 300 characters.',
    bare: '- Keep what you write before the second `say()` under about 600 characters (roughly ten short lines). Everything else comes after later `say()`s, each piece under about 300 characters.',
    say: '- Keep what comes before the second `say` under about 600 characters (roughly ten short lines), and each beat after it under about 300.',
  }],
  ['- One `add()` a beat is usual. A detailed picture can take three or four in a beat;', {
    page: '- One piece a beat is usual. A detailed picture can take three or four in a beat;',
    bare: '- One piece a beat is usual. A detailed picture can take three or four in a beat;',
    say: '- One piece a beat is usual. A detailed picture can take three or four in a beat;',
  }],
  ['- Start with `say()`, before `canvas()`, so the voice starts at once.', {
    page: '- Start with `<say>`, before `<canvas>`, so the voice starts at once.',
  }],
  ['- Never draw after the last `say()`:', { page: '- Never draw after the last `<say>`:', say: '- Never draw after the last sentence:' }],
  ['add a `<style>` with new rules for those ids: `add(to: "c.part", text: "<style>#n3{left:120px}</style>")`.', {
    page: 'write a `<style>` with new rules for those ids: `<style>#n3{left:120px}</style>`.',
    bare: 'write a `<style>` with new rules for those ids: `<style>#n3{left:120px}</style>`.',
  }],
  ['- To add inside an element: `add(to: "c.part:#id", text: …)`. When targeting', {
    page: '- To add inside an element you have already closed: `<add to="#id">…</add>`. While it is still open, just write on, with a `<say>` inside it. When targeting',
    bare: '- To add inside an element you have closed: `<add to="#id">…</add>`. When targeting',
  }],
  ['- To take something away: `clear(at: "c.part:#id")`.', { page: '- To take something away: `<clear at="c.id"/>`.', bare: '- To take something away: `clear(at: "c.id")`.' }],
  ['- An `html()` part is the canvas width minus 32 points: 388 on the default 420 canvas, 608 on the widest (`w: 640`).', {
    page: '- What you write in a canvas is the canvas width minus 32 points: 388 on the default 420 canvas, 608 on the widest (`w="640"`).',
    bare: '- What you write in a canvas is the canvas width minus 32 points: 388 on the default 420 canvas, 608 on the widest (`w: 640`).',
  }],
  ['`ring(at: "c.part:#id")` and `arrow(from: "c.part:#id", to: …)` point at any element with an id', {
    page: '`<ring at="c.id"/>` and `<arrow from="c.id" to=…/>` point at any element with an id',
    bare: '`ring(at: "c.id")` and `arrow(from: "c.id", to: …)` point at any element with an id',
  }],
  ['- Light the thing being looked at inside the `html()` rather than with `ring()`,', {
    page: '- Light the thing being looked at with a `<style>` rule rather than with `<ring>`,',
    bare: '- Light the thing being looked at with a `<style>` rule rather than with `ring()`,',
  }],
  ['(the code, a harder case). Use `keep: true`.', { page: '(the code, a harder case). Use `keep`.' }],
  ['in the same `<svg>` (`w: 640` gives the room)', { page: 'in the same `<svg>` (`w="640"` gives the room)' }],
  ['- The opening `html()` is under about 600 characters, and each `add()` under about 300.', {
    page: '- What comes before the second `<say>` is under about 600 characters, and each later piece under about 300.',
    bare: '- What comes before the second `say()` is under about 600 characters, and each later piece under about 300.',
    say: '- What comes before the second `say` is under about 600 characters, and each later beat under about 300.',
  }],
];

const pairsFor = (table, format) => table.filter(([, to]) => to[format] !== undefined).map(([from, to]) => [from, to[format]]);
const ALL_CALLS = ['say', 'canvas', 'html', 'add', 'chart', 'diagram', 'image', 'card', 'ring', 'highlight', 'point_cursor', 'dot', 'arrow', 'clear'];

export function buildPrompt(main, format) {
  let text = main;
  if (format === 'page') {
    const tags = between(main, 'Oko builds these tags, so write no layout for them and close each one:', 'Write no colours, fonts, transitions or animations of your own.', 'prompt tags').text;
    const actions = between(main, '- **Actions:**', '\n', 'prompt actions').text.trimEnd();
    const classes = between(main, '- **Closed `class` list', '\n', 'prompt classes').text.trimEnd();
    const language = readFileSync(join(here, 'language.md'), 'utf8')
      .replace('{{TAGS}}', () => tags).replace('{{ACTIONS}}', () => actions).replace('{{CLASSES}}', () => classes);
    const section = between(main, '## The `oko` language', '### Examples', 'prompt language section');
    text = main.slice(0, section.a) + language + '### Examples' + main.slice(section.b);
  }
  text = convertBlocks(swap(text, pairsFor(PROMPT, format), 'prompt'), format);
  if (format === 'page') assertNone(text.replace(/`(?:click|type_text|press_key|open|copy_to_clipboard|wait_for|insert_here)\([^`]*`/g, ''), ALL_CALLS, 'prompt');
  if (format === 'bare') assertNone(text, ['html'], 'prompt');
  return text;
}

export function buildSkill(skill, format) {
  const text = convertBlocks(swap(skill, pairsFor(SKILL, format), 'skill'), format);
  if (format === 'page') assertNone(text, ALL_CALLS, 'skill');
  if (format === 'bare') assertNone(text, ['html'], 'skill');
  return text;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [kind, file] = process.argv.slice(2);
  const format = process.argv.includes('--format') ? process.argv[process.argv.indexOf('--format') + 1] : 'page';
  const build = { prompt: buildPrompt, skill: buildSkill }[kind];
  if (!build || !file || !CONVERT[format]) { console.error('usage: node page.mjs prompt|skill <file> --format bare|say|page'); process.exit(2); }
  process.stdout.write(build(readFileSync(file, 'utf8'), format));
}
