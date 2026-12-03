// Drives Oko's real eye rig (Design/eyes/engine.js) inside each canvas title bar, sharing one
// fixed-timestep animation loop across all open canvases. Each canvas gets its own Eyes instance
// seeded by its id so sibling canvases blink and emote independently across their full lifecycle:
//
//   arrive       -> wake (flutters open, pops wide, glances around)
//   stream/draw  -> working (write for text/html/cards, point for diagrams/charts/drawings)
//   image load   -> loading (orbiting dots) -> found (pop) or failing (wince + red)
//   speaking     -> speaking (syllable-driven stretch while this canvas's beat is lit)
//   turn done    -> done (crouch, jump, happy smiling arches)
//   interrupted  -> interrupted (two upright pause bars, slow blink back to idle)
//   collapsed    -> sleep (dim closed lines) / expanded -> wake
//   link confirm -> access (amber) -> approved (happy nods) or denied (lowered shake)
//   pointer      -> 3D gaze tracking across the canvas; long idle -> drowsy (wakes on hover)
import { Eyes, DEFAULT_GEOMETRY } from '../../eyes/engine.js';

const STEP = 1 / 120;
const SVG_NS = 'http://www.w3.org/2000/svg';
const VIEW_BOX = '-112 -72 224 144';
const ARRIVAL_GRACE_MS = 1100;
const WORK_SETTLE_MS = 1500;
const DROWSY_DELAY_MS = 45000;

function hashSeed(id) {
  let h = 2166136261 >>> 0;
  for (const ch of String(id ?? 'canvas')) {
    h ^= ch.codePointAt(0);
    h = Math.imul(h, 16777619) >>> 0;
  }
  return (h % 9973) + 11;
}

function readEyeGeometry(root) {
  if (typeof getComputedStyle !== 'function' || !root) return { ...DEFAULT_GEOMETRY };
  const cs = getComputedStyle(root);
  const num = (prop, fallback) => {
    const raw = cs.getPropertyValue(prop).trim();
    const v = Number(raw);
    return raw !== '' && Number.isFinite(v) ? v : fallback;
  };
  return {
    ratio: num('--oko-eye-ratio', DEFAULT_GEOMETRY.ratio),
    gap: num('--oko-eye-gap', DEFAULT_GEOMETRY.gap),
    tilt: num('--oko-eye-tilt', DEFAULT_GEOMETRY.tilt),
    slant: num('--oko-eye-slant', DEFAULT_GEOMETRY.slant),
  };
}

function toolForPartKind(kind) {
  if (kind === 'image') return 'loading';
  if (kind === 'diagram' || kind === 'chart' || kind === 'circle' || kind === 'line' || kind === 'arrow' || kind === 'dot') {
    return 'point';
  }
  return 'write';
}

export class CanvasEyeStage {
  constructor(root) {
    this.root = root;
    this.entries = new Map();
    this.raf = 0;
    this.lastNow = 0;
    this.acc = 0;
    this.reduced = false;
    this._mediaQuery = typeof matchMedia === 'function' ? matchMedia('(prefers-reduced-motion: reduce)') : null;
    this._onMotionChange = () => this.syncReducedMotion();
    this._mediaQuery?.addEventListener?.('change', this._onMotionChange);
    this.syncReducedMotion();
  }

  syncReducedMotion() {
    const next = !!(this._mediaQuery?.matches || this.root?.dataset?.motion === 'reduce');
    this.reduced = next;
    for (const entry of this.entries.values()) {
      entry.eyes.setReducedMotion(next);
    }
  }

  /** Attaches a live Eyes rig to a canvas's `.oko-bar-eyes` container. */
  mount(id, container, { animated = true } = {}) {
    this.unmount(id);
    this.syncReducedMotion();
    const svg = document.createElementNS(SVG_NS, 'svg');
    svg.setAttribute('class', 'oko-eyes-svg');
    svg.setAttribute('viewBox', VIEW_BOX);
    svg.setAttribute('width', '20');
    svg.setAttribute('height', '13');
    svg.setAttribute('aria-hidden', 'true');
    container.replaceChildren(svg);

    const entry = {
      id,
      container,
      svg,
      eyes: null,
      collapsed: false,
      confirming: false,
      hovered: false,
      speaking: false,
      loadingImages: 0,
      turnActive: false,
      donePlayed: false,
      arrivalUntil: 0,
      pendingWorkTool: null,
      workTimer: 0,
      settleTimer: 0,
      drowsyTimer: 0,
    };

    const eyes = new Eyes({
      seed: hashSeed(id),
      geometry: readEyeGeometry(this.root),
      onState: (state) => {
        entry.container.dataset.eyeState = state;
      },
      onAct: (act) => {
        if (act) entry.container.dataset.eyeAct = act;
        else delete entry.container.dataset.eyeAct;
      },
    });
    eyes.setReducedMotion(this.reduced);
    eyes.addView(svg, { optical: 'micro' });
    entry.eyes = eyes;
    entry.container.dataset.eyeState = eyes.state;

    container.addEventListener('pointerdown', () => {
      if (!entry.collapsed) {
        this._wakeFromDrowsy(entry);
        entry.eyes.poke();
      }
    });

    this.entries.set(id, entry);

    if (animated && !this.reduced) {
      entry.turnActive = true;
      entry.donePlayed = false;
      entry.arrivalUntil = this._now() + ARRIVAL_GRACE_MS;
      eyes.act('wake');
      this._scheduleDrowsy(entry);
    }
    eyes._render();
    this._ensureLoop();
    return entry;
  }

  /** Stops timers and detaches one canvas's eye rig. */
  unmount(id) {
    const entry = this.entries.get(id);
    if (!entry) return;
    this._clearTimers(entry);
    this.entries.delete(id);
    if (this.entries.size === 0) this._stopLoop();
  }

  /** Clears all mounted canvas eyes and stops the shared animation loop. */
  clear() {
    for (const entry of this.entries.values()) this._clearTimers(entry);
    this.entries.clear();
    this._stopLoop();
  }

  /** Called when a part or drawing is added or updated on a canvas. */
  onPart(id, kind, { animated = true } = {}) {
    const entry = this.entries.get(id);
    if (!entry || entry.collapsed || entry.confirming) return;
    entry.turnActive = true;
    entry.donePlayed = false;
    this._wakeFromDrowsy(entry);
    if (!animated || this.reduced) return;

    const tool = toolForPartKind(kind);
    if (tool === 'loading') {
      entry.loadingImages += 1;
      clearTimeout(entry.settleTimer);
      clearTimeout(entry.workTimer);
      entry.pendingWorkTool = null;
      entry.eyes.setState('loading');
      return;
    }

    if (entry.speaking) return;

    const startWork = () => {
      if (!this.entries.has(id) || entry.collapsed || entry.confirming || entry.speaking || entry.loadingImages > 0) return;
      entry.eyes.setTool(tool);
      entry.eyes.setState('working');
      this._scheduleWorkSettle(entry);
    };

    const remainingGrace = entry.arrivalUntil - this._now();
    if (remainingGrace > 40 && entry.eyes.playing?.name === 'wake') {
      entry.pendingWorkTool = tool;
      clearTimeout(entry.workTimer);
      entry.workTimer = setTimeout(() => {
        entry.workTimer = 0;
        const queued = entry.pendingWorkTool;
        entry.pendingWorkTool = null;
        if (!queued || !this.entries.has(id) || entry.collapsed || entry.confirming || entry.speaking || entry.loadingImages > 0) return;
        entry.eyes.setTool(queued);
        entry.eyes.setState('working');
        this._scheduleWorkSettle(entry);
      }, remainingGrace);
    } else {
      startWork();
    }
  }

  /** Called when an image part finishes loading. */
  onImageLoaded(id) {
    const entry = this.entries.get(id);
    if (!entry) return;
    entry.loadingImages = Math.max(0, entry.loadingImages - 1);
    if (entry.collapsed || entry.confirming || entry.loadingImages > 0) return;
    if (entry.eyes.state === 'loading') {
      entry.eyes.setState(entry.speaking ? 'speaking' : 'idle');
      if (!this.reduced) entry.eyes.act('found');
      this._scheduleDrowsy(entry);
    }
  }

  /** Called when an image fails to load or a diagram fails to parse. */
  onError(id) {
    const entry = this.entries.get(id);
    if (!entry) return;
    entry.loadingImages = Math.max(0, entry.loadingImages - 1);
    if (entry.collapsed || entry.confirming) return;
    clearTimeout(entry.workTimer);
    clearTimeout(entry.settleTimer);
    entry.eyes.setState('failing');
    this._scheduleDrowsy(entry);
  }

  /** Updates which canvases are actively speaking with the current lit sentence beat. */
  setSpeakingCanvases(activeIds) {
    const activeSet = activeIds instanceof Set ? activeIds : new Set(activeIds || []);
    for (const [id, entry] of this.entries.entries()) {
      const want = activeSet.has(id) && !entry.collapsed && !entry.confirming;
      if (want === entry.speaking) continue;
      entry.speaking = want;
      if (want) {
        entry.turnActive = true;
        entry.donePlayed = false;
        this._wakeFromDrowsy(entry);
        clearTimeout(entry.workTimer);
        clearTimeout(entry.settleTimer);
        entry.pendingWorkTool = null;
        entry.eyes.setState('speaking');
      } else if (!entry.collapsed && !entry.confirming && entry.eyes.state === 'speaking') {
        entry.eyes.setState('idle');
        this._scheduleDrowsy(entry);
      }
    }
  }

  /** Called when spoken lighting ends (`spokenBeat(null)`). */
  onSpeakingEnded() {
    for (const entry of this.entries.values()) {
      const wasActive = entry.speaking || entry.eyes.state === 'speaking' || entry.eyes.state === 'working';
      entry.speaking = false;
      clearTimeout(entry.workTimer);
      clearTimeout(entry.settleTimer);
      entry.pendingWorkTool = null;
      if (entry.collapsed || entry.confirming) continue;
      if (wasActive && !entry.donePlayed) {
        entry.donePlayed = true;
        entry.turnActive = false;
        entry.eyes.act('done');
        this._scheduleDrowsy(entry);
      }
    }
  }

  /** Called when the current turn finishes (fires `done` on active canvases that haven't celebrated yet). */
  onTurnCompleted() {
    for (const entry of this.entries.values()) {
      entry.speaking = false;
      clearTimeout(entry.workTimer);
      clearTimeout(entry.settleTimer);
      entry.pendingWorkTool = null;
      if (entry.collapsed || entry.confirming) continue;
      if (entry.turnActive && !entry.donePlayed && entry.eyes.state !== 'failing') {
        entry.donePlayed = true;
        entry.turnActive = false;
        entry.eyes.act('done');
        this._scheduleDrowsy(entry);
      }
    }
  }

  /** Called when the user interrupts/stops the turn mid-way. */
  onInterrupted() {
    for (const entry of this.entries.values()) {
      entry.speaking = false;
      entry.turnActive = false;
      entry.donePlayed = true;
      clearTimeout(entry.workTimer);
      clearTimeout(entry.settleTimer);
      entry.pendingWorkTool = null;
      if (entry.collapsed || entry.confirming) continue;
      entry.eyes.act('interrupted');
      this._scheduleDrowsy(entry);
    }
  }

  /** Called when a canvas is collapsed (sleep) or expanded (wake). */
  onCollapsed(id, collapsed) {
    const entry = this.entries.get(id);
    if (!entry) return;
    entry.collapsed = !!collapsed;
    clearTimeout(entry.workTimer);
    clearTimeout(entry.settleTimer);
    clearTimeout(entry.drowsyTimer);
    entry.pendingWorkTool = null;
    if (entry.collapsed) {
      entry.speaking = false;
      entry.eyes.clearPointer();
      entry.eyes.setState('sleep');
    } else {
      entry.eyes.act('wake');
      this._scheduleDrowsy(entry);
    }
  }

  /** Called when a link confirmation dialog opens or resolves on a canvas. */
  onConfirmLink(id, phase) {
    const entry = this.entries.get(id);
    if (!entry || entry.collapsed) return;
    clearTimeout(entry.workTimer);
    clearTimeout(entry.settleTimer);
    if (phase === 'open') {
      entry.confirming = true;
      entry.eyes.setState('access');
    } else {
      entry.confirming = false;
      entry.eyes.setState(entry.speaking ? 'speaking' : 'idle');
      if (phase === 'approved') entry.eyes.act('approved');
      else if (phase === 'denied') entry.eyes.act('denied');
      this._scheduleDrowsy(entry);
    }
  }

  /** Feeds normalized pointer coordinates (-1..1) relative to one canvas's eyes, clearing others. */
  setPointer(id, nx, ny) {
    for (const [otherId, entry] of this.entries.entries()) {
      if (otherId === id && !entry.collapsed) {
        entry.hovered = true;
        this._wakeFromDrowsy(entry);
        entry.eyes.setPointer(nx, ny);
      } else {
        entry.hovered = false;
        entry.eyes.clearPointer();
      }
    }
  }

  /** Clears pointer tracking across all canvases (or one canvas). */
  clearPointer(id = null) {
    if (id != null) {
      const entry = this.entries.get(id);
      if (entry) {
        entry.hovered = false;
        entry.eyes.clearPointer();
        this._scheduleDrowsy(entry);
      }
      return;
    }
    for (const entry of this.entries.values()) {
      if (entry.hovered) {
        entry.hovered = false;
        entry.eyes.clearPointer();
        this._scheduleDrowsy(entry);
      }
    }
  }

  /** Subtle pop when a drag or resize finishes. */
  onSettledInteraction(id) {
    const entry = this.entries.get(id);
    if (!entry || entry.collapsed) return;
    this._wakeFromDrowsy(entry);
    entry.eyes.pop(0.45);
    this._scheduleDrowsy(entry);
  }

  /** Deterministic step for tests and inspection. */
  advance(seconds) {
    for (const entry of this.entries.values()) {
      entry.eyes.advance(seconds);
    }
  }

  /** Snapshot of current eye state/act for tests and inspection. */
  inspect(id) {
    const entry = this.entries.get(id);
    if (!entry) return null;
    return {
      state: entry.eyes.state,
      act: entry.eyes.playing?.name ?? null,
      tool: entry.eyes.tool,
      collapsed: entry.collapsed,
      confirming: entry.confirming,
      paths: [...entry.svg.querySelectorAll('path')].map((p) => p.getAttribute('d') || '').filter(Boolean).length,
    };
  }

  // ── Internal helpers ─────────────────────────────────────────────────────

  _now() {
    return typeof performance !== 'undefined' ? performance.now() : Date.now();
  }

  _clearTimers(entry) {
    clearTimeout(entry.workTimer);
    clearTimeout(entry.settleTimer);
    clearTimeout(entry.drowsyTimer);
    entry.workTimer = 0;
    entry.settleTimer = 0;
    entry.drowsyTimer = 0;
  }

  _wakeFromDrowsy(entry) {
    clearTimeout(entry.drowsyTimer);
    entry.drowsyTimer = 0;
    if (entry.eyes.state === 'drowsy') {
      entry.eyes.setState('idle');
    }
  }

  _scheduleWorkSettle(entry) {
    clearTimeout(entry.settleTimer);
    entry.settleTimer = setTimeout(() => {
      entry.settleTimer = 0;
      if (!this.entries.has(entry.id) || entry.collapsed || entry.confirming || entry.speaking || entry.loadingImages > 0) return;
      if (entry.eyes.state === 'working') {
        entry.eyes.setState('idle');
        if (!this.reduced) entry.eyes.act('lookDown');
        this._scheduleDrowsy(entry);
      }
    }, WORK_SETTLE_MS);
  }

  _scheduleDrowsy(entry) {
    clearTimeout(entry.drowsyTimer);
    if (this.reduced || entry.collapsed || entry.confirming || entry.speaking || entry.hovered) return;
    entry.drowsyTimer = setTimeout(() => {
      entry.drowsyTimer = 0;
      if (!this.entries.has(entry.id) || this.reduced || entry.collapsed || entry.confirming || entry.speaking || entry.hovered) return;
      if (entry.eyes.state === 'idle' && !entry.eyes.playing) {
        entry.eyes.setState('drowsy');
      }
    }, DROWSY_DELAY_MS);
  }

  _ensureLoop() {
    if (this.raf || this.entries.size === 0 || typeof requestAnimationFrame !== 'function') return;
    this.lastNow = this._now();
    this.acc = 0;
    const tick = (now) => {
      if (this.entries.size === 0) {
        this.raf = 0;
        return;
      }
      this.raf = requestAnimationFrame(tick);
      if (typeof document !== 'undefined' && document.hidden) {
        this.lastNow = now;
        return;
      }
      const real = Math.min(0.066, Math.max(0, (now - this.lastNow) / 1000));
      this.lastNow = now;
      this.acc += real;
      const steps = Math.floor(this.acc / STEP);
      if (steps > 0) {
        this.acc -= steps * STEP;
        const dt = steps * STEP;
        for (const entry of this.entries.values()) {
          entry.eyes.advance(dt);
        }
      }
    };
    this.raf = requestAnimationFrame(tick);
  }

  _stopLoop() {
    if (this.raf && typeof cancelAnimationFrame === 'function') {
      cancelAnimationFrame(this.raf);
    }
    this.raf = 0;
    this.acc = 0;
  }
}
