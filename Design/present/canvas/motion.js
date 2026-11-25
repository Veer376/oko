// Arrive, leave, and drawing-in animations for elements inside a canvas part, played from script.
// Timing reads the motion tokens in canvas.css from the element, so Reduce Motion and canvas
// styles apply automatically. render.js and html.js call these; studies/motion/ and
// studies/drawing/ verify them.
//
//   arrive(el, order)            rises --canvas-rise and fades in over --canvas-enter
//   leave(el)                    fades and sinks half a rise over --canvas-leave
//   drawSvgElements(els, opts)   draws new SVG shapes in document order within --canvas-draw-budget
//   finishDrawing(scope)         settles in-flight drawings from a prior beat with a 120ms fade
//   animateChart(svgEl, opts)    animates bars, lines, dots, labels, and grid within the budget
//   animateDiagramEdges(svg, s)  draws new Mermaid edges in order with arrowheads and labels

const SVG_SKIP = new Set([
  'defs', 'style', 'lineargradient', 'radialgradient', 'stop', 'marker',
  'clippath', 'mask', 'pattern', 'title', 'desc', 'metadata', 'filter',
]);
const CLOSED_SHAPES = new Set(['rect', 'circle', 'ellipse', 'polygon']);
const OPEN_SHAPES = new Set(['line', 'polyline']);
const activeByScope = new WeakMap();

/** A token's value on this element: a length or a duration in ms, or the raw text. */
function token(el, name, fallback) {
  const value = getComputedStyle(el).getPropertyValue(name).trim();
  return value || fallback;
}

function ms(el, name, fallback) {
  const value = token(el, name, '');
  if (value.endsWith('ms')) return parseFloat(value);
  if (value.endsWith('s')) return parseFloat(value) * 1000;
  return fallback;
}

function numToken(el, name, fallback) {
  const n = parseFloat(token(el, name, ''));
  return Number.isFinite(n) ? n : fallback;
}

const insideSvg = (el) => el instanceof SVGElement && !(el instanceof SVGSVGElement);

/** Plays an element's arrival; returns the Animation. */
export function arrive(el, order = 0) {
  const rise = token(el, '--canvas-rise', '6px');
  const from = insideSvg(el) ? { opacity: 0 } : { opacity: 0, translate: `0 ${rise}` };
  return el.animate([from, {}], {
    duration: ms(el, '--canvas-enter', 320),
    delay: Math.min(order, 8) * ms(el, '--canvas-stagger', 60),
    easing: token(el, '--canvas-ease', 'cubic-bezier(0.2, 0.7, 0.2, 1)'),
    fill: 'backwards',
  });
}

/** Plays an element's exit; resolves when it has finished (or was cancelled). */
export function leave(el) {
  el.style.pointerEvents = 'none';
  const sink = `calc(${token(el, '--canvas-rise', '6px')} * 0.5)`;
  const to = insideSvg(el) ? { opacity: 0 } : { opacity: 0, translate: `0 ${sink}` };
  const animation = el.animate([{}, to], {
    duration: ms(el, '--canvas-leave', 200),
    easing: token(el, '--canvas-ease-leave', 'cubic-bezier(0.4, 0, 1, 1)'),
    fill: 'forwards',
  });
  return animation.finished.catch(() => {});
}

// ── Active draw tracking & next-beat 120 ms fade finish ──────────────────

function trackHandle(scope, handle) {
  if (!scope) return;
  let set = activeByScope.get(scope);
  if (!set) {
    set = new Set();
    activeByScope.set(scope, set);
  }
  set.add(handle);
  handle.done?.then(() => set.delete(handle));
}

/**
 * Finishes any queued or in-flight drawing animations on `scope` at once with a 120 ms fade,
 * used when the next sentence/beat starts before the previous beat's drawing queue finishes.
 */
export function finishDrawing(scope) {
  const set = scope && activeByScope.get(scope);
  if (!set || !set.size) return;
  for (const h of [...set]) {
    set.delete(h);
    h.settleFast();
  }
}

// ── SVG shape classification & length measurement ────────────────────────

function hasVisiblePaint(value, opacityVal) {
  if (!value || value === 'none' || value === 'transparent' || value === 'rgba(0, 0, 0, 0)') return false;
  const op = parseFloat(opacityVal);
  return !(Number.isFinite(op) && op <= 0);
}

function isUserDashed(el, cs) {
  if (el.hasAttribute('stroke-dasharray')) return true;
  const da = cs.strokeDasharray;
  return !!da && da !== 'none' && da !== '0px';
}

function isClosedPath(el) {
  const d = (el.getAttribute('d') || '').trim();
  return /[Zz]\s*$/.test(d);
}

function measureLength(el) {
  if (typeof el.getTotalLength === 'function') {
    try {
      const len = el.getTotalLength();
      if (Number.isFinite(len) && len > 0) return len;
    } catch {}
  }
  const tag = el.localName.toLowerCase();
  if (tag === 'rect') {
    const w = parseFloat(el.getAttribute('width')) || 0;
    const h = parseFloat(el.getAttribute('height')) || 0;
    return 2 * (w + h);
  }
  if (tag === 'circle') {
    const r = parseFloat(el.getAttribute('r')) || 0;
    return 2 * Math.PI * r;
  }
  if (tag === 'ellipse') {
    const rx = parseFloat(el.getAttribute('rx')) || 0;
    const ry = parseFloat(el.getAttribute('ry')) || 0;
    return Math.PI * (3 * (rx + ry) - Math.sqrt((3 * rx + ry) * (rx + 3 * ry)));
  }
  return 0;
}

function classifySvgElement(el) {
  const tag = el.localName.toLowerCase();
  if (tag === 'text' || tag === 'tspan') return { kind: 'text', length: 0 };
  const cs = getComputedStyle(el);
  const strokeVisible = hasVisiblePaint(cs.stroke, cs.strokeOpacity) && parseFloat(cs.strokeWidth) > 0;
  const fillVisible = hasVisiblePaint(cs.fill, cs.fillOpacity);
  if (!strokeVisible) return { kind: 'fade', length: 0, fillVisible };
  if (isUserDashed(el, cs)) return { kind: 'dashed-fade', length: 0, fillVisible };
  const len = measureLength(el);
  if (len <= 0.5) return { kind: 'fade', length: 0, fillVisible };
  const hasMarkerEnd = el.hasAttribute('marker-end') || (cs.markerEnd && cs.markerEnd !== 'none');
  if (OPEN_SHAPES.has(tag) || (tag === 'path' && !isClosedPath(el))) {
    return { kind: 'stroke', length: len, fillVisible: false, hasMarkerEnd };
  }
  if (CLOSED_SHAPES.has(tag) || (tag === 'path' && isClosedPath(el))) {
    return { kind: 'closed', length: len, fillVisible, hasMarkerEnd };
  }
  return { kind: 'fade', length: 0, fillVisible };
}

/** Flattens newly added SVG nodes into drawable leaf elements in document order. */
function collectDrawableSvgLeaves(roots) {
  const out = [];
  const walk = (node) => {
    if (!(node instanceof SVGElement)) return;
    const tag = node.localName.toLowerCase();
    if (SVG_SKIP.has(tag)) return;
    if (tag === 'svg' || tag === 'g') {
      for (const child of node.children) walk(child);
      return;
    }
    if (tag === 'tspan') return; // animated via parent <text>
    out.push(node);
  };
  for (const r of roots) walk(r);
  return out;
}

/**
 * Draws newly arrived SVG elements in document order according to the drawing-in rules:
 *   duration = clamp(220 + 0.8 * length, 220, 900)
 *   overlap  = 0.4 (next element starts when previous is 40% drawn)
 *   text     = fades in when the shape before it is 50% drawn
 *   closed   = outline draws, then fill fades in starting at 60% drawn over --canvas-tone
 *   budget   = 1400ms (proportional shrink down to 160ms; >24 elements fade together)
 *   reduce   = fades only (--canvas-draw = 0ms)
 */
export function drawSvgElements(roots, { scope, host } = {}) {
  const leaves = collectDrawableSvgLeaves(roots);
  if (!leaves.length) return [];

  const tokenHost = host || leaves[0];
  const drawMin = ms(tokenHost, '--canvas-draw-min', 220);
  const drawMax = ms(tokenHost, '--canvas-draw-max', 900);
  const overlap = numToken(tokenHost, '--canvas-draw-overlap', 0.4);
  const budget = ms(tokenHost, '--canvas-draw-budget', 1400);
  const enterMs = ms(tokenHost, '--canvas-enter', 320);
  const toneMs = ms(tokenHost, '--canvas-tone', 240);
  const ease = token(tokenHost, '--canvas-ease', 'cubic-bezier(0.2, 0.7, 0.2, 1)');
  const reduced = drawMin <= 0 || budget <= 0 || ms(tokenHost, '--canvas-draw', 460) <= 0;

  if (reduced) {
    const schedule = leaves.map((el) => {
      const anim = el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: enterMs, easing: ease, fill: 'backwards' });
      const info = { tag: el.localName, id: el.id || null, kind: 'reduce-fade', length: 0, startMs: 0, durationMs: enterMs };
      el.__okoDrawInfo = info;
      trackHandle(scope, {
        done: anim.finished.catch(() => {}),
        settleFast: () => { anim.cancel(); },
      });
      return info;
    });
    globalThis.__okoOnDrawSchedule?.(schedule);
    return schedule;
  }

  const MAX_SEQUENCED = 24;
  const items = leaves.map((el, idx) => {
    const c = classifySvgElement(el);
    const overCap = idx >= MAX_SEQUENCED;
    const rawDur = overCap
      ? enterMs
      : (c.kind === 'stroke' || c.kind === 'closed')
        ? Math.max(drawMin, Math.min(drawMax, drawMin + 0.8 * c.length))
        : (c.kind === 'text' ? toneMs : enterMs);
    return { el, ...c, kind: overCap ? 'cap-fade' : c.kind, rawDur, startMs: 0, durationMs: rawDur, fillDelayMs: 0, fillDurationMs: 0 };
  });

  // Compute unscaled start times in document order.
  let prevShapeStart = 0;
  let prevShapeDur = 0;
  let hasPrevShape = false;
  let capFadeStart = 0;

  for (let i = 0; i < items.length; i++) {
    const it = items[i];
    if (it.kind === 'cap-fade') {
      it.startMs = capFadeStart;
      continue;
    }
    if (it.kind === 'text') {
      it.startMs = hasPrevShape ? prevShapeStart + prevShapeDur * 0.5 : 0;
    } else {
      it.startMs = hasPrevShape ? prevShapeStart + prevShapeDur * overlap : 0;
      prevShapeStart = it.startMs;
      prevShapeDur = it.rawDur;
      hasPrevShape = true;
      capFadeStart = it.startMs + it.rawDur * overlap;
    }
    if (it.kind === 'closed' && it.fillVisible) {
      it.fillDelayMs = it.startMs + it.rawDur * 0.6;
      it.fillDurationMs = toneMs;
    }
  }

  // Enforce 1400 ms budget by shrinking durations and gaps proportionally (floor 160 ms per draw).
  const totalEnd = items.reduce((mx, it) => {
    const end = it.startMs + it.durationMs;
    const fillEnd = it.fillDurationMs ? it.fillDelayMs + it.fillDurationMs : 0;
    return Math.max(mx, end, fillEnd);
  }, 0);

  if (totalEnd > budget && totalEnd > 0) {
    const scale = budget / totalEnd;
    for (const it of items) {
      it.startMs *= scale;
      if (it.kind === 'stroke' || it.kind === 'closed') {
        it.durationMs = Math.max(160, it.durationMs * scale);
        if (it.startMs + it.durationMs > budget) {
          it.startMs = Math.max(0, budget - it.durationMs);
        }
      } else {
        it.durationMs = Math.max(120, it.durationMs * scale);
        if (it.startMs + it.durationMs > budget) {
          it.startMs = Math.max(0, budget - it.durationMs);
        }
      }
      if (it.fillDurationMs) {
        it.fillDelayMs = it.startMs + it.durationMs * 0.6;
        it.fillDurationMs = Math.max(80, Math.min(it.fillDurationMs * scale, Math.max(80, budget - it.fillDelayMs)));
      }
    }
  }

  const schedule = [];
  for (const it of items) {
    const { el, kind, length, startMs, durationMs, fillDelayMs, fillDurationMs, fillVisible, hasMarkerEnd } = it;
    const anims = [];
    let savedMarker = null;
    let markerTimer = null;
    const restoreStrokeProps = () => {
      if (savedMarker !== null) {
        el.setAttribute('marker-end', savedMarker);
        savedMarker = null;
      }
      if (markerTimer) { clearTimeout(markerTimer); markerTimer = null; }
      if (kind === 'stroke' || kind === 'closed') {
        el.style.removeProperty('stroke-dasharray');
        el.style.removeProperty('stroke-dashoffset');
        el.style.removeProperty('fill-opacity');
      }
    };

    if (kind === 'stroke' || kind === 'closed') {
      const dashLen = Math.ceil(length) + 1;
      el.style.strokeDasharray = `${dashLen}`;
      el.style.strokeDashoffset = `${dashLen}`;
      if (hasMarkerEnd && el.hasAttribute('marker-end')) {
        savedMarker = el.getAttribute('marker-end');
        el.removeAttribute('marker-end');
      }
      const strokeAnim = el.animate(
        [{ strokeDashoffset: `${dashLen}` }, { strokeDashoffset: '0' }],
        { duration: durationMs, delay: startMs, easing: ease, fill: 'both' },
      );
      anims.push(strokeAnim);

      if (savedMarker !== null) {
        const markerVal = savedMarker;
        markerTimer = setTimeout(() => {
          if (savedMarker !== null) {
            el.setAttribute('marker-end', markerVal);
            savedMarker = null;
          }
        }, Math.max(0, startMs + durationMs - 10));
      }

      if (kind === 'closed' && fillVisible) {
        const targetFillOpacity = getComputedStyle(el).fillOpacity || '1';
        el.style.fillOpacity = '0';
        const fillAnim = el.animate(
          [{ fillOpacity: 0 }, { fillOpacity: Number(targetFillOpacity) || 1 }],
          { duration: fillDurationMs || toneMs, delay: fillDelayMs, easing: ease, fill: 'both' },
        );
        anims.push(fillAnim);
      }

      const done = Promise.all(anims.map((a) => a.finished.catch(() => {}))).then(restoreStrokeProps);
      trackHandle(scope, {
        done,
        settleFast: () => {
          for (const a of anims) a.cancel();
          restoreStrokeProps();
          el.animate([{ opacity: 0.35 }, { opacity: 1 }], { duration: 120, easing: 'ease-out' });
        },
      });
    } else {
      const fadeAnim = el.animate(
        [{ opacity: 0 }, { opacity: 1 }],
        { duration: durationMs, delay: startMs, easing: ease, fill: 'backwards' },
      );
      anims.push(fadeAnim);
      const done = fadeAnim.finished.catch(() => {});
      trackHandle(scope, {
        done,
        settleFast: () => {
          fadeAnim.cancel();
          el.animate([{ opacity: 0.35 }, { opacity: 1 }], { duration: 120, easing: 'ease-out' });
        },
      });
    }

    const info = {
      tag: el.localName,
      id: el.id || null,
      kind,
      length: Math.round(length * 10) / 10,
      startMs: Math.round(startMs),
      durationMs: Math.round(durationMs),
      fillDelayMs: fillDurationMs ? Math.round(fillDelayMs) : null,
      fillDurationMs: fillDurationMs ? Math.round(fillDurationMs) : null,
    };
    el.__okoDrawInfo = info;
    schedule.push(info);
  }

  globalThis.__okoOnDrawSchedule?.(schedule);
  return schedule;
}

// ── Charts drawing in ────────────────────────────────────────────────────

/**
 * Animates a chart SVG within the 1.4 s budget:
 *   - Axes, grid, title, legend fade in at once
 *   - Bars grow from baseline left to right, 40ms apart, over 380ms
 *   - Lines draw left to right (>= 500ms); dots appear as the line passes them
 *   - Value labels fade in after their bar or dot; area fills fade in after their line
 */
export function animateChart(svgEl, { kind, plot, scope } = {}) {
  if (!svgEl || !plot) return [];
  const budget = ms(svgEl, '--canvas-draw-budget', 1400);
  const enterMs = ms(svgEl, '--canvas-enter', 320);
  const toneMs = ms(svgEl, '--canvas-tone', 240);
  const ease = token(svgEl, '--canvas-ease', 'cubic-bezier(0.2, 0.7, 0.2, 1)');
  const reduced = budget <= 0 || ms(svgEl, '--canvas-draw', 460) <= 0;
  const schedule = [];

  if (reduced) {
    const anim = svgEl.animate([{ opacity: 0 }, { opacity: 1 }], { duration: enterMs, easing: ease, fill: 'backwards' });
    trackHandle(scope, { done: anim.finished.catch(() => {}), settleFast: () => anim.cancel() });
    return [{ tag: 'svg', id: null, kind: 'chart-reduce-fade', length: 0, startMs: 0, durationMs: enterMs }];
  }

  // Axes, grid, ticks, title, legend fade in at once.
  const chrome = svgEl.querySelectorAll('.oko-chart-grid, .oko-chart-base, .oko-chart-tick, .oko-chart-title, .oko-chart-legend, .oko-chart-label, :scope > rect');
  chrome.forEach((el) => {
    const a = el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: Math.min(enterMs, 260), easing: ease, fill: 'backwards' });
    trackHandle(scope, { done: a.finished.catch(() => {}), settleFast: () => a.cancel() });
  });

  if (kind === 'bar') {
    const groups = [...svgEl.querySelectorAll('g[data-row]')];
    const bars = [];
    groups.forEach((g, rowIdx) => {
      const rects = [...g.querySelectorAll('rect')];
      const valText = g.querySelector('.oko-chart-value');
      rects.forEach((rect) => bars.push({ rect, valText, rowIdx }));
    });
    const baseStep = 40;
    const baseDur = 380;
    const total = Math.max(0, bars.length - 1) * baseStep + baseDur + toneMs;
    const scale = total > budget ? budget / total : 1;
    const step = baseStep * scale;
    const dur = Math.max(160, baseDur * scale);

    bars.forEach(({ rect, valText }, idx) => {
      const delay = Math.min(idx * step, Math.max(0, budget - dur));
      rect.style.transformBox = 'fill-box';
      rect.style.transformOrigin = 'center bottom';
      const anim = rect.animate(
        [{ transform: 'scaleY(0)' }, { transform: 'scaleY(1)' }],
        { duration: dur, delay, easing: ease, fill: 'both' },
      );
      const cleanup = () => { rect.style.removeProperty('transform-box'); rect.style.removeProperty('transform-origin'); };
      trackHandle(scope, {
        done: anim.finished.catch(() => {}).then(cleanup),
        settleFast: () => { anim.cancel(); cleanup(); },
      });
      const info = { tag: 'rect', id: null, kind: 'chart-bar', length: 0, startMs: Math.round(delay), durationMs: Math.round(dur) };
      rect.__okoDrawInfo = info;
      schedule.push(info);
      if (valText) {
        const valDelay = Math.min(delay + dur * 0.75, Math.max(0, budget - 120));
        const va = valText.animate([{ opacity: 0 }, { opacity: 1 }], { duration: Math.min(toneMs, 200), delay: valDelay, easing: ease, fill: 'backwards' });
        trackHandle(scope, { done: va.finished.catch(() => {}), settleFast: () => va.cancel() });
      }
    });
  } else if (kind === 'line') {
    const lines = [...svgEl.querySelectorAll('path.oko-chart-line')];
    const lineDur = Math.min(budget - 200, Math.max(500, 620));
    lines.forEach((path, sIdx) => {
      const len = measureLength(path);
      const dashLen = Math.ceil(len) + 1;
      const delay = Math.min(sIdx * 80, Math.max(0, budget - lineDur));
      path.style.strokeDasharray = `${dashLen}`;
      path.style.strokeDashoffset = `${dashLen}`;
      const anim = path.animate(
        [{ strokeDashoffset: `${dashLen}` }, { strokeDashoffset: '0' }],
        { duration: lineDur, delay, easing: ease, fill: 'both' },
      );
      const cleanup = () => { path.style.removeProperty('stroke-dasharray'); path.style.removeProperty('stroke-dashoffset'); };
      trackHandle(scope, {
        done: anim.finished.catch(() => {}).then(cleanup),
        settleFast: () => { anim.cancel(); cleanup(); },
      });
      const info = { tag: 'path', id: null, kind: 'chart-line', length: Math.round(len), startMs: Math.round(delay), durationMs: Math.round(lineDur) };
      path.__okoDrawInfo = info;
      schedule.push(info);
    });

    // Dots appear as the line passes them; value labels fade in after their dot.
    const dots = [...svgEl.querySelectorAll('g[data-row] circle')];
    dots.forEach((dot) => {
      const cx = parseFloat(dot.getAttribute('cx')) || plot.x;
      const frac = plot.w > 0 ? Math.max(0, Math.min(1, (cx - plot.x) / plot.w)) : 0;
      const dotDelay = Math.min(frac * lineDur, Math.max(0, budget - 160));
      const a = dot.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 160, delay: dotDelay, easing: ease, fill: 'backwards' });
      trackHandle(scope, { done: a.finished.catch(() => {}), settleFast: () => a.cancel() });
      const info = { tag: 'circle', id: null, kind: 'chart-dot', length: 0, startMs: Math.round(dotDelay), durationMs: 160 };
      dot.__okoDrawInfo = info;
      schedule.push(info);
    });
    const vals = [...svgEl.querySelectorAll('g[data-row] .oko-chart-value')];
    vals.forEach((val) => {
      const vx = parseFloat(val.getAttribute('x')) || plot.x;
      const frac = plot.w > 0 ? Math.max(0, Math.min(1, (vx - plot.x) / plot.w)) : 0;
      const valDelay = Math.min(frac * lineDur + 120, Math.max(0, budget - 140));
      const a = val.animate([{ opacity: 0 }, { opacity: 1 }], { duration: Math.min(toneMs, 180), delay: valDelay, easing: ease, fill: 'backwards' });
      trackHandle(scope, { done: a.finished.catch(() => {}), settleFast: () => a.cancel() });
    });
    const areas = [...svgEl.querySelectorAll('.oko-chart-area')];
    areas.forEach((area) => {
      const a = area.animate([{ opacity: 0 }, { opacity: 1 }], { duration: toneMs, delay: Math.min(lineDur * 0.75, budget - toneMs), easing: ease, fill: 'backwards' });
      trackHandle(scope, { done: a.finished.catch(() => {}), settleFast: () => a.cancel() });
    });
  }

  globalThis.__okoOnDrawSchedule?.(schedule);
  return schedule;
}

// ── Diagram edges drawing in ─────────────────────────────────────────────

function edgeKey(el, idx) {
  const id = el.id || el.closest('[id]')?.id || '';
  const d = el.getAttribute('d') || `${el.getAttribute('x1')},${el.getAttribute('y1')},${el.getAttribute('x2')},${el.getAttribute('y2')}`;
  return id ? `${id}:${idx}` : `${el.localName}:${d.slice(0, 48)}`;
}

/**
 * Draws newly added Mermaid edges in order within the 1.4 s budget, revealing each arrowhead
 * at the end and fading its label in after it. Already-seen edges are left untouched.
 */
export function animateDiagramEdges(svgEl, seenEdges, { scope } = {}) {
  if (!svgEl) return [];
  const edges = [...svgEl.querySelectorAll('path.flowchart-link, .edgePath path, line.messageLine0, line.messageLine1, path.transition')];
  const labels = [...svgEl.querySelectorAll('.edgeLabel, text.messageText')];
  const newEdges = [];
  edges.forEach((el, idx) => {
    const key = edgeKey(el, idx);
    if (!seenEdges.has(key)) {
      seenEdges.add(key);
      newEdges.push({ el, label: labels[idx] || null });
    }
  });
  if (!newEdges.length) return [];

  const drawMin = ms(svgEl, '--canvas-draw-min', 220);
  const drawMax = ms(svgEl, '--canvas-draw-max', 900);
  const overlap = numToken(svgEl, '--canvas-draw-overlap', 0.4);
  const budget = ms(svgEl, '--canvas-draw-budget', 1400);
  const enterMs = ms(svgEl, '--canvas-enter', 320);
  const toneMs = ms(svgEl, '--canvas-tone', 240);
  const ease = token(svgEl, '--canvas-ease', 'cubic-bezier(0.2, 0.7, 0.2, 1)');
  const reduced = drawMin <= 0 || budget <= 0 || ms(svgEl, '--canvas-draw', 460) <= 0;

  if (reduced) {
    return newEdges.map(({ el, label }) => {
      el.animate([{ opacity: 0 }, { opacity: 1 }], { duration: enterMs, easing: ease, fill: 'backwards' });
      label?.animate([{ opacity: 0 }, { opacity: 1 }], { duration: enterMs, easing: ease, fill: 'backwards' });
      return { tag: el.localName, id: el.id || null, kind: 'diagram-edge-reduce', length: 0, startMs: 0, durationMs: enterMs };
    });
  }

  let cursor = 0;
  const plan = newEdges.map(({ el, label }) => {
    const len = measureLength(el);
    const dur = Math.max(drawMin, Math.min(drawMax, drawMin + 0.8 * len));
    const startMs = cursor;
    cursor = startMs + dur * overlap;
    return { el, label, len, startMs, durationMs: dur };
  });

  const totalEnd = plan.reduce((mx, p) => Math.max(mx, p.startMs + p.durationMs), 0);
  if (totalEnd > budget && totalEnd > 0) {
    const scale = budget / totalEnd;
    for (const p of plan) {
      p.startMs *= scale;
      p.durationMs = Math.max(160, p.durationMs * scale);
      if (p.startMs + p.durationMs > budget) p.startMs = Math.max(0, budget - p.durationMs);
    }
  }

  const schedule = [];
  for (const p of plan) {
    const { el, label, len, startMs, durationMs } = p;
    const dashLen = Math.ceil(len) + 1;
    const savedMarker = el.hasAttribute('marker-end') ? el.getAttribute('marker-end') : null;
    if (savedMarker) el.removeAttribute('marker-end');
    el.style.strokeDasharray = `${dashLen}`;
    el.style.strokeDashoffset = `${dashLen}`;
    const anim = el.animate(
      [{ strokeDashoffset: `${dashLen}` }, { strokeDashoffset: '0' }],
      { duration: durationMs, delay: startMs, easing: ease, fill: 'both' },
    );
    let markerTimer = null;
    if (savedMarker) {
      markerTimer = setTimeout(() => el.setAttribute('marker-end', savedMarker), Math.max(0, startMs + durationMs - 10));
    }
    const cleanup = () => {
      if (markerTimer) { clearTimeout(markerTimer); markerTimer = null; }
      if (savedMarker) el.setAttribute('marker-end', savedMarker);
      el.style.removeProperty('stroke-dasharray');
      el.style.removeProperty('stroke-dashoffset');
    };
    trackHandle(scope, {
      done: anim.finished.catch(() => {}).then(cleanup),
      settleFast: () => { anim.cancel(); cleanup(); },
    });
    if (label) {
      const la = label.animate([{ opacity: 0 }, { opacity: 1 }], {
        duration: Math.min(toneMs, 180),
        delay: Math.min(startMs + durationMs * 0.85, Math.max(0, budget - 140)),
        easing: ease,
        fill: 'backwards',
      });
      trackHandle(scope, { done: la.finished.catch(() => {}), settleFast: () => la.cancel() });
    }
    const info = { tag: el.localName, id: el.id || null, kind: 'diagram-edge', length: Math.round(len), startMs: Math.round(startMs), durationMs: Math.round(durationMs) };
    el.__okoDrawInfo = info;
    schedule.push(info);
  }
  globalThis.__okoOnDrawSchedule?.(schedule);
  return schedule;
}
