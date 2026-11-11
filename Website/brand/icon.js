// App icon options. An icon is a still picture, so each one is drawn from a
// single settled frame of the eye rig, on the 1024 macOS grid (824 body).
// At 32 px and below every option switches to heavier, larger artwork.
import { Eyes } from '../eyes/engine.js';
import { node, html, NAME, K_PATH, K_STROKE } from './shapes.js';

const INK = '#F4F3EE', BLACK = '#0A0A09';
const BODY = { x: 100, y: 100, size: 824, radius: 186 }, MID = 512;

/// One settled frame of the rig, as path data for the normal and the small drawing.
function still(geometry, settle = (rig) => rig.advance(0.3)) {
  const rig = new Eyes({ seed: 7, geometry }), stub = { setAttribute() {} };
  rig.views.push({ paths: [stub, stub], optical: 'display' }, { paths: [stub, stub], optical: 'micro' });
  settle(rig);
  return { display: rig.paths.display.d, micro: rig.paths.micro.d };
}
const REST = still({});
const GLANCE = still({}, (rig) => { rig.advance(0.2); rig.look(0.95, -0.18, false); rig.advance(0.55); });
const WORD = still(NAME);

const place = (parent, frames, small, fill, scale, cx = MID, cy = MID) => {
  for (const d of frames[small ? 'micro' : 'display']) node('path', { d, fill, transform: `translate(${cx} ${cy}) scale(${scale})` }, parent);
};

const OPTIONS = [
  { id: 'a', name: 'Eyes', dark: true,
    idea: 'The agent itself: two eyes on black, exactly what sits in the notch.',
    watch: 'A black icon is quiet in a dark Dock. The lit edge is what keeps its shape there.',
    draw: (art, small) => place(art, REST, small, INK, small ? 3.9 : 3.15) },
  { id: 'b', name: 'Name', dark: true,
    idea: 'The wordmark on black.',
    watch: 'At 32 px and below the k closes up and the word stops reading. It also breaks the rule that the eyes alone are the agent.',
    draw(art, small) {
      const scale = small ? 2.55 : 2.2, cy = MID + 21 * scale; // the k's ascender lifts the centre
      node('path', { d: K_PATH, fill: INK, stroke: INK, 'stroke-width': K_STROKE, 'stroke-linejoin': 'round', transform: `translate(${MID} ${cy}) scale(${scale})` }, art);
      place(art, { display: WORD.display, micro: WORD.display }, small, INK, scale, MID, cy);
    } },
  { id: 'c', name: 'Paper', dark: false,
    idea: 'The same eyes turned over: black on warm white.',
    watch: 'It stands out in any Dock, but it no longer looks like the black notch it lives in.',
    draw: (art, small) => place(art, REST, small, BLACK, small ? 3.9 : 3.15) },
  { id: 'd', name: 'Notch', dark: false,
    idea: 'A small picture of the product: a screen, its notch, and the eyes inside it.',
    watch: 'It tells the story, but the eyes become small. At 16 px they are two dots.',
    draw(art, small) {
      const w = small ? 560 : 480, h = small ? 330 : 262, r = small ? 80 : 66, left = MID - w / 2, top = BODY.y;
      node('path', { fill: BLACK, d: `M${left} ${top}h${w}v${h - r}a${r} ${r} 0 0 1 ${-r} ${r}h${-(w - 2 * r)}a${r} ${r} 0 0 1 ${-r} ${-r}Z` }, art);
      place(art, REST, small, INK, small ? 2 : 1.55, MID, top + h / 2 + (small ? 6 : 4));
    } },
  { id: 'e', name: 'Glance', dark: true,
    idea: 'The eyes caught looking sideways at their neighbour.',
    watch: 'The most alive of the five. A glance that never moves can also look like a mistake.',
    draw: (art, small) => place(art, GLANCE, small, INK, small ? 3.9 : 3.15) },
];

let serial = 0;
/// The icon body with its lighting, then whatever `draw` puts on it.
function body(px, top, bottom, edge, draw) {
  const id = `icon${serial++}`, { x, y, size, radius } = BODY;
  const svg = node('svg', { viewBox: '0 0 1024 1024', width: px, height: px, class: 'icon', 'aria-hidden': 'true' });
  const defs = node('defs', {}, svg);
  const fill = node('linearGradient', { id: `${id}f`, x1: 0, y1: 0, x2: 0, y2: 1 }, defs);
  node('stop', { offset: 0, 'stop-color': top }, fill);
  node('stop', { offset: 1, 'stop-color': bottom }, fill);
  const rim = node('linearGradient', { id: `${id}r`, x1: 0, y1: 0, x2: 0, y2: 1 }, defs);
  node('stop', { offset: 0, 'stop-color': edge[0] }, rim);
  node('stop', { offset: 1, 'stop-color': edge[1] }, rim);
  node('rect', { x, y, width: size, height: size, rx: radius }, node('clipPath', { id: `${id}c` }, defs));
  node('rect', { x, y, width: size, height: size, rx: radius, fill: `url(#${id}f)` }, svg);
  draw?.(node('g', { 'clip-path': `url(#${id}c)` }, svg));
  node('rect', { x: x + 4, y: y + 4, width: size - 8, height: size - 8, rx: radius - 4, fill: 'none', stroke: `url(#${id}r)`, 'stroke-width': 8 }, svg);
  return svg;
}
const icon = (option, px) => option.dark
  ? body(px, '#1E1E1C', '#030303', ['rgb(255 255 255 / 0.26)', 'rgb(255 255 255 / 0.05)'], (art) => option.draw(art, px <= 32))
  : body(px, '#FFFFFF', '#E7E4DB', ['rgb(255 255 255 / 0.9)', 'rgb(0 0 0 / 0.1)'], (art) => option.draw(art, px <= 32));
/// Stand-ins for other apps, so the icon is judged in company. Not real products.
const neighbour = ([top, bottom], px) => body(px, top, bottom, ['rgb(255 255 255 / 0.35)', 'rgb(0 0 0 / 0.08)']);
const OTHERS = [['#6FB1F5', '#2E6FD8'], ['#7BD88F', '#2F9E5B'], ['#F7C05C', '#E8862A'], ['#B9B9C0', '#7C7C86']];

// --- page ------------------------------------------------------------------

const options = document.getElementById('icon-options'), sizes = document.getElementById('icon-sizes');
const say = { name: document.getElementById('icon-name'), idea: document.getElementById('icon-idea'), watch: document.getElementById('icon-watch') };
const slots = ['dock-light', 'dock-dark'].map((id) => {
  const bar = html('div', 'dock__bar', document.getElementById(id));
  OTHERS.slice(0, 2).forEach((colours) => bar.append(neighbour(colours, 56)));
  const slot = html('span', 'dock__slot', bar);
  OTHERS.slice(2).forEach((colours) => bar.append(neighbour(colours, 56)));
  return slot;
});

const buttons = OPTIONS.map((option) => {
  const button = html('button', '', options);
  button.type = 'button';
  button.append(icon(option, 128));
  html('span', '', button, `${option.id.toUpperCase()}  ${option.name}`);
  button.addEventListener('click', () => choose(option));
  return button;
});

function choose(option) {
  buttons.forEach((button, index) => button.setAttribute('aria-pressed', String(OPTIONS[index] === option)));
  for (const slot of slots) slot.replaceChildren(icon(option, 56));
  sizes.replaceChildren(...[128, 64, 32, 16].map((px) => icon(option, px)));
  say.name.textContent = `${option.id.toUpperCase()} · ${option.name}`;
  say.idea.textContent = option.idea;
  say.watch.textContent = option.watch;
}
choose(OPTIONS[0]);

export { REST, WORD, OPTIONS, icon };
