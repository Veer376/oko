// Per-canvas lighting overlay: draws the breathing outline for what the spoken sentence brought
// (.oko-part.oko-lit and Shadow DOM [data-oko-lit]) in an unclipped layer mounted on section.oko-canvas,
// above .oko-body. Escapes .oko-html's overflow-x: auto and any inner overflow: hidden container,
// clamps to safe outer bounds so full-bleed elements never truncate, trims pads and swell between
// adjacent lit items so outlines never collide even at peak breath, and clips vertically to .oko-body
// on scroll.

const SAFE_EDGE = 5;          // 2px max breath swell + 2px stroke + 1px clearance inside .oko-lit-layer
const BASE_SEAM = 5;          // 2px stroke + 2px stroke + 1px crisp dark separation between adjacent boxes
const FADE_CLEANUP_MS = 780;  // 300ms linger + 400ms fade + 80ms margin
const TRACK_MAX_MS = 700;     // cap for rAF tracking during arrival/layout animations
const TIGHT_SELECTOR = 'card,stat,note,step,.card,.box,.pill';

const isSvgInner = (el) => typeof SVGElement !== 'undefined' && el instanceof SVGElement && el.localName !== 'svg';

/** Bounding rect of an element, falling back to the union of cells for table rows if needed. */
function targetClientRect(el) {
  const r = el.getBoundingClientRect();
  if (r.width > 0.5 && r.height > 0.5) return r;
  if (el.localName === 'tr') {
    const cells = [...el.querySelectorAll(':scope > td, :scope > th')]
      .map((c) => c.getBoundingClientRect())
      .filter((b) => b.width > 0.5 && b.height > 0.5);
    if (cells.length) {
      const left = Math.min(...cells.map((b) => b.left));
      const top = Math.min(...cells.map((b) => b.top));
      const right = Math.max(...cells.map((b) => b.right));
      const bottom = Math.max(...cells.map((b) => b.bottom));
      return { left, top, right, bottom, width: right - left, height: bottom - top };
    }
  }
  return r;
}

/**
 * Walks ancestors from `el` up to (not including) `stopAt`, crossing Shadow DOM boundaries,
 * and returns the tightest horizontal clip range [minLeft, maxRight] imposed by any ancestor
 * that actually scrolls horizontally (scrollWidth > clientWidth + 1).
 */
function horizontalScrollClip(el, stopAt) {
  let clipL = -Infinity;
  let clipR = Infinity;
  let cur = el.parentNode;
  while (cur && cur !== stopAt) {
    if (cur.nodeType === 11) { // ShadowRoot
      cur = cur.host;
      continue;
    }
    if (cur.nodeType === 1 && cur !== stopAt) {
      if (cur.scrollWidth > cur.clientWidth + 1) {
        const ox = getComputedStyle(cur).overflowX;
        if (ox === 'auto' || ox === 'scroll' || ox === 'hidden' || ox === 'clip') {
          const r = cur.getBoundingClientRect();
          if (r.width > 0) {
            clipL = Math.max(clipL, r.left);
            clipR = Math.min(clipR, r.right);
          }
        }
      }
    }
    cur = cur.parentNode;
  }
  return { clipL, clipR };
}

/** Outward gap between the target element and its overlay box (before breathing swell). */
function defaultPadFor(el) {
  if (el.classList?.contains('oko-part')) return 2;
  if (el.matches?.(TIGHT_SELECTOR)) return 2;
  return 3;
}

/** Concentric border-radius matching the target element's own corner radius. */
function radiusFor(el, pad) {
  const raw = parseFloat(getComputedStyle(el).borderTopLeftRadius) || 0;
  if (raw >= 100) return '999px';
  if (raw > 0) return `${Math.min(Math.round(raw + pad), 24)}px`;
  if (el.classList?.contains('oko-part')) return '10px';
  return '8px';
}

/** Trims facing pads and breathing swell on two adjacent boxes so their strokes never touch. */
function trimSeam(first, firstKey, second, secondKey, gap) {
  const avail = gap - BASE_SEAM;
  if (avail < 0) {
    // Ultra-tight gap (< 5px): stop breathing swell and pull facing edges slightly inward so
    // the two 2px outlines still keep a crisp 1px dark seam instead of fusing into one band.
    first.swell = 0;
    second.swell = 0;
    const pull = Math.ceil(-avail / 2);
    first[firstKey] = Math.min(first[firstKey], -pull);
    second[secondKey] = Math.min(second[secondKey], -(-avail - pull));
    return;
  }
  const totalPad = first[firstKey] + second[secondKey];
  const maxPad = Math.max(0, avail - (first.swell + second.swell));
  if (totalPad > maxPad) {
    const wantSwell = avail >= 4 ? 2 : avail >= 2 ? 1 : 0;
    first.swell = Math.min(first.swell, wantSwell);
    second.swell = Math.min(second.swell, wantSwell);
    const padBudget = Math.max(0, avail - first.swell - second.swell);
    const half = Math.floor(padBudget / 2);
    first[firstKey] = Math.min(first[firstKey], half);
    second[secondKey] = Math.min(second[secondKey], padBudget - first[firstKey]);
  }
}

export class LitOverlay {
  constructor(stageRoot) {
    this.stageRoot = stageRoot;
    this.canvases = new Map(); // canvasId -> state
  }

  /** Returns (or lazily mounts) the overlay state for a canvas. */
  ensure(c) {
    if (!c?.el || !c?.body) return null;
    let state = this.canvases.get(c.id);
    if (state && state.section === c.el && state.layer.isConnected) {
      state.canvas = c;
      return state;
    }
    if (state) this.disposeState(state);

    const layer = document.createElement('div');
    layer.className = 'oko-lit-layer';
    layer.setAttribute('aria-hidden', 'true');
    c.el.append(layer);

    state = {
      id: c.id,
      canvas: c,
      section: c.el,
      body: c.body,
      layer,
      boxes: new Map(), // Element -> { node, unlit, timer }
      shadowHooks: new WeakSet(),
      ro: null,
      raf: 0,
      trackRaf: 0,
      trackUntil: 0,
      lastSig: '',
      stableFrames: 0,
    };

    const schedule = () => this.scheduleSync(state);
    if (typeof ResizeObserver === 'function') {
      state.ro = new ResizeObserver(schedule);
      state.ro.observe(c.body);
      if (c.content) state.ro.observe(c.content);
    }
    // Capture-phase scroll catches both c.body and any inner scrollable box in light DOM.
    state.onScroll = () => this.measureState(state);
    c.body.addEventListener('scroll', state.onScroll, { capture: true, passive: true });

    this.canvases.set(c.id, state);
    return state;
  }

  /** Attaches capture-phase scroll/transition listeners to an HTML part's shadow root once. */
  hookShadow(state, shadow) {
    if (!shadow || state.shadowHooks.has(shadow)) return;
    state.shadowHooks.add(shadow);
    shadow.addEventListener('scroll', () => this.measureState(state), { capture: true, passive: true });
    shadow.addEventListener('transitionstart', () => this.trackMotion(state), { passive: true });
    shadow.addEventListener('transitionend', () => this.scheduleSync(state), { passive: true });
  }

  /** Reconciles lit targets in a canvas and updates all overlay box positions. */
  syncCanvas(c, { track = false } = {}) {
    const state = this.ensure(c);
    if (!state) return;

    const active = new Set();
    if (!c.collapsed && c.body?.isConnected) {
      for (const part of c.body.querySelectorAll('.oko-part')) {
        if (part.classList.contains('oko-lit')) active.add(part);
        if (part.shadowRoot) {
          this.hookShadow(state, part.shadowRoot);
          for (const el of part.shadowRoot.querySelectorAll('[data-oko-lit]')) {
            if (!isSvgInner(el)) active.add(el);
          }
        }
      }
    }

    let added = false;
    for (const target of active) {
      let entry = state.boxes.get(target);
      if (!entry) {
        const node = document.createElement('div');
        node.className = 'oko-lit-box';
        state.layer.append(node);
        entry = { node, unlit: false, timer: 0 };
        state.boxes.set(target, entry);
        added = true;
      } else if (entry.unlit) {
        entry.unlit = false;
        clearTimeout(entry.timer);
        entry.timer = 0;
        entry.node.classList.remove('is-unlit');
      }
    }

    for (const [target, entry] of [...state.boxes.entries()]) {
      if (active.has(target)) continue;
      if (!target.isConnected || c.collapsed) {
        clearTimeout(entry.timer);
        entry.node.remove();
        state.boxes.delete(target);
        continue;
      }
      if (!entry.unlit) {
        entry.unlit = true;
        entry.node.classList.add('is-unlit');
        const remove = () => {
          clearTimeout(entry.timer);
          entry.node.remove();
          if (state.boxes.get(target) === entry) state.boxes.delete(target);
        };
        entry.node.addEventListener('transitionend', (e) => {
          if (e.propertyName === 'opacity' && entry.unlit) remove();
        }, { once: true });
        entry.timer = setTimeout(remove, FADE_CLEANUP_MS);
      }
    }

    this.measureState(state);
    if (added || track) this.trackMotion(state);
  }

  /** Syncs all canvases in the stage. */
  syncAll(canvases, options) {
    const live = new Set();
    for (const c of canvases) {
      live.add(c.id);
      this.syncCanvas(c, options);
    }
    for (const id of [...this.canvases.keys()]) {
      if (!live.has(id)) this.unmount(id);
    }
  }

  /** Schedules a single rAF measurement pass for a canvas. */
  scheduleSync(state) {
    if (state.raf || !state.layer.isConnected) return;
    state.raf = requestAnimationFrame(() => {
      state.raf = 0;
      this.measureState(state);
    });
  }

  /** Tracks layout motion (e.g. .oko-enter or CSS transitions) until rects hold still for 3 frames. */
  trackMotion(state) {
    if (!state.boxes.size) return;
    state.trackUntil = Math.max(state.trackUntil, performance.now() + TRACK_MAX_MS);
    state.stableFrames = 0;
    if (state.trackRaf) return;
    const step = () => {
      state.trackRaf = 0;
      if (!state.layer.isConnected || !state.boxes.size) return;
      const sig = this.measureState(state);
      if (sig === state.lastSig) state.stableFrames++;
      else state.stableFrames = 0;
      state.lastSig = sig;
      if (state.stableFrames < 3 && performance.now() < state.trackUntil) {
        state.trackRaf = requestAnimationFrame(step);
      }
    };
    state.trackRaf = requestAnimationFrame(step);
  }

  /** Computes and applies clamped, collision-free overlay geometry for every box in `state`. */
  measureState(state) {
    const { canvas: c, body, layer, boxes } = state;
    if (!layer.isConnected || !body.isConnected) return '';
    if (c.collapsed || !boxes.size) {
      layer.style.display = 'none';
      return '';
    }

    layer.style.display = '';
    layer.classList.toggle('is-scrolled', body.scrollTop > 1);

    const scale = this.stageRoot.classList.contains('oko-native')
      ? 1
      : (this.stageRoot.getBoundingClientRect().width / 1280 || 1);

    const secRect = state.section.getBoundingClientRect();
    const bodyRect = body.getBoundingClientRect();
    const layerTop = (bodyRect.top - secRect.top) / scale;
    const layerH = bodyRect.height / scale;
    const layerW = bodyRect.width / scale;

    if (layerW <= 0 || layerH <= 0) {
      layer.style.display = 'none';
      return '';
    }

    layer.style.top = `${layerTop}px`;
    layer.style.height = `${layerH}px`;

    // 1. Measure every target relative to the overlay layer.
    const items = [];
    for (const [target, entry] of boxes.entries()) {
      if (!target.isConnected) {
        entry.node.style.visibility = 'hidden';
        continue;
      }
      const r = targetClientRect(target);
      if (r.width < 0.5 && r.height < 0.5) {
        entry.node.style.visibility = 'hidden';
        continue;
      }

      // Intersect horizontally with any horizontally-scrolling inner container.
      const { clipL, clipR } = horizontalScrollClip(target, body);
      const visLeft = Math.max(r.left, clipL);
      const visRight = Math.min(r.right, clipR);
      if (visRight - visLeft < 1) {
        entry.node.style.visibility = 'hidden';
        continue;
      }

      const l = (visLeft - bodyRect.left) / scale;
      const t = (r.top - bodyRect.top) / scale;
      const ri = (visRight - bodyRect.left) / scale;
      const b = (r.bottom - bodyRect.top) / scale;

      // Completely scrolled outside the vertical viewport.
      if (b <= -SAFE_EDGE || t >= layerH + SAFE_EDGE) {
        entry.node.style.visibility = 'hidden';
        continue;
      }

      const pad = defaultPadFor(target);
      items.push({
        target,
        entry,
        l, t, r: ri, b,
        padL: pad, padT: pad, padR: pad, padB: pad,
        basePad: pad,
        swell: 2,
      });
    }

    // 2. Prevent adjacent lit boxes from colliding even at peak breath.
    for (let i = 0; i < items.length; i++) {
      for (let j = i + 1; j < items.length; j++) {
        const a = items[i], b = items[j];
        // Skip ancestor-descendant pairs (nested elements intentionally wrap one another).
        if (a.target.contains?.(b.target) || b.target.contains?.(a.target)) continue;

        const horizOverlap = Math.min(a.r, b.r) - Math.max(a.l, b.l);
        const vertOverlap = Math.min(a.b, b.b) - Math.max(a.t, b.t);

        if (horizOverlap > 2) {
          const [upper, lower] = a.b <= b.t + 1 ? [a, b] : b.b <= a.t + 1 ? [b, a] : [null, null];
          if (upper && lower) trimSeam(upper, 'padB', lower, 'padT', Math.max(0, lower.t - upper.b));
        }

        if (vertOverlap > 2) {
          const [left, right] = a.r <= b.l + 1 ? [a, b] : b.r <= a.l + 1 ? [b, a] : [null, null];
          if (left && right) trimSeam(left, 'padR', right, 'padL', Math.max(0, right.l - left.r));
        }
      }
    }

    // 3. Apply safe-edge clamping and write styles.
    let sig = '';
    for (const item of items) {
      let left = item.l - item.padL;
      let right = item.r + item.padR;
      left = Math.max(SAFE_EDGE, left);
      right = Math.min(layerW - SAFE_EDGE, right);
      if (right < left + 2) {
        const mid = Math.max(SAFE_EDGE + 1, Math.min(layerW - SAFE_EDGE - 1, (item.l + item.r) / 2));
        left = mid - 1;
        right = mid + 1;
      }

      // Vertical: clamp to SAFE_EDGE only when the element itself is inside the viewport edge.
      // When the element is scrolling past top/bottom, let it slide cleanly under the clip edge.
      let top = item.t - item.padT;
      if (item.t >= 0) top = Math.max(SAFE_EDGE, top);
      let bottom = item.b + item.padB;
      if (item.b <= layerH) bottom = Math.min(layerH - SAFE_EDGE, bottom);
      if (bottom < top + 2) bottom = top + 2;

      const w = right - left;
      const h = bottom - top;
      const node = item.entry.node;
      node.style.visibility = '';
      node.style.left = `${left.toFixed(1)}px`;
      node.style.top = `${top.toFixed(1)}px`;
      node.style.width = `${w.toFixed(1)}px`;
      node.style.height = `${h.toFixed(1)}px`;
      node.style.setProperty('--lit-radius', radiusFor(item.target, item.basePad));
      node.style.setProperty('--lit-swell', `${item.swell}px`);
      sig += `${Math.round(left)},${Math.round(top)},${Math.round(w)},${Math.round(h)}|`;
    }
    return sig;
  }

  disposeState(state) {
    if (state.raf) cancelAnimationFrame(state.raf);
    if (state.trackRaf) cancelAnimationFrame(state.trackRaf);
    if (state.ro) state.ro.disconnect();
    if (state.body && state.onScroll) {
      state.body.removeEventListener('scroll', state.onScroll, { capture: true });
    }
    for (const entry of state.boxes.values()) clearTimeout(entry.timer);
    state.boxes.clear();
    state.layer.remove();
  }

  unmount(canvasId) {
    const state = this.canvases.get(canvasId);
    if (!state) return;
    this.disposeState(state);
    this.canvases.delete(canvasId);
  }

  clear() {
    for (const state of this.canvases.values()) this.disposeState(state);
    this.canvases.clear();
  }
}
