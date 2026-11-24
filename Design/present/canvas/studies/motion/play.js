// Canvas motion: the five moves (arrive, change, emphasise, leave, draw) on a scripted answer and on
// recorded answers with Oko's recorded voice. Serve the repository root (evals/visual-formats/serve.py).
//
//   answer ──► buildTimeline ──► Stage.apply per item ──► render ──► EngineStandIn.afterRender
//   canvas.css, html-base.js and motion.js say how each move looks; EngineStandIn decides what moves,
//   which is the engine's job in render.js and html.js once it's ported there.
//
//   Slow plays the clock and every motion token at a quarter speed, without the voice.
//   Reduce sets data-motion="reduce", the tokens Reduce Motion uses.
import { Stage, SCREEN, fontsReady } from '../../render.js';
import { ready, liftableBlocks } from '../../markdown.js';
import { buildTimeline, exampleAnswer } from '../../timeline.js';
import { parseName } from '../../spec.js';
import { arrive, leave } from '../../motion.js';

const RUN = '2026-11-24-all51-html-sol';
const MOVES = {
  opener: 'A queue lines things up.',
  statements: [
    'say("A queue lines things up: first in, first out.")',
    'canvas(id: "q", title: "A queue", w: 440)',
    'card(on: "q", id: "desk", x: 16, y: 30, w: 92, text: "**Counter**")',
    `html(on: "q", id: "line", x: 168, y: 16, w: 256, text: """
<style>#lane{position:relative;height:88px}#lane .box{position:absolute;top:8px;width:58px}</style>
<div id="lane"><div class="box big" id="a" style="left:0">A</div><div class="box big" id="b" style="left:72px">B</div></div>
<p id="cap" class="small muted">Two waiting</p>
""")`,
    'say("C joins at the back.")',
    'add(to: "q.line:#lane", text: "<div class=\\"box big\\" id=\\"c\\" style=\\"left:144px\\">C</div>")',
    'add(to: "q.line", text: "<p id=\\"cap\\" class=\\"small muted\\">C joins at the back</p>")',
    'say("The one at the front is served first.")',
    'add(to: "q.line", text: "<style>#a{border-color:var(--focus);box-shadow:var(--lit)}#b,#c{opacity:var(--dim)}</style><p id=\\"cap\\" class=\\"small muted\\">The front is served first</p>")',
    'say("A leaves, and everyone moves up.")',
    'remove(at: "q.line:#a")',
    'add(to: "q.line", text: "<style>#b{left:0;opacity:1}#c{left:72px;opacity:1}</style><p id=\\"cap\\" class=\\"small muted\\">Everyone moves up</p>")',
    'say("B goes to the counter next.")',
    'arrow(from: "q.line:#b", to: "q.desk", label: "next")',
  ],
};
const TASKS = [
  { id: 'moves', name: 'The moves', shows: 'arrive, change, emphasise, leave, draw', ...MOVES },
  { id: '51', name: 'Bubble sort', shows: 'moves and colour, recorded' },
  { id: '26', name: 'Bell curve', shows: 'opacity steps, recorded' },
  { id: '47', name: 'Merge sort', shows: 'a diagram and a card growing, recorded' },
  { id: '21', name: 'Atom', shows: 'a picture arriving, recorded' },
];

// The canvas skill's examples, read from the skill itself so the study plays exactly what the model reads:
//   **Things that move:** ````\nOpener.\n\n```oko … ``` ````  ──►  { id: 'skill-1', opener, statements }
const skill = await fetch('/Resources/Skills/canvas/SKILL.md').then((r) => (r.ok ? r.text() : '')).catch(() => '');
for (const [i, m] of [...(skill.split('## Examples')[1] || '').matchAll(/\*\*([^*]+):\*\*\n````\n([^\n]+)\n\n```oko\n([\s\S]*?)```\n````/g)].entries()) {
  TASKS.push({ id: `skill-${i + 1}`, name: `Skill: ${m[1].toLowerCase()}`, shows: 'an example in the canvas skill', opener: m[2], statements: splitStatements(m[3]) });
}

const $ = (s) => document.querySelector(s);
const spec = await fetch('../../spec.json').then((r) => r.json());
const run = await fetch(`/api/run?name=${RUN}`).then((r) => r.json());
await ready();
await fontsReady();
const voice = run.voice || {};

/**
 * What the engine will do, done here after each render so the moves can be seen now:
 * 1. Elements of an html part that weren't shown before arrive (motion.js): the outermost new
 *    ones, in document order, --canvas-stagger apart. The part itself doesn't arrive.
 * 2. A card that was already shown doesn't arrive again on add(): only its new blocks do.
 * 3. A line or arrow on a canvas gets pathLength="1", so it draws itself.
 * 4. remove(at) plays the element's leave (motion.js) and then takes it out.
 */
class EngineStandIn {
  constructor(stage) {
    this.stage = stage;
    this.restart();
  }

  restart() {
    this.seen = new WeakSet();
    this.blocks = new Map();
    this.removed = new Set();
    this.stage.htmlParts.cache.clear();
  }

  afterRender(animate) {
    for (const c of this.stage.canvases.values()) {
      for (const p of c.parts) {
        if (p.kind === 'html' && p.node?.shadowRoot) this.html(p.node, animate);
        else if (p.kind === 'card' && p.node) this.card(c, p, animate);
      }
    }
    if (!animate) return;
    for (const g of this.stage.canvasLayer.querySelectorAll('.oko-draw g.oko-enter:not(.is-dashed, .is-dotted)')) {
      for (const path of g.querySelectorAll('.oko-path')) path.setAttribute('pathLength', '1');
    }
  }

  html(node, animate) {
    node.classList.remove('oko-enter');
    const fresh = [...node.shadowRoot.querySelectorAll('*')].filter((e) => e.tagName !== 'STYLE' && !this.seen.has(e));
    const outermost = fresh.filter((e) => !e.parentElement || this.seen.has(e.parentElement));
    fresh.forEach((e) => this.seen.add(e));
    if (animate) outermost.forEach((e, i) => arrive(e, i));
  }

  card(c, p, animate) {
    const key = `${c.id}.${p.args.id ?? p.index}`;
    const blocks = [...p.node.children];
    const before = this.blocks.get(key);
    this.blocks.set(key, blocks.length);
    if (before === undefined) return; // a new card arrives whole, as .oko-enter
    p.node.classList.remove('oko-enter');
    if (animate) blocks.slice(before).forEach((e, i) => arrive(e, i));
  }

  /** remove(at): the element leaves, then is taken out. Without animation it's taken out at once. */
  remove(item, animate) {
    const key = `${item.t}:${item.raw}`;
    if (this.removed.has(key)) return;
    this.removed.add(key);
    const at = /at:\s*"([^"]+)"/.exec(item.raw)?.[1];
    const n = at && parseName(at);
    const part = n && this.stage.canvases.get(n.canvas)?.parts.find((q) => q.args.id === n.part);
    const el = part?.node?.shadowRoot?.getElementById(n.inside?.replace(/^#/, ''));
    if (!el) return;
    if (!animate) { el.remove(); return; }
    leave(el).then(() => el.remove());
  }
}

// ── The stage ────────────────────────────────────────────────────────────

const frameEl = $('#frame');
const stage = new Stage(frameEl, { spec, format: 'html' });
const engine = new EngineStandIn(stage);
let theme = 'light';

const darkScreens = new Map();
function darkScreen(src) {
  if (!darkScreens.has(src)) {
    darkScreens.set(src, new Promise((resolve) => {
      const img = new Image();
      img.onload = () => {
        const cv = document.createElement('canvas');
        cv.width = img.naturalWidth;
        cv.height = img.naturalHeight;
        const ctx = cv.getContext('2d');
        ctx.drawImage(img, 0, 0);
        // Invert lightness, keep hue: a fair stand-in for the same apps in dark mode.
        const px = ctx.getImageData(0, 0, cv.width, cv.height);
        const a = px.data;
        for (let i = 0; i < a.length; i += 4) {
          const l = (Math.max(a[i], a[i + 1], a[i + 2]) + Math.min(a[i], a[i + 1], a[i + 2])) / 2;
          const shift = 255 - 2 * l;
          for (let k = 0; k < 3; k++) a[i + k] = Math.max(0, Math.min(255, (a[i + k] + shift) * 0.9));
        }
        ctx.putImageData(px, 0, 0);
        resolve(cv.toDataURL('image/png'));
      };
      img.onerror = () => resolve(src);
      img.src = src;
    }));
  }
  return darkScreens.get(src);
}

// ── Replay ───────────────────────────────────────────────────────────────

let tl = null;
let task = null;
let duration = 1;
let t = 0;
let lastKey = '';
let playing = false;
let raf = 0;
const audio = new Audio();
let speaking = null;
const slow = () => $('#slow').checked;

function drawAt(time, { animate = false } = {}) {
  const due = tl.items.filter((i) => i.t <= time);
  const key = `${due.length}:${tl.beatAt(time)}`;
  if (key !== lastKey) {
    lastKey = key;
    stage.reset();
    for (const item of due) {
      const meta = { ...item, fresh: animate && item.t > time - 0.4 };
      if (item.kind === 'lift') stage.lift(item.markdown, meta);
      else stage.apply(item.raw, meta);
    }
    stage.render({ beat: tl.beatAt(time) });
    engine.afterRender(animate);
    for (const item of due) if (/^\s*remove\(/.test(item.raw || '')) engine.remove(item, animate);
  }
  const line = tl.captionAt(time);
  $('#caption').textContent = line ? `“${line.text}”` : '';
  $('#clock').textContent = `${time.toFixed(1)} / ${duration.toFixed(1)} s`;
}

/** Frames the stage on everything the answer draws by its end. */
function frame() {
  engine.restart();
  lastKey = '';
  drawAt(duration);
  const r = stage.drawnRegion() || { x: 0, y: 0, w: SCREEN.w, h: SCREEN.h };
  frameEl.style.height = `${stage.showRegion({ ...r, w: Math.min(SCREEN.w - r.x, r.w) }, frameEl.clientWidth || 900)}px`;
}

async function showTask(id) {
  stop();
  task = TASKS.find((x) => x.id === id) || TASKS[0];
  for (const b of document.querySelectorAll('.tasks button')) b.setAttribute('aria-pressed', String(b.dataset.id === task.id));
  let screen = 'desktop';
  if (task.statements) {
    tl = buildTimeline(exampleAnswer(task.opener, task.statements), { lift: liftableBlocks });
  } else {
    const answer = await fetch(`/evals/visual-formats/runs/${RUN}/answers/${task.id}-html-1.json`).then((r) => r.json());
    tl = buildTimeline(answer, { lift: liftableBlocks, seconds: (text) => voice[text]?.seconds });
    screen = run.run.taskMeta[task.id].screen;
  }
  duration = tl.duration;
  const win = run.run.screens?.[screen]?.window;
  const src = `/evals/visual-formats/screens/${screen}.png`;
  await stage.setScreen({ src: theme === 'dark' ? await darkScreen(src) : src, window: win && { x: win.x, y: win.y, w: win.w, h: win.h } });
  stage.setTheme(theme);
  t = duration;
  frame();
  location.hash = task.id;
}

function speak() {
  const line = tl.captionAt(t);
  const clip = !slow() && !task.statements && line && voice[line.text];
  if (!clip) { audio.pause(); speaking = null; return; }
  if (speaking === line) return;
  speaking = line;
  audio.src = `/evals/visual-formats/runs/${RUN}/voice/${clip.file}`;
  audio.currentTime = Math.max(0, t - line.start);
  audio.play().catch(() => {});
}

function play() {
  if (playing) return stop();
  if (t >= duration - 0.05) { t = 0; engine.restart(); lastKey = ''; }
  playing = true;
  $('#play').textContent = 'Pause';
  let last = performance.now();
  const tick = (now) => {
    t = Math.min(duration, t + ((now - last) / 1000) * (slow() ? 0.25 : 1));
    last = now;
    drawAt(t, { animate: true });
    speak();
    if (t < duration && playing) raf = requestAnimationFrame(tick);
    else stop();
  };
  raf = requestAnimationFrame(tick);
}

function stop() {
  playing = false;
  cancelAnimationFrame(raf);
  audio.pause();
  speaking = null;
  $('#play').textContent = 'Play';
}

// ── Wiring ───────────────────────────────────────────────────────────────

for (const x of TASKS) {
  const b = document.createElement('button');
  b.dataset.id = x.id;
  b.title = x.shows;
  b.textContent = x.name;
  b.onclick = () => showTask(x.id);
  $('#tasks').append(b);
}
$('#play').onclick = play;
$('#slow').onchange = () => frameEl.classList.toggle('slow', slow());
$('#reduce').onchange = (e) => { if (e.target.checked) stage.root.dataset.motion = 'reduce'; else delete stage.root.dataset.motion; };
$('#style').onchange = (e) => { if (e.target.value === 'glass') delete stage.root.dataset.canvasStyle; else stage.root.dataset.canvasStyle = e.target.value; frame(); };
$('#theme').onchange = (e) => { theme = e.target.value; showTask(task.id); };
addEventListener('keydown', (e) => {
  if (e.target.closest?.('select, input')) return;
  if (e.key === ' ') { e.preventDefault(); play(); }
  const n = Number(e.key);
  if (n >= 1 && n <= TASKS.length) showTask(TASKS[n - 1].id);
});
addEventListener('resize', () => { if (tl && !playing) frame(); });

await showTask(location.hash.slice(1) || 'moves');

/** The statements of an oko block, one string each, split where the parser would end them. */
function splitStatements(body) {
  const out = [];
  let depth = 0, buf = '', inStr = false, triple = false;
  for (let i = 0; i < body.length; i++) {
    const c = body[i];
    buf += c;
    if (triple) { if (body.startsWith('"""', i)) { buf += '""'; i += 2; triple = false; } continue; }
    if (inStr) { if (c === '\\') { buf += body[++i] ?? ''; } else if (c === '"') inStr = false; continue; }
    if (body.startsWith('"""', i)) { buf += '""'; i += 2; triple = true; continue; }
    if (c === '"') { inStr = true; continue; }
    if (c === '(') depth++;
    if (c === ')') { depth--; if (depth === 0) { out.push(buf.trim()); buf = ''; } }
  }
  return out.filter(Boolean);
}
