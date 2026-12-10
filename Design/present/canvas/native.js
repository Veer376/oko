// Draws canvases inside Oko's own web view. Oko (Swift) keeps a full-screen click-through panel
// sized to the display's visible frame, per-canvas native frosted backdrops, pacing with the voice,
// and every mark on the screen; this page draws each canvas body with Stage.buildCanvas, the marks
// that point into a canvas (see drawCanvasInk), arrows and lines from a canvas to a screen point,
// lays out
// unmoved canvases in a column beside the active work window, lets each canvas be moved,
// collapsed/expanded, scrolled, or closed independently, and tells Oko where each canvas, part
// and #id landed.
import { Stage, fontsReady } from './render.js';
import { ready } from './markdown.js';
import { parseStatement, parseName } from './spec.js';
import { ScrollFollow } from './follow.js';

const PAD = 24;      // margin from screen edges (matches drop-shadow reach so bottom canvases never clip)
const GAP = 12;      // vertical gap between stacked canvases in the auto-column
const BAR = 34;      // a canvas's title bar, as in render.js
const MIN_BODY = 64; // preferred minimum body height; dynamically lowers if 7+ canvases stack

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
  if (name === 'clear') {
    const at = argVal('at') ?? (args[0]?.name === null && args[0]?.value?.type === 'string' ? args[0].value.value : null);
    if (!at) return { name, canvasId: null };
    const n = parseName(at);
    return { name, canvasId: n ? n.canvas : at };
  }
  return { name, canvasId: null };
}

class NativeStage extends Stage {
  constructor(host, options) {
    super(host, options);
    this.root.classList.add('oko-native');
    this.seq = 0;
    this.lit = null; // the sentence being spoken, or null
    this.follow = new ScrollFollow({
      smooth: () => this.root.dataset.motion !== 'reduce' && !globalThis.matchMedia?.('(prefers-reduced-motion: reduce)').matches,
    });
    this.maxHeight = Infinity;
    this.viewportWidth = 1280;
    this.viewportHeight = 800;
    this.columnX = null;
    // Where the screen the model saw lies on this page, in page points: its 0–1000 square maps onto
    // this rect. Oko sends it with each answer's screen picture (setScreen); while it is null, a
    // screen end isn't drawn.
    //   page covers the visible frame below a 33 pt menu bar on a 1512×982 display:
    //     screen = { x: 0, y: -33, w: 1512, h: 982 }     [500, 500] → page (756, 458)
    this.screen = null;
    this.topZ = 1;
    this.dismissedIds = new Set();
    this.lastScrollNotify = 0;
    this.settle = 'measure';
    const build = this.htmlParts.build.bind(this.htmlParts);
    this.htmlParts.build = (key, chunks, container, onSettle, options) =>
      build(key, chunks, container, () => (this.settle === 'render' ? onSettle() : this.report()), options);

    this.onCanvasClose = (id, section) => {
      if (section.dataset.leaving === '1') return;
      section.dataset.leaving = '1';
      section.style.pointerEvents = 'none';
      // Freeze surviving canvases where they sit so closing one never teleports another into its slot.
      for (const [otherId, other] of this.canvases.entries()) {
        if (otherId === id || other.userPos) continue;
        if (Number.isFinite(other.x) && Number.isFinite(other.y)) {
          other.userPos = { x: other.x, y: other.y };
        }
      }
      this.dismissedIds.add(id);
      this.canvases.delete(id);
      this.canvasNodes.delete(id);
      this.eyes.clearPointer(id);
      post({ type: 'dismiss', id });
      if (this.canvases.size > 0) {
        this.placeCanvases();
        this.report();
      }
      this.litOverlay.unmount(id);
      this.playLeave(section).then(() => {
        this.eyes.unmount(id);
        section.remove();
        this.report();
      });
    };

    this.onCanvasMinimize = (id) => {
      this.toggleCollapse(id);
    };
    this.onMediaError = (canvasId, id) => {
      post({ type: 'mediaError', canvasId, id: id ?? null });
    };
    this.onAsk = (canvasId, text) => post({ type: 'ask', canvasId, text });
    this.onOpenLink = (url) => post({ type: 'openLink', url });

    this.onCanvasExpand = (id) => {
      this.toggleExpand(id);
    };
  }

  maxAutoCanvasWidth() {
    const vw = this.viewportWidth || 1280;
    return Math.min(760, Math.max(420, Math.round(vw * 0.56)));
  }

  /** Toggles a canvas between its normal/auto-fit width and a wide inspection width (~72% viewport). */
  toggleExpand(id) {
    const c = this.canvases.get(id);
    if (!c) return;
    if (!c.expanded) {
      if (c.collapsed) {
        c.collapsed = false;
        if (c.el) c.el.classList.remove('is-collapsed');
      }
      c.restoreW = c.w;
      c.restoreUserPos = c.userPos ? { ...c.userPos } : null;
      const maxW = Math.max(420, (this.viewportWidth || 1280) - 2 * PAD);
      const wideW = Math.min(maxW, Math.max(680, Math.round((this.viewportWidth || 1280) * 0.72)));
      c.expanded = true;
      c.w = wideW;
      // Anchor expanded canvas cleanly inside the viewport without snapping other canvases.
      const curX = Number.isFinite(c.x) ? c.x : (this.viewportWidth - wideW - PAD);
      const curY = Number.isFinite(c.y) ? c.y : PAD;
      c.userPos = {
        x: Math.max(PAD, Math.min(curX, Math.max(PAD, this.viewportWidth - wideW - 2 - PAD))),
        y: Math.max(PAD, curY),
      };
      this.bringToFront(id);
    } else {
      c.expanded = false;
      c.w = c.restoreW || c.baseW || 420;
      c.userPos = c.restoreUserPos ? { ...c.restoreUserPos } : null;
      delete c.restoreW;
      delete c.restoreUserPos;
    }
    this.buildCanvas(c);
    this.placeCanvases();
    this.drawCanvasDrawings(c, c._drawings);
    this.light(this.lit);
    this.drawCanvasInk({ quiet: true });
    this.report();
    post({ type: 'interact', kind: 'expand', id });
  }

  /** Collapses or expands a single canvas, re-measuring its true body height and drawings on expand. */
  toggleCollapse(id) {
    const c = this.canvases.get(id);
    if (!c) return;
    if (!c.collapsed) {
      c.savedBodyH = c.bodyH || c.savedBodyH || 48;
      if (!c.userPos && Number.isFinite(c.x) && Number.isFinite(c.y)) {
        // Anchor collapsed pill at its current top-left corner so expanding grows cleanly to the right and down.
        c.userPos = { x: c.x, y: c.y };
      }
      c.collapsed = true;
      if (c.el) c.el.classList.add('is-collapsed');
    } else {
      c.collapsed = false;
      if (c.el) c.el.classList.remove('is-collapsed');
      this.buildCanvas(c);
    }
    const cached = this.canvasNodes.get(id);
    const minBtn = cached?.controlsEl?.querySelector('.oko-minimize');
    if (minBtn) {
      minBtn.textContent = c.collapsed ? '+' : '–';
      minBtn.title = c.collapsed ? 'Expand' : 'Collapse';
    }
    this.eyes.onCollapsed(id, c.collapsed);
    this.placeCanvases();
    if (!c.collapsed) this.drawCanvasDrawings(c);
    this.light(this.lit);
    this.drawCanvasInk({ quiet: true });
    this.report();
    post({ type: 'interact', kind: 'minimize', id });
  }

  /** Closes a single canvas natively through the same leave/dismiss path as clicking ×. */
  closeCanvas(id) {
    const c = this.canvases.get(id);
    if (!c?.el) return;
    this.onCanvasClose?.(id, c.el);
  }

  /** Mirrors native pointer hover onto the canvas and its title-bar controls (works while Oko is backgrounded). */
  setHover(canvasId, control) {
    for (const [id, cached] of this.canvasNodes.entries()) {
      const isCanvas = id === canvasId;
      cached.section?.classList.toggle('is-hovered', isCanvas);
      const minBtn = cached.controlsEl?.querySelector('.oko-minimize');
      const closeBtn = cached.controlsEl?.querySelector('.oko-close');
      if (minBtn) minBtn.classList.toggle('is-hovered', isCanvas && control === 'minimize');
      if (closeBtn) closeBtn.classList.toggle('is-hovered', isCanvas && control === 'close');
    }
    if (!canvasId) {
      this.eyes.clearPointer();
    } else if (control === 'close') {
      this.eyes.setPointer(canvasId, 0.92, -0.25);
    } else if (control === 'minimize') {
      this.eyes.setPointer(canvasId, 0.72, -0.25);
    }
  }

  /** Brings one canvas to the front of the z-stack without disturbing any other canvas's position. */
  bringToFront(id) {
    const c = this.canvases.get(id);
    if (!c) return;
    c.zIndex = ++this.topZ;
    if (c.el) c.el.style.zIndex = String(c.zIndex);
  }

  /** Moves a single canvas independently to (x, y) in page points without touching other canvases. */
  moveCanvas(id, x, y) {
    const c = this.canvases.get(id);
    if (!c || !c.el) return;
    c.el.classList.add('is-dragging');
    const w = c.el.offsetWidth || (c.w + 2);
    const h = c.el.offsetHeight || (c.collapsed ? BAR + 2 : BAR + 2 + c.bodyH);
    const cx = Math.max(PAD, Math.min(x, Math.max(PAD, this.viewportWidth - w - PAD)));
    const cy = Math.max(PAD, Math.min(y, Math.max(PAD, this.viewportHeight - h - PAD)));
    c.userPos = { x: cx, y: cy };
    c.x = cx;
    c.y = cy;
    if (!c.zIndex || c.zIndex < this.topZ) {
      c.zIndex = ++this.topZ;
      c.el.style.zIndex = String(c.zIndex);
    }
    Object.assign(c.el.style, { left: `${cx}px`, top: `${cy}px` });
    this.drawCanvasInk({ quiet: true });
  }

  /** Resizes a single canvas interactively from native edge/corner dragging. */
  resizeCanvas(id, x, y, width, height) {
    const c = this.canvases.get(id);
    if (!c || !c.el) return;
    const maxW = Math.max(260, this.viewportWidth - 2 * PAD);
    const maxH = Math.max(120, this.viewportHeight - 2 * PAD);
    const outerW = Math.max(260, Math.min(width, maxW));
    const outerH = Math.max(120, Math.min(height, maxH));
    const innerW = Math.max(258, outerW - 2);
    const cx = Math.max(PAD, Math.min(x, Math.max(PAD, this.viewportWidth - outerW - PAD)));
    const cy = Math.max(PAD, Math.min(y, Math.max(PAD, this.viewportHeight - outerH - PAD)));

    if (c.collapsed) {
      c.collapsed = false;
      c.el.classList.remove('is-collapsed');
    }
    c.el.classList.add('is-resizing');
    c.w = innerW;
    c.userSize = { w: innerW, h: outerH };
    c.userPos = { x: cx, y: cy };
    c.x = cx;
    c.y = cy;
    c.renderW = outerW;
    c.renderH = outerH;
    if (!c.zIndex || c.zIndex < this.topZ) {
      c.zIndex = ++this.topZ;
      c.el.style.zIndex = String(c.zIndex);
    }
    Object.assign(c.el.style, {
      left: `${cx}px`,
      top: `${cy}px`,
      width: `${outerW}px`,
    });
    if (c.content) c.content.style.width = `${innerW}px`;
    if (c.draw) c.draw.setAttribute('width', innerW);
    if (c.body) c.body.style.height = `${Math.max(0, outerH - BAR - 2)}px`;
    // Live-reflow stacked parts (html/SVG, cards, images, diagrams) so content scales smoothly during drag.
    const MARGIN = 16;
    const PART_GAP = 10;
    const stackedW = Math.max(80, innerW - 2 * MARGIN);
    let bottom = 0;
    for (const p of c.parts) {
      if (p.drawing || !p.node) continue;
      const a = p.args || {};
      const placed = a.x !== undefined && a.y !== undefined;
      if (!placed && a.w === undefined && ['html', 'card', 'image', 'diagram'].includes(p.kind)) {
        p.node.style.width = `${stackedW}px`;
        if (p.kind === 'diagram') {
          const svgEl = p.node.querySelector('svg');
          if (svgEl) {
            const vb = svgEl.viewBox?.baseVal;
            const natural = vb && vb.width ? vb.width : stackedW;
            const renderedW = natural <= stackedW ? natural : Math.max(stackedW, Math.round(natural * 0.72));
            svgEl.style.width = `${renderedW}px`;
            if (vb && vb.width) svgEl.style.height = `${(renderedW * vb.height) / vb.width}px`;
          }
        }
      }
      if (!placed && p.kind !== 'circle' && p.kind !== 'text') {
        const nextTop = bottom === 0 ? MARGIN : bottom + PART_GAP;
        p.node.style.top = `${nextTop}px`;
        bottom = Math.max(bottom, nextTop + p.node.offsetHeight);
      } else if (p.rect) {
        bottom = Math.max(bottom, p.rect.y + p.rect.h);
      }
    }
    if (bottom > 0) {
      const liveBodyH = Math.max(bottom + MARGIN, 48);
      c.bodyH = liveBodyH;
      if (c.content) c.content.style.height = `${liveBodyH}px`;
      if (c.draw) c.draw.setAttribute('height', liveBodyH);
    }
    this.litOverlay.syncCanvas(c);
    this.drawCanvasInk({ quiet: true });
  }

  /** Finalizes an interactive edge/corner resize, re-rendering content & SVG overlays to fit. */
  finishResize(id) {
    const c = this.canvases.get(id);
    if (!c) return;
    if (c.el) c.el.classList.remove('is-resizing');
    this.bringToFront(id);
    this.eyes.onSettledInteraction(id);
    this.render({ beat: this.beat, animate: false });
    post({ type: 'interact', kind: 'resize', id });
  }

  /** Sets data-canvas-style on the stage root ('paper' or 'glass-paper'; removed for default glass). */
  setStyle(style) {
    if (style === 'paper' || style === 'glass-paper') this.root.dataset.canvasStyle = style;
    else delete this.root.dataset.canvasStyle;
  }

  /** Labels stay inside the panel Oko gave this page, which is the display's visible frame. */
  stageSize() {
    return { w: this.viewportWidth, h: this.viewportHeight };
  }

  reset() {
    super.reset();
    this.lit = null;
    this.follow?.answerEnded([]);
    if (this.dismissedIds) this.dismissedIds.clear();
    this.topZ = 1;
  }

  apply(raw, meta = {}) {
    const { name, canvasId } = targetCanvasId(raw);
    if (canvasId && this.dismissedIds.has(canvasId)) {
      if (name === 'canvas') {
        this.dismissedIds.delete(canvasId);
        // Remove any in-flight leaving section with the same id so two sections never coexist.
        for (const stale of this.canvasLayer.querySelectorAll(`section[data-id="${CSS.escape(canvasId)}"][data-leaving="1"]`)) {
          stale.remove();
        }
      } else {
        return { call: null, issues: [], skip: true };
      }
    }
    return super.apply(raw, meta);
  }

  render(options) {
    this.seq++;
    // What the spoken sentence brought stays lit through every redraw, whatever caused it.
    super.render({ ...options, lit: this.lit });
    for (const item of [...this.marks, ...this.drawings]) item.fresh = false;
    for (const c of this.canvases.values()) {
      c.fresh = false;
      for (const p of c.parts) p.fresh = false;
      if (!c.zIndex) {
        c.zIndex = ++this.topZ;
        if (c.el) c.el.style.zIndex = String(c.zIndex);
      }
    }
    const seq = this.seq;
    requestAnimationFrame(() => requestAnimationFrame(() => post({ type: 'painted', seq })));
  }

  /**
   * Lays out auto-column canvases within the available viewport height using water-filling
   * allocation (dynamically lowering the floor when 7+ canvases stack so none ever overflows),
   * while preserving each user-dragged canvas at its own independent (x, y).
   */
  placeCanvases() {
    const list = [...this.canvases.values()];
    if (!list.length) return;

    const availH = Number.isFinite(this.maxHeight)
      ? Math.min(this.maxHeight, Math.max(160, this.viewportHeight - 2 * PAD))
      : Math.max(160, this.viewportHeight - 2 * PAD);

    const column = list.filter((c) => !c.userPos && !c.modelPos);
    const detached = list.filter((c) => !!c.userPos || !!c.modelPos);

    if (column.length) {
      const totalGaps = Math.max(0, column.length - 1) * GAP;
      const budget = Math.max(BAR + 2, availH - totalGaps);
      const natural = new Map();
      for (const c of column) {
        const bodyH = c.bodyH || c.savedBodyH || 48;
        natural.set(c.id, c.collapsed ? BAR + 2 : BAR + 2 + bodyH);
      }
      const allocated = new Map();
      const totalNatural = column.reduce((sum, c) => sum + natural.get(c.id), 0);
      if (totalNatural <= budget) {
        for (const c of column) allocated.set(c.id, natural.get(c.id));
      } else {
        let remaining = budget;
        const expanded = [];
        for (const c of column) {
          if (c.collapsed) {
            allocated.set(c.id, BAR + 2);
            remaining -= BAR + 2;
          } else {
            expanded.push(c);
          }
        }
        expanded.sort((a, b) => natural.get(a.id) - natural.get(b.id));
        for (let i = 0; i < expanded.length; i++) {
          const c = expanded[i];
          const left = expanded.length - i;
          const fairShare = Math.floor(Math.max(BAR + 2, remaining) / left);
          // Only enforce MIN_BODY when remaining budget can actually fit all remaining canvases.
          const minAllowed = fairShare >= BAR + 2 + MIN_BODY ? BAR + 2 + MIN_BODY : Math.max(BAR + 2, fairShare);
          const share = Math.max(minAllowed, fairShare);
          const h = Math.min(natural.get(c.id), share);
          allocated.set(c.id, h);
          remaining -= h;
        }
      }

      let y = PAD;
      for (const c of column) {
        const w = c.w + 2;
        const h = allocated.get(c.id) ?? (BAR + 2);
        const defaultX = this.columnX !== null ? this.columnX : (this.viewportWidth - w - PAD);
        const x = Math.max(PAD, Math.min(defaultX, Math.max(PAD, this.viewportWidth - w - PAD)));
        c.x = x;
        c.y = y;
        c.renderW = w;
        c.renderH = h;
        Object.assign(c.el.style, { left: `${c.x}px`, top: `${c.y}px` });
        c.body.style.height = c.collapsed ? '0px' : `${Math.max(0, h - BAR - 2)}px`;
        this.attachScrollListener(c);
        this.follow.grown(c);
        y += h + GAP;
      }
    }

    for (const c of detached) {
      const innerW = c.userSize ? c.userSize.w : c.w;
      const titleStr = c.title || c.id || '';
      const pillW = Math.min(240, Math.max(140, Math.round(titleStr.length * 7.6 + 76)));
      const w = c.collapsed ? Math.min(innerW + 2, pillW) : (innerW + 2);
      const bodyH = c.bodyH || c.savedBodyH || 48;
      const targetH = c.userSize ? c.userSize.h : (BAR + 2 + bodyH);
      const h = c.collapsed ? BAR + 2 : Math.min(targetH, availH);
      const defaultX = this.columnX !== null ? this.columnX : (this.viewportWidth - w - PAD);
      const rawX = c.userPos
        ? c.userPos.x
        : (c.modelPos?.x !== undefined ? (c.modelPos.x / 1000) * this.viewportWidth : defaultX);
      const rawY = c.userPos
        ? c.userPos.y
        : (c.modelPos?.y !== undefined ? (c.modelPos.y / 1000) * this.viewportHeight : PAD);
      // Clamp rendered position inside viewport without mutating c.userPos so collapsing restores anchor.
      const x = Math.max(PAD, Math.min(rawX, Math.max(PAD, this.viewportWidth - w - PAD)));
      const y = Math.max(PAD, Math.min(rawY, Math.max(PAD, this.viewportHeight - h - PAD)));
      c.x = x;
      c.y = y;
      c.renderW = w;
      c.renderH = h;
      Object.assign(c.el.style, { left: `${c.x}px`, top: `${c.y}px`, width: `${w}px` });
      c.body.style.height = c.collapsed ? '0px' : `${Math.max(0, h - BAR - 2)}px`;
      this.attachScrollListener(c);
      this.follow.grown(c);
    }
  }

  attachScrollListener(c) {
    // A body grows into its height after its parts are measured; marks wait for their target to be in view.
    if (!c.body._okoInkObserver && typeof ResizeObserver === 'function') {
      c.body._okoInkObserver = new ResizeObserver(() => this.drawCanvasInk({ quiet: true }));
      c.body._okoInkObserver.observe(c.body);
    }
    c.body.onscroll = () => {
      this.drawCanvasInk({ quiet: true });
      this.report();
      if (!this.follow.scrolled(c)) return; // Oko's own follow, not the person's touch
      const now = performance.now();
      if (now - this.lastScrollNotify > 250) {
        this.lastScrollNotify = now;
        post({ type: 'interact', kind: 'scroll', id: c.id });
      }
    };
    if (!c.el._okoResizeCursorWired) {
      c.el._okoResizeCursorWired = true;
      for (const side of ['l', 'r', 't', 'b', 'tl', 'bl', 'br']) {
        const strip = document.createElement('div');
        strip.className = `oko-resize-edge oko-resize-edge--${side}`;
        c.el.append(strip);
      }
      const EDGE = 8;
      const CORNER = 14;
      const updateCursor = (e) => {
        const rect = c.el.getBoundingClientRect();
        const x = e.clientX - rect.left;
        const y = e.clientY - rect.top;
        const controls = c.el.querySelector('.oko-canvas-controls');
        if (controls) {
          const cr = controls.getBoundingClientRect();
          if (e.clientX >= cr.left - 4 && e.clientX <= cr.right + 4 && e.clientY >= cr.top - 4 && e.clientY <= cr.bottom + 4) {
            delete c.el.dataset.resizeCursor;
            return;
          }
        }
        let left = x <= EDGE;
        let right = (rect.width - x) <= EDGE;
        let top = y <= EDGE;
        let bottom = (rect.height - y) <= EDGE;
        const count = (left ? 1 : 0) + (right ? 1 : 0) + (top ? 1 : 0) + (bottom ? 1 : 0);
        if (count === 1) {
          if (left || right) {
            if (y <= CORNER) top = true;
            else if ((rect.height - y) <= CORNER) bottom = true;
          } else {
            if (x <= CORNER) left = true;
            else if ((rect.width - x) <= CORNER) right = true;
          }
        }
        const horiz = left || right;
        const vert = top || bottom;
        if (horiz && vert) {
          c.el.dataset.resizeCursor = ((left && top) || (right && bottom)) ? 'nwse' : 'nesw';
        } else if (horiz) {
          c.el.dataset.resizeCursor = 'ew';
        } else if (vert) {
          c.el.dataset.resizeCursor = 'ns';
        } else {
          delete c.el.dataset.resizeCursor;
        }
      };
      c.el.addEventListener('mousemove', updateCursor, { passive: true });
      c.el.addEventListener('mouseleave', () => { delete c.el.dataset.resizeCursor; }, { passive: true });
    }
  }

  /**
   * Oko started a new answer (okoCanvas.answerStarted, sent after everything the last answer brought).
   * Its sentences count from 0 again, so the page's beat starts over and the new answer's marks age
   * from its own sentences, not the last answer's. The last answer's marks go, as Oko's pen clears its
   * marks at each new turn; parts, and lines or dots on parts, stay. Scroll-following starts afresh.
   *
   *   answer 1 reached beat 6; answer 2 rings a part at beat 0
   *     kept counting:  age 6 − 0 → faded out, the ring never shows
   *     starting over:  age 0 → drawn at full strength
   */
  startAnswer() {
    this.beat = undefined;
    this.clearMarks();
    this.inkDrawings = (this.inkDrawings || []).filter((d) => this.drawings.includes(d)); // as the next render() would
    this.follow.answerStarted(this.canvases.values());
    this.drawCanvasInk({ quiet: true });
  }

  /** The voice or the answer ended (turnCompleted, interrupt). A statement a silent answer's reading
   *  clock releases later still belongs to it (follow.answerContinued). */
  endAnswer() {
    this.follow.answerEnded(this.canvases.values());
  }

  /** A press on a part is the person's act, like a scroll: following leaves that canvas alone. */
  partAction(canvasId, action) {
    const c = this.canvases.get(canvasId);
    if (c && action.pressed) this.follow.touched(c);
    super.partAction(canvasId, action);
  }

  /** Lights what the spoken sentence brought, then brings it on show in any canvas that scrolls. */
  light(lit) {
    super.light(lit);
    if (Number.isInteger(lit) && this.follow) this.followLit();
  }

  /** Hands follow.js where each canvas's lit rows sit, in body content points; it decides whether to scroll. */
  followLit() {
    for (const c of this.canvases.values()) {
      if (!c.body || !c.content || c.collapsed) continue;
      const lit = [...c.content.querySelectorAll('.oko-part.oko-lit')];
      for (const part of c.content.querySelectorAll('.oko-part.oko-html')) lit.push(...(part.shadowRoot?.querySelectorAll('[data-oko-lit]') ?? []));
      const rects = lit.map((e) => e.getBoundingClientRect()).filter((r) => r.height > 0);
      if (!rects.length) continue;
      const origin = c.body.getBoundingClientRect().top - c.body.scrollTop;
      this.follow.bringIntoView(c, Math.min(...rects.map((r) => r.top)) - origin, Math.max(...rects.map((r) => r.bottom)) - origin);
    }
  }

  // Who draws a mark:
  //
  //   ring(at: "gold.price:Dec")            every end names a canvas part  ──► drawn here, moves with the canvas
  //   highlight(from: "c.p:Oct", to: …)     ”
  //   dot(at: …), arrow between two parts   ”
  //   ring(x, y, w, h), point_cursor(…)     on the screen                  ──► Oko's pen, never sent to this page
  //   arrow(from: "c.part", to: [x, y])     one end on the screen          ──► drawn here to where setScreen puts
  //                                                                            the point;
  //                                                                            with no screen picture, or a point on
  //                                                                            another display, reported, not drawn
  //
  // A target that is collapsed away or scrolled out of its canvas is skipped until it is back in view.
  // Rings, highlights and screen arrows last until the next answer starts (startAnswer).
  drawInk() {
    this.drawCanvasInk();
    this.report();
  }

  /** Redraws the ink that points into canvases. `quiet` leaves the issue list as it was, for redraws no statement caused. */
  drawCanvasInk({ quiet = false } = {}) {
    const marks = this.marks, drawings = this.inkDrawings || [], issues = this.layoutIssues.length;
    this.marks = marks.filter((m) => this.pointsIntoCanvas(m));
    this.inkDrawings = drawings.filter((d) => this.pointsIntoCanvas(d));
    try {
      super.drawInk();
    } finally {
      this.marks = marks;
      this.inkDrawings = drawings;
    }
    if (quiet) this.layoutIssues.length = issues;
  }

  /** An end of a line or arrow, in page points. A screen point lands where `this.screen` puts it. */
  stageEnd(end, on) {
    if (!Array.isArray(end) || on) return super.stageEnd(end, on);
    const p = this.screenPoint(end);
    return p ? { point: p, canvas: null } : null;
  }

  /** A screen point [x, y] (0–1000 of the screen the model saw) on this page, or null when it isn't on it. */
  screenPoint([x, y]) {
    const s = this.screen;
    if (!s || !Number.isFinite(x) || !Number.isFinite(y)) return null;
    const px = s.x + (x / 1000) * s.w, py = s.y + (y / 1000) * s.h;
    return px >= 0 && py >= 0 && px <= this.viewportWidth && py <= this.viewportHeight ? [px, py] : null;
  }

  /** Whether every end of a mark or drawing names something this page can show right now. */
  pointsIntoCanvas(item) {
    const a = item.args, kind = item.kind || item.name;
    let names;
    if (kind === 'ring' || kind === 'highlight') names = a.at ? [a.at] : a.from && a.to ? [a.from, a.to] : a.on ? [] : null;
    else if (kind === 'dot') names = a.at ? [a.at] : null;
    else if (kind === 'line' || kind === 'arrow') names = this.lineEnds(item);
    else names = null; // screen text and the pointer belong to Oko's pen
    if (!names) return false;
    if (!names.length) return this.inView(this.canvases.get(a.on), null);
    return names.every((name) => {
      const r = this.resolveInCanvas(name);
      return !r || this.inView(r.canvas, r.rect); // an unresolved name goes through, so the renderer reports it
    });
  }

  /**
   * The named ends of a line or arrow this page draws, or null when it isn't this page's to draw.
   * One end may be a screen point when it is on this page; a line with no named end is Oko's pen's.
   *   arrow(from: "plan.steps", to: "plan.chart")   → ["plan.steps", "plan.chart"]
   *   arrow(from: "plan.steps", to: [472, 332])     → ["plan.steps"]   (the point is on this page)
   *   arrow(from: "plan.steps", to: [472, 332])     → null + an issue  (no screen rect, or it's off the page)
   */
  lineEnds(item) {
    const a = item.args;
    if (a.points) return null;
    const ends = [a.from, a.to];
    const names = ends.filter((e) => typeof e === 'string');
    if (!names.length) return null;
    const points = ends.filter((e) => typeof e !== 'string');
    if (points.every((p) => Array.isArray(p) && this.screenPoint(p))) return names;
    const message = this.screen
      ? `${item.kind || item.name}(): its screen end is off the screen the canvases are on; not drawn`
      : `${item.kind || item.name}(): no screen picture to place its screen end on; not drawn`;
    if (!this.layoutIssues.some((i) => i.index === item.index && i.message === message)) this.layoutIssues.push({ index: item.index, message });
    return null;
  }

  /** Whether a rect inside a canvas (or the canvas itself) is on show: not collapsed, not scrolled out of the body. */
  inView(c, r) {
    if (!c || c.collapsed || !c.el?.isConnected || c.el.dataset.leaving === '1') return false;
    if (!r) return true;
    const mid = r.y + r.h / 2 - (c.body.scrollTop || 0);
    return mid >= 0 && mid <= c.body.clientHeight;
  }

  drawActions() {}

  /**
   * Reports untransformed layout geometry sorted bottom-to-top by zIndex so NSVisualEffectView
   * backdrops match the exact resting canvas bounds even during .oko-enter scale/translate animations.
   */
  report() {
    const ordered = [...this.canvases.values()]
      .filter((c) => c.el?.isConnected && c.el.dataset.leaving !== '1')
      .sort((a, b) => (a.zIndex || 0) - (b.zIndex || 0));

    const canvases = ordered.map((c) => {
      const w = Number.isFinite(c.renderW) ? c.renderW : (c.el.offsetWidth || (c.w + 2));
      const h = Number.isFinite(c.renderH) ? c.renderH : (c.el.offsetHeight || (c.collapsed ? BAR + 2 : BAR + 2 + (c.bodyH || 48)));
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
      return { id: c.id, title: c.title || c.id, collapsed: !!c.collapsed, ...rect({ x: c.x ?? c.el.offsetLeft, y: c.y ?? c.el.offsetTop, w, h }), parts, ids };
    });
    const width = Math.max(this.viewportWidth, ...canvases.map((c) => c.x + c.w + PAD));
    const height = Math.max(this.viewportHeight, ...canvases.map((c) => c.y + c.h + PAD));
    const issues = [...this.issues, ...this.layoutIssues].map((i) => ({ index: i.index == null ? null : String(i.index), message: i.message }));
    post({
      type: 'layout',
      seq: this.seq,
      width: tenth(width),
      height: tenth(height),
      viewportWidth: tenth(this.viewportWidth),
      viewportHeight: tenth(this.viewportHeight),
      canvases,
      issues,
    });
  }

  /** A name's rect in page points: a part, a chart row, a line of a card, an html #id or a diagram node. */
  resolve(name) {
    const r = this.resolveInCanvas(name);
    return r ? rect(this.toStage(r.canvas, r.rect)) : null;
  }
}

let stage = null;

/** A screen rect from Oko ({ x, y, w, h } in page points), or null when it is missing or empty. */
const screenRect = (r) => (r && [r.x, r.y, r.w, r.h].every(Number.isFinite) && r.w > 0 && r.h > 0 ? { x: r.x, y: r.y, w: r.w, h: r.h } : null);

globalThis.okoCanvas = {
  /** Draws into the page body; resolves once fonts, Markdown and math are in. */
  async start({
    spec,
    format = 'canvas',
    theme = 'light',
    style = 'glass',
    maxHeight = Infinity,
    viewportWidth = 1280,
    viewportHeight = 800,
    columnX = null,
    screen = null,
    settle = 'measure',
  }) {
    document.addEventListener('securitypolicyviolation', (e) => post({ type: 'blocked', uri: e.blockedURI, directive: e.effectiveDirective }), true);
    stage = new NativeStage(document.body, { spec, format });
    stage.setTheme(theme);
    stage.setStyle(style);
    stage.maxHeight = maxHeight;
    stage.viewportWidth = viewportWidth;
    stage.viewportHeight = viewportHeight;
    stage.columnX = columnX;
    stage.screen = screenRect(screen);
    stage.settle = settle;
    const [, libraries] = await Promise.all([fontsReady(), ready()]);
    post({ type: 'ready', ...libraries });
    return libraries;
  },

  setStyle(style) {
    stage?.setStyle(style);
  },

  /** Updates Light/Dark theme live when macOS Appearance switches while canvases are open. */
  setTheme(theme) {
    if (!stage || stage.theme === theme) return;
    stage.setTheme(theme);
    stage.render({ beat: stage.beat, animate: false });
  },

  setViewport({ width, height, columnX = null }) {
    if (!stage) return;
    if (Number.isFinite(width) && width > 0) stage.viewportWidth = width;
    if (Number.isFinite(height) && height > 0) {
      stage.viewportHeight = height;
      stage.maxHeight = Math.max(160, height - 2 * PAD);
    }
    if (columnX !== undefined) stage.columnX = columnX;
    stage.placeCanvases();
    stage.report();
  },

  /** A new answer began: its sentences count from 0 again, and the last answer's marks come off. */
  answerStarted() {
    stage?.startAnswer();
  },

  /** Where the screen the model saw lies on this page ({ x, y, w, h } in page points), or null. */
  setScreen(rect) {
    if (!stage) return;
    stage.screen = screenRect(rect);
    stage.drawCanvasInk({ quiet: true });
  },

  moveCanvas(id, x, y) {
    stage?.moveCanvas(id, x, y);
  },

  finishMove(id) {
    if (!stage) return;
    if (id) {
      const c = stage.canvases.get(id);
      if (c?.el) c.el.classList.remove('is-dragging');
      stage.bringToFront(id);
      stage.eyes.onSettledInteraction(id);
    }
    stage.report();
  },

  resizeCanvas(id, x, y, width, height) {
    stage?.resizeCanvas(id, x, y, width, height);
  },

  finishResize(id) {
    stage?.finishResize(id);
  },

  bringToFront(id) {
    if (!stage) return;
    stage.bringToFront(id);
    stage.report();
  },

  toggleCollapse(id) {
    stage?.toggleCollapse(id);
  },

  closeCanvas(id) {
    stage?.closeCanvas(id);
  },

  setHover(canvasId, control) {
    stage?.setHover(canvasId ?? null, control ?? null);
  },

  setPointer(canvasId, nx, ny) {
    if (!stage) return;
    if (!canvasId) stage.eyes.clearPointer();
    else stage.eyes.setPointer(canvasId, nx, ny);
  },

  turnCompleted() {
    stage?.eyes.onTurnCompleted();
    stage?.endAnswer();
  },

  interrupt() {
    stage?.eyes.onInterrupted();
    stage?.endAnswer();
  },

  inspectEyes(id) {
    return stage?.eyes.inspect(id) ?? null;
  },

  advanceEyes(seconds) {
    stage?.eyes.advance(seconds);
  },

  /** One statement; returns its issues and how long it took to apply and render. */
  apply(raw, { index, beat } = {}) {
    const t0 = performance.now();
    stage.follow.answerContinued();
    const result = stage.apply(raw, { index, beat, fresh: true });
    // A statement can land after the voice has moved on; the page never steps back a beat.
    stage.render({ beat: Math.max(beat ?? 0, stage.beat ?? 0) });
    // A statement that parsed but could not be placed (a name that doesn't resolve, an end this page can't reach) counts too.
    const unplaced = index == null ? [] : stage.layoutIssues.filter((i) => i.index === index);
    return { seq: stage.seq, ms: performance.now() - t0, issues: [...result.issues, ...unplaced].map((i) => i.message) };
  },

  /** The voice reached sentence `beat`: older marks dim, as Oko's own pen marks do. */
  setBeat(beat) {
    if (!stage || !Number.isFinite(beat) || beat <= (stage.beat ?? -1)) return;
    stage.beat = beat;
    stage.drawCanvasInk({ quiet: true });
  },

  /**
   * The sentence being spoken changed. What sentence `beat` brought is lit; null means no sentence
   * is being spoken, so everything rests and this answer's parts forget their sentence numbers
   * (the next answer counts from 0 again).
   */
  setSpokenBeat(beat) {
    if (!stage) return;
    stage.lit = Number.isInteger(beat) ? beat : null;
    if (stage.lit === null) stage.endLighting();
    else stage.light(stage.lit);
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
