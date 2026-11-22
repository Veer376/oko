// Lays out the idea cards and runs one animation loop for the cards in view.
//
//   IDEAS ──► <article> per idea (stage canvas + copy) grouped by SECTIONS
//   rAF ──► for each visible card: t = (now − card.start) mod duration ──► idea.draw(ctx, t, env)
//   Reduce Motion ──► each card paints idea.still once, no loop
import { PALETTES } from '../marks.js';
import { IDEAS, SECTIONS } from './ideas.js';

const VERDICTS = { first: 'Build first', next: 'Next', later: 'Later' };
const STAGE_RATIO = 0.62;

const board = document.getElementById('idea-board');
const themeButtons = [...document.querySelectorAll('[data-theme-choice]')];
const paletteSelect = document.getElementById('palette-select');
const restartButton = document.getElementById('restart-all');
const motion = window.matchMedia('(prefers-reduced-motion: reduce)');

const view = { dark: true, palette: 'glacier' };
const cards = [];
const layer = document.createElement('canvas');
const layerCtx = layer.getContext('2d');

function tones(dark) {
  return dark
    ? { ink: '#F4F3EE', muted: 'rgba(244, 243, 238, 0.42)', counter: 'rgba(0, 0, 0, 0.55)' }
    : { ink: '#111216', muted: 'rgba(17, 18, 22, 0.38)', counter: 'rgba(255, 255, 255, 0.78)' };
}

function escapeHtml(text) {
  return String(text).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

function build() {
  let number = 0;
  for (const section of SECTIONS) {
    const wrap = document.createElement('section');
    wrap.className = 'idea-section';
    wrap.innerHTML = `<header><h2>${escapeHtml(section.title)}</h2><p>${escapeHtml(section.line)}</p></header><div class="idea-grid"></div>`;
    const grid = wrap.querySelector('.idea-grid');
    for (const idea of IDEAS.filter((i) => i.section === section.id)) {
      number += 1;
      const article = document.createElement('article');
      article.className = 'idea';
      article.id = idea.id;
      article.innerHTML = `
        <button class="idea__stage" type="button" aria-label="Replay ${escapeHtml(idea.title)}"><canvas></canvas></button>
        <div class="idea__body">
          <div class="idea__meta"><span class="idea__num">${String(number).padStart(2, '0')}</span><span class="verdict verdict--${idea.verdict}">${VERDICTS[idea.verdict]}</span></div>
          <h3>${escapeHtml(idea.title)}</h3>
          <p>${escapeHtml(idea.line)}</p>
          <pre class="idea__call"><code>${escapeHtml(idea.call)}</code></pre>
          <p class="idea__cost">${escapeHtml(idea.cost)}</p>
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
  const env = {
    W,
    H,
    u: W / 400,
    dark: view.dark,
    palette: PALETTES[view.palette],
    ...tones(view.dark),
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

build();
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
