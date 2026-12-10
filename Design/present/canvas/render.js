// The canvas renderer: draws a stream of oko statements over a 1280 × 800 screen the way
// docs/oko-alive/canvas.md says Oko should. The eval viewer and the specimen page both use it.
//
//   stage.reset()
//   stage.apply(raw, { index, beat, fresh })   one statement, checked against spec.json
//   stage.lift(markdown, { index, fresh })     a code block, table or equation from the answer's prose
//   stage.render({ beat, lit })                lays out canvases and parts, draws marks, then lights
//                                              what the sentence being spoken (`lit`) brought
//
//   render ──► build each canvas: parts in order; a part without x/y stacks below everything so far
//          ──► place canvases in a column beside the focused window
//          ──► draw lines, arrows and dots inside canvases (names resolve to part rects)
//          ──► draw the ink layer: screen drawings, links between canvases, marks (faded by beat age)
//
// Coordinates: the screen is 0–1000 on both axes; a canvas is points from the top-left of its body.
// Every size here is in stage pixels, which are points at product size.
import { baseFormat, check, parseName, parsePartialStatement, parseStatement, safeStreamingHtmlPrefix, validate } from './spec.js';
import { renderMarkdown, escapeHtml } from './markdown.js';
import { diagramSvg } from './diagram.js';
import { HtmlParts, MEDIA_URL, sanitizeHtml, forgetBeats, lightElements } from './html.js';
import { arrive, animateChart, animateDiagramEdges, finishDrawing } from './motion.js';
import { CanvasEyeStage } from './eyes.js';
import { LitOverlay } from './lit-overlay.js';
import { handLoop, roundRect } from '../ideas/hand.js';
import { PEN_DEFAULTS, INK } from '../ideas/pen.js';

export const SCREEN = Object.freeze({ w: 1280, h: 800 });

/** Loads the canvas fonts before anything is measured; card sizes depend on them. */
export async function fontsReady() {
  if (typeof document === 'undefined' || !document.fonts) return;
  await Promise.allSettled(['400 14px Geist', '500 14px Geist', '600 14px Geist', '400 13px "Geist Mono"'].map((f) => document.fonts.load(f)));
}
const MARGIN = 16;        // canvas margin; stacked parts sit inside it
const GAP = 10;           // between stacked parts
const BAR = 34;           // canvas title bar
const TOP = 40;           // first canvas, below the menu bar
const CANVAS_GAP = 12;    // between canvases in a column
const COLUMN_GAP = 14;    // between columns
const PLACED_MAX = 220;   // a placed card without w fits its text up to this width
const MIN_DIAGRAM_SCALE = 0.72; // floor on Mermaid shrink so 13px labels stay legible; wider diagrams scroll horizontally
const FADE = [1, 0.84, 0.34]; // StagePacer's beat ages; gone after three
const HIGHLIGHT = ['#ffc423', '#ff532d', '#ff349d', '#884bff']; // the default pointer palette
const SVG = 'http://www.w3.org/2000/svg';
const ROLE_DESKTOP = new Set(['open', 'copy_to_clipboard', 'click', 'type_text', 'press_key', 'insert_here', 'wait_for']);

const el = (tag, cls, parent) => {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  if (parent) parent.append(n);
  return n;
};
const svg = (tag, attrs = {}, parent) => {
  const n = document.createElementNS(SVG, tag);
  for (const [k, v] of Object.entries(attrs)) if (v !== undefined && v !== null) n.setAttribute(k, v);
  if (parent) parent.append(n);
  return n;
};
const classList = (classes = []) => classes.map((c) => `is-${c}`);
let areaCount = 0; // ids for each chart's area gradient
const pathD = (pts, close = false) => pts.map((p, i) => `${i ? 'L' : 'M'}${p[0].toFixed(1)},${p[1].toFixed(1)}`).join('') + (close ? 'Z' : '');
const center = (r) => [r.x + r.w / 2, r.y + r.h / 2];
/** Whether two rects come within `pad` of each other. */
const overlaps = (a, b, pad = 0) => a.x < b.x + b.w + pad && b.x < a.x + a.w + pad && a.y < b.y + b.h + pad && b.y < a.y + a.h + pad;
const clamp = (v, lo, hi) => Math.max(lo, Math.min(v, Math.max(lo, hi)));
const VALUE_CHAR = 6.4;   // width of one character of a chart's value label (10.5 px, tabular figures)
const fromScreen = ([x, y]) => [(x / 1000) * SCREEN.w, (y / 1000) * SCREEN.h];

/** Where a line from a rect's centre towards `toward` leaves the rect, plus a gap. */
const area = (e) => { const r = e.getBoundingClientRect(); return r.width * r.height; };

function edgePoint(r, toward, gap = 0) {
  const [cx, cy] = center(r);
  const dx = toward[0] - cx, dy = toward[1] - cy;
  if (!dx && !dy) return [cx, cy];
  const tx = dx ? (r.w / 2) / Math.abs(dx) : Infinity;
  const ty = dy ? (r.h / 2) / Math.abs(dy) : Infinity;
  const t = Math.min(tx, ty);
  const len = Math.hypot(dx, dy);
  return [cx + dx * t + (dx / len) * gap, cy + dy * t + (dy / len) * gap];
}

/** Smooth path through points (Catmull–Rom as cubic Béziers). */
function smoothD(pts) {
  if (pts.length < 3) return pathD(pts);
  let d = `M${pts[0][0]},${pts[0][1]}`;
  for (let i = 0; i < pts.length - 1; i++) {
    const p0 = pts[i - 1] || pts[i], p1 = pts[i], p2 = pts[i + 1], p3 = pts[i + 2] || p2;
    d += `C${p1[0] + (p2[0] - p0[0]) / 6},${p1[1] + (p2[1] - p0[1]) / 6} ${p2[0] - (p3[0] - p1[0]) / 6},${p2[1] - (p3[1] - p1[1]) / 6} ${p2[0]},${p2[1]}`;
  }
  return d;
}
const pairs = (flat) => { const out = []; for (let i = 0; i + 1 < flat.length; i += 2) out.push([flat[i], flat[i + 1]]); return out; };

function niceTicks(min, max, count = 4) {
  if (min === max) { max = min + 1; }
  const span = max - min;
  const step0 = span / count;
  const mag = 10 ** Math.floor(Math.log10(step0));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * mag).find((s) => span / s <= count) || 10 * mag;
  const lo = Math.floor(min / step) * step, hi = Math.ceil(max / step) * step;
  const ticks = [];
  for (let v = lo; v <= hi + step / 2; v += step) ticks.push(+v.toFixed(10));
  return ticks;
}
const fmt = (v) => (Math.abs(v) >= 1000 ? v.toLocaleString('en-US', { maximumFractionDigits: 1 }) : `${+v.toFixed(2)}`);

/**
 * How a chart writes a number with its unit:
 *   unit "₹"       → ₹28,000    a currency sign goes in front
 *   unit "%", "h"  → 14%, 9h    one or two characters follow the number
 *   unit "points"  → 24,400     a word is written once, above the axis, not on every number
 */
const CURRENCY = /^[$€£¥₹₩₽₺₪₫฿]$/u;
function unitWriter(unit) {
  const u = String(unit ?? '').trim();
  if (CURRENCY.test(u)) return { write: (v) => `${v < 0 ? '−' : ''}${u}${fmt(Math.abs(v))}`, caption: '' };
  if (u.length <= 2) return { write: (v) => `${fmt(v)}${u}`, caption: '' };
  return { write: fmt, caption: u };
}

/** A row label in at most two lines of `room` characters, broken at a space; what still won't fit ends in "…". */
function wrapLabel(label, room) {
  if (label.length <= room) return [label];
  const cut = (s) => (s.length <= room ? s : `${s.slice(0, Math.max(1, room - 1))}…`);
  const words = label.split(/\s+/);
  let first = words.shift();
  while (words.length && `${first} ${words[0]}`.length <= room) first += ` ${words.shift()}`;
  const rest = words.join(' ').replace(/^[·|,–-]\s*/, '');
  first = first.replace(/\s*[·|,–-]$/, '');
  return rest ? [cut(first), cut(rest)] : [cut(first)];
}

const sanitize = sanitizeHtml;
const HTML_BASE = `:host{display:block;color:var(--oko-text);font:14px/1.45 var(--oko-font);
--text:var(--oko-text);--secondary:var(--oko-secondary);--faint:var(--oko-faint);--line:var(--oko-line);
--tint:var(--oko-tint);--success:var(--oko-success);--error:var(--oko-error);--warning:var(--oko-warning);--accent:var(--oko-accent)}
*{box-sizing:border-box}`;

/** The hues a canvas takes when the model names none: not red (it reads as wrong), not amber (weak on light). */
const UNCHOSEN_ACCENTS = ['blue', 'teal', 'violet', 'green', 'orange', 'pink'];

/** A canvas that names no accent gets one from its id, so two canvases rarely match and one never changes. */
function accentFor(id) {
  let sum = 0;
  for (const ch of String(id)) sum = (sum * 31 + ch.codePointAt(0)) >>> 0;
  return UNCHOSEN_ACCENTS[sum % UNCHOSEN_ACCENTS.length];
}

export class Stage {
  constructor(host, { spec, format = 'canvas' } = {}) {
    this.spec = spec;
    this.format = baseFormat(format);
    this.root = el('div', 'oko-stage', host);
    this.img = el('img', 'oko-screen', this.root);
    this.img.alt = '';
    this.canvasLayer = el('div', 'oko-canvases', this.root);
    this.ink = svg('svg', { class: 'oko-ink', viewBox: `0 0 ${SCREEN.w} ${SCREEN.h}` }, this.root);
    this.labels = el('div', 'oko-labels', this.root);
    this.labelBoxes = [];
    this.screen = { src: null, window: { x: 0, y: 0, w: SCREEN.w, h: SCREEN.h } };
    this.luma = null;
    this.htmlParts = new HtmlParts(); // outlives reset(), so add() can animate an HTML part in place
    this.canvasNodes = new Map();     // keeps shown canvas/part/drawing DOM nodes across renders
    this.leavingParts = new Set();
    this.eyes = new CanvasEyeStage(this.root);
    this.litOverlay = new LitOverlay(this.root);
    this.setTheme('light');
    this.reset();
  }

  /** Drops all cached DOM nodes (use when rewinding or switching answers). */
  clearDomCache() {
    this.eyes.clear();
    this.litOverlay.clear();
    this.htmlParts.cache.clear();
    this.canvasNodes.clear();
    this.leavingParts.clear();
    this.canvasLayer.replaceChildren();
  }

  setScreen({ src, window }) {
    this.screen = { src, window: window || { x: 0, y: 0, w: SCREEN.w, h: SCREEN.h } };
    this.luma = null;
    if (!src) { this.img.removeAttribute('src'); return Promise.resolve(); }
    return new Promise((resolve) => {
      this.img.onload = () => { this.sampleScreen(); resolve(); };
      this.img.onerror = () => resolve();
      this.img.src = src;
    });
  }

  setTheme(theme) {
    this.theme = theme;
    this.canvasLayer.dataset.okoTheme = theme;
  }

  /** Scales the 1280 × 800 stage to a pixel width; returns the height it now takes. */
  scaleTo(width) {
    return this.showRegion({ x: 0, y: 0, w: SCREEN.w, h: SCREEN.h }, width);
  }

  /** Shows only a region of the stage (stage pixels), scaled to a pixel width; returns its height. */
  showRegion(region, width) {
    this.scale = width / region.w;
    this.root.style.transform = `scale(${this.scale}) translate(${-region.x}px, ${-region.y}px)`;
    return region.h * this.scale;
  }

  /**
   * The part of the stage the answer drew on: canvases, marks, screen drawings and their labels,
   * padded and kept inside the screen. Null when the answer drew nothing.
   */
  drawnRegion(pad = 24) {
    const base = this.root.getBoundingClientRect();
    const s = this.scale || 1;
    const boxes = [
      ...this.canvasLayer.querySelectorAll('.oko-canvas'),
      ...[...this.ink.children].filter((e) => e.tagName !== 'defs'),
      ...this.labels.children,
    ].map((e) => e.getBoundingClientRect()).filter((r) => r.width > 0 && r.height > 0);
    if (!boxes.length) return null;
    const x0 = Math.max(0, Math.min(...boxes.map((r) => (r.left - base.left) / s)) - pad);
    const y0 = Math.max(0, Math.min(...boxes.map((r) => (r.top - base.top) / s)) - pad);
    const x1 = Math.min(SCREEN.w, Math.max(...boxes.map((r) => (r.right - base.left) / s)) + pad);
    const y1 = Math.min(SCREEN.h, Math.max(...boxes.map((r) => (r.bottom - base.top) / s)) + pad);
    // Never narrower than a canvas column, so a lone small mark still has context around it.
    const w = Math.max(x1 - x0, 360), h = Math.max(y1 - y0, 240);
    const x = Math.min(Math.max(0, x0 - (w - (x1 - x0)) / 2), SCREEN.w - w);
    const y = Math.min(Math.max(0, y0 - (h - (y1 - y0)) / 2), SCREEN.h - h);
    return { x, y, w, h };
  }

  reset() {
    this.canvases = new Map();
    this.drawings = [];   // lines, arrows and dots without on: screen drawings, links and cross arrows
    this.marks = [];      // ring, highlight, point_cursor, point_on_screen
    this.actions = [];    // desktop actions and wait_for, shown as chips
    this.issues = [];     // statement problems, as Oko would report them
    this.layoutIssues = [];
    this.order = 0;
  }

  issue(meta, level, message, raw) {
    this.issues.push({ index: meta.index, level, message, raw });
  }

  canvasFor(id, meta, raw) {
    let c = this.canvases.get(id);
    if (!c) {
      this.issue(meta, 'adjusted', `drew on "${id}" before canvas() opened it`, raw);
      c = { id, title: '', w: 420, keep: false, accent: accentFor(id), parts: [], fresh: meta.fresh, index: meta.index };
      this.canvases.set(id, c);
    }
    return c;
  }

  /**
   * Progressively renders an in-flight streaming statement (html, card, diagram, add) before
   * its closing `)` arrives. Safe prefixes never flash raw CSS or incomplete HTML/Mermaid errors.
   */
  applyPartial(raw, meta = {}) {
    const parsed = parsePartialStatement(raw);
    if (!parsed.partial) return { applied: false };
    const v = validate(parsed.partial, this.spec, this.format);
    if (v.skip || !v.call) return { applied: false };
    const { name, args } = v.call;
    // Never open an untitled canvas prematurely from a partial statement.
    const c = args.on ? this.canvases.get(args.on) : null;
    if (!c) return { applied: false };
    const item = { name, args, raw, beat: meta.beat ?? 0, fresh: false, streaming: true, index: meta.index, order: this.order };
    if (name === 'card') {
      let text = String(args.text || '');
      const fences = (text.match(/```/g) || []).length;
      if (fences % 2 === 1) text += '\n```';
      this.addPart(c, { ...item, kind: 'card', text, chunks: [{ text, index: item.index, beat: item.beat }] });
      return { applied: true, kind: 'card' };
    }
    // Partial html() cuts off flex/grid/SVG containers mid-stream; wait for the complete call.
    if (name === 'html') return { applied: false };
    if (name === 'diagram') {
      const lines = String(args.text || '').split('\n').filter((l) => l.trim());
      if (lines.length < 2) return { applied: false };
      const safe = lines.slice(0, -1).join('\n');
      this.addPart(c, { ...item, kind: 'diagram', text: safe, chunks: [{ text: safe, index: item.index, beat: item.beat }] });
      return { applied: true, kind: 'diagram' };
    }
    return { applied: false };
  }

  /** True when a statement targets an existing part or named drawing of the same kind by id. */
  isExistingTarget(action) {
    if (!action || !['card', 'chart', 'circle', 'diagram', 'html', 'text', 'dot', 'line', 'arrow'].includes(action.name)) return false;
    const strArg = (k) => {
      const a = action.args.find((x) => x.name === k);
      return a?.value?.type === 'string' ? a.value.value : null;
    };
    const id = strArg('id');
    const on = strArg('on');
    if (!id || !on) return false;
    const chart = parseName(on);
    const c = this.canvases.get(chart ? chart.canvas : on);
    if (!c) return false;
    const isDrawing = ['dot', 'line', 'arrow'].includes(action.name);
    return c.parts.some((p) => !!p.drawing === isDrawing && p.kind === action.name && p.args.id === id);
  }

  /** Applies one statement. Returns the check result so callers can list issues per statement. */
  apply(raw, meta = {}) {
    const parsed = parseStatement(raw);
    const isUpdate = !parsed.error && this.isExistingTarget(parsed.action);
    const result = parsed.error
      ? { call: null, issues: [{ level: 'skipped', message: `syntax: ${parsed.error.reason} (line ${parsed.error.line})` }], skip: true }
      : validate(parsed.action, this.spec, this.format, { isUpdate });
    for (const i of result.issues) this.issue(meta, i.level, i.message, raw);
    if (result.skip || !result.call) return result;
    const { name, args } = result.call;
    const item = { name, args, raw, beat: meta.beat ?? 0, fresh: !!meta.fresh, index: meta.index, order: this.order++ };

    switch (name) {
      case 'say':
        break;
      case 'canvas': {
        const c = this.canvases.get(args.id);
        const hasModelPos = args.x !== undefined || args.y !== undefined;
        const modelPos = hasModelPos
          ? { x: args.x ?? c?.modelPos?.x, y: args.y ?? c?.modelPos?.y }
          : undefined;
        const explicitW = parsed.action?.args?.some((a) => a.name === 'w') ?? false;
        const namedAccent = parsed.action?.args?.some((a) => a.name === 'accent') ? args.accent : null;
        if (c) {
          Object.assign(c, { title: args.title, keep: args.keep, accent: namedAccent || c.accent || accentFor(args.id) });
          if (explicitW) {
            c.w = args.w;
            c.userSize = null;
          } else if (!c.userSize) {
            c.w = args.w;
          }
          if (modelPos) {
            c.modelPos = modelPos;
            c.userPos = null;
          }
        } else {
          this.canvases.set(args.id, { id: args.id, title: args.title, w: args.w, keep: args.keep, accent: namedAccent || accentFor(args.id), modelPos, parts: [], fresh: item.fresh, index: item.index });
        }
        break;
      }
      case 'card': case 'chart': case 'circle': case 'diagram': case 'html': case 'image':
        this.addPart(this.canvasFor(args.on, meta, raw), { ...item, kind: name, text: args.text, chunks: [{ text: args.text, index: item.index, beat: item.beat }] });
        break;
      case 'text':
        if (args.on) this.addPart(this.canvasFor(args.on, meta, raw), { ...item, kind: 'text', text: args.text });
        else this.drawings.push({ ...item, kind: 'text' });
        break;
      case 'line': case 'arrow': case 'dot': {
        const on = args.on;
        const chart = on && parseName(on);
        if (chart) {
          const c = this.canvasFor(chart.canvas, meta, raw);
          this.addDrawing(c, { ...item, kind: name, drawing: true, chart: chart.part });
        } else if (on) {
          this.addDrawing(this.canvasFor(on, meta, raw), { ...item, kind: name, drawing: true });
        } else {
          this.drawings.push({ ...item, kind: name });
        }
        break;
      }
      case 'add': {
        const n = parseName(args.to);
        const c = n && this.canvases.get(n.canvas);
        const part = c?.parts.find((p) => p.args.id === n.part && ['card', 'diagram', 'html'].includes(p.kind));
        if (!part) { this.issue(meta, 'skipped', `add(): no card, diagram or html part "${args.to}"`, raw); break; }
        // Inside an HTML part, "canvas.part:#id" appends inside that element.
        const into = part.kind === 'html' && n.inside?.startsWith('#') ? n.inside.slice(1) : undefined;
        if (n.inside && !into) this.issue(meta, 'adjusted', `add(): "${n.inside}" isn't an element id (#id) in an html part; added to the whole part`, raw);
        part.chunks = [...part.chunks, { text: args.text, into, index: item.index, beat: item.beat }];
        // A card gains a paragraph; a diagram gains Mermaid lines and is laid out again.
        part.text = part.kind === 'diagram' ? `${part.text}\n${args.text}` : `${part.text}\n\n${args.text}`;
        part.fresh = part.fresh || item.fresh;
        break;
      }
      case 'ring': case 'highlight': case 'point_cursor': case 'point_on_screen':
        this.marks.push(item);
        break;
      case 'clear': {
        const target = args.at ?? args.on;
        if (!target) {
          this.clearMarks();
        } else {
          this.clearTarget(target, item, meta, raw, 'clear');
        }
        break;
      }
      default:
        if (ROLE_DESKTOP.has(name)) this.actions.push(item);
    }
    return result;
  }

  addPart(c, part) {
    const id = part.args.id;
    const at = id ? c.parts.findIndex((p) => !p.drawing && p.args.id === id) : -1;
    if (at >= 0) {
      const prev = c.parts[at];
      if (prev.kind === part.kind) {
        const mergedArgs = { ...prev.args, ...part.args };
        const hasNewText = part.args.text !== undefined;
        c.parts[at] = {
          ...prev,
          ...part,
          lightSpent: false, // redrawn by this answer, so its sentence can light it again
          args: mergedArgs,
          text: hasNewText ? part.text : prev.text,
          chunks: hasNewText ? part.chunks : prev.chunks,
          order: prev.order,
          updated: true,
        };
      } else {
        c.parts[at] = part;
      }
    } else {
      c.parts.push(part);
    }
  }

  addDrawing(c, drawing) {
    const id = drawing.args.id;
    const at = id ? c.parts.findIndex((p) => p.drawing && p.kind === drawing.kind && p.args.id === id) : -1;
    if (at >= 0) {
      const prev = c.parts[at];
      const mergedArgs = { ...prev.args, ...drawing.args };
      if (drawing.args.points !== undefined) { delete mergedArgs.from; delete mergedArgs.to; }
      else if (drawing.args.from !== undefined || drawing.args.to !== undefined) { delete mergedArgs.points; }
      if (drawing.kind === 'dot') {
        if (drawing.args.x !== undefined || drawing.args.y !== undefined) delete mergedArgs.at;
        else if (drawing.args.at !== undefined) { delete mergedArgs.x; delete mergedArgs.y; }
      }
      c.parts[at] = { ...prev, ...drawing, args: mergedArgs, order: prev.order, updated: true };
    } else {
      c.parts.push(drawing);
    }
  }

  clearTarget(target, item, meta, raw, verb = 'clear') {
    const n = parseName(target);
    if (!n) {
      const c = this.canvases.get(target);
      if (c) c.parts = [];
      return;
    }
    const c = this.canvases.get(n.canvas);
    const p = c?.parts.find((q) => q.args.id === n.part);
    if (!c || !p) { this.issue(meta, 'skipped', `${verb}(): no target "${target}"`, raw); return; }
    if (n.inside) {
      if (p.drawing || p.kind !== 'html' || !n.inside.startsWith('#')) {
        this.issue(meta, 'skipped', `${verb}(): "${target}" must target an #id inside an html part`, raw);
        return;
      }
      p.chunks = [...p.chunks, { remove: n.inside.slice(1), index: item.index }];
      p.fresh = p.fresh || item.fresh;
    } else {
      if (!p.drawing && item.fresh) this.leavingParts.add(`${c.id}.${p.kind}:${p.args.id ?? `#${p.index}`}`);
      c.parts = c.parts.filter((q) => q !== p);
    }
  }

  /** A code block, table or equation from the answer's prose, shown on the "answer" canvas. */
  lift(markdown, meta = {}) {
    let c = this.canvases.get('answer');
    if (!c) {
      c = { id: 'answer', title: 'Answer', w: 420, keep: false, parts: [], fresh: meta.fresh, index: meta.index, lifted: true };
      this.canvases.set('answer', c);
    }
    c.parts.push({ kind: 'card', args: { class: [] }, text: markdown, fresh: !!meta.fresh, index: meta.index, lifted: true, beat: meta.beat ?? 0 });
  }

  /** Takes every mark and screen drawing off; parts, and lines or dots on parts of canvases, stay. */
  clearMarks() {
    this.marks = [];
    this.drawings = this.drawings.filter((d) => d.kind !== 'text' && this.isLink(d));
  }

  isLink(d) {
    const ends = [d.args.from, d.args.to, d.args.at].filter((e) => e !== undefined);
    return ends.length > 0 && ends.every((e) => typeof e === 'string');
  }

  // ── Render ────────────────────────────────────────────────────────────────

  render({ beat, animate, lit } = {}) {
    this.lastRender = { beat, animate, lit };
    this.layoutIssues = [];
    this.ink.replaceChildren();
    this.labels.replaceChildren();
    if (this.beat !== undefined && beat !== undefined && beat > this.beat) {
      finishDrawing(this.root);
      for (const entry of this.htmlParts.cache.values()) finishDrawing(entry.shadow);
    }
    this.beat = beat;
    this.staggerByBeat = new Map();
    const anyFresh = animate ?? ([...this.canvases.values()].some((c) => c.fresh || c.parts.some((p) => p.fresh)) || this.drawings.some((d) => d.fresh));
    this.animating = !!anyFresh;
    const defs = svg('defs', {}, this.ink);
    const grad = svg('linearGradient', { id: 'oko-highlight', x1: 0, x2: 1, y1: 0, y2: 0 }, defs);
    HIGHLIGHT.forEach((c, i) => svg('stop', { offset: i / (HIGHLIGHT.length - 1), 'stop-color': c }, grad));
    for (const [id, cached] of [...this.canvasNodes.entries()]) {
      if (!this.canvases.has(id)) {
        this.eyes.unmount(id);
        this.litOverlay.unmount(id);
        cached.section.remove();
        this.canvasNodes.delete(id);
      }
    }
    for (const c of this.canvases.values()) this.buildCanvas(c);
    this.placeCanvases();
    const canvasDrawingsMap = new Map([...this.canvases.values()].map((c) => [c.id, c.parts.filter((q) => q.drawing)]));
    // A line or arrow whose ends are both parts of one canvas is drawn in that canvas, so it
    // scrolls with it; everything else without on: goes on the ink layer.
    this.inkDrawings = [];
    for (const d of this.drawings) {
      const ends = [d.args.from, d.args.to];
      const canvases = ends.map((e) => (typeof e === 'string' ? this.resolveInCanvas(e)?.canvas : null));
      if ((d.kind === 'line' || d.kind === 'arrow') && canvases[0] && canvases[0] === canvases[1]) {
        canvasDrawingsMap.get(canvases[0].id).push({ ...d, drawing: true });
      } else {
        this.inkDrawings.push(d);
      }
    }
    for (const c of this.canvases.values()) {
      c._drawings = canvasDrawingsMap.get(c.id);
      this.drawCanvasDrawings(c, c._drawings);
    }
    this.leavingParts.clear();
    this.drawInk();
    this.drawActions();
    this.light(lit);
  }

  /**
   * Lights what the sentence being spoken brought, and returns everything else to rest. Nothing
   * dims. `lit` is that sentence's beat, or nothing when no sentence is playing.
   *
   *   beat 0  say → canvas, stat      lit 0: the stat          lit 1: the two cards, not the stat
   *   beat 1  say → card, card        lit nothing: all at rest
   *
   * A chart, diagram, card or image is lit as a whole by the beat that drew it. Inside an html
   * part each element is lit by the beat that added or replaced it (html.js lightElements).
   */
  light(lit) {
    const on = Number.isInteger(lit) ? lit : null;
    const speakingCanvases = new Set();
    for (const node of this.canvasLayer.querySelectorAll('.oko-part[data-beat]')) {
      const isLit = on !== null && Number(node.dataset.beat) === on;
      node.classList.toggle('oko-lit', isLit);
      if (isLit) {
        const cid = node.closest('.oko-canvas')?.dataset?.id;
        if (cid) speakingCanvases.add(cid);
      }
    }
    for (const [key, entry] of this.htmlParts.cache.entries()) {
      lightElements(entry.shadow, on);
      if (on !== null && entry.shadow?.querySelector?.('[data-oko-lit]')) {
        const dot = key.indexOf('.');
        if (dot > 0) speakingCanvases.add(key.slice(0, dot));
      }
    }
    this.litOverlay.syncAll(this.canvases.values(), { track: on !== null });
    this.eyes.setSpeakingCanvases(speakingCanvases);
  }

  /**
   * The answer whose sentences were being lit is over. Sentence numbers start from 0 again with the
   * next answer, so everything on screen forgets its number: a later sentence 2 lights only what
   * that sentence brings, never what an earlier answer's sentence 2 brought.
   */
  endLighting() {
    this.eyes.onSpeakingEnded();
    this.light(null);
    for (const c of this.canvases.values()) {
      for (const p of c.parts) {
        p.lightSpent = true;
        for (const chunk of p.chunks ?? []) delete chunk.beat;
      }
    }
    for (const node of this.canvasLayer.querySelectorAll('.oko-part[data-beat]')) delete node.dataset.beat;
    for (const entry of this.htmlParts.cache.values()) forgetBeats(entry.shadow);
  }

  /** Plays .oko-leave on every shown canvas, waits for the animation to finish, then clears. */
  async leaveAll() {
    const sections = [...this.canvasLayer.querySelectorAll('.oko-canvas')];
    if (!sections.length) { this.reset(); this.clearDomCache(); return; }
    await Promise.all(sections.map((sec) => this.playLeave(sec)));
    this.reset();
    this.clearDomCache();
  }

  playLeave(node) {
    node.classList.remove('oko-enter');
    node.classList.add('oko-leave');
    const raw = getComputedStyle(node).getPropertyValue('--canvas-leave').trim();
    const ms = raw.endsWith('ms') ? parseFloat(raw) : raw.endsWith('s') ? parseFloat(raw) * 1000 : 200;
    if (ms <= 0) return Promise.resolve();
    return new Promise((resolve) => {
      let done = false;
      const finish = () => { if (!done) { done = true; resolve(); } };
      node.addEventListener('animationend', finish, { once: true });
      setTimeout(finish, ms + 60);
    });
  }

  nextStagger(beat) {
    const key = beat ?? 0;
    const n = this.staggerByBeat.get(key) || 0;
    this.staggerByBeat.set(key, n + 1);
    return Math.min(n, 8);
  }

  maxAutoCanvasWidth() {
    return 720;
  }

  buildCanvas(c) {
    if (c.baseW === undefined) c.baseW = c.w;
    let W = c.w;
    let cached = this.canvasNodes.get(c.id);
    const isNew = !cached || !cached.section.isConnected;
    if (isNew) {
      const section = el('section', 'oko-canvas', this.canvasLayer);
      section.dataset.id = c.id;
      if (this.animating && c.fresh) {
        section.classList.add('oko-enter');
        section.style.setProperty('--oko-delay', `calc(${this.nextStagger(c.beat)} * var(--canvas-stagger))`);
      }
      const bar = el('header', 'oko-bar', section);
      const eyesEl = el('span', 'oko-bar-eyes', bar);
      eyesEl.setAttribute('aria-hidden', 'true');
      this.eyes.mount(c.id, eyesEl, { animated: this.animating && c.fresh });
      section.addEventListener('mousemove', (e) => {
        const r = section.getBoundingClientRect();
        if (!r.width || !r.height) return;
        const ox = r.left + 26;
        const oy = r.top + 17;
        const nx = clamp((e.clientX - ox) / Math.max(120, r.width * 0.55), -1, 1);
        const ny = clamp((e.clientY - oy) / Math.max(100, r.height * 0.55), -1, 1);
        this.eyes.setPointer(c.id, nx, ny);
      }, { passive: true });
      section.addEventListener('mouseleave', () => this.eyes.clearPointer(c.id), { passive: true });
      const titleEl = el('span', 'oko-canvas-title', bar);
      const controlsEl = el('span', 'oko-canvas-controls', bar);
      const body = el('div', 'oko-body', section);
      const content = el('div', 'oko-content', body);
      const draw = svg('svg', { class: 'oko-draw', width: W }, body);
      cached = { section, bar, titleEl, controlsEl, body, content, draw, parts: new Map(), drawings: new Map(), userScrolledUp: false, programmaticScroll: false, lastBodyH: 0 };
      body.addEventListener('scroll', () => {
        if (!cached.programmaticScroll) {
          cached.userScrolledUp = (body.scrollHeight - body.scrollTop - body.clientHeight) > 28;
        }
        // The title bar has no ground of its own, so what scrolls up to it fades out instead of being cut.
        body.classList.toggle('is-scrolled', body.scrollTop > 1);
        this.drawInk();
      }, { passive: true });
      this.canvasNodes.set(c.id, cached);
    }
    const { section, titleEl, controlsEl, body, content, draw } = cached;
    section.style.width = `${W + 2}px`;
    section.dataset.accent = c.accent || 'blue';
    const wantTitle = c.title || c.id;
    if (titleEl.textContent !== wantTitle) titleEl.textContent = wantTitle;
    section.classList.toggle('is-collapsed', !!c.collapsed);
    const minGlyph = c.collapsed ? '+' : '–';
    const minTitle = c.collapsed ? 'Expand' : 'Collapse';
    const wantControls = `<span class="oko-minimize" title="${minTitle}" role="button">${minGlyph}</span><span class="oko-close" title="Close" role="button">×</span>`;
    if (controlsEl.innerHTML !== wantControls) {
      controlsEl.innerHTML = wantControls;
      const minBtn = controlsEl.querySelector('.oko-minimize');
      if (minBtn) minBtn.onclick = (e) => { e.stopPropagation(); this.onCanvasMinimize?.(c.id, section); };
      const closeBtn = controlsEl.querySelector('.oko-close');
      if (closeBtn) closeBtn.onclick = (e) => { e.stopPropagation(); this.onCanvasClose?.(c.id, section); };
    }
    content.style.width = `${W}px`;
    draw.setAttribute('width', W);
    Object.assign(c, { el: section, body, content, draw, rects: new Map(), boxes: [], _cached: cached });

    // While collapsed (.oko-body is display: none), offsetWidth/offsetHeight are 0.
    // Still build/update DOM nodes so streaming parts aren't lost, but preserve the last
    // valid measured bodyH and re-measure when expanded.
    const isHidden = !!c.collapsed;
    const seenParts = new Set();
    const builtParts = [];
    let widestDiagram = 0;
    for (const p of c.parts) {
      if (this.animating && p.fresh) this.eyes.onPart(c.id, p.kind, { animated: true });
      if (p.drawing) {
        if (p.kind === 'dot' && p.args.id && p.args.x !== undefined && p.args.y !== undefined) {
          c.rects.set(p.args.id, { ...p, rect: { x: p.args.x - 4, y: p.args.y - 4, w: 8, h: 8 } });
        }
        builtParts.push({ p, drawing: true });
        continue;
      }
      const partKey = `${p.kind}:${p.args.id ?? `#${p.index}`}`;
      seenParts.add(partKey);
      const node = this.buildPart(c, p, cached, partKey);
      if (node && p.kind !== 'html' && !p.lightSpent) node.dataset.beat = p.beat ?? 0;
      builtParts.push({ p, partKey, node, drawing: false });
      if (!isHidden && !c.userSize && p.kind === 'diagram' && p.args.w === undefined) {
        const vb = node.querySelector('svg')?.viewBox?.baseVal;
        if (vb && vb.width > 0) widestDiagram = Math.max(widestDiagram, vb.width);
      }
    }
    // Auto-widen canvas within bounds when a diagram's natural width exceeds the current canvas width.
    if (!isHidden && !c.userSize && widestDiagram > 0) {
      const neededW = Math.ceil(widestDiagram + 2 * MARGIN);
      const targetW = Math.min(neededW, this.maxAutoCanvasWidth());
      if (targetW > c.w) {
        c.w = targetW;
        W = targetW;
        section.style.width = `${W + 2}px`;
        content.style.width = `${W}px`;
        draw.setAttribute('width', W);
      }
    }
    let bottom = 0;
    for (const entry of builtParts) {
      const { p, partKey, node, drawing } = entry;
      if (drawing) { bottom = Math.max(bottom, this.drawingBottom(p)); continue; }
      if (!isHidden) {
        const r = this.positionPart(c, p, node, bottom, cached.parts.get(partKey));
        p.rect = r;
        p.node = node;
        if (p.args.id) c.rects.set(p.args.id, p);
        c.boxes.push(p);
        bottom = Math.max(bottom, r.y + r.h);
        if (r.x < -0.5 || r.x + r.w > W + 0.5 || r.y < -0.5) this.layoutIssues.push({ index: p.index, message: `${p.kind}${p.args.id ? ` "${p.args.id}"` : ''} runs off the canvas` });
      } else {
        p.node = node;
        if (p.args.id) c.rects.set(p.args.id, p);
      }
    }
    for (const [partKey, prev] of [...cached.parts.entries()]) {
      if (seenParts.has(partKey)) continue;
      cached.parts.delete(partKey);
      if (this.leavingParts.has(`${c.id}.${partKey}`) && this.animating && prev.node.isConnected) {
        this.playLeave(prev.node).then(() => prev.node.remove());
      } else {
        prev.node.remove();
      }
    }
    if (!isHidden) {
      this.checkOverlaps(c);
      this.checkGlowLimit(c);
      c.bodyH = Math.max(bottom + MARGIN, 48);
      c.savedBodyH = c.bodyH;
      content.style.height = `${c.bodyH}px`;
      draw.setAttribute('height', c.bodyH);
    } else if (!c.bodyH) {
      c.bodyH = c.savedBodyH || 48;
    }
  }

  drawingBottom(p) {
    const a = p.args;
    const ys = [];
    if (Array.isArray(a.from)) ys.push(a.from[1]);
    if (Array.isArray(a.to)) ys.push(a.to[1]);
    if (a.points) pairs(a.points).forEach((q) => ys.push(q[1]));
    if (p.kind === 'dot' && a.y !== undefined && !p.chart) ys.push(a.y + 6);
    return ys.length ? Math.max(...ys) + 6 : 0;
  }

  /**
   * A button or link pressed inside a part. Whoever shows the stage sets where they go:
   *   onAsk(canvasId, text)    an ask button: the question goes to Oko as if the user had typed it
   *   onOpenLink(url)          a link, only after the user has seen its whole address and agreed
   * A reveal button changes its part's height, so the canvas is stacked again.
   */
  partAction(canvasId, action) {
    if (action.kind === 'ask') this.onAsk?.(canvasId, action.text);
    else if (action.kind === 'link') this.confirmLink(canvasId, action.url);
    else if (action.kind === 'resize') this.restackSoon(this.canvases.get(canvasId));
  }

  /** Asks on the canvas itself before a link opens, with the address in full and its site in bold. */
  confirmLink(canvasId, url) {
    const section = this.canvasNodes.get(canvasId)?.section;
    if (!section) return;
    section.querySelector('.oko-confirm')?.remove();
    const { protocol, host } = new URL(url);
    const lead = `${protocol}//`;
    const box = el('div', 'oko-confirm', section);
    box.setAttribute('role', 'alertdialog');
    el('div', 'oko-confirm-ask', box).textContent = 'Open this link in your browser?';
    const address = el('div', 'oko-confirm-url', box);
    address.append(lead);
    el('b', '', address).textContent = host;
    address.append(url.slice(lead.length + host.length));
    const actions = el('div', 'oko-confirm-actions', box);
    const cancel = el('button', 'oko-confirm-cancel', actions);
    cancel.textContent = 'Cancel';
    const open = el('button', 'oko-confirm-open', actions);
    open.textContent = 'Open';
    this.eyes.onConfirmLink(canvasId, 'open');
    const close = (outcome) => { box.remove(); this.eyes.onConfirmLink(canvasId, outcome); };
    cancel.onclick = (e) => { e.stopPropagation(); close('denied'); };
    open.onclick = (e) => { e.stopPropagation(); if (!e.isTrusted) return; close('approved'); this.onOpenLink?.(url); };
    box.onkeydown = (e) => { if (e.key === 'Escape') close('denied'); };
    cancel.focus({ preventScroll: true });
  }

  buildPart(c, p, cached, partKey) {
    const a = p.args;
    const prev = cached.parts.get(partKey);
    const animatePart = this.animating && p.fresh;
    if (p.kind === 'image') {
      return this.renderImagePart(c, p, cached, partKey, prev, animatePart);
    }
    if (p.kind === 'html') {
      const built = this.htmlParts.build(`${c.id}.${a.id ?? `#${p.index}`}`, p.chunks, c.content, () => this.settleSoon(), { animate: animatePart, onAction: (action) => this.partAction(c.id, action) });
      const node = built.node;
      if (prev && prev.node !== node && prev.node.isConnected) prev.node.remove();
      for (const m of built.missing) {
        const msg = m.remove
          ? `remove(): no element "#${m.remove}" in ${c.id}.${a.id ?? 'html'}`
          : `add(): no element "#${m.into}" in ${c.id}.${a.id ?? 'html'}, so it went at the end`;
        this.layoutIssues.push({ index: m.index, message: msg });
      }
      node.className = `oko-part oko-html ${classList(a.class).join(' ')}`.trim();
      node.dataset.index = p.index ?? '';
      cached.parts.set(partKey, { node, kind: 'html' });
      return node;
    }
    if (p.kind === 'card' && prev && prev.node.isConnected) {
      const node = prev.node;
      const wasLit = node.classList.contains('oko-lit');
      node.className = ['oko-part', 'oko-card', ...classList(a.class)].join(' ');
      if (wasLit) node.classList.add('oko-lit');
      const isHtmlCard = this.spec.formats?.[this.format]?.cardText === 'html' && !p.lifted;
      if (!isHtmlCard && p.chunks && p.chunks.length > prev.chunksLen && prev.chunksLen > 0) {
        const added = p.chunks.slice(prev.chunksLen).map((ch) => ch.text).join('\n\n');
        const tmp = document.createElement('div');
        tmp.innerHTML = renderMarkdown(added);
        const newBlocks = [...tmp.children];
        node.append(...newBlocks);
        if (animatePart) newBlocks.forEach((b, i) => arrive(b, i));
        prev.chunksLen = p.chunks.length;
        prev.text = p.text;
      } else if (p.text !== prev.text) {
        if (isHtmlCard) {
          const shadow = node.shadowRoot || node.attachShadow({ mode: 'open' });
          shadow.innerHTML = `<style>${HTML_BASE}</style>${sanitize(p.text)}`;
        } else {
          node.innerHTML = renderMarkdown(p.text);
        }
        prev.chunksLen = p.chunks?.length ?? 1;
        prev.text = p.text;
      }
      return node;
    }
    if (p.kind === 'diagram' && prev && prev.node.isConnected) {
      const node = prev.node;
      const d = diagramSvg(p.text, this.theme, () => this.redrawSoon());
      if (d?.svg && d.svg !== prev.svg) {
        const oldRects = new Map();
        for (const n of node.querySelectorAll('g.node[id], g.actor[id], g.statediagram-state[id]')) {
          oldRects.set(n.id, n.getBoundingClientRect());
        }
        node.classList.remove('is-pending', 'is-error');
        node.innerHTML = d.svg;
        prev.svg = d.svg;
        prev._oldRects = oldRects;
      } else if (d?.error) {
        node.classList.add('is-error');
        node.textContent = `Diagram didn't parse: ${d.error}`;
        this.eyes.onError(c.id);
        this.layoutIssues.push({ index: p.index, message: `diagram${a.id ? ` "${a.id}"` : ''} didn't parse: ${d.error}` });
      }
      return node;
    }
    const sig = p.kind === 'chart' || p.kind === 'circle' || p.kind === 'text' ? `${JSON.stringify(a)}|${p.text ?? ''}` : null;
    if (prev && prev.node.isConnected && sig && prev.sig === sig) {
      if (prev.geometry) p.geometry = prev.geometry;
      return prev.node;
    }
    const node = prev && prev.node.isConnected ? prev.node : el('div', '', c.content);
    const isNewNode = !prev || !prev.node.isConnected;
    node.className = `oko-part oko-${p.kind}`;
    node.classList.add(...classList(a.class));
    if (isNewNode && animatePart) {
      node.classList.add('oko-enter');
      node.style.setProperty('--oko-delay', `calc(${this.nextStagger(p.beat)} * var(--canvas-stagger))`);
    }
    node.dataset.index = p.index ?? '';
    if (p.kind === 'card' && this.spec.formats?.[this.format]?.cardText === 'html' && !p.lifted) {
      const shadow = node.shadowRoot || node.attachShadow({ mode: 'open' });
      shadow.innerHTML = `<style>${HTML_BASE}</style>${sanitize(p.text)}`;
      cached.parts.set(partKey, { node, kind: 'card', text: p.text, chunksLen: p.chunks?.length ?? 1 });
    } else if (p.kind === 'card') {
      node.innerHTML = renderMarkdown(p.text);
      cached.parts.set(partKey, { node, kind: 'card', text: p.text, chunksLen: p.chunks?.length ?? 1 });
    } else if (p.kind === 'diagram') {
      const d = diagramSvg(p.text, this.theme, () => this.redrawSoon());
      if (d?.svg) node.innerHTML = d.svg;
      else if (d?.error) { node.classList.add('is-error'); node.textContent = `Diagram didn't parse: ${d.error}`; this.eyes.onError(c.id); this.layoutIssues.push({ index: p.index, message: `diagram${a.id ? ` "${a.id}"` : ''} didn't parse: ${d.error}` }); }
      else { node.classList.add('is-pending'); node.textContent = 'Drawing…'; }
      cached.parts.set(partKey, { node, kind: 'diagram', svg: d?.svg || null });
    } else if (p.kind === 'circle') {
      node.replaceChildren();
      const txt = a.text || '';
      node.classList.toggle('has-text', Boolean(txt));
      el('span', 'oko-circle-text', node).textContent = txt;
      cached.parts.set(partKey, { node, kind: 'circle', sig });
    } else if (p.kind === 'text') {
      node.textContent = a.text;
      cached.parts.set(partKey, { node, kind: 'text', sig });
    } else if (p.kind === 'chart') {
      node.replaceChildren();
      cached.parts.set(partKey, { node, kind: 'chart', sig, geometry: null });
    }
    return node;
  }

  /**
   * Lays a canvas's parts out again on the next frame, after one changed height on its own: an image
   * that finished loading, or an element the user opened or closed with a reveal button.
   */
  restackSoon(c) {
    if (!c || this._restackRaf) return;
    this._restackRaf = requestAnimationFrame(() => {
      this._restackRaf = 0;
      if (!this.canvases.has(c.id)) return;
      this.buildCanvas(c);
      this.placeCanvases();
      this.drawCanvasDrawings(c, c._drawings);
      this.light(this.lastRender?.lit);
      if (typeof this.report === 'function') this.report();
    });
  }

  openLightbox(src, alt, caption) {
    document.querySelector('.oko-lightbox')?.remove();
    const overlay = document.createElement('div');
    overlay.className = 'oko-lightbox';
    const img = document.createElement('img');
    img.className = 'oko-lightbox__img';
    img.src = src;
    img.alt = alt || '';
    overlay.append(img);
    if (caption) {
      const cap = document.createElement('div');
      cap.className = 'oko-lightbox__caption';
      cap.textContent = caption;
      overlay.append(cap);
    }
    const close = () => {
      overlay.remove();
      window.removeEventListener('keydown', onKey);
    };
    const onKey = (e) => { if (e.key === 'Escape') close(); };
    overlay.addEventListener('click', (e) => { e.stopPropagation(); close(); });
    window.addEventListener('keydown', onKey);
    document.body.append(overlay);
  }

  renderImagePart(c, p, cached, partKey, prev, animatePart) {
    const a = p.args;
    const rawSrc = String(a.src || '').trim();
    const isUnavailable = rawSrc === 'oko-canvas://app/media/00000000000000000000000000000000';
    const srcAllowed = !isUnavailable && (MEDIA_URL.test(rawSrc) || this.allowAnyImageSrc);
    const altText = a.alt || 'Image unavailable';
    const captionText = a.caption || '';

    const applyVisualProps = (figure, frame, imgEl, capEl) => {
      figure.className = 'oko-part oko-image';
      figure.classList.add(...classList(a.class));
      figure.dataset.index = p.index ?? '';
      imgEl.alt = a.alt || '';
      imgEl.style.objectFit = a.fit === 'cover' ? 'cover' : 'contain';
      if (a.aspect && /^\d+(?:\.\d+)?\s*\/\s*\d+(?:\.\d+)?$/.test(a.aspect)) {
        frame.style.aspectRatio = a.aspect;
        imgEl.style.width = '100%';
        imgEl.style.height = '100%';
      } else {
        frame.style.aspectRatio = '';
        imgEl.style.width = a.fit === 'cover' ? '100%' : 'auto';
        imgEl.style.height = a.h ? `${a.h}px` : 'auto';
      }
      if (a.h) imgEl.style.maxHeight = `${a.h}px`;
      else imgEl.style.maxHeight = '360px';
      if (captionText) {
        capEl.textContent = captionText;
        capEl.hidden = false;
      } else {
        capEl.textContent = '';
        capEl.hidden = true;
      }
    };

    const setErrorState = (figure, fallbackEl) => {
      figure.dataset.state = 'error';
      fallbackEl.textContent = altText;
      fallbackEl.hidden = false;
      this.eyes.onError(c.id);
      this.onMediaError?.(c.id, a.id);
      this.restackSoon(c);
    };

    if (prev && prev.node.isConnected && prev.kind === 'image') {
      const { node: figure, frame, imgEl, fallbackEl, capEl } = prev;
      applyVisualProps(figure, frame, imgEl, capEl);
      if (rawSrc !== prev.src) {
        prev.src = rawSrc;
        prev.loadSeq = (prev.loadSeq || 0) + 1;
        const seq = prev.loadSeq;
        if (!srcAllowed) {
          setErrorState(figure, fallbackEl);
        } else {
          const probe = new Image();
          probe.onload = () => {
            if (prev.loadSeq !== seq || !figure.isConnected) return;
            fallbackEl.hidden = true;
            imgEl.src = rawSrc;
            figure.dataset.state = 'loaded';
            this.eyes.onImageLoaded(c.id);
            this.restackSoon(c);
          };
          probe.onerror = () => {
            if (prev.loadSeq !== seq || !figure.isConnected) return;
            setErrorState(figure, fallbackEl);
          };
          probe.src = rawSrc;
        }
      }
      return figure;
    }

    const figure = document.createElement('figure');
    const frame = el('div', 'oko-image__frame', figure);
    const imgEl = document.createElement('img');
    imgEl.className = 'oko-image__img';
    imgEl.decoding = 'async';
    const fallbackEl = el('div', 'oko-image__fallback', frame);
    fallbackEl.hidden = true;
    frame.append(imgEl);
    const capEl = document.createElement('figcaption');
    capEl.className = 'oko-image__caption';
    figure.append(capEl);
    c.content.append(figure);

    applyVisualProps(figure, frame, imgEl, capEl);
    if (animatePart) {
      figure.classList.add('oko-enter');
      figure.style.setProperty('--oko-delay', `calc(${this.nextStagger(p.beat)} * var(--canvas-stagger))`);
    }

    const entry = { node: figure, kind: 'image', frame, imgEl, fallbackEl, capEl, src: rawSrc, loadSeq: 1 };
    cached.parts.set(partKey, entry);

    figure.addEventListener('click', (e) => {
      if (figure.dataset.state !== 'loaded') return;
      e.stopPropagation();
      this.openLightbox(imgEl.src, imgEl.alt, capEl.hidden ? '' : capEl.textContent);
    });

    if (!srcAllowed) {
      setErrorState(figure, fallbackEl);
      return figure;
    }

    figure.dataset.state = 'loading';
    const seq = entry.loadSeq;
    imgEl.addEventListener('load', () => {
      if (entry.loadSeq !== seq || !figure.isConnected) return;
      fallbackEl.hidden = true;
      figure.dataset.state = 'loaded';
      this.eyes.onImageLoaded(c.id);
      this.restackSoon(c);
    });
    imgEl.addEventListener('error', () => {
      if (entry.loadSeq !== seq || !figure.isConnected) return;
      setErrorState(figure, fallbackEl);
    });
    imgEl.src = rawSrc;
    if (imgEl.complete) {
      if (imgEl.naturalWidth > 0) {
        fallbackEl.hidden = true;
        figure.dataset.state = 'loaded';
        this.eyes.onImageLoaded(c.id);
        this.restackSoon(c);
      } else {
        setErrorState(figure, fallbackEl);
      }
    }
    return figure;
  }

  positionPart(c, p, node, bottom, cachedPart) {
    const a = p.args;
    const W = c.w;
    const placed = a.x !== undefined && a.y !== undefined;
    const stackTop = bottom === 0 ? MARGIN : bottom + GAP;
    const s = node.style;
    if (p.kind === 'circle') {
      Object.assign(s, { left: `${a.x - a.r}px`, top: `${a.y - a.r}px`, width: `${2 * a.r}px`, height: `${2 * a.r}px` });
      return { x: a.x - a.r, y: a.y - a.r, w: 2 * a.r, h: 2 * a.r };
    }
    if (p.kind === 'text') {
      Object.assign(s, { left: '0px', top: '0px' });
      const w = node.offsetWidth, h = node.offsetHeight;
      const x = a.align === 'center' ? a.x - w / 2 : a.align === 'right' ? a.x - w : a.x;
      Object.assign(s, { left: `${x}px`, top: `${a.y - h / 2}px` });
      return { x, y: a.y - h / 2, w, h };
    }
    const x = placed ? a.x : MARGIN;
    const y = placed ? a.y : stackTop;
    Object.assign(s, { left: `${x}px`, top: `${y}px` });
    if (p.kind === 'chart') {
      const w = a.w ?? (placed ? 280 : W - 2 * MARGIN);
      const h = a.h ?? 200;
      Object.assign(s, { width: `${w}px`, height: `${h}px` });
      if (!node.querySelector('svg.oko-chart-svg')) {
        const before = this.layoutIssues.length;
        this.buildChart(node, p, w, h);
        if (cachedPart) {
          cachedPart.geometry = p.geometry;
          cachedPart.chartIssues = this.layoutIssues.slice(before);
        }
        if (this.animating && p.fresh) {
          const chartSvg = node.querySelector('svg.oko-chart-svg');
          animateChart(chartSvg, { kind: a.kind, plot: p.geometry?.plot, scope: this.root });
        }
      } else if (cachedPart?.chartIssues?.length) {
        this.layoutIssues.push(...cachedPart.chartIssues);
      }
      return { x, y, w, h };
    }
    if (p.kind === 'image') {
      s.width = `${a.w ?? (placed ? W - x - MARGIN : W - 2 * MARGIN)}px`;
      return { x, y, w: node.offsetWidth, h: node.offsetHeight };
    }
    if (p.kind === 'html') {
      s.width = `${a.w ?? (placed ? W - x - MARGIN : W - 2 * MARGIN)}px`;
      return { x, y, w: node.offsetWidth, h: node.offsetHeight };
    }
    if (p.kind === 'diagram') {
      // Mermaid's own size, shrunk to fit the canvas down to MIN_DIAGRAM_SCALE; wider diagrams
      // stay legible and scroll horizontally inside .oko-diagram instead of crushing into ants.
      const svgEl = node.querySelector('svg');
      const room = a.w ?? (placed ? W - x - MARGIN : W - 2 * MARGIN);
      let renderedW = room;
      if (svgEl) {
        const vb = svgEl.viewBox.baseVal;
        const natural = vb && vb.width ? vb.width : room;
        const minReadable = Math.round(natural * MIN_DIAGRAM_SCALE);
        renderedW = natural <= room ? natural : Math.max(room, minReadable);
        const overflows = renderedW > room + 0.5;
        Object.assign(svgEl.style, {
          maxWidth: 'none',
          width: `${renderedW}px`,
          height: vb && vb.width ? `${(renderedW * vb.height) / vb.width}px` : 'auto',
          display: 'block',
          margin: placed || overflows ? '0' : '0 auto',
        });
        svgEl.removeAttribute('height');
      }
      s.width = `${placed ? Math.min(room, renderedW) : room}px`;
      if (cachedPart?._oldRects && cachedPart._oldRects.size && this.animating && svgEl) {
        const oldRects = cachedPart._oldRects;
        cachedPart._oldRects = null;
        const rawMove = getComputedStyle(node).getPropertyValue('--canvas-move').trim();
        const moveMs = rawMove.endsWith('ms') ? parseFloat(rawMove) : rawMove.endsWith('s') ? parseFloat(rawMove) * 1000 : 520;
        const spring = getComputedStyle(node).getPropertyValue('--canvas-spring').trim() || 'cubic-bezier(0.2, 0.7, 0.2, 1)';
        let newIdx = 0;
        for (const n of svgEl.querySelectorAll('g.node[id], g.actor[id], g.statediagram-state[id]')) {
          const prevR = oldRects.get(n.id);
          if (prevR) {
            const nextR = n.getBoundingClientRect();
            const dx = prevR.left - nextR.left;
            const dy = prevR.top - nextR.top;
            if (moveMs > 0 && (Math.abs(dx) > 0.5 || Math.abs(dy) > 0.5)) {
              n.animate([{ translate: `${dx}px ${dy}px` }, { translate: '0px 0px' }], { duration: moveMs, easing: spring });
            }
          } else {
            arrive(n, newIdx++);
          }
        }
      }
      if (svgEl && cachedPart) {
        if (!cachedPart.seenEdges) cachedPart.seenEdges = new Set();
        if (this.animating) {
          animateDiagramEdges(svgEl, cachedPart.seenEdges, { scope: this.root });
        } else {
          svgEl.querySelectorAll('path.flowchart-link, .edgePath path, line.messageLine0, line.messageLine1, path.transition')
            .forEach((edgeEl, idx) => {
              const id = edgeEl.id || edgeEl.closest('[id]')?.id || '';
              const d = edgeEl.getAttribute('d') || `${edgeEl.getAttribute('x1')},${edgeEl.getAttribute('y1')},${edgeEl.getAttribute('x2')},${edgeEl.getAttribute('y2')}`;
              cachedPart.seenEdges.add(id ? `${id}:${idx}` : `${edgeEl.localName}:${d.slice(0, 48)}`);
            });
        }
      }
      return { x, y, w: node.offsetWidth, h: node.offsetHeight };
    }
    // card
    if (a.w !== undefined) s.width = `${a.w}px`;
    else if (placed) { s.width = 'max-content'; s.maxWidth = `${PLACED_MAX}px`; }
    else s.width = `${W - 2 * MARGIN}px`;
    if (a.h !== undefined) s.minHeight = `${a.h}px`;
    if (placed && p.kind === 'card') {
      const blocks = node.children;
      if (blocks.length === 1 && blocks[0].tagName === 'P' && node.textContent.trim().length <= 60) node.classList.add('is-centered');
    }
    // offsetWidth rounds down; a fitted card one fraction narrower than its text would wrap.
    const scale = this.root.classList.contains('oko-native') ? 1 : (this.root.getBoundingClientRect().width / SCREEN.w || 1);
    const w = placed && a.w === undefined ? Math.ceil(node.getBoundingClientRect().width / scale + 0.5) : node.offsetWidth;
    if (placed && a.w === undefined) { s.width = `${w}px`; s.maxWidth = ''; }
    return { x, y, w, h: node.offsetHeight };
  }

  checkOverlaps(c) {
    const boxes = c.boxes.filter((p) => p.rect);
    for (let i = 0; i < boxes.length; i++) {
      for (let j = i + 1; j < boxes.length; j++) {
        const a = boxes[i].rect, b = boxes[j].rect;
        const ix = Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x);
        const iy = Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y);
        if (ix <= 6 || iy <= 6) continue;
        const inside = (p, q) => p.x >= q.x - 1 && p.y >= q.y - 1 && p.x + p.w <= q.x + q.w + 1 && p.y + p.h <= q.y + q.h + 1;
        // A label laid wholly inside a box was put there on purpose.
        if ((boxes[i].kind === 'text' && inside(a, b)) || (boxes[j].kind === 'text' && inside(b, a))) continue;
        const name = (p) => `${p.kind}${p.args.id ? ` "${p.args.id}"` : ''}`;
        this.layoutIssues.push({ index: boxes[j].index, message: `${name(boxes[j])} overlaps ${name(boxes[i])}` });
      }
    }
  }

  /** At most one glow element (`.glow` or `url(#glow)`) per canvas. */
  checkGlowLimit(c) {
    let count = 0;
    let secondIndex = c.index;
    for (const p of c.parts) {
      if (p.kind !== 'html' || !p.node?.shadowRoot) continue;
      for (const el of p.node.shadowRoot.querySelectorAll('*')) {
        if (el.tagName === 'STYLE' || el.tagName === 'linearGradient') continue;
        const hasGlow = el.classList?.contains('glow')
          || /url\(#glow\)/i.test(el.getAttribute('fill') || '')
          || /url\(#glow\)/i.test(el.getAttribute('stroke') || '')
          || /url\(#glow\)/i.test(el.getAttribute('style') || '');
        if (hasGlow) {
          count++;
          if (count === 2) secondIndex = p.index;
        }
      }
    }
    if (count > 1) {
      this.layoutIssues.push({ index: secondIndex, message: `canvas "${c.id}" has ${count} glows (at most 1 per canvas)` });
    }
  }

  buildChart(node, p, width, height) {
    const a = p.args;
    const lines = String(a.rows).trim().split('\n').map((l) => l.split(',').map((s) => s.trim())).filter((r) => r.length && r[0] !== '');
    const num = (v) => parseFloat(String(v).replace(/[$€£%\s]/g, ''));
    let series = ['value'];
    let data = lines;
    if (lines.length && lines[0].slice(1).some((v) => Number.isNaN(num(v)))) { series = lines[0].slice(1); data = lines.slice(1); }
    if (series.length > 9) {
      this.layoutIssues.push({ index: p.index, message: `chart has ${series.length} series (9 max); fold the rest into Other` });
      series = series.slice(0, 9);
    }
    const rows = data.map((r) => {
      if (r.length - 1 > series.length && series.length < 9) this.layoutIssues.push({ index: p.index, message: `chart row "${r[0]}" has extra values (write numbers without commas)` });
      return { label: r[0], values: series.map((_, k) => num(r[k + 1])) };
    });
    const all = rows.flatMap((r) => r.values).filter((v) => Number.isFinite(v));
    const s = svg('svg', { width, height, class: 'oko-chart-svg', 'data-series': series.length }, node);
    p.geometry = { rows: new Map(), plot: null, y: () => 0, labels: [], points: [] };
    // Every text the chart writes is noted with its box, so a mark's label can keep off it.
    const write = (parent, attrs, text, charWidth = 6.4) => {
      svg('text', attrs, parent).textContent = text;
      const w = text.length * charWidth, anchor = attrs['text-anchor'];
      p.geometry.labels.push({ x: attrs.x - (anchor === 'middle' ? w / 2 : anchor === 'end' ? w : 0), y: attrs.y - 10, w, h: 13 });
    };
    if (!rows.length || !all.length) { svg('text', { x: 8, y: 20, class: 'oko-chart-empty' }, s).textContent = 'No data'; return; }

    const unit = unitWriter(a.unit);
    let lo = Math.min(...all), hi = Math.max(...all);
    if (a.kind === 'bar') { lo = Math.min(0, lo); hi = Math.max(0, hi); } else { const pad = (hi - lo || Math.abs(hi) || 1) * 0.08; lo -= pad; hi += pad; }
    const ticks = niceTicks(lo, hi, 4);
    lo = Math.min(lo, ticks[0]); hi = Math.max(hi, ticks[ticks.length - 1]);
    const tickWidth = Math.max(...ticks.map((t) => unit.write(t).length), unit.caption.length) * 6.4 + 10;
    const top = (a.title ? 28 : 12) + (unit.caption ? 14 : 0);
    const legendCols = series.length > 1 ? Math.min(series.length, Math.max(1, Math.floor((width - tickWidth - 8) / 68))) : 1;
    const legendRows = series.length > 1 ? Math.ceil(series.length / legendCols) : 0;
    const legend = legendRows * 16;
    // Labels under the rows: bars name things, so a long name wraps to two lines; a line's labels
    // are a scale, so every nth one is written, as many as fit.
    const band = (width - tickWidth - 8) / rows.length;
    const labels = rows.map((r) => (a.kind === 'bar' ? wrapLabel(r.label, Math.max(2, Math.floor((band - 4) / 6.2))) : [r.label]));
    const every = a.kind === 'bar' ? 1 : Math.max(1, Math.ceil((Math.max(...rows.map((r) => r.label.length)) * 6.2 + 12) / band));
    const labelLines = Math.max(...labels.map((l) => l.length));
    const plot = { x: tickWidth, y: top + legend, w: width - tickWidth - 8, h: height - top - legend - 24 - (labelLines - 1) * 13 };
    const Y = (v) => plot.y + plot.h - ((v - lo) / (hi - lo)) * plot.h;
    p.geometry.plot = plot;
    p.geometry.y = Y;

    if (a.title) write(s, { x: 0, y: 15, class: 'oko-chart-title' }, a.title, 7.2);
    const legendStep = series.length > 1 ? Math.min(96, plot.w / legendCols) : 96;
    series.forEach((name, k) => {
      if (series.length < 2) return;
      const col = k % legendCols;
      const row = Math.floor(k / legendCols);
      const lx = plot.x + col * legendStep;
      const ly = top + row * 16;
      svg('rect', { x: lx, y: ly + 2, width: 10, height: 10, rx: 2, class: `oko-series-${k}` }, s);
      svg('text', { x: lx + 14, y: ly + 11, class: 'oko-chart-legend' }, s).textContent = name;
    });
    for (const t of ticks) {
      const y = Y(t);
      svg('line', { x1: plot.x, x2: plot.x + plot.w, y1: y, y2: y, class: t === 0 && a.kind === 'bar' ? 'oko-chart-base' : 'oko-chart-grid' }, s);
      write(s, { x: plot.x - 6, y: y + 4, 'text-anchor': 'end', class: 'oko-chart-tick' }, unit.write(t));
    }
    if (unit.caption) svg('text', { x: plot.x - 6, y: plot.y - 10, 'text-anchor': 'end', class: 'oko-chart-tick' }, s).textContent = unit.caption;
    // Values are written on the marks of a single short series. Bars stand a band apart, so a
    // value wider than the band would be printed on its neighbour's: then the axis carries the scale.
    const widestValue = Math.max(...all.map((v) => unit.write(v).length)) * VALUE_CHAR;
    const showValues = series.length === 1 && rows.length <= 12 && (a.kind !== 'bar' || widestValue + 2 <= band);
    const valueLabel = (g, text, x, baseline) => write(g, { x, y: baseline, 'text-anchor': 'middle', class: 'oko-chart-value' }, text, VALUE_CHAR);
    const points = series.map(() => []);
    rows.forEach((r, i) => {
      const g = svg('g', { 'data-row': r.label }, s);
      const bx = plot.x + i * band;
      let rect;
      if (a.kind === 'bar') {
        const inner = band * 0.62, bw = inner / series.length;
        r.values.forEach((v, k) => {
          if (!Number.isFinite(v)) return;
          const y0 = Y(Math.max(0, v)), y1 = Y(Math.min(0, v));
          const x = bx + (band - inner) / 2 + k * bw;
          svg('rect', { x, y: y0, width: Math.max(1, bw - (series.length > 1 ? 2 : 0)), height: Math.max(1, y1 - y0), rx: 3, class: `oko-series-${k}` }, g);
          if (showValues) valueLabel(g, unit.write(v), x + bw / 2, y0 - 5);
        });
        // The row is its bars plus their value and label, so a ring encloses all three.
        const top = Math.min(...r.values.filter(Number.isFinite).map((v) => Y(Math.max(0, v)))) - (showValues ? 15 : 2);
        rect = { x: bx + (band - inner) / 2, y: top, w: inner, h: plot.y + plot.h + 20 + (labels[i].length - 1) * 13 - top };
      } else {
        r.values.forEach((v, k) => { if (Number.isFinite(v)) points[k].push([bx + band / 2, Y(v), i]); });
        const ys = r.values.filter(Number.isFinite).map(Y);
        rect = { x: bx + band / 2 - 8, y: Math.min(...ys) - 8, w: 16, h: Math.max(...ys) - Math.min(...ys) + 16 };
      }
      if (i % every === 0) {
        const text = svg('text', { y: plot.y + plot.h + 16, 'text-anchor': 'middle', class: 'oko-chart-label' }, g);
        labels[i].forEach((line, n) => { svg('tspan', { x: bx + band / 2, dy: n ? 13 : 0 }, text).textContent = line; });
        const w = Math.max(...labels[i].map((line) => line.length)) * 6.2;
        p.geometry.labels.push({ x: bx + band / 2 - w / 2, y: plot.y + plot.h + 6, w, h: labels[i].length * 13 });
      }
      p.geometry.rows.set(r.label.toLowerCase(), { rect, band: { x: bx, y: plot.y, w: band, h: plot.h } });
    });
    if (a.kind === 'line') {
      points.forEach((pts, k) => {
        // One line alone gets a soft area down to the baseline.
        if (series.length === 1 && pts.length > 1) {
          const id = `oko-area-${++areaCount}`;
          const grad = svg('linearGradient', { id, x1: 0, y1: 0, x2: 0, y2: 1 }, svg('defs', {}, s));
          svg('stop', { offset: 0, class: 'oko-area-top' }, grad);
          svg('stop', { offset: 1, class: 'oko-area-bottom' }, grad);
          const base = plot.y + plot.h;
          const outline = [...pts.map((q) => [q[0], q[1]]), [pts[pts.length - 1][0], base], [pts[0][0], base]];
          svg('path', { d: pathD(outline, true), class: 'oko-chart-area', fill: `url(#${id})` }, s);
        }
        svg('path', { d: pathD(pts.map((q) => [q[0], q[1]])), class: `oko-chart-line oko-stroke-${k}` }, s);
        // A line labels its ends and extremes only; a value on every point crowds the curve.
        // Each label takes the side the curve leaves free (above a peak, below a dip), keeps
        // inside the plot's width, and is left out when it would touch one already written.
        // The extremes are written first, so an end beside one gives way:
        //
        //   Jan 1,800 · Feb 1,750 (the low) · Mar 1,900
        //
        //        ₹1,800
        //          ●╲      ╱●        Feb's label goes below its dip,
        //            ●────           clear of Jan's above
        //          ₹1,750
        const ys = pts.map((q) => q[1]);
        const wanted = showValues ? [...new Set([ys.indexOf(Math.min(...ys)), ys.indexOf(Math.max(...ys)), pts.length - 1, 0])] : [];
        const written = new Map();
        const taken = [];
        for (const j of wanted) {
          const q = pts[j];
          const text = unit.write(rows[q[2]].values[k]);
          const w = text.length * VALUE_CHAR;
          const x = clamp(q[0], plot.x + w / 2 + 2, plot.x + plot.w + 8 - w / 2);
          const beside = [pts[j - 1], pts[j + 1]].filter(Boolean);
          const dip = beside.length > 0 && beside.every((n) => n[1] < q[1]);
          const above = { x: x - w / 2, y: q[1] - 18, w, h: 12, baseline: q[1] - 8 };
          const below = { x: x - w / 2, y: q[1] + 7, w, h: 12, baseline: q[1] + 17 };
          const free = (b) => b.y + b.h <= plot.y + plot.h && !taken.some((o) => overlaps(b, o, 3));
          const box = (dip ? [below, above] : [above, below]).find(free);
          if (!box) continue;
          taken.push(box);
          written.set(j, { text, x, baseline: box.baseline });
        }
        pts.forEach((q, j) => {
          const g = s.querySelector(`g[data-row="${CSS.escape(rows[q[2]].label)}"]`);
          svg('circle', { cx: q[0], cy: q[1], r: 3.2, class: `oko-series-${k}` }, g);
          p.geometry.points.push({ x: q[0] - 4, y: q[1] - 4, w: 8, h: 8 });
          const label = written.get(j);
          if (label) valueLabel(g, label.text, label.x, label.baseline);
        });
      });
    }
  }

  placeCanvases() {
    const win = this.screen.window;
    const side = SCREEN.w - (win.x + win.w) >= win.x ? 'right' : 'left';
    const maxH = SCREEN.h - TOP - MARGIN;
    let edge = side === 'right' ? SCREEN.w - MARGIN : MARGIN;
    let column = 0, y = TOP;
    for (const c of this.canvases.values()) {
      const full = BAR + 2 + c.bodyH;
      const h = Math.min(full, maxH);
      if (c.modelPos) {
        const w = c.w + 2;
        const rawX = c.modelPos.x !== undefined ? (c.modelPos.x / 1000) * SCREEN.w : (side === 'right' ? SCREEN.w - MARGIN - w : MARGIN);
        const rawY = c.modelPos.y !== undefined ? (c.modelPos.y / 1000) * SCREEN.h : TOP;
        c.x = Math.max(MARGIN, Math.min(rawX, Math.max(MARGIN, SCREEN.w - w - MARGIN)));
        c.y = Math.max(TOP, Math.min(rawY, Math.max(TOP, SCREEN.h - h - MARGIN)));
      } else {
        if (y > TOP && y + h > SCREEN.h - MARGIN) {
          edge = side === 'right' ? edge - column - COLUMN_GAP : edge + column + COLUMN_GAP;
          y = TOP;
          column = 0;
        }
        c.x = side === 'right' ? edge - (c.w + 2) : edge;
        c.y = y;
        column = Math.max(column, c.w + 2);
        y += h + CANVAS_GAP;
      }
      Object.assign(c.el.style, { left: `${c.x}px`, top: `${c.y}px` });
      const visibleH = h - BAR - 2;
      c.body.style.height = `${visibleH}px`;
      const cached = c._cached;
      if (cached) {
        if (c.bodyH > cached.lastBodyH && c.bodyH > visibleH && !cached.userScrolledUp) {
          cached.programmaticScroll = true;
          if (this.animating && typeof c.body.scrollTo === 'function') {
            c.body.scrollTo({ top: c.body.scrollHeight, behavior: 'smooth' });
            clearTimeout(cached._scrollTimer);
            cached._scrollTimer = setTimeout(() => { cached.programmaticScroll = false; }, 450);
          } else {
            c.body.scrollTop = c.body.scrollHeight;
            cached.programmaticScroll = false;
          }
        }
        cached.lastBodyH = c.bodyH;
      }
    }
  }

  // ── Names ─────────────────────────────────────────────────────────────────

  /** A name → { canvas, rect in that canvas's body } or null. */
  resolveInCanvas(name) {
    const n = parseName(name);
    if (!n) return null;
    const c = this.canvases.get(n.canvas);
    const p = c?.rects.get(n.part);
    if (!p) return null;
    let rect = p.rect;
    if (n.inside) {
      if (p.kind === 'chart') {
        const row = p.geometry?.rows.get(n.inside.toLowerCase());
        if (!row) return null;
        rect = { x: p.rect.x + row.rect.x, y: p.rect.y + row.rect.y, w: row.rect.w, h: row.rect.h };
      } else {
        const sub = this.findWords(p.node, n.inside);
        if (!sub) return null;
        rect = { x: p.rect.x + sub.x, y: p.rect.y + sub.y, w: sub.w, h: sub.h };
      }
    }
    return { canvas: c, part: p, rect, inside: n.inside };
  }

  /** The smallest line, list item, table row or heading in a part that contains the words. */
  findWords(node, words) {
    const want = words.toLowerCase();
    const scope = node.shadowRoot || node;
    if (node.classList.contains('oko-diagram')) return this.findInDiagram(node, want);
    // "canvas.part:#id" is an element id inside an HTML part.
    const byId = want.startsWith('#') && scope.getElementById?.(words.trim().slice(1));
    if (want.startsWith('#')) return byId ? this.rectIn(node, byId) : null;
    const candidates = [...scope.querySelectorAll('.ln, li, tr, h1, h2, h3, h4, h5, h6, p, td, th, div, span, b, strong, text, g')]
      .filter((e) => e.textContent.toLowerCase().includes(want));
    if (!candidates.length) return null;
    candidates.sort((x, y) => x.textContent.length - y.textContent.length);
    let best = candidates[0];
    if (best.tagName === 'TD' || best.tagName === 'TH') best = best.closest('tr') || best;
    return this.rectIn(node, best);
  }

  /** An element's rect inside a part, in canvas points. */
  rectIn(node, e) {
    const scale = this.root.classList.contains('oko-native') ? 1 : (this.root.getBoundingClientRect().width / SCREEN.w || 1);
    const nb = node.getBoundingClientRect(), bb = e.getBoundingClientRect();
    return { x: (bb.left - nb.left) / scale, y: (bb.top - nb.top) / scale, w: bb.width / scale, h: bb.height / scale };
  }

  /** A Mermaid node, actor, task or label in a diagram: by its id (`A`) or by words in its label. */
  findInDiagram(node, want) {
    const shapes = [...node.querySelectorAll('g.node, g.mindmap-node, g.actor, rect.actor, g.task, rect.task, .taskText, g.statediagram-state, g.er.entityBox, g[id^="entity-"], .messageText, text.actor, g.label, text')];
    const byId = shapes.find((e) => e.id && new RegExp(`(^|-)${want.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(-\\d+)?$`, 'i').test(e.id));
    const byText = shapes.filter((e) => e.textContent.toLowerCase().includes(want))
      .sort((a, b) => a.textContent.length - b.textContent.length || area(b) - area(a));
    const best = byId || byText[0];
    if (!best) return null;
    // Prefer the whole shape a label sits in, so arrows meet its edge.
    const shape = best.closest('g.node, g.mindmap-node, g.actor, g.statediagram-state, g[id^="entity-"]') || best;
    const scale = this.root.classList.contains('oko-native') ? 1 : (this.root.getBoundingClientRect().width / SCREEN.w || 1);
    const nb = node.getBoundingClientRect(), bb = shape.getBoundingClientRect();
    return { x: (bb.left - nb.left) / scale, y: (bb.top - nb.top) / scale, w: bb.width / scale, h: bb.height / scale };
  }

  /** Re-measures parts and redraws ink once an HTML transition settles, without rebuilding DOM nodes. */
  settleSoon() {
    if (this.settleQueued) return;
    this.settleQueued = true;
    requestAnimationFrame(() => {
      this.settleQueued = false;
      if (!this.lastRender) return;
      for (const c of this.canvases.values()) {
        if (!c.content || !c.rects) continue;
        let maxY = MARGIN;
        for (const p of c.rects.values()) {
          if (!p.node) continue;
          const r = this.rectIn(c.content, p.node);
          p.rect = r;
          maxY = Math.max(maxY, r.y + r.h);
        }
        c.bodyH = Math.ceil(maxY + MARGIN);
        if (c.content) c.content.style.minHeight = `${c.bodyH}px`;
      }
      this.placeCanvases();
      for (const c of this.canvases.values()) {
        this.drawCanvasDrawings(c, c._drawings);
        this.litOverlay.syncCanvas(c);
      }
      this.drawInk();
      this.onRedraw?.();
    });
  }

  /** Re-renders once a diagram finishes drawing, then tells the page (its issues may have changed). */
  redrawSoon() {
    if (this.redrawQueued) return;
    this.redrawQueued = true;
    requestAnimationFrame(() => {
      this.redrawQueued = false;
      if (!this.lastRender) return;
      this.render(this.lastRender);
      this.onRedraw?.();
    });
  }

  /** A canvas body rect → stage coordinates. */
  toStage(c, r) {
    const ox = c.x + 1, oy = c.y + 1 + BAR - (c.body.scrollTop || 0);
    return { x: r.x + ox, y: r.y + oy, w: r.w, h: r.h };
  }

  /** An end of a line or arrow: a name, a canvas point or a screen point, in stage coordinates. */
  stageEnd(end, on) {
    if (typeof end === 'string') {
      const r = this.resolveInCanvas(end);
      return r ? { rect: this.toStage(r.canvas, r.rect), canvas: r.canvas } : null;
    }
    if (on) {
      const c = this.canvases.get(on);
      if (!c) return null;
      const p = this.toStage(c, { x: end[0], y: end[1], w: 0, h: 0 });
      return { point: [p.x, p.y], canvas: c };
    }
    return { point: fromScreen(end), canvas: null };
  }

  // ── Drawings inside a canvas ──────────────────────────────────────────────

  drawCanvasDrawings(c, drawings = c._drawings || c.parts.filter((q) => q.drawing)) {
    const cache = c._cached?.drawings || new Map();
    const seen = new Set();
    for (const p of drawings) {
      const a = p.args;
      const key = a.id ? `${p.kind}:id:${a.id}` : `${p.kind}:${p.index ?? ''}:${p.chart ?? ''}:${JSON.stringify(a)}`;
      const isDashedOrDotted = a.class?.includes('dashed') || a.class?.includes('dotted');
      const pathLengthAttr = isDashedOrDotted ? undefined : '1';
      let sig = '';
      let buildFn = null;
      if (p.chart) {
        const chart = c.rects.get(p.chart);
        if (!chart?.geometry?.plot || a.y === undefined) { this.layoutIssues.push({ index: p.index, message: `no chart "${c.id}.${p.chart}" to draw on` }); continue; }
        const plot = chart.geometry.plot;
        const y = chart.rect.y + chart.geometry.y(a.y);
        const x0 = chart.rect.x + plot.x, x1 = x0 + plot.w;
        const d = `M${x0},${y}L${x1},${y}`;
        sig = `chart:${d}:${a.label ?? ''}`;
        buildFn = (g) => {
          svg('path', { d, class: 'oko-path', pathLength: pathLengthAttr }, g);
          if (a.label) this.svgLabel(g, a.label, x1, y - 6, 'end');
        };
      } else if (p.kind === 'dot') {
        const pt = a.at ? this.endInCanvas(c, a.at, p) : [a.x, a.y];
        if (!pt) continue;
        sig = `dot:${pt[0].toFixed(1)},${pt[1].toFixed(1)}:${a.label ?? ''}`;
        buildFn = (g) => {
          svg('circle', { cx: pt[0], cy: pt[1], r: 4, class: 'oko-dot-fill' }, g);
          if (a.label) this.svgLabel(g, a.label, pt[0] + 8, pt[1] + 4, 'start');
        };
      } else {
        let pts;
        if (a.points) pts = pairs(a.points);
        else {
          const from = this.endRect(c, a.from, p), to = this.endRect(c, a.to, p);
          if (!from || !to) continue;
          const fc = from.point || center(from.rect), tc = to.point || center(to.rect);
          pts = [from.point || edgePoint(from.rect, tc, 3), to.point || edgePoint(to.rect, fc, p.kind === 'arrow' ? 5 : 3)];
        }
        const d = a.class?.includes('smooth') ? smoothD(pts) : pathD(pts);
        sig = `path:${d}:${a.label ?? ''}`;
        buildFn = (g) => {
          svg('path', { d, class: 'oko-path', pathLength: pathLengthAttr }, g);
          if (p.kind === 'arrow') this.arrowHead(g, pts[pts.length - 2], pts[pts.length - 1], 'oko-head');
          if (a.label) this.sideLabel(g, a.label, pts);
        };
      }
      seen.add(key);
      const clsStr = [`oko-${p.kind}`, ...classList(a.class)].filter(Boolean).join(' ');
      const fullSig = `${sig}|${clsStr}`;
      const prev = cache.get(key);
      if (prev && prev.g.isConnected && prev.sig === fullSig) continue;
      if (prev && prev.g.isConnected) {
        prev.g.setAttribute('class', clsStr);
        prev.g.replaceChildren();
        buildFn(prev.g);
        prev.sig = fullSig;
        continue;
      }
      const animateDraw = this.animating && p.fresh;
      const g = svg('g', { class: [`oko-${p.kind}`, ...classList(a.class), animateDraw ? 'oko-enter' : ''].filter(Boolean).join(' '), 'data-index': p.index ?? '' }, c.draw);
      if (animateDraw) g.style.setProperty('--oko-delay', `calc(${this.nextStagger(p.beat)} * var(--canvas-stagger))`);
      buildFn(g);
      cache.set(key, { g, sig: fullSig });
    }
    for (const [key, prev] of [...cache.entries()]) {
      if (!seen.has(key)) { prev.g.remove(); cache.delete(key); }
    }
  }

  endRect(c, end, p) {
    if (Array.isArray(end)) return { point: end };
    const r = this.resolveInCanvas(end);
    if (!r) { this.layoutIssues.push({ index: p.index, message: `name "${end}" doesn't resolve` }); return null; }
    if (r.canvas !== c) { this.layoutIssues.push({ index: p.index, message: `"${end}" is on another canvas; leave out on: to link canvases` }); return null; }
    return { rect: r.rect };
  }

  endInCanvas(c, name, p) {
    const r = this.endRect(c, name, p);
    return r ? center(r.rect) : null;
  }

  /** A label beside the middle of a line: above a flat line, to the right of a steep one. */
  sideLabel(g, text, pts) {
    const i = Math.max(0, Math.floor((pts.length - 1) / 2));
    const p0 = pts[i], p1 = pts[Math.min(pts.length - 1, i + 1)];
    const m = [(p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2];
    const steep = Math.abs(p1[1] - p0[1]) > Math.abs(p1[0] - p0[0]);
    if (steep) this.svgLabel(g, text, m[0] + 7, m[1] + 4, 'start');
    else this.svgLabel(g, text, m[0], m[1] - 7, 'middle');
  }

  svgLabel(g, text, x, y, anchor) {
    svg('text', { x, y, 'text-anchor': anchor, class: 'oko-svg-label' }, g).textContent = text;
  }

  arrowHead(g, from, to, cls) {
    const ang = Math.atan2(to[1] - from[1], to[0] - from[0]);
    const len = 8, spread = 0.45;
    const a = [to[0] - len * Math.cos(ang - spread), to[1] - len * Math.sin(ang - spread)];
    const b = [to[0] - len * Math.cos(ang + spread), to[1] - len * Math.sin(ang + spread)];
    svg('path', { d: `M${a[0]},${a[1]}L${to[0]},${to[1]}L${b[0]},${b[1]}`, class: cls }, g);
  }

  // ── Ink: screen drawings, links between canvases, and marks ──────────────

  sampleScreen() {
    try {
      const cv = document.createElement('canvas');
      cv.width = 128; cv.height = 80;
      const ctx = cv.getContext('2d', { willReadFrequently: true });
      ctx.drawImage(this.img, 0, 0, 128, 80);
      const d = ctx.getImageData(0, 0, 128, 80).data;
      this.luma = new Float32Array(128 * 80);
      for (let i = 0; i < this.luma.length; i++) this.luma[i] = (0.2126 * d[i * 4] + 0.7152 * d[i * 4 + 1] + 0.0722 * d[i * 4 + 2]) / 255;
    } catch { this.luma = null; }
  }

  /** Light ink on dark backdrops, dark ink on light: sampled from the screenshot, or the canvas theme. */
  inkAt(r, onCanvas) {
    if (onCanvas) return this.theme === 'dark' ? INK.onDark : INK.onLight;
    if (!this.luma) return INK.onLight;
    const x0 = Math.max(0, Math.floor((r.x / SCREEN.w) * 128)), x1 = Math.min(127, Math.ceil(((r.x + r.w) / SCREEN.w) * 128));
    const y0 = Math.max(0, Math.floor((r.y / SCREEN.h) * 80)), y1 = Math.min(79, Math.ceil(((r.y + r.h) / SCREEN.h) * 80));
    let sum = 0, n = 0;
    for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) { sum += this.luma[y * 128 + x]; n++; }
    return n && sum / n < 0.45 ? INK.onDark : INK.onLight;
  }

  opacityFor(item) {
    if (this.beat === undefined || this.beat === null) return 1;
    const age = this.beat - (item.beat ?? 0);
    return age < 0 ? 0 : FADE[age] ?? 0;
  }

  inkGroup(item, ink) {
    const g = svg('g', { class: `oko-ink-item${item.fresh ? ' oko-draw-in' : ''}`, 'data-index': item.index ?? '' }, this.ink);
    g.style.opacity = this.opacityFor(item);
    g.style.setProperty('--ink', ink.ink);
    g.style.setProperty('--counter', ink.counter);
    return g;
  }

  stroke(g, d) {
    // pathLength = 1 lets the draw-in animate any length; dashes need real lengths instead.
    const length = g.closest('.oko-pen-dashed, .oko-pen-dotted') ? null : 1;
    svg('path', { d, class: 'oko-pen-halo', pathLength: length }, g);
    svg('path', { d, class: 'oko-pen', pathLength: length }, g);
  }

  /**
   * A label at (x, y): its left edge, centre or right edge there, as `align` says. `spots` are
   * other places it may go, tried in order when the first is taken or off the stage.
   */
  pill(text, x, y, ink, opacity, { align = 'left', plain = false, index, spots = [], avoid = [], anchor } = {}) {
    const n = el('div', plain ? 'oko-ink-text' : 'oko-pill', this.labels);
    n.textContent = text;
    n.style.opacity = opacity;
    n.style.setProperty('--ink', ink.ink);
    n.style.setProperty('--counter', ink.counter);
    n.style.setProperty('--glass', ink.glass);
    // Unmeasurable while the stage is not laid out; a label is about this size.
    const size = { w: n.offsetWidth || text.length * 7 + 18, h: n.offsetHeight || 22 };
    const spot = this.labelSpot(size, [{ x, y, align }, ...spots], [...avoid, ...this.labelBoxes], anchor);
    this.labelBoxes.push(spot);
    n.style.left = `${spot.x}px`;
    n.style.top = `${spot.y}px`;
    if (index !== undefined) n.dataset.index = index;
    return n;
  }

  /** The size of what the stage draws on; a label is kept inside it. */
  stageSize() {
    return SCREEN;
  }

  /**
   * Where a label of `size` goes. Every spot is first pulled onto the stage; the label takes the
   * one that covers least of `avoid`, the earlier spot when two cover the same, and never one
   * that would cover `anchor`, the thing it names.
   *
   *   a dot by the right edge                  a dot on a chart point that shows its value
   *
   *   ● [Lowest read│        [Lowest reading] ●           ₹3,600                 ₹3,600
   *                 │   →                                 ● [Peak]   →    [Peak]  ●
   *            stage edge
   */
  labelSpot(size, spots, avoid, anchor) {
    const stage = this.stageSize(), edge = 4;
    const boxes = spots.map((s) => ({
      x: clamp(s.x - (s.align === 'center' ? size.w / 2 : s.align === 'right' ? size.w : 0), edge, stage.w - edge - size.w),
      y: clamp(s.y - size.h / 2, edge, stage.h - edge - size.h),
      w: size.w, h: size.h,
    }));
    const shared = (b, o) => Math.max(0, Math.min(b.x + b.w, o.x + o.w) - Math.max(b.x, o.x) + 2) * Math.max(0, Math.min(b.y + b.h, o.y + o.h) - Math.max(b.y, o.y) + 2);
    const cost = (b) => (anchor && overlaps(b, anchor) ? Infinity : avoid.reduce((sum, o) => sum + shared(b, o), 0));
    return boxes.reduce((best, b) => (cost(b) < cost(best) ? b : best));
  }

  /**
   * What the label of a mark on `part` keeps off, in stage coordinates: the numbers and points
   * the canvas's charts have drawn, and every other part of the canvas.
   */
  labelObstacles(c, part) {
    const drawn = c.parts.filter((p) => p.rect && p.geometry?.labels)
      .flatMap((p) => [...p.geometry.labels, ...p.geometry.points].map((b) => ({ ...b, x: p.rect.x + b.x, y: p.rect.y + b.y })));
    const others = part ? c.parts.filter((p) => p.rect && !p.drawing && p !== part).map((p) => p.rect) : [];
    return [...drawn, ...others].map((b) => this.toStage(c, b));
  }

  /** A mark's target area in stage coordinates. */
  markRect(item) {
    const a = item.args;
    if (a.at) {
      const r = this.resolveInCanvas(a.at);
      if (!r) { this.layoutIssues.push({ index: item.index, message: `name "${a.at}" doesn't resolve` }); return null; }
      return { rect: this.toStage(r.canvas, r.rect), canvas: r.canvas };
    }
    if (a.from && a.to) {
      const f = this.resolveInCanvas(a.from), t = this.resolveInCanvas(a.to);
      if (!f || !t) { this.layoutIssues.push({ index: item.index, message: `"${!f ? a.from : a.to}" doesn't resolve` }); return null; }
      const band = (r) => {
        const row = r.part.kind === 'chart' && r.inside ? r.part.geometry.rows.get(r.inside.toLowerCase()) : null;
        return row ? { x: r.part.rect.x + row.band.x, y: r.part.rect.y + row.band.y, w: row.band.w, h: row.band.h } : r.rect;
      };
      const A = this.toStage(f.canvas, band(f)), B = this.toStage(t.canvas, band(t));
      const x = Math.min(A.x, B.x), y = Math.min(A.y, B.y);
      return { rect: { x, y, w: Math.max(A.x + A.w, B.x + B.w) - x, h: Math.max(A.y + A.h, B.y + B.h) - y }, canvas: f.canvas };
    }
    if (a.on) {
      const c = this.canvases.get(a.on);
      if (!c) return null;
      return { rect: this.toStage(c, { x: a.x, y: a.y, w: a.w ?? 0, h: a.h ?? 0 }), canvas: c };
    }
    const [x, y] = fromScreen([a.x, a.y]);
    const [x2, y2] = fromScreen([a.x + (a.w ?? 0), a.y + (a.h ?? 0)]);
    return { rect: { x, y, w: x2 - x, h: y2 - y }, canvas: null };
  }

  drawInk() {
    for (const n of [...this.ink.querySelectorAll('.oko-ink-item')]) n.remove();
    for (const n of [...this.labels.querySelectorAll('[data-ink]')]) n.remove();
    this.labelBoxes = [];   // labels placed in this pass; a later one keeps off them
    const pen = PEN_DEFAULTS;

    for (const d of this.inkDrawings || []) {
      const a = d.args;
      const persistent = this.isLink(d) ? { ...d, beat: this.beat ?? d.beat } : d; // links between canvas parts don't fade
      if (d.kind === 'text') {
        const [x, y] = fromScreen([a.x, a.y]);
        const ink = this.inkAt({ x, y: y - 10, w: 120, h: 20 }, false);
        const plain = a.class?.includes('plain');
        this.pill(a.text, x, y, ink, this.opacityFor(d), { align: a.align, plain, index: d.index }).dataset.ink = '1';
        continue;
      }
      if (d.kind === 'dot') {
        const end = a.at ? this.stageEnd(a.at) : this.stageEnd([a.x, a.y]);
        if (!end) { this.layoutIssues.push({ index: d.index, message: `name "${a.at}" doesn't resolve` }); continue; }
        const [x, y] = end.point || center(end.rect);
        const ink = this.inkAt({ x: x - 6, y: y - 6, w: 12, h: 12 }, !!end.canvas);
        const g = this.inkGroup(persistent, ink);
        svg('circle', { cx: x, cy: y, r: 6.5, class: 'oko-pen-dot-halo' }, g);
        svg('circle', { cx: x, cy: y, r: 4, class: 'oko-pen-dot' }, g);
        if (a.label) {
          // Beside the dot: nearer first, then further out, then under or over it.
          const spots = [
            { x: x - 12, y, align: 'right' }, { x: x + 24, y, align: 'left' }, { x: x - 24, y, align: 'right' },
            { x, y: y + 22, align: 'center' }, { x, y: y - 22, align: 'center' },
          ];
          const anchor = { x: x - 5, y: y - 5, w: 10, h: 10 };
          const part = a.at ? this.resolveInCanvas(a.at)?.part : null;
          const avoid = end.canvas ? this.labelObstacles(end.canvas, part).filter((b) => !overlaps(b, anchor)) : [];
          this.pill(a.label, x + 12, y, ink, g.style.opacity, { index: d.index, spots, avoid, anchor }).dataset.ink = '1';
        }
        continue;
      }
      // line or arrow across surfaces, or between canvases
      let pts;
      let accentCanvas = null;
      if (a.points) pts = pairs(a.points).map(fromScreen);
      else {
        const from = this.stageEnd(a.from), to = this.stageEnd(a.to);
        if (!from || !to) { this.layoutIssues.push({ index: d.index, message: `"${!from ? a.from : a.to}" doesn't resolve` }); continue; }
        const fc = from.point || center(from.rect), tc = to.point || center(to.rect);
        pts = [from.point || edgePoint(from.rect, tc, 4), to.point || edgePoint(to.rect, fc, 6)];
        if (d.kind === 'arrow') accentCanvas = to.canvas || from.canvas;
      }
      const item = persistent;
      const box = { x: Math.min(...pts.map((p) => p[0])), y: Math.min(...pts.map((p) => p[1])), w: 1, h: 1 };
      const ink = this.inkAt(box, this.isLink(d)); // a link between canvases sits on canvas paper
      const g = this.inkGroup(item, ink);
      if (accentCanvas) g.dataset.accent = accentCanvas.accent || 'blue';
      const dashed = a.class?.includes('dashed') ? ' oko-pen-dashed' : a.class?.includes('dotted') ? ' oko-pen-dotted' : '';
      g.setAttribute('class', g.getAttribute('class') + dashed);
      const dpath = a.class?.includes('smooth') ? smoothD(pts) : pathD(pts);
      this.stroke(g, dpath);
      if (d.kind === 'arrow') {
        const head = svg('g', {}, g);
        const from = pts[pts.length - 2], to = pts[pts.length - 1];
        const ang = Math.atan2(to[1] - from[1], to[0] - from[0]);
        const len = 10, spread = 0.46;
        const p1 = [to[0] - len * Math.cos(ang - spread), to[1] - len * Math.sin(ang - spread)];
        const p2 = [to[0] - len * Math.cos(ang + spread), to[1] - len * Math.sin(ang + spread)];
        this.stroke(head, `M${p1[0]},${p1[1]}L${to[0]},${to[1]}L${p2[0]},${p2[1]}`);
      }
      if (a.label) {
        const p0 = pts[0], p1 = pts[pts.length - 1];
        const m = [(p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2];
        const steep = Math.abs(p1[1] - p0[1]) > Math.abs(p1[0] - p0[0]);
        this.pill(a.label, steep ? m[0] + 10 : m[0], steep ? m[1] : m[1] - 16, ink, g.style.opacity, { align: steep ? 'left' : 'center', index: d.index }).dataset.ink = '1';
      }
    }

    for (const m of this.marks) {
      const a = m.args;
      if (m.name === 'point_cursor' || m.name === 'point_on_screen') {
        const end = a.at ? this.stageEnd(a.at) : this.stageEnd([a.x, a.y]);
        if (!end) { this.layoutIssues.push({ index: m.index, message: `name "${a.at}" doesn't resolve` }); continue; }
        const [x, y] = end.point || center(end.rect);
        const ink = this.inkAt({ x, y, w: 20, h: 20 }, !!end.canvas);
        const g = this.inkGroup(m, ink);
        const k = 22 / 24;
        svg('path', { d: `M${x},${y}L${x + 24 * k},${y + 12.7 * k}L${x + 11.8 * k},${y + 14.8 * k}L${x + 4.1 * k},${y + 24 * k}Z`, class: 'oko-pointer' }, g);
        if (a.label) this.pill(a.label, x + 26, y + 18, ink, g.style.opacity, { index: m.index }).dataset.ink = '1';
        continue;
      }
      const target = this.markRect(m);
      if (!target) continue;
      const r = target.rect;
      const ink = this.inkAt(r, !!target.canvas);
      const g = this.inkGroup(m, ink);
      if (m.name === 'ring' && target.canvas) g.dataset.accent = target.canvas.accent || 'blue';
      if (m.name === 'highlight') {
        const pad = { x: r.x - 3, y: r.y - 2, w: r.w + 6, h: r.h + 4 };
        svg('rect', { ...{ x: pad.x, y: pad.y, width: Math.max(2, pad.w), height: Math.max(2, pad.h) }, rx: Math.min(4, pad.h * 0.25), class: 'oko-highlight', fill: 'url(#oko-highlight)' }, g);
        if (a.label) this.pill(a.label, pad.x, pad.y - 14, ink, g.style.opacity, { index: m.index }).dataset.ink = '1';
        continue;
      }
      // ring: a hand loop around a small thing, a frame around a large one
      const small = r.w <= 260 && r.h <= 160;
      const pts = small
        ? handLoop(r.x + r.w / 2, r.y + r.h / 2, r.w / 2 + pen.padX, r.h / 2 + pen.padY, pen)
        : roundRect(r.x - 6, r.y - 6, r.w + 12, r.h + 12, 10).concat([[r.x - 6 + 10, r.y - 6]]);
      this.stroke(g, pathD(pts));
      if (a.label) {
        const top = small ? r.y - pen.padY - 14 : r.y - 22;
        this.pill(a.label, small ? r.x - pen.padX + 6 : r.x - 6, top, ink, g.style.opacity, { index: m.index }).dataset.ink = '1';
      }
    }
  }

  drawActions() {
    if (!this.actions.length) return;
    const list = el('div', 'oko-actions', this.labels);
    for (const a of this.actions) {
      const chip = el('div', 'oko-action', list);
      const args = a.args;
      const what = args.path || args.text || args.keys || args.label || args.event || (args.files || []).join(', ') || '';
      chip.innerHTML = `<b>${escapeHtml(a.name)}</b> ${escapeHtml(String(what)).slice(0, 80)}`;
      chip.dataset.index = a.index ?? '';
    }
  }
}
