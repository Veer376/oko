// Canvas palette study: renders all 8 hues x 5 shades, runs the categorical colour checker
// live on the page, replays the skill's insertion example in all 8 accents, renders 1/4/9-series
// charts, a diagram whose lit node moves across 3 add()s, and glow examples across all 3 styles.
import { Stage, fontsReady } from '../../render.js';
import { ready } from '../../markdown.js';

const HUES = ['blue', 'orange', 'violet', 'green', 'pink', 'amber', 'teal', 'red'];
const SHADES = [1, 2, 3, 4, 5];
const GROUNDS = { light: [250, 249, 246], dark: [26, 26, 28] };

const $ = (s) => document.querySelector(s);
const [spec, tokens] = await Promise.all([
  fetch('../../spec.json').then((r) => r.json()),
  fetch('/Design/tokens.json').then((r) => r.json()),
]);
await Promise.all([ready(), fontsReady()]);

// ── Colour math (sRGB -> Linear -> XYZ/Lab -> CIEDE2000, Viénot CVD, WCAG) ──

function hexToRgb(hex) {
  const n = parseInt(hex.replace('#', ''), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}

function srgbToLinear(c) {
  const s = c / 255;
  return s <= 0.04045 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
}

function linearToSrgb(c) {
  const clamped = Math.max(0, Math.min(1, c));
  const v = clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * Math.pow(clamped, 1 / 2.4) - 0.055;
  return Math.round(v * 255);
}

function rgbToOklab([r, g, b]) {
  const rl = srgbToLinear(r), gl = srgbToLinear(g), bl = srgbToLinear(b);
  const l = Math.cbrt(0.4122214708 * rl + 0.5363325363 * gl + 0.0514459929 * bl);
  const m = Math.cbrt(0.2119034982 * rl + 0.6806995451 * gl + 0.1073969566 * bl);
  const s = Math.cbrt(0.0883024619 * rl + 0.2817188376 * gl + 0.6299787005 * bl);
  return [
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  ];
}

function oklabDe(a, b) {
  return 100 * Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
}

function rgbToLab([r, g, b]) {
  const rl = srgbToLinear(r), gl = srgbToLinear(g), bl = srgbToLinear(b);
  const x = (0.4124564 * rl + 0.3575761 * gl + 0.1804375 * bl) / 0.95047;
  const y = (0.2126729 * rl + 0.7151522 * gl + 0.0721750 * bl) / 1.00000;
  const z = (0.0193339 * rl + 0.1191920 * gl + 0.9503041 * bl) / 1.08883;
  const f = (t) => (t > 0.008856 ? Math.cbrt(t) : 7.787 * t + 16 / 116);
  const fx = f(x), fy = f(y), fz = f(z);
  return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
}

function ciede2000([L1, a1, b1], [L2, a2, b2]) {
  const rad = Math.PI / 180;
  const deg = 180 / Math.PI;
  const C1 = Math.hypot(a1, b1), C2 = Math.hypot(a2, b2);
  const Cbar = (C1 + C2) / 2;
  const Cbar7 = Math.pow(Cbar, 7);
  const G = 0.5 * (1 - Math.sqrt(Cbar7 / (Cbar7 + Math.pow(25, 7))));
  const a1p = a1 * (1 + G), a2p = a2 * (1 + G);
  const C1p = Math.hypot(a1p, b1), C2p = Math.hypot(a2p, b2);
  const h1p = (Math.atan2(b1, a1p) * deg + 360) % 360;
  const h2p = (Math.atan2(b2, a2p) * deg + 360) % 360;
  const dLp = L2 - L1;
  const dCp = C2p - C1p;
  let dhp = 0;
  if (C1p * C2p !== 0) {
    if (Math.abs(h2p - h1p) <= 180) dhp = h2p - h1p;
    else if (h2p - h1p > 180) dhp = h2p - h1p - 360;
    else dhp = h2p - h1p + 360;
  }
  const dHp = 2 * Math.sqrt(C1p * C2p) * Math.sin((dhp / 2) * rad);
  const Lbarp = (L1 + L2) / 2;
  const Cbarp = (C1p + C2p) / 2;
  let Hbarp = h1p + h2p;
  if (C1p * C2p !== 0) {
    if (Math.abs(h1p - h2p) <= 180) Hbarp = (h1p + h2p) / 2;
    else if (h1p + h2p < 360) Hbarp = (h1p + h2p + 360) / 2;
    else Hbarp = (h1p + h2p - 360) / 2;
  }
  const T = 1 - 0.17 * Math.cos((Hbarp - 30) * rad)
    + 0.24 * Math.cos((2 * Hbarp) * rad)
    + 0.32 * Math.cos((3 * Hbarp + 6) * rad)
    - 0.20 * Math.cos((4 * Hbarp - 63) * rad);
  const dTheta = 30 * Math.exp(-Math.pow((Hbarp - 275) / 25, 2));
  const RC = 2 * Math.sqrt(Math.pow(Cbarp, 7) / (Math.pow(Cbarp, 7) + Math.pow(25, 7)));
  const SL = 1 + (0.015 * Math.pow(Lbarp - 50, 2)) / Math.sqrt(20 + Math.pow(Lbarp - 50, 2));
  const SC = 1 + 0.045 * Cbarp;
  const SH = 1 + 0.015 * Cbarp * T;
  const RT = -Math.sin(2 * dTheta * rad) * RC;
  return Math.sqrt(
    Math.pow(dLp / SL, 2)
    + Math.pow(dCp / SC, 2)
    + Math.pow(dHp / SH, 2)
    + RT * (dCp / SC) * (dHp / SH)
  );
}

// Viénot, Brettel & Mollon (1999) linear-RGB CVD simulation matrices.
const CVD_MATRICES = {
  protan: [
    [0.152286, 1.052583, -0.204868],
    [0.114503, 0.786281,  0.099216],
    [-0.003882, -0.048116, 1.051998],
  ],
  deutan: [
    [0.367322, 0.860646, -0.227968],
    [0.280085, 0.672501,  0.047413],
    [-0.011820, 0.042940, 0.968881],
  ],
};

function simulateCvd(rgb, type) {
  const [r, g, b] = rgb.map(srgbToLinear);
  const m = CVD_MATRICES[type];
  return [
    linearToSrgb(m[0][0] * r + m[0][1] * g + m[0][2] * b),
    linearToSrgb(m[1][0] * r + m[1][1] * g + m[1][2] * b),
    linearToSrgb(m[2][0] * r + m[2][1] * g + m[2][2] * b),
  ];
}

function luminance([r, g, b]) {
  return 0.2126 * srgbToLinear(r) + 0.7152 * srgbToLinear(g) + 0.0722 * srgbToLinear(b);
}

function contrastRatio(rgb1, rgb2) {
  const l1 = luminance(rgb1), l2 = luminance(rgb2);
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
}

function runChecker(mode) {
  const ground = GROUNDS[mode];
  const entries = HUES.map((hue) => {
    const hex = tokens.shades[hue]['3'][mode];
    const rgb = hexToRgb(hex);
    return {
      hue,
      hex,
      rgb,
      oklab: rgbToOklab(rgb),
      lab: rgbToLab(rgb),
      protanOk: rgbToOklab(simulateCvd(rgb, 'protan')),
      deutanOk: rgbToOklab(simulateCvd(rgb, 'deutan')),
      contrast: contrastRatio(rgb, ground),
    };
  });

  let worstNormal = { de: Infinity, pair: '' };
  let worstFirst4 = { de: Infinity, pair: '' };
  let worstCvdAdjacent = { de: Infinity, pair: '', type: '' };

  for (let i = 0; i < 4; i++) {
    for (let j = i + 1; j < 4; j++) {
      const de = ciede2000(entries[i].lab, entries[j].lab);
      if (de < worstFirst4.de) worstFirst4 = { de, pair: `${entries[i].hue}/${entries[j].hue}` };
    }
  }
  for (let i = 0; i < entries.length - 1; i++) {
    const a = entries[i], b = entries[i + 1];
    const dNormal = oklabDe(a.oklab, b.oklab);
    if (dNormal < worstNormal.de) worstNormal = { de: dNormal, pair: `${a.hue}/${b.hue}` };
    for (const type of ['protan', 'deutan']) {
      const de = oklabDe(a[`${type}Ok`], b[`${type}Ok`]);
      if (de < worstCvdAdjacent.de) worstCvdAdjacent = { de, pair: `${a.hue}/${b.hue}`, type };
    }
  }
  const amber3 = entries.find((e) => e.hue === 'amber');
  const amber4Rgb = hexToRgb(tokens.shades.amber['4'][mode]);
  const amber4Contrast = contrastRatio(amber4Rgb, ground);
  return { mode, entries, worstNormal, worstFirst4, worstCvdAdjacent, amber3Contrast: amber3.contrast, amber4Contrast };
}

// ── 1. Ramps ──────────────────────────────────────────────────────────────

function renderRamps() {
  const host = $('#ramps');
  host.innerHTML = '';
  for (const mode of ['light', 'dark']) {
    const panel = document.createElement('div');
    panel.className = 'ramp-panel';
    panel.dataset.theme = mode;
    panel.innerHTML = `<h3>${mode} mode</h3>`;
    const grid = document.createElement('div');
    grid.className = 'ramp-grid';
    grid.innerHTML = `<span></span>${SHADES.map((n) => `<span class="ramp-head">shade ${n}${n === 3 ? ' (bare)' : ''}</span>`).join('')}`;
    for (const hue of HUES) {
      const label = document.createElement('span');
      label.className = 'ramp-label';
      label.textContent = hue;
      grid.append(label);
      for (const n of SHADES) {
        const hex = `#${tokens.shades[hue][String(n)][mode]}`;
        const cell = document.createElement('div');
        cell.className = 'swatch';
        cell.dataset.hue = hue;
        cell.dataset.shade = String(n);
        cell.dataset.mode = mode;
        cell.dataset.expected = hex;
        cell.style.background = `var(--oko-${hue}-${n})`;
        const textTone = mode === 'light'
          ? (n <= 2 ? 'var(--oko-text)' : 'var(--oko-surface)')
          : (n <= 2 ? 'var(--oko-text)' : 'var(--oko-canvas)');
        cell.style.color = textTone;
        cell.textContent = hex;
        grid.append(cell);
      }
    }
    panel.append(grid);
    host.append(panel);
  }
}

// ── 2. Checker output ─────────────────────────────────────────────────────

const checkerResults = { light: runChecker('light'), dark: runChecker('dark') };
window.__paletteChecker = checkerResults;

function renderChecker() {
  const host = $('#checker');
  host.innerHTML = '';
  for (const mode of ['light', 'dark']) {
    const r = checkerResults[mode];
    const card = document.createElement('div');
    card.className = 'checker-card';
    card.innerHTML = `
      <h3>${mode === 'light' ? 'Light mode' : 'Dark mode'}</h3>
      <table>
        <thead><tr><th>Check</th><th>Pair / Hue</th><th class="num">Measured</th></tr></thead>
        <tbody>
          <tr><td>Worst normal vision ΔE</td><td>${r.worstNormal.pair}</td><td class="num">${r.worstNormal.de.toFixed(1)}</td></tr>
          <tr><td>Worst adjacent CVD ΔE</td><td>${r.worstCvdAdjacent.pair} (${r.worstCvdAdjacent.type})</td><td class="num">${r.worstCvdAdjacent.de.toFixed(1)}</td></tr>
          <tr><td>First 4 hues min ΔE</td><td>${r.worstFirst4.pair}</td><td class="num">${r.worstFirst4.de.toFixed(1)}</td></tr>
          <tr><td>Amber shade 3 contrast</td><td>amber-3 vs ground</td><td class="num">${r.amber3Contrast.toFixed(1)}:1</td></tr>
          <tr><td>Amber shade 4 contrast</td><td>amber-4 vs ground</td><td class="num">${r.amber4Contrast.toFixed(1)}:1</td></tr>
        </tbody>
      </table>
      <p class="note">${mode === 'light'
        ? 'Light amber accent uses shade 4 (4:1) so --focus stays visible.'
        : 'All 8 shade-3 accents keep strong separation on dark glass/paper.'}</p>
    `;
    host.append(card);
  }
}

// ── Stage helper ──────────────────────────────────────────────────────────

let currentMode = 'light';
let currentStyle = 'glass';
let diagramBeat = 3;
const mountedStages = [];

function createStageCard(container, title, subtitle, statements, { width = 440, beat = 3 } = {}) {
  const card = document.createElement('div');
  card.className = 'stage-card';
  const head = document.createElement('header');
  head.innerHTML = `<strong>${title}</strong><span>${subtitle}</span>`;
  const frame = document.createElement('div');
  frame.className = 'stage-frame';
  frame.dataset.mode = currentMode;
  const issuesEl = document.createElement('div');
  issuesEl.className = 'issues-bar';
  card.append(head, frame, issuesEl);
  container.append(card);

  const stage = new Stage(frame, { spec, format: 'html' });
  const entry = { stage, frame, issuesEl, statements, width, beat };
  mountedStages.push(entry);
  return entry;
}

function replayEntry(entry, { beatOverride } = {}) {
  const { stage, frame, issuesEl, statements } = entry;
  const beat = beatOverride ?? entry.beat;
  frame.dataset.mode = currentMode;
  if (currentStyle === 'glass') delete stage.root.dataset.canvasStyle;
  else stage.root.dataset.canvasStyle = currentStyle;
  stage.setTheme(currentMode);
  stage.reset();
  let curBeat = 0;
  for (const s of statements) {
    if (s.startsWith('say(')) curBeat++;
    if (curBeat > beat) break;
    stage.apply(s, { beat: curBeat, fresh: false });
  }
  stage.render({ beat, animate: false });
  const r = stage.drawnRegion();
  if (r) {
    const pad = 12;
    const region = {
      x: Math.max(0, r.x - pad),
      y: Math.max(0, r.y - pad),
      w: r.w + pad * 2,
      h: r.h + pad * 2,
    };
    const w = frame.clientWidth || entry.width;
    frame.style.height = `${Math.ceil(stage.showRegion(region, w))}px`;
  }
  const allIssues = [...stage.issues, ...stage.layoutIssues].map((i) => i.message);
  issuesEl.textContent = allIssues.length ? `Checker issues: ${allIssues.join(' | ')}` : 'Checker issues: none';
  issuesEl.dataset.issueCount = String(allIssues.length);
}

// ── 3. Skill insertion example across all 8 accents ───────────────────────

function insertionStatements(accent) {
  return [
    'say("To insert 5 into a sorted list, find the first number bigger than 5.")',
    `canvas(id: "ins", title: "Inserting in order (${accent})", accent: "${accent}")`,
    `html(on: "ins", id: "list", text: """
<style>#row{position:relative;height:76px}#row .box{position:absolute;top:0}</style>
<div id="row"><div id="n2" class="box big" style="left:0">2</div><div id="n4" class="box big" style="left:80px">4</div><div id="n7" class="box big" style="left:160px">7</div><div id="n9" class="box big" style="left:240px">9</div></div>
<p id="cap" class="small muted">Where does 5 go?</p>
""")`,
    'say("That is 7, so 7 and everything after it slides one place right.")',
    `add(to: "ins.list", text: """
<style>#n7{left:240px}#n9{left:320px}#n7,#n9{border-color:var(--focus);box-shadow:var(--lit)}#n2,#n4{opacity:var(--dim)}</style>
<p id="cap" class="small muted">7 and 9 move right</p>
""")`,
    'say("5 drops into the gap.")',
    `add(to: "ins.list:#row", text: """
<div id="n5" class="box big" style="left:160px">5</div>
<style>#n7,#n9{border-color:var(--edge);box-shadow:none;opacity:var(--dim)}#n5{border-color:var(--focus);box-shadow:var(--lit)}</style>
<p id="cap" class="small muted">5 goes in the gap</p>
""")`,
    'ring(at: "ins.list:#n5", label: "5")',
  ];
}

for (const hue of HUES) {
  createStageCard($('#accents'), `accent: "${hue}"`, `shade 3${hue === 'amber' ? ' (shade 4 in light)' : ''}`, insertionStatements(hue), { beat: 3 });
}

// ── 4. Charts: 1, 4, 9, and 10 series ─────────────────────────────────────

createStageCard($('#charts'), '1 series (ink)', 'stays ink, never accent', [
  'say("Single series stays ink.")',
  'canvas(id: "c1", title: "Daily commits", accent: "teal")',
  `chart(on: "c1", id: "ch1", kind: "bar", rows: """
Mon, 12
Tue, 19
Wed, 15
Thu, 24
Fri, 18
""")`,
], { beat: 1 });

createStageCard($('#charts'), '4 series', 'ink, blue, orange, violet', [
  'say("Four series follow kinds order.")',
  'canvas(id: "c4", title: "Quarterly channels")',
  `chart(on: "c4", id: "ch4", kind: "line", rows: """
Quarter, Total, Web, iOS, Mac
Q1, 42, 18, 14, 10
Q2, 48, 21, 16, 11
Q3, 54, 25, 17, 12
Q4, 61, 29, 19, 13
""")`,
], { beat: 1 });

createStageCard($('#charts'), '9 series (maximum)', 'ink + all 8 hues, no repeat', [
  'say("Nine series is the maximum.")',
  'canvas(id: "c9", title: "Nine categories")',
  `chart(on: "c9", id: "ch9", kind: "bar", rows: """
Group, Ink, Blue, Orange, Violet, Green, Pink, Amber, Teal, Red
A, 9, 8, 7, 6, 6, 5, 4, 4, 3
B, 8, 7, 8, 7, 5, 6, 5, 3, 4
C, 9, 8, 7, 6, 6, 5, 4, 4, 3
""")`,
], { beat: 1 });

createStageCard($('#charts'), '10 series (checker issue)', 'reports "fold the rest into Other"', [
  'say("Ten series triggers a layout issue.")',
  'canvas(id: "c10", title: "Too many series")',
  `chart(on: "c10", id: "ch10", kind: "bar", rows: """
Group, S0, S1, S2, S3, S4, S5, S6, S7, S8, S9
A, 9, 8, 7, 6, 5, 4, 4, 3, 3, 2
B, 8, 7, 6, 5, 4, 5, 3, 4, 2, 2
""")`,
], { beat: 1 });

// ── 5. Diagram: hue classes + lit node moving across 3 add()s ─────────────

const diagramEntry = createStageCard($('#diagrams'), 'Diagram focus across 3 add()s', 'only the latest focus line stays lit', [
  'say("A request hits the gateway first.")',
  'canvas(id: "arch", title: "Request path", accent: "violet")',
  `diagram(on: "arch", id: "flow", text: """
flowchart LR
  U[Client]:::blue --> G[Gateway]:::teal
  G --> C[Cache]:::amber
  G --> D[(DB)]:::green
  class U focus
""")`,
  'say("The gateway checks the cache.")',
  'add(to: "arch.flow", text: "class G focus")',
  'say("Cache miss goes to the database.")',
  'add(to: "arch.flow", text: "class D focus")',
], { beat: 3 });

// ── 6. Glow: HTML class, SVG gradient, and duplicate glow checker issue ───

createStageCard($('#glows'), 'One glow (HTML class)', 'valid: 1 glow on canvas', [
  'say("Highlight the one key result.")',
  'canvas(id: "g1", title: "One HTML glow")',
  `html(on: "g1", id: "card", text: """
<div class="card glow" id="winner"><p class="big">99.98%</p><p class="small muted">Single HTML glow card</p></div>
""")`,
], { beat: 1 });

createStageCard($('#glows'), 'One glow (SVG gradient)', 'valid: 1 glow on canvas', [
  'say("Highlight the one key path in SVG.")',
  'canvas(id: "gsvg", title: "One SVG glow")',
  `html(on: "gsvg", id: "pic", text: """
<svg viewBox="0 0 388 52"><rect x="4" y="8" width="380" height="36" rx="10" fill="none" stroke="url(#glow)" stroke-width="2.5"/><text x="194" y="30" text-anchor="middle">SVG uses injected #glow gradient</text></svg>
""")`,
], { beat: 1 });

createStageCard($('#glows'), 'Two glows (checker issue)', 'reports second glow on one canvas', [
  'say("A second glow is flagged.")',
  'canvas(id: "g2", title: "Two glows")',
  `html(on: "g2", id: "dup", text: """
<div class="row"><div class="card glow" id="a">First glow</div><div class="card glow" id="b">Second glow</div></div>
""")`,
], { beat: 1 });

// ── Controls & rerender ───────────────────────────────────────────────────

function rerenderAll() {
  for (const entry of mountedStages) {
    const beatOverride = entry === diagramEntry ? diagramBeat : undefined;
    replayEntry(entry, { beatOverride });
  }
}

document.querySelectorAll('#mode-controls button').forEach((btn) => {
  btn.onclick = () => {
    currentMode = btn.dataset.mode;
    document.querySelectorAll('#mode-controls button').forEach((b) => b.setAttribute('aria-pressed', String(b === btn)));
    rerenderAll();
  };
});

document.querySelectorAll('#style-controls button').forEach((btn) => {
  btn.onclick = () => {
    currentStyle = btn.dataset.style;
    document.querySelectorAll('#style-controls button').forEach((b) => b.setAttribute('aria-pressed', String(b === btn)));
    rerenderAll();
  };
});

document.querySelectorAll('#diagram-controls button').forEach((btn) => {
  btn.onclick = () => {
    diagramBeat = Number(btn.dataset.beat);
    document.querySelectorAll('#diagram-controls button').forEach((b) => b.setAttribute('aria-pressed', String(b === btn)));
    replayEntry(diagramEntry, { beatOverride: diagramBeat });
  };
});

window.__setPaletteStudy = ({ mode, style, beat } = {}) => {
  if (mode) {
    currentMode = mode;
    document.querySelectorAll('#mode-controls button').forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.mode === mode)));
  }
  if (style) {
    currentStyle = style;
    document.querySelectorAll('#style-controls button').forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.style === style)));
  }
  if (beat) {
    diagramBeat = beat;
    document.querySelectorAll('#diagram-controls button').forEach((b) => b.setAttribute('aria-pressed', String(Number(b.dataset.beat) === beat)));
  }
  rerenderAll();
};

renderRamps();
renderChecker();
rerenderAll();
window.__paletteReady = true;
