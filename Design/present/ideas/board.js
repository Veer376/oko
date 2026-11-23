// Lays out the idea cards and the migration map, and runs one animation loop for the cards in view.
//
//   IDEAS ──► <article> per idea (stage canvas + copy + port status) grouped by SECTIONS
//         └─► migration map: idea links grouped by PORT status
//   rAF ──► for each visible card: t = (now − card.start) mod duration ──► idea.draw(ctx, t, env)
//   Reduce Motion ──► each card paints idea.still once, no loop
//   pen ──► loadPen() (defaults + anything the stroke lab saved) ──► env.pen for every stroke
import { PALETTES } from '../marks.js';
import { glowFor } from './hand.js';
import { loadPen, clearPen, isCustom, inkFor } from './pen.js';
import { IDEAS, SECTIONS, PORT } from './ideas.js';

const VERDICTS = { first: 'Build first', next: 'Next', later: 'Later' };
const STAGE_RATIO = 0.62;

const board = document.getElementById('idea-board');
const map = document.getElementById('migration-map');
const penStatus = document.getElementById('pen-status');
const themeButtons = [...document.querySelectorAll('[data-theme-choice]')];
const paletteSelect = document.getElementById('palette-select');
const restartButton = document.getElementById('restart-all');
const motion = window.matchMedia('(prefers-reduced-motion: reduce)');

const view = { dark: true, palette: 'glacier', pen: loadPen() };
const cards = [];
const numbers = new Map();
const layer = document.createElement('canvas');
const layerCtx = layer.getContext('2d');

function escapeHtml(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

const pad = (n) => String(n).padStart(2, '0');

function build() {
  let number = 0;
  for (const section of SECTIONS) {
    const wrap = document.createElement('section');
    wrap.className = 'idea-section';
    wrap.innerHTML = `<header><h2>${escapeHtml(section.title)}</h2><p>${escapeHtml(section.line)}</p></header><div class="idea-grid"></div>`;
    const grid = wrap.querySelector('.idea-grid');
    for (const idea of IDEAS.filter((i) => i.section === section.id)) {
      number += 1;
      numbers.set(idea.id, number);
      const port = PORT[idea.port.status];
      const article = document.createElement('article');
      article.className = 'idea';
      article.id = idea.id;
      article.innerHTML = `
        <button class="idea__stage" type="button" aria-label="Replay ${escapeHtml(idea.title)}"><canvas></canvas></button>
        <div class="idea__body">
          <div class="idea__meta">
            <span class="idea__num">${pad(number)}</span>
            <span class="idea__chips">
              <span class="verdict verdict--${idea.verdict}">${VERDICTS[idea.verdict]}</span>
              <span class="port port--${idea.port.status}" title="${escapeHtml(port.line)}">${escapeHtml(port.label)}</span>
            </span>
          </div>
          <h3>${escapeHtml(idea.title)}</h3>
          <p>${escapeHtml(idea.line)}</p>
          <pre class="idea__call"><code>${escapeHtml(idea.call)}</code></pre>
          <dl class="idea__port">
            <dt>In the app today</dt><dd>${escapeHtml(idea.port.today)}</dd>
            <dt>To port</dt><dd>${escapeHtml(idea.port.needs)}</dd>
          </dl>
        </div>`;
      grid.appendChild(article);
      const stage = article.querySelector('.idea__stage');
      const card = { idea, stage, canvas: stage.querySelector('canvas'), start: performance.now(), visible: false };
      card.ctx = card.canvas.getContext('2d');
      stage.addEventListener('click', () => {
        card.start = performance.now();
        paint(card, performance.now());
      });
      cards.push(card);
    }
    board.appendChild(wrap);
  }
}

function buildMap() {
  map.innerHTML = Object.entries(PORT).map(([status, port]) => {
    const items = IDEAS.filter((idea) => idea.port.status === status);
    const links = items.map((idea) => `<li><a href="#${idea.id}"><span>${pad(numbers.get(idea.id))}</span>${escapeHtml(idea.title)}</a></li>`).join('');
    return `<div class="map-col map-col--${status}">
      <h3><span class="port port--${status}">${escapeHtml(port.label)}</span><span class="map-count">${items.length}</span></h3>
      <p>${escapeHtml(port.line)}</p>
      <ul>${links}</ul>
    </div>`;
  }).join('');
}

function renderPenStatus() {
  if (isCustom(view.pen)) {
    penStatus.innerHTML = 'Drawing with the pen you tuned in the <a href="stroke.html">stroke lab</a>. <button type="button" class="link-button" id="pen-reset">Back to defaults</button>';
    penStatus.querySelector('#pen-reset').addEventListener('click', () => {
      clearPen();
      view.pen = loadPen();
      renderPenStatus();
      paintAll();
    });
  } else {
    penStatus.innerHTML = 'Default pen. Tune weight, taper, light and timing in the <a href="stroke.html">stroke lab</a>.';
  }
}

function paint(card, now) {
  const { idea, canvas, ctx } = card;
  const W = canvas.clientWidth;
  if (!W) return;
  const H = Math.round(W * STAGE_RATIO);
  const dpr = window.devicePixelRatio || 1;
  if (canvas.width !== Math.round(W * dpr) || canvas.height !== Math.round(H * dpr)) {
    canvas.width = Math.round(W * dpr);
    canvas.height = Math.round(H * dpr);
    canvas.style.height = `${H}px`;
  }
  if (layer.width !== canvas.width || layer.height !== canvas.height) {
    layer.width = canvas.width;
    layer.height = canvas.height;
  }
  const t = motion.matches ? idea.still : ((now - card.start) / 1000) % idea.duration;
  const { pen } = view;
  const env = {
    W,
    H,
    u: W / 400,
    dark: view.dark,
    palette: PALETTES[view.palette],
    pen,
    glow: (time, start, done) => glowFor(time, start, done, pen.coolDown),
    ...inkFor(view.dark),
    // Strokes overlap at their joints; compositing through a layer keeps a faded mark even.
    layered(alpha, drawMark) {
      if (alpha <= 0.005) return;
      layerCtx.setTransform(1, 0, 0, 1, 0, 0);
      layerCtx.clearRect(0, 0, layer.width, layer.height);
      layerCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
      drawMark(layerCtx);
      ctx.save();
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.globalAlpha = Math.min(1, alpha);
      ctx.drawImage(layer, 0, 0);
      ctx.restore();
    },
  };
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, W, H);
  idea.draw(ctx, t, env);
}

function frame(now) {
  for (const card of cards) {
    if (card.visible) paint(card, now);
  }
  if (!motion.matches) requestAnimationFrame(frame);
}

function paintAll() {
  const now = performance.now();
  for (const card of cards) paint(card, now);
}

function setTheme(dark) {
  view.dark = dark;
  document.documentElement.dataset.stage = dark ? 'dark' : 'light';
  for (const button of themeButtons) button.setAttribute('aria-pressed', String((button.dataset.themeChoice === 'dark') === dark));
  paintAll();
}

for (const [key, palette] of Object.entries(PALETTES)) {
  const option = document.createElement('option');
  option.value = key;
  option.textContent = palette.name;
  paletteSelect.appendChild(option);
}
paletteSelect.value = view.palette;
paletteSelect.addEventListener('change', () => {
  view.palette = paletteSelect.value;
  paintAll();
});
for (const button of themeButtons) {
  button.addEventListener('click', () => setTheme(button.dataset.themeChoice === 'dark'));
}
restartButton.addEventListener('click', () => {
  const now = performance.now();
  for (const card of cards) card.start = now;
  paintAll();
});
// The lab saves in another tab; pick its pen up without a reload.
window.addEventListener('storage', () => {
  view.pen = loadPen();
  renderPenStatus();
  paintAll();
});

build();
buildMap();
renderPenStatus();
const observer = new IntersectionObserver((entries) => {
  for (const entry of entries) {
    const card = cards.find((c) => c.stage === entry.target);
    if (card) card.visible = entry.isIntersecting;
  }
}, { rootMargin: '120px' });
for (const card of cards) observer.observe(card.stage);
window.addEventListener('resize', paintAll);
motion.addEventListener('change', () => {
  paintAll();
  if (!motion.matches) requestAnimationFrame(frame);
});

document.fonts.ready.then(() => {
  setTheme(true);
  if (!motion.matches) requestAnimationFrame(frame);
});
