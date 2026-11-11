// 05: small marks. The places where Oko is only a few pixels.
import { Eyes } from '../eyes/engine.js';
import { node, html, reduced, K_PATH, K_STROKE } from './shapes.js';
import { WORD, OPTIONS, icon } from './icon.js';

const INK = '#F4F3EE', grid = document.getElementById('marks');
const figure = (cls, caption) => { const f = html('figure', 'mark ' + cls, grid); html('figcaption', '', f, caption); return f; };

// One rig for the two live marks, drawn with the small-size artwork.
const eyes = new Eyes({ seed: 5 });
eyes.setReducedMotion(reduced.matches);
reduced.addEventListener('change', () => eyes.setReducedMotion(reduced.matches));
const live = (host, px) => {
  const svg = node('svg', { viewBox: '-78 -62 156 124', class: 'wm', 'aria-hidden': 'true' }, host);
  svg.style.height = px + 'px'; svg.style.aspectRatio = '156 / 124';
  eyes.addView(node('g', { fill: 'currentColor' }, svg), { optical: 'micro' });
};

// The notch: the eyes rest in its left shoulder, beside the camera.
const notch = html('div', 'desk', figure('mark--desk', 'Notch · true size'));
const island = html('div', 'desk__notch', notch);
live(island, 15);
html('i', 'desk__camera', island);

// Macs without a notch: the same eyes in a capsule under the menu bar.
const capsule = html('div', 'desk', figure('mark--desk', 'No notch · the capsule, true size'));
live(html('div', 'desk__capsule', capsule), 15);

// A browser tab.
const tab = html('div', 'tab', figure('', 'Tab icon · 16 px'));
tab.append(icon(OPTIONS[0], 16));
html('span', '', tab, 'Oko');
html('span', 'tab__close', tab, '×');

// The picture a pasted link shows: the name, the line, the address.
const card = node('svg', { viewBox: '0 0 1200 630', class: 'card', role: 'img', 'aria-label': 'Share card: the Oko wordmark, the line Your Mac, awake, and okoagent.com' },
  figure('mark--wide', 'Share card · 1200 × 630'));
node('rect', { width: 1200, height: 630, fill: '#000' }, card);
const word = node('g', { transform: 'translate(312 268) scale(1.62)', fill: INK }, card);
node('path', { d: K_PATH, stroke: INK, 'stroke-width': K_STROKE, 'stroke-linejoin': 'round' }, word);
for (const d of WORD.display) node('path', { d }, word);
node('text', { x: 98, y: 482, fill: INK, 'font-family': 'Geist, ui-sans-serif, system-ui, sans-serif', 'font-size': 56, 'font-weight': 500, 'letter-spacing': -1.4 }, card).textContent = 'Your Mac, awake.';
node('text', { x: 100, y: 548, fill: INK, 'fill-opacity': 0.56, 'font-family': '"Geist Mono", ui-monospace, monospace', 'font-size': 25, 'letter-spacing': 0.6 }, card).textContent = 'okoagent.com';

// The installer window: one instruction, said by the picture.
const dmg = html('div', 'dmg', figure('mark--wide', 'Disk image window'));
const bar = html('div', 'dmg__bar', dmg);
html('i', '', bar); html('i', '', bar); html('i', '', bar);
html('span', '', bar, 'Oko');
const well = html('div', 'dmg__well', dmg);
const app = html('span', 'dmg__item', well);
app.append(icon(OPTIONS[0], 96));
html('span', '', app, 'Oko');
const arrow = node('svg', { viewBox: '0 0 96 24', class: 'dmg__arrow', 'aria-hidden': 'true' }, well);
node('path', { d: 'M4 12h78', fill: 'none', stroke: 'currentColor', 'stroke-width': 2, 'stroke-linecap': 'round' }, arrow);
node('path', { d: 'M78 4.5 90 12 78 19.5z', fill: 'currentColor', stroke: 'currentColor', 'stroke-width': 2, 'stroke-linejoin': 'round' }, arrow);
const folder = html('span', 'dmg__item', well);
const fsvg = node('svg', { viewBox: '0 0 96 96', width: 96, height: 96, 'aria-hidden': 'true' }, folder);
node('path', { d: 'M12 26a8 8 0 0 1 8-8h18l9 9h29a8 8 0 0 1 8 8v36a8 8 0 0 1-8 8H20a8 8 0 0 1-8-8z', fill: '#5E97E6' }, fsvg);
node('path', { d: 'M12 37h72v34a8 8 0 0 1-8 8H20a8 8 0 0 1-8-8z', fill: '#7DB1F5' }, fsvg);
html('span', '', folder, 'Applications');

eyes.start();
