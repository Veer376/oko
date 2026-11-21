// Chart pieces for the observability study: a tooltip, the turn timeline, segmented bars,
// bar lists, the every-turn scatter and small trend lines. Text always goes in with textContent.

import { STAGES, GROUPS, seconds } from './model.js';

export function h(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k === 'class') node.className = v; else if (k === 'style') node.style.cssText = v;
    else if (k.startsWith('on')) node.addEventListener(k.slice(2), v); else if (k === 'html') node.innerHTML = v;
    else node.setAttribute(k, v === true ? '' : v);
  }
  for (const c of children.flat()) if (c != null && c !== false) node.append(c instanceof Node ? c : document.createTextNode(String(c)));
  return node;
}
const NS = 'http://www.w3.org/2000/svg';
export function s(tag, attrs = {}, ...children) {
  const node = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs)) if (v != null) { if (k.startsWith('on')) node.addEventListener(k.slice(2), v); else node.setAttribute(k, v); }
  for (const c of children.flat()) if (c != null) node.append(c instanceof Node ? c : document.createTextNode(String(c)));
  return node;
}

/** One tooltip for the page. Rows lead with the value; the key is a short line in the mark's colour. */
const tip = h('div', { class: 'tip', role: 'tooltip', hidden: true });
document.body.append(tip);
export function showTip(target, title, rows) {
  tip.replaceChildren(h('div', { class: 'tip__title' }, title), ...rows.map(r => h('div', { class: 'tip__row' },
    r.group ? h('span', { class: 'tip__key', 'data-g': r.group }) : null, h('strong', {}, r.value), h('span', {}, r.label))));
  tip.hidden = false;
  const box = target.getBoundingClientRect(); const w = tip.offsetWidth; const hgt = tip.offsetHeight;
  let x = box.left + box.width / 2 - w / 2; let y = box.top - hgt - 8;
  if (y < 8) y = box.bottom + 8; x = Math.max(8, Math.min(x, innerWidth - w - 8));
  tip.style.translate = `${Math.round(x)}px ${Math.round(y)}px`;
}
export const hideTip = () => { tip.hidden = true; };
export function hover(node, title, rows) {
  const on = () => showTip(node, typeof title === 'function' ? title() : title, typeof rows === 'function' ? rows() : rows);
  node.addEventListener('pointerenter', on); node.addEventListener('focus', on);
  node.addEventListener('pointerleave', hideTip); node.addEventListener('blur', hideTip);
  return node;
}

/** Re-draws a chart whenever its container changes width. */
export function responsive(draw) {
  const box = h('div', { class: 'responsive' }); let last = 0;
  // Drawing a frame later keeps the redraw out of the observer's own layout pass.
  new ResizeObserver(([e]) => { const w = Math.round(e.contentRect.width); if (w && w !== last) { last = w; requestAnimationFrame(() => box.replaceChildren(draw(w))); } }).observe(box);
  return box;
}

function ticks(max, target = 5) {
  const raw = max / target; const mag = 10 ** Math.floor(Math.log10(raw)); const step = [1, 2, 2.5, 5, 10].map(m => m * mag).find(st => st >= raw);
  const out = []; for (let v = 0; ; v += step) { out.push(+v.toFixed(10)); if (v >= max - step * 1e-6) break; }
  return { step, list: out, top: out[out.length - 1] };
}

export function legend(groups, values = {}) {
  return h('ul', { class: 'legend' }, groups.map(g => h('li', {}, h('span', { class: 'swatch', 'data-g': g.id }), g.label,
    values[g.id] != null ? h('span', { class: 'legend__v' }, values[g.id]) : null)));
}

/**
 * The turn timeline: one lane per part of the turn on a shared time axis.
 * `from` is 0 (key-down) or the key-release time; `onSelect` receives the clicked segment.
 */
export function timeline(segs, { from = 0, to, marks = [], selected, onSelect, usualOf = () => null }) {
  const span = Math.max(1, to - from); const t = ticks(span / 1_000, 6);
  const scale = ms => `${((Math.max(ms, from) - from) / (t.top * 1_000)) * 100}%`;
  const width = (a, b) => `${((Math.min(b, from + t.top * 1_000) - Math.max(a, from)) / (t.top * 1_000)) * 100}%`;
  const lanes = [...new Set(segs.map(x => x.lane))];
  const axis = h('div', { class: 'tl__axis', 'aria-hidden': 'true' }, t.list.map(v => h('span', { style: `left:${(v / t.top) * 100}%` }, `${v} s`)));
  const grid = h('div', { class: 'tl__grid', 'aria-hidden': 'true' }, t.list.map(v => h('span', { style: `left:${(v / t.top) * 100}%` })));
  const markNodes = marks.filter(m => m.at >= from).map(m => h('div', { class: 'tl__mark', style: `left:${scale(m.at)}` }, h('span', {}, m.label)));
  const rows = lanes.map(lane => h('div', { class: 'tl__row' }, h('div', { class: 'tl__lane' }, lane),
    h('div', { class: 'tl__track' }, segs.filter(x => x.lane === lane && x.end > from).map(seg => {
      const st = STAGES[seg.stage]; const dur = seg.end - seg.start;
      const label = seg.command ? 'Writing the command' : st.label;
      const btn = h('button', { class: `seg${seg.overlap ? ' is-overlap' : ''}${selected === seg ? ' is-selected' : ''}`, type: 'button', 'data-g': st.group, 'data-focus': `seg:${lane}:${seg.stage}:${seg.start}`,
        style: `left:${scale(seg.start)};width:${width(seg.start, seg.end)}`, 'aria-label': `${lane}: ${label}, ${seconds(dur)}`,
        onclick: () => onSelect?.(seg) }, h('span', { class: 'seg__label' }, label));
      return hover(btn, `${lane} · ${label}`, () => [
        { value: seconds(dur), label: `${seconds(seg.start - from)} → ${seconds(seg.end - from)}`, group: st.group },
        ...(usualOf(seg) != null ? [{ value: seconds(usualOf(seg)), label: 'usual' }] : []),
        ...(seg.query ? [{ value: 'Query', label: seg.query }] : []),
      ]);
    }))));
  const plot = h('div', { class: 'tl__plot' }, grid, ...markNodes);
  const node = h('div', { class: 'tl' }, h('div', { class: 'tl__head' }, h('div'), axis), h('div', { class: 'tl__body' }, plot, ...rows));
  // Fit each label inside its segment, or hide it: the tooltip and legend still carry it.
  requestAnimationFrame(() => node.querySelectorAll('.seg').forEach(b => { const l = b.firstChild; b.classList.toggle('is-labelled', l.scrollWidth + 12 <= b.clientWidth); }));
  return node;
}

/** One whole split into parts, 28 px tall. Labels sit inside only when they fit. */
export function segmentedBar(parts, { format = seconds, title = '' } = {}) {
  const total = parts.reduce((a, p) => a + p.value, 0) || 1;
  const bar = h('div', { class: 'sbar', role: 'img', 'aria-label': `${title}: ${parts.map(p => `${p.label} ${format(p.value)}`).join(', ')}` },
    parts.map(p => hover(h('div', { class: 'sbar__part', 'data-g': p.group, tabindex: '0', style: `flex:${p.value} 1 0` },
      h('span', {}, format(p.value))), title, [{ value: format(p.value), label: `${p.label} · ${Math.round((p.value / total) * 100)}%`, group: p.group }])));
  requestAnimationFrame(() => bar.querySelectorAll('.sbar__part').forEach(p => p.classList.toggle('is-labelled', p.firstChild.scrollWidth + 14 <= p.clientWidth)));
  return bar;
}

/** Horizontal bars in one neutral colour, largest first, value at the tip. */
export function barList(items, format) {
  const max = Math.max(...items.map(i => i.value), 1);
  return h('ul', { class: 'blist' }, items.sort((a, b) => b.value - a.value).map(i => h('li', {},
    h('span', { class: 'blist__label' }, i.label),
    h('span', { class: 'blist__track' }, h('span', { class: 'blist__bar', style: `width:${Math.max(0.6, (i.value / max) * 100)}%` }), h('span', { class: 'blist__v' }, format(i.value))))));
}

/** Every turn as a dot: time across, cost up. Shape carries the outcome; the outliers are named. */
export function scatter(points, { width, xLabel, onOpen, labelled }) {
  const H = 300; const m = { l: 52, r: 18, t: 16, b: 36 };
  const xs = ticks(Math.max(...points.map(p => p.x), 1) / 1_000, width < 520 ? 4 : 6);
  const ys = ticks(Math.max(...points.map(p => p.y), 0.001), 4);
  const X = v => m.l + (v / 1_000 / xs.top) * (width - m.l - m.r); const Y = v => H - m.b - (v / ys.top) * (H - m.t - m.b);
  const svg = s('svg', { width, height: H, viewBox: `0 0 ${width} ${H}`, class: 'scatter', role: 'group', 'aria-label': `Every turn, ${xLabel} against cost` });
  for (const v of ys.list) svg.append(s('line', { class: 'grid', x1: m.l, x2: width - m.r, y1: Y(v), y2: Y(v) }), s('text', { x: m.l - 8, y: Y(v) + 4, 'text-anchor': 'end' }, v === 0 ? '$0' : `$${v.toFixed(v < 0.01 ? 3 : 2)}`));
  for (const v of xs.list) svg.append(s('text', { x: X(v * 1_000), y: H - m.b + 18, 'text-anchor': 'middle' }, `${v} s`));
  svg.append(s('line', { class: 'axis', x1: m.l, x2: width - m.r, y1: H - m.b, y2: H - m.b }));
  svg.append(s('text', { class: 'tag', x: width - m.r, y: H - 4, 'text-anchor': 'end' }, xLabel));
  for (const p of points) {
    const cx = X(p.x); const cy = Y(p.y);
    const mark = p.outcome === 'failed' ? s('path', { class: 'dot dot--failed', d: `M${cx - 4} ${cy - 4}l8 8m0-8l-8 8` })
      : s('circle', { class: `dot dot--${p.outcome}`, cx, cy, r: 4.5 });
    const g = s('g', { class: 'hit', tabindex: '0', role: 'link', 'aria-label': `${p.title}: ${seconds(p.x)}, $${p.y.toFixed(4)}`,
      onclick: () => onOpen(p.id), onkeydown: e => { if (e.key === 'Enter') onOpen(p.id); } }, s('circle', { cx, cy, r: 12, fill: 'transparent' }), mark);
    hover(g, p.title, [{ value: seconds(p.x), label: xLabel }, { value: `$${p.y.toFixed(4)}`, label: 'API-equivalent cost' }, ...p.chips.slice(0, 2).map(c => ({ value: '·', label: c }))]);
    svg.append(g);
  }
  const placed = [];
  for (const p of labelled) {
    let x = X(p.x) + 9; let y = Y(p.y) + 4; const anchor = x > width - 150 ? 'end' : 'start'; if (anchor === 'end') x = X(p.x) - 9;
    while (placed.some(q => Math.abs(q.y - y) < 14 && Math.abs(q.x - x) < 140)) y += 14;
    placed.push({ x, y });
    svg.append(s('text', { class: 'tag', x, y, 'text-anchor': anchor }, p.short));
  }
  return svg;
}

/** A small single-series trend with a crosshair, and dated markers such as a new build. */
export function trend(rows, { width, format, markers = [], label }) {
  const H = 150; const m = { l: 46, r: 14, t: 14, b: 28 };
  const vals = rows.map(r => r.v).filter(v => v != null); const ys = ticks(Math.max(...vals, 0.0001) * 1.1, 3);
  const t0 = rows[0].at; const t1 = rows[rows.length - 1].at || t0 + 1;
  const X = at => m.l + ((at - t0) / Math.max(1, t1 - t0)) * (width - m.l - m.r); const Y = v => H - m.b - (v / ys.top) * (H - m.t - m.b);
  const svg = s('svg', { width, height: H, viewBox: `0 0 ${width} ${H}`, class: 'trend', role: 'img', 'aria-label': `${label}: ${rows.map(r => `${r.day} ${format(r.v)}`).join(', ')}` });
  for (const v of ys.list) svg.append(s('line', { class: 'grid', x1: m.l, x2: width - m.r, y1: Y(v), y2: Y(v) }), s('text', { x: m.l - 6, y: Y(v) + 4, 'text-anchor': 'end' }, format(v, true)));
  rows.forEach((r, i) => { if (i % Math.ceil(rows.length / 7) === 0 || i === rows.length - 1) svg.append(s('text', { x: X(r.at), y: H - 8, 'text-anchor': 'middle' }, new Date(r.at).toLocaleDateString('en-GB', { weekday: 'short' }))); });
  for (const mk of markers) if (mk.at >= t0) svg.append(s('line', { class: 'marker', x1: X(mk.at), x2: X(mk.at), y1: m.t - 4, y2: H - m.b }), s('text', { class: 'marker-label', x: X(mk.at) - 4, y: m.t + 6, 'text-anchor': 'end' }, mk.label));
  const pts = rows.filter(r => r.v != null);
  svg.append(s('path', { class: 'line', d: pts.map((r, i) => `${i ? 'L' : 'M'}${X(r.at)} ${Y(r.v)}`).join('') }));
  const last = pts[pts.length - 1]; if (last) svg.append(s('circle', { class: 'end', cx: X(last.at), cy: Y(last.v), r: 4 }));
  const cross = s('line', { class: 'cross', y1: m.t, y2: H - m.b, visibility: 'hidden' }); svg.append(cross);
  const hit = s('rect', { x: m.l, y: 0, width: width - m.l - m.r, height: H - m.b, fill: 'transparent', tabindex: '0' });
  const at = e => { const x = e.clientX - svg.getBoundingClientRect().left; return pts.reduce((b, r) => Math.abs(X(r.at) - x) < Math.abs(X(b.at) - x) ? r : b, pts[0]); };
  hit.addEventListener('pointermove', e => { const r = at(e); cross.setAttribute('x1', X(r.at)); cross.setAttribute('x2', X(r.at)); cross.setAttribute('visibility', 'visible');
    showTip(cross, new Date(r.at).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'short' }), [{ value: format(r.v), label: `${label} · ${r.n} turns` }]); });
  hit.addEventListener('pointerleave', () => { cross.setAttribute('visibility', 'hidden'); hideTip(); });
  svg.append(hit);
  return svg;
}

export { GROUPS };
