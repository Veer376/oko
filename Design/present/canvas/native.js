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
//
//   canvases: [{ id, x, y, w, h, parts: [{ id, kind, x, y, w, h }], ids: [{ part, id, x, y, w, h }] }]
//
// Rects are page points from the web view's top-left. The column stands PAD in from the edges so
// shadows fit, and Oko sizes its panel to width × height. Every canvas keeps its full height up to
// maxHeight, then scrolls inside its body as in the viewer.
import { Stage, fontsReady } from './render.js';
import { ready } from './markdown.js';

const PAD = 24;  // around the column: room for a canvas's shadow
const GAP = 12;  // between canvases, as in the viewer's column
const BAR = 34;  // a canvas's title bar, as in render.js

const post = (message) => globalThis.webkit?.messageHandlers?.oko?.postMessage(message);
const tenth = (v) => Math.round(v * 10) / 10;
const rect = (r) => ({ x: tenth(r.x), y: tenth(r.y), w: tenth(r.w), h: tenth(r.h) });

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
    // 'measure': a settled transition only re-measures where #ids came to rest. 'render' is the
    // viewer's way, a full render, which rebuilds every canvas around the part mid-transition.
    this.settle = 'measure';
    const build = this.htmlParts.build.bind(this.htmlParts);
    this.htmlParts.build = (key, chunks, container, onSettle, options) =>
      build(key, chunks, container, () => (this.settle === 'render' ? onSettle() : this.report()), options);
    this.onCanvasClose = (id, section) => {
      this.playLeave(section).then(() => {
        this.canvases.delete(id);
        this.canvasNodes.delete(id);
        section.remove();
        post({ type: 'dismiss', id });
        this.report();
      });
    };
  }

  /** Sets data-canvas-style on the stage root ('paper' or 'glass-paper'; removed for default glass). */
  setStyle(style) {
    if (style === 'paper' || style === 'glass-paper') this.root.dataset.canvasStyle = style;
    else delete this.root.dataset.canvasStyle;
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

  placeCanvases() {
    let y = PAD;
    for (const c of this.canvases.values()) {
      const h = Math.min(BAR + 2 + c.bodyH, this.maxHeight);
      c.x = PAD;
      c.y = y;
      Object.assign(c.el.style, { left: `${c.x}px`, top: `${c.y}px` });
      c.body.style.height = `${h - BAR - 2}px`;
      c.body.onscroll = () => this.report();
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
      const parts = c.parts.filter((p) => p.rect && !p.drawing)
        .map((p) => ({ id: p.args.id ?? null, kind: p.kind, ...rect(this.toStage(c, p.rect)) }));
      const ids = [];
      for (const p of c.parts) {
        const scope = p.node?.shadowRoot;
        if (!scope) continue;
        for (const e of scope.querySelectorAll('[id]')) {
          const r = e.getBoundingClientRect();
          if (r.width || r.height) ids.push({ part: p.args.id ?? null, id: e.id, ...rect({ x: r.left, y: r.top, w: r.width, h: r.height }) });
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
