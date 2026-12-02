// Component tags inside an html() part: the model says what the content is, Oko builds the look.
// html-base.js styles them; html.js calls expandComponents() on every parsed chunk and
// settleComponents() on the part after each chunk has been appended.
//
//   <card icon="tent" title="Field day" tag="Most active">5 stations · 40 min</card>
//       ─► card ▸ [icon tile] [ title · tag ]
//                             [ body        ]
//   <stat label="Nifty 50" value="24,186" change="−294 · 1.2%"></stat>
//       ─► stat ▸ label / value / ▼ 294 · 1.2%      the sign picks the arrow and the colour:
//                                                    + ▲ green, − ▼ red, neither → no arrow
//   <steps><step title="Fill the form" when="Day 1">Online, ten minutes.</step></steps>
//       ─► numbered rows; a step with `when` shows that instead of its number
//   <note class="warning">Leave the system caches alone.</note>
//       ─► a tinted line with an icon that suits its meaning class
//   <icon name="plug"></icon>
//       ─► a Lucide icon in the text colour; a name Lucide doesn't have shows nothing
//   <th class="focus">Phone B</th>
//       ─► every cell of that column is tinted
//
// Attribute values are written as text, never parsed as markup. A component's own children stay
// what the model wrote, so nesting works: an <icon> or a <button> inside a card's body.
// `<stat … />` and `<icon … />` are safe: HTML ignores the slash, so what follows would become
// their children; those are moved back out.

const LUCIDE = 'https://cdn.jsdelivr.net/npm/lucide@0.460.0/+esm';
const SVG_NS = 'http://www.w3.org/2000/svg';
const SHAPES = new Set(['path', 'circle', 'rect', 'line', 'polyline', 'polygon', 'ellipse']);
const NOTE_ICONS = { warning: 'triangle-alert', danger: 'octagon-alert', success: 'circle-check' };

/** The icon table once the library has arrived: { Tent: ['svg', attrs, [[tag, attrs], …]], … }. */
let icons = null;
let loading = null;
const waiting = new Set();

function h(tag, className, ...children) {
  const e = document.createElement(tag);
  if (className) e.className = className;
  e.append(...children.filter((c) => c !== null && c !== undefined && c !== ''));
  return e;
}

function iconElement(name) {
  const e = document.createElement('icon');
  e.dataset.icon = name;
  return e;
}

/** `trending-down`, `Trending Down`, `trending_down` → `TrendingDown`, the library's key. */
function iconKey(name) {
  return String(name).trim().toLowerCase().split(/[^a-z0-9]+/).filter(Boolean)
    .map((w) => w[0].toUpperCase() + w.slice(1)).join('');
}

function drawIcon(holder) {
  const node = icons[iconKey(holder.dataset.icon)];
  if (!Array.isArray(node)) { holder.dataset.iconMissing = ''; holder.hidden = true; return; }
  const shapes = Array.isArray(node[2]) ? node[2] : node;
  const svg = document.createElementNS(SVG_NS, 'svg');
  for (const [k, v] of Object.entries({ viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'stroke-width': 2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true' })) svg.setAttribute(k, v);
  for (const shape of shapes) {
    if (!Array.isArray(shape) || !SHAPES.has(shape[0])) continue;
    const el = document.createElementNS(SVG_NS, shape[0]);
    for (const [k, v] of Object.entries(shape[1] || {})) if (k !== 'key') el.setAttribute(k, String(v));
    svg.append(el);
  }
  holder.replaceChildren(svg);
}

/** Draws every icon holder under `root` that is still empty; the library loads on the first one. */
function fillIcons(root) {
  const holders = root.querySelectorAll('[data-icon]:empty:not([data-icon-missing])');
  if (!holders.length) return;
  if (icons) { holders.forEach(drawIcon); return; }
  holders.forEach((holder) => waiting.add(holder));
  loading ??= import(/* @vite-ignore */ LUCIDE)
    .then((m) => { icons = m.icons ?? m.default?.icons ?? {}; }, () => { icons = {}; })
    .then(() => { waiting.forEach(drawIcon); waiting.clear(); });
}

/** `−294 · 1.2%` → { dir: 'down', text: '294 · 1.2%' }; no leading sign → { dir: '', text }. */
function readChange(raw) {
  const text = String(raw).trim();
  const sign = text.match(/^([+▲↑]|[-−–▼↓])\s*/u);
  if (!sign) return { dir: '', text };
  return { dir: '+▲↑'.includes(sign[1]) ? 'up' : 'down', text: text.slice(sign[0].length) };
}

/** Turns the component tags in a parsed fragment into Oko's markup, in place. */
export function expandComponents(root) {
  for (const n of root.querySelectorAll('icon:not([data-icon])')) {
    n.dataset.icon = n.getAttribute('name') || '';
    n.removeAttribute('name');
    if (n.childNodes.length) n.after(...n.childNodes);
  }
  for (const n of root.querySelectorAll('stat:not([data-oko])')) {
    if (n.childNodes.length) n.after(...n.childNodes);
    const change = n.hasAttribute('change') ? readChange(n.getAttribute('change')) : null;
    const icon = n.getAttribute('icon');
    const label = n.getAttribute('label');
    n.append(...[
      label || icon ? h('div', 's-label', icon ? iconElement(icon) : null, label) : null,
      h('div', 's-value', n.getAttribute('value') || ''),
      change ? h('div', `s-change ${change.dir}`.trim(), change.dir === 'up' ? '▲ ' : change.dir === 'down' ? '▼ ' : '', change.text) : null,
    ].filter(Boolean));
    n.dataset.oko = '';
  }
  for (const n of root.querySelectorAll('card:not([data-oko])')) {
    const title = n.getAttribute('title');
    const tag = n.getAttribute('tag');
    const icon = n.getAttribute('icon');
    const body = h('div', 'c-body', ...n.childNodes);
    const head = title || tag ? h('div', 'c-head', title ? h('b', 'c-title', title) : null, tag ? h('span', 'c-tag', tag) : null) : null;
    n.replaceChildren(...[icon ? iconElement(icon) : null, h('div', 'c-main', head, body.textContent.trim() || body.children.length ? body : null)].filter(Boolean));
    n.removeAttribute('title'); // it would show as a tooltip
    n.dataset.oko = '';
  }
  for (const n of root.querySelectorAll('step:not([data-oko])')) {
    const title = n.getAttribute('title');
    const when = n.getAttribute('when');
    const body = h('div', 'st-body', ...n.childNodes);
    const head = title || when ? h('div', 'st-head', when ? h('span', 'st-when', when) : null, title ? h('b', '', title) : null) : null;
    n.replaceChildren(h('span', 'st-mark'), h('div', 'st-main', head, body.textContent.trim() || body.children.length ? body : null));
    n.removeAttribute('title');
    n.dataset.oko = '';
  }
  for (const n of root.querySelectorAll('note:not([data-oko])')) {
    const meaning = Object.keys(NOTE_ICONS).find((c) => n.classList.contains(c));
    n.replaceChildren(iconElement(n.getAttribute('icon') || NOTE_ICONS[meaning] || 'info'), h('div', 'n-body', ...n.childNodes));
    n.dataset.oko = '';
  }
}

/** What depends on the whole part: icons still to draw, and a table's picked column. */
export function settleComponents(root) {
  fillIcons(root);
  for (const table of root.querySelectorAll('table')) {
    const header = table.querySelector('tr');
    if (!header) continue;
    const picked = [...header.children].map((cell, i) => (cell.classList.contains('focus') ? i : -1)).filter((i) => i >= 0);
    for (const row of table.querySelectorAll('tr')) [...row.children].forEach((cell, i) => cell.classList.toggle('col-pick', picked.includes(i)));
  }
}

/** An http or https address with a host and no embedded sign-in, normalised; anything else → null. */
export function webAddress(href) {
  try {
    const url = new URL(String(href ?? '').trim());
    if ((url.protocol === 'https:' || url.protocol === 'http:') && url.hostname && !url.username && !url.password) return url.href;
  } catch { /* not an address */ }
  return null;
}
