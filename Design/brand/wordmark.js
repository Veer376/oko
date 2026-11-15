// The wordmark at work: large, at small sizes, on paper and in a site header.
// One rig draws every copy, so they blink and glance together.
import { Eyes } from '../eyes/engine.js';
import { node, html, reduced, NAME, NAME_REACH, NAME_BOX, kNode } from './shapes.js';

const eyes = new Eyes({ seed: 11, geometry: NAME });
eyes.reach = NAME_REACH; eyes.idleBits = false; // a letter holds still and stays clear of the k
eyes.setReducedMotion(reduced.matches);
reduced.addEventListener('change', () => eyes.setReducedMotion(reduced.matches));

function mount(host) {
  const [x, y, w, h] = NAME_BOX;
  const svg = node('svg', { viewBox: `${x} ${y} ${w} ${h}`, class: 'wm', role: 'img', 'aria-label': 'Oko' }, host);
  svg.style.aspectRatio = `${w} / ${h}`;
  kNode(svg);
  eyes.addView(node('g', { fill: 'currentColor' }, svg), { optical: 'display' });
  return svg;
}

const hero = document.getElementById('wordmark');
mount(hero);
// Hovering wakes it; clicking makes it blink.
hero.addEventListener('pointermove', (event) => {
  const box = hero.getBoundingClientRect();
  eyes.setPointer(((event.clientX - box.left) / box.width) * 2 - 1, ((event.clientY - box.top) / box.height) * 2 - 1);
});
hero.addEventListener('pointerleave', () => eyes.clearPointer());
hero.addEventListener('click', () => eyes.poke());

const row = document.getElementById('wordmark-uses');
const sizes = html('figure', '', row), strip = html('div', 'sizes__strip', sizes);
for (const px of [48, 24, 14]) mount(strip).style.height = px + 'px';
html('figcaption', '', sizes, '48 · 24 · 14 px');

const paper = html('figure', 'paper', row);
mount(html('div', 'paper__sheet', paper));
html('figcaption', '', paper, 'On paper');

const site = html('figure', '', row), bar = html('div', 'site__bar', site);
mount(bar);
const nav = html('span', 'site__nav', bar);
html('span', '', nav, 'Demos');
html('span', '', nav, 'Privacy');
html('span', 'site__cta', nav, 'Download');
html('figcaption', '', site, 'Site header');

eyes.start();
