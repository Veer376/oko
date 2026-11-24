// Draws canvases inside Oko's own web view. Oko (Swift) keeps the panel, its place on screen,
// pacing with the voice and every screen mark; this page draws each canvas body with
// Stage.buildCanvas, stands the canvases in one column, and tells Oko where each canvas, part and
// #id landed. bundle.mjs packs it, with everything it imports, into one script that Oko runs in its
// own content world while the page's own scripts are off.
//
//   Oko ─ okoCanvas.start({ spec, format, theme, maxHeight }) ─► fonts and libraries, then 'ready'
//   Oko ─ okoCanvas.apply(raw, { index, beat }) ─────────────────► Stage.apply, then render
//   Oko ─ okoCanvas.resolve("bell.curve:#one") ──────────────────► { x, y, w, h } in page points, or null
//   Oko ─ okoCanvas.reset() ──────────────────────────────────────► no canvases
//
//   Oko ◄ { type: 'ready', markdown, math }                          fonts and libraries are in
//   Oko ◄ { type: 'layout', seq, width, height, canvases, issues }   after each render, and when a transition settles
//   Oko ◄ { type: 'painted', seq }                                    the frame after render `seq` went out
//   Oko ◄ { type: 'blocked', uri, directive }                         a load the content security policy refused
//   Oko ◄ { type: 'dismiss', id }                                     user closed a canvas
//   Oko ◄ { type: 'interact', kind, id? }                             user scrolled or collapsed/expanded a canvas
//
// Rects are page points from the web view's top-left. The column stands PAD in from the edges so
// shadows fit, and Oko sizes its panel to width × height. Multiple canvases share maxHeight fairly
// so a second canvas never truncates off the bottom of the screen; tall canvases scroll inside .oko-body.
import { Stage, fontsReady } from './render.js';
import { ready } from './markdown.js';
import { parseStatement, parseName } from './spec.js';

const PAD = 24;  // around the column: room for a canvas's shadow
const GAP = 12;  // between canvases, as in the viewer's column
const BAR = 34;  // a canvas's title bar, as in render.js
const MIN_BODY = 64; // minimum visible body height when multiple tall canvases share the screen

const post = (message) => globalThis.webkit?.messageHandlers?.oko?.postMessage(message);
const tenth = (v) => Math.round(v * 10) / 10;
const rect = (r) => ({ x: tenth(r.x), y: tenth(r.y), w: tenth(r.w), h: tenth(r.h) });

/** Extracts the target canvas id from a raw statement so dismissed canvases aren't resurrected mid-turn. */
function targetCanvasId(raw) {
  const parsed = parseStatement(raw);
  if (!parsed?.action) return { name: null, canvasId: null };
  const { name, args } = parsed.action;
  const argVal = (key) => {
    const found = args.find((a) => a.name === key);
    return found?.value?.type === 'string' ? found.value.value : null;
  };
  if (name === 'canvas') return { name, canvasId: argVal('id') };
  const on = argVal('on');
  if (on) {
    const n = parseName(on);
    return { name, canvasId: n ? n.canvas : on };
  }
  if (name === 'add') {
    const to = argVal('to');
    const n = to && parseName(to);
    return { name, canvasId: n ? n.canvas : null };
  }
  if (name === 'remove') {
    const at = argVal('at');
    const n = at && parseName(at);
    return { name, canvasId: n ? n.canvas : null };
  }
  return { name, canvasId: null };
}

/**
 * The viewer's Stage with its two stand-ins for the native side replaced: canvases stand in one
 * column in the page instead of beside a mock window, and the ink layer becomes a layout report,
 * since Oko's pen draws the marks.
 */
class NativeStage extends Stage {
  constructor(host, options) {
    super(host, options);
    this.root.classList.add('oko-native');
    this.seq = 0;
    this.maxHeight = Infinity;
    this.dismissedIds = new Set();
    this.lastScrollNotify = 0;
    // 'measure': a settled transition only re-measures where #ids came to rest. 'render' is the
    // viewer's way, a full render, which rebuilds every canvas around the part mid-transition.
    this.settle = 'measure';
    const build = this.htmlParts.build.bind(this.htmlParts);
    this.htmlParts.build = (key, chunks, container, onSettle, options) =>
      build(key, chunks, container, () => (this.settle === 'render' ? onSettle() : this.report()), options);

    this.onCanvasClose = (id, section) => {
      // Remove immediately from logical state and mark dismissed so in-flight statements
      // from a still-streaming agent cannot resurrect a canvas the user just closed.
      this.dismissedIds.add(id);
      this.canvases.delete(id);
      this.canvasNodes.delete(id);
      post({ type: 'dismiss', id });
      // Re-layout remaining canvases immediately so they expand into the freed space.
      if (this.canvases.size > 0) {
        this.placeCanvases();
        this.report();
      }
      this.playLeave(section).then(() => {
        section.remove();
        this.report();
      });
    };

    this.onCanvasMinimize = (id) => {
      const c = this.canvases.get(id);
      if (!c) return;
      c.collapsed = !c.collapsed;
      if (c.el) c.el.classList.toggle('is-collapsed', c.collapsed);
      const cached = this.canvasNodes.get(id);
      const minBtn = cached?.controlsEl?.querySelector('.oko-minimize');
      if (minBtn) {
        minBtn.textContent = c.collapsed ? '+' : '–';
        minBtn.title = c.collapsed ? 'Expand' : 'Collapse';
      }
      this.placeCanvases();
      this.report();
      post({ type: 'interact', kind: 'minimize', id });
    };
  }

  /** Sets data-canvas-style on the stage root ('paper' or 'glass-paper'; removed for default glass). */
  setStyle(style) {
    if (style === 'paper' || style === 'glass-paper') this.root.dataset.canvasStyle = style;
    else delete this.root.dataset.canvasStyle;
  }

  reset() {
    super.reset();
    if (this.dismissedIds) this.dismissedIds.clear();
  }

  apply(raw, meta = {}) {
    const { name, canvasId } = targetCanvasId(raw);
    if (canvasId && this.dismissedIds.has(canvasId)) {
      if (name === 'canvas') {
        // An explicit new canvas() call with the same id re-opens it.
        this.dismissedIds.delete(canvasId);
      } else {
        // Ignore streaming updates targeting a canvas the user already closed.
        return { call: null, issues: [], skip: true };
      }
    }
    return super.apply(raw, meta);
  }

  render(options) {
    this.seq++;
    super.render(options);
    // A part animates in once; the next render shows it as it is.
    for (const c of this.canvases.values()) {
      c.fresh = false;
      for (const p of c.parts) p.fresh = false;
    }
    const seq = this.seq;
    requestAnimationFrame(() => requestAnimationFrame(() => post({ type: 'painted', seq })));
  }

  /**
   * Lays out all open canvases in one column within `this.maxHeight` using water-filling height
   * allocation: short and collapsed canvases take their exact natural height, and tall canvases
   * share the remaining vertical budget fairly so none ever truncates off the bottom of the screen.
   */
  placeCanvases() {
    const list = [...this.canvases.values()];
    if (!list.length) return;
    const totalGaps = Math.max(0, list.length - 1) * GAP;
    const budget = Number.isFinite(this.maxHeight) ? Math.max(BAR + 2, this.maxHeight - totalGaps) : Infinity;

    const natural = new Map();
    for (const c of list) {
      natural.set(c.id, c.collapsed ? BAR + 2 : BAR + 2 + c.bodyH);
    }

    const allocated = new Map();
    const totalNatural = list.reduce((sum, c) => sum + natural.get(c.id), 0);
    if (totalNatural <= budget) {
      for (const c of list) allocated.set(c.id, natural.get(c.id));
    } else {
      let remaining = budget;
      const expanded = [];
      for (const c of list) {
        if (c.collapsed) {
          allocated.set(c.id, BAR + 2);
          remaining -= BAR + 2;
        } else {
          expanded.push(c);
        }
      }
      // Water-fill shortest-first so small canvases stay unclipped and tall ones share the rest.
      expanded.sort((a, b) => natural.get(a.id) - natural.get(b.id));
      for (let i = 0; i < expanded.length; i++) {
        const c = expanded[i];
        const left = expanded.length - i;
        const share = Math.max(BAR + 2 + MIN_BODY, Math.floor(remaining / left));
        const h = Math.min(natural.get(c.id), share);
        allocated.set(c.id, h);
        remaining -= h;
      }
    }

    let y = PAD;
    for (const c of list) {
      const h = allocated.get(c.id) ?? (BAR + 2);
      c.x = PAD;
      c.y = y;
      Object.assign(c.el.style, { left: `${c.x}px`, top: `${c.y}px` });
      if (c.collapsed) {
        c.body.style.height = '0px';
      } else {
        c.body.style.height = `${Math.max(0, h - BAR - 2)}px`;
      }
      c.body.onscroll = () => {
        this.report();
        const now = performance.now();
        if (now - this.lastScrollNotify > 250) {
          this.lastScrollNotify = now;
          post({ type: 'interact', kind: 'scroll', id: c.id });
        }
      };
      y += h + GAP;
    }
  }

  drawInk() {
    this.report();
  }

  drawActions() {}

  /** Where every canvas, part and #id is now, posted to Oko. */
  report() {
    const canvases = [...this.canvases.values()].filter((c) => c.el?.isConnected).map((c) => {
      const b = c.el.getBoundingClientRect();
      const parts = c.collapsed ? [] : c.parts.filter((p) => p.rect && !p.drawing)
        .map((p) => ({ id: p.args.id ?? null, kind: p.kind, ...rect(this.toStage(c, p.rect)) }));
      const ids = [];
      if (!c.collapsed) {
        for (const p of c.parts) {
          const scope = p.node?.shadowRoot;
          if (!scope) continue;
          for (const e of scope.querySelectorAll('[id]')) {
            const r = e.getBoundingClientRect();
            if (r.width || r.height) ids.push({ part: p.args.id ?? null, id: e.id, ...rect({ x: r.left, y: r.top, w: r.width, h: r.height }) });
          }
        }
      }
      return { id: c.id, ...rect({ x: b.left, y: b.top, w: b.width, h: b.height }), parts, ids };
    });
    const width = Math.max(0, ...canvases.map((c) => c.x + c.w)) + PAD;
    const height = Math.max(0, ...canvases.map((c) => c.y + c.h)) + PAD;
    const issues = [...this.issues, ...this.layoutIssues].map((i) => ({ index: i.index == null ? null : String(i.index), message: i.message }));
    post({ type: 'layout', seq: this.seq, width: tenth(width), height: tenth(height), canvases, issues });
  }

  /** A name's rect in page points: a part, a chart row, a line of a card, an html #id or a diagram node. */
  resolve(name) {
    const r = this.resolveInCanvas(name);
    return r ? rect(this.toStage(r.canvas, r.rect)) : null;
  }
}

let stage = null;

globalThis.okoCanvas = {
  /** Draws into the page body; resolves once fonts, Markdown and math are in. */
  async start({ spec, format = 'canvas', theme = 'light', style = 'glass', maxHeight = Infinity, settle = 'measure' }) {
    document.addEventListener('securitypolicyviolation', (e) => post({ type: 'blocked', uri: e.blockedURI, directive: e.effectiveDirective }), true);
    stage = new NativeStage(document.body, { spec, format });
    stage.setTheme(theme);
    stage.setStyle(style);
    stage.maxHeight = maxHeight;
    stage.settle = settle;
    const [, libraries] = await Promise.all([fontsReady(), ready()]);
    post({ type: 'ready', ...libraries });
    return libraries;
  },

  /** Updates open canvases immediately when the user changes Canvas style in Settings. */
  setStyle(style) {
    stage?.setStyle(style);
  },

  /** Updates the vertical budget when the display or visible frame changes. */
  setMaxHeight(maxHeight) {
    if (!stage) return;
    stage.maxHeight = maxHeight;
    stage.placeCanvases();
    stage.report();
  },

  /** One statement; returns its issues and how long it took to apply and render. */
  apply(raw, { index, beat } = {}) {
    const t0 = performance.now();
    const result = stage.apply(raw, { index, beat, fresh: true });
    stage.render({ beat });
    return { seq: stage.seq, ms: performance.now() - t0, issues: result.issues.map((i) => i.message) };
  },

  resolve: (name) => stage.resolve(name),

  /** Plays .oko-leave on open canvases, clears them, and posts { type: 'left' } before Swift calls orderOut. */
  async dismiss() {
    if (!stage) { post({ type: 'left' }); return; }
    await stage.leaveAll();
    stage.report();
    post({ type: 'left' });
  },

  reset() {
    stage.reset();
    stage.clearDomCache();
    stage.render({});
  },
};
