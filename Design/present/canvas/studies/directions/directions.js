// Canvas directions: the same recorded answers drawn in each candidate signature (Notch, Paper,
// Glass, and Glass + Paper), in light and
// dark, replayed with Oko's recorded Phonon voice. Serve the repository root (evals/visual-formats/serve.py).
//
//   answers/<task>-html-1.json ──► buildTimeline (voice-timed) ──► one Stage per direction × appearance
//   stage.root.dataset.direction = notch | paper | glass         (directions.css)
//   stage.setTheme(light | dark)                                 (Notch is always dark)
import { Stage, SCREEN, fontsReady } from '../../render.js';
import { ready, liftableBlocks } from '../../markdown.js';
import { buildTimeline } from '../../timeline.js';

const RUN = '2026-11-24-all51-html-sol';
const TASKS = [
  { id: '08', name: 'Gold', shows: 'card and chart' },
  { id: '47', name: 'Merge sort', shows: 'diagram and card' },
  { id: '21', name: 'Atom', shows: 'html picture' },
  { id: '51', name: 'Bubble sort', shows: 'html animation' },
  { id: '41', name: 'Cache', shows: 'diagram and screen marks' },
];
const DIRECTIONS = [
  { id: 'notch', name: 'Notch', about: 'Part of Oko’s dark body: smoked black glass and warm ink, the same in light and dark mode. The eyes mark every canvas.', theme: { light: 'dark', dark: 'dark' } },
  { id: 'paper', name: 'Paper', about: 'A quiet sheet beside your work: flat, editorial, hairlines and type do the work. Follows your Mac’s appearance.', theme: { light: 'light', dark: 'dark' } },
  { id: 'glass', name: 'Glass', about: 'Light glass floating over your work, with Oko’s warm-to-cool light as one hairline. Follows your Mac’s appearance.', theme: { light: 'light', dark: 'dark' } },
  { id: 'sheet', name: 'Glass + Paper', about: 'A glass shell and title floating over your work, with a paper sheet inside for reading. The eyes in the title. Follows your Mac’s appearance.', theme: { light: 'light', dark: 'dark' } },
];
const MODES = ['light', 'dark'];

const $ = (s) => document.querySelector(s);
const spec = await fetch('../../spec.json').then((r) => r.json());
const run = await fetch(`/api/run?name=${RUN}`).then((r) => r.json());
await ready();
await fontsReady();
const voice = run.voice || {};

// ── The grid: one stage per direction and appearance ─────────────────────

const cells = [];
for (const d of DIRECTIONS) {
  const row = document.createElement('section');
  row.className = 'row';
  row.innerHTML = `<div class="about"><h2>${d.name}</h2><p>${d.about}</p></div>`;
  for (const mode of MODES) {
    const frame = document.createElement('div');
    frame.className = 'frame';
    row.append(frame);
    const stage = new Stage(frame, { spec, format: 'html' });
    stage.root.dataset.direction = d.id;
    stage.setTheme(d.theme[mode]);
    cells.push({ d, mode, stage, frame });
  }
  $('#rows').append(row);
}

// ── Screens: the made-up screenshot, and a dark-mode version of it ───────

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
          const [r, g, b] = [a[i], a[i + 1], a[i + 2]];
          const l = (Math.max(r, g, b) + Math.min(r, g, b)) / 2;
          const shift = 255 - 2 * l;
          a[i] = Math.max(0, Math.min(255, (r + shift) * 0.9));
          a[i + 1] = Math.max(0, Math.min(255, (g + shift) * 0.9));
          a[i + 2] = Math.max(0, Math.min(255, (b + shift) * 0.9));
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
let duration = 1;
let t = 0;
let lastKey = '';
let playing = false;
let raf = 0;
const audio = new Audio();
let speaking = null;

function drawAt(time, { animate = false } = {}) {
  const key = `${tl.items.filter((i) => i.t <= time).length}:${tl.beatAt(time)}`;
  if (key !== lastKey) {
    lastKey = key;
    for (const c of cells) {
      c.stage.reset();
      for (const item of tl.items) {
        if (item.t > time) break;
        const meta = { ...item, fresh: animate && item.t > time - 0.4 };
        if (item.kind === 'lift') c.stage.lift(item.markdown, meta);
        else c.stage.apply(item.raw, meta);
      }
      c.stage.render({ beat: tl.beatAt(time) });
    }
  }
  const line = tl.captionAt(time);
  $('#caption').textContent = line ? `“${line.text}”` : '';
  $('#clock').textContent = `${time.toFixed(1)} / ${duration.toFixed(1)} s`;
}

/** Frames every stage on the same region: everything any direction drew at the end. */
function frame() {
  const regions = cells.map((c) => c.stage.drawnRegion()).filter(Boolean);
  const r = regions.length
    ? (() => {
      const x0 = Math.min(...regions.map((q) => q.x)), y0 = Math.min(...regions.map((q) => q.y));
      const x1 = Math.max(...regions.map((q) => q.x + q.w)), y1 = Math.max(...regions.map((q) => q.y + q.h));
      return { x: x0, y: y0, w: Math.min(SCREEN.w - x0, x1 - x0), h: Math.min(SCREEN.h - y0, y1 - y0) };
    })()
    : { x: 0, y: 0, w: SCREEN.w, h: SCREEN.h };
  for (const c of cells) {
    const width = c.frame.clientWidth || 520;
    c.frame.style.height = `${c.stage.showRegion(r, width)}px`;
  }
  lastKey = '';
  drawAt(t);
}

async function showTask(id) {
  stop();
  for (const b of document.querySelectorAll('.tasks button')) b.setAttribute('aria-pressed', String(b.dataset.id === id));
  const answer = await fetch(`/evals/visual-formats/runs/${RUN}/answers/${id}-html-1.json`).then((r) => r.json());
  tl = buildTimeline(answer, { lift: liftableBlocks, seconds: (text) => voice[text]?.seconds });
  duration = tl.duration;
  const meta = run.run.taskMeta[id];
  const src = `/evals/visual-formats/screens/${meta.screen}.png`;
  const win = run.run.screens?.[meta.screen]?.window;
  const appWindow = win && { x: win.x, y: win.y, w: win.w, h: win.h };
  await Promise.all(cells.map(async (c) => c.stage.setScreen({ src: c.mode === 'dark' ? await darkScreen(src) : src, window: appWindow })));
  for (const c of cells) {
    c.stage.scaleTo(c.frame.clientWidth || 520);
    c.stage.onRedraw = () => { if (!playing && t >= duration - 1e-6) frame(); };
  }
  t = duration;
  lastKey = '';
  drawAt(t);
  frame();
  location.hash = id;
}

function speak() {
  const line = tl.captionAt(t);
  const clip = line && voice[line.text];
  if (!clip) { audio.pause(); speaking = null; return; }
  if (speaking === line) return;
  speaking = line;
  audio.src = `/evals/visual-formats/runs/${RUN}/voice/${clip.file}`;
  audio.currentTime = Math.max(0, t - line.start);
  audio.play().catch(() => {});
}

function play() {
  if (playing) return stop();
  if (t >= duration - 0.05) t = 0;
  playing = true;
  $('#play').textContent = 'Pause';
  const t0 = performance.now() - t * 1000;
  const tick = (now) => {
    t = Math.min(duration, (now - t0) / 1000);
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

for (const task of TASKS) {
  const b = document.createElement('button');
  b.dataset.id = task.id;
  b.title = task.shows;
  b.textContent = task.name;
  b.onclick = () => showTask(task.id);
  $('#tasks').append(b);
}
$('#play').onclick = play;
addEventListener('keydown', (e) => {
  if (e.key === ' ') { e.preventDefault(); play(); }
  const n = Number(e.key);
  if (n >= 1 && n <= TASKS.length) showTask(TASKS[n - 1].id);
});
addEventListener('resize', () => { if (tl) frame(); });

await showTask(TASKS.some((x) => x.id === location.hash.slice(1)) ? location.hash.slice(1) : TASKS[0].id);
