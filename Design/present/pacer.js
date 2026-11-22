// Zero-eval parser for Oko presentation calls (say, point, ring, frame, arrow, clear)
// and beat-indexed presentation pacer synced to an external speech clock.

export const SUPPORTED_PRIMITIVES = new Set([
  'say',
  'point',
  'point_on_screen',
  'ring',
  'frame',
  'arrow',
  'clear',
]);

/**
 * Parses a raw ```oko block (or plain call list) into structured calls and syntax diagnostics.
 * Supports positional and named arguments, single/double/triple-quoted strings, numbers,
 * booleans, and [x, y] numeric arrays. No eval() or dynamic code execution.
 */
export function parseOkoScore(source) {
  const calls = [];
  const errors = [];
  if (!source || !source.trim()) return { calls, errors };

  // Strip optional ```oko ... ``` fence wrappers if pasted directly.
  const cleaned = source
    .replace(/^\s*```(?:oko)?\s*\n?/gm, '')
    .replace(/\n?\s*```\s*$/gm, '');

  let i = 0;
  const n = cleaned.length;

  const skipWSAndComments = () => {
    while (i < n) {
      const ch = cleaned[i];
      if (ch === ' ' || ch === '\t' || ch === '\r' || ch === '\n' || ch === ';') {
        i++;
      } else if (ch === '#' || (ch === '/' && cleaned[i + 1] === '/')) {
        while (i < n && cleaned[i] !== '\n') i++;
      } else {
        break;
      }
    }
  };

  const readIdent = () => {
    const start = i;
    while (i < n && /[A-Za-z0-9_]/.test(cleaned[i])) i++;
    return cleaned.slice(start, i);
  };

  const readString = () => {
    const quote = cleaned[i];
    const isTriple = cleaned[i + 1] === quote && cleaned[i + 2] === quote;
    i += isTriple ? 3 : 1;
    let out = '';
    while (i < n) {
      if (isTriple) {
        if (cleaned[i] === quote && cleaned[i + 1] === quote && cleaned[i + 2] === quote) {
          i += 3;
          return out.replace(/^\n/, '').replace(/\n$/, '');
        }
        out += cleaned[i++];
      } else {
        if (cleaned[i] === '\\' && i + 1 < n) {
          const next = cleaned[i + 1];
          if (next === 'n') out += '\n';
          else if (next === 't') out += '\t';
          else if (next === '\\' || next === '"' || next === "'") out += next;
          else out += next;
          i += 2;
        } else if (cleaned[i] === quote) {
          i++;
          return out;
        } else {
          out += cleaned[i++];
        }
      }
    }
    errors.push('Unterminated string literal');
    return out;
  };

  const readNumber = () => {
    const start = i;
    if (cleaned[i] === '-') i++;
    while (i < n && /[0-9.]/.test(cleaned[i])) i++;
    const num = Number(cleaned.slice(start, i));
    return Number.isFinite(num) ? num : 0;
  };

  const readValue = () => {
    skipWSAndComments();
    if (i >= n) return undefined;
    const ch = cleaned[i];
    if (ch === '"' || ch === "'") return readString();
    if (ch === '[') {
      i++;
      const arr = [];
      while (i < n) {
        skipWSAndComments();
        if (i >= n) break;
        if (cleaned[i] === ']') {
          i++;
          return arr;
        }
        const before = i;
        arr.push(readValue());
        if (i === before) {
          errors.push(`Unexpected character "${cleaned[i]}" in array literal`);
          i++;
          continue;
        }
        skipWSAndComments();
        if (cleaned[i] === ',') i++;
      }
      errors.push('Unterminated array literal');
      return arr;
    }
    if (ch === '-' || /[0-9]/.test(ch)) return readNumber();
    const ident = readIdent();
    if (ident === 'true') return true;
    if (ident === 'false') return false;
    return ident;
  };

  while (i < n) {
    skipWSAndComments();
    if (i >= n) break;
    const name = readIdent();
    if (!name) {
      errors.push(`Unexpected character "${cleaned[i]}" at index ${i}`);
      i++;
      continue;
    }
    skipWSAndComments();
    if (cleaned[i] !== '(') {
      errors.push(`Expected "(" after "${name}"`);
      while (i < n && cleaned[i] !== '\n') i++;
      continue;
    }
    i++; // consume '('
    const positional = [];
    const named = {};
    let closed = false;

    while (i < n) {
      skipWSAndComments();
      if (i >= n) break;
      if (cleaned[i] === ')') {
        closed = true;
        i++;
        break;
      }
      // Peek for named arg: ident followed by ':' or '='
      const saved = i;
      const maybeKey = readIdent();
      skipWSAndComments();
      if (maybeKey && (cleaned[i] === ':' || cleaned[i] === '=')) {
        i++; // consume ':' or '='
        const valStart = i;
        named[maybeKey] = readValue();
        if (i === valStart && i < n && cleaned[i] !== ',' && cleaned[i] !== ')') {
          errors.push(`Unexpected character "${cleaned[i]}" after "${maybeKey}:" in ${name}()`);
          i++;
          continue;
        }
      } else {
        i = saved;
        const valStart = i;
        positional.push(readValue());
        if (i === valStart) {
          errors.push(`Unexpected character "${cleaned[i]}" in ${name}()`);
          i++;
          continue;
        }
      }
      skipWSAndComments();
      if (cleaned[i] === ',') i++;
    }
    if (!closed) {
      errors.push(`Expected ")" to close ${name}()`);
    }

    if (!SUPPORTED_PRIMITIVES.has(name)) {
      errors.push(`Unknown call "${name}()"`);
      continue;
    }

    const normalized = normalizeCall(name, positional, named, errors);
    if (normalized) calls.push(normalized);
  }

  return { calls, errors };
}

function clampCoord(v, fallback = 500) {
  const num = Number(v);
  if (!Number.isFinite(num)) return fallback;
  return Math.max(0, Math.min(1000, num));
}

function clampSize(v, fallback = 120) {
  const num = Number(v);
  if (!Number.isFinite(num)) return fallback;
  return Math.max(12, Math.min(1000, num));
}

function normalizeCall(name, pos, named, errors) {
  if (name === 'say') {
    const text = String(named.text ?? pos[0] ?? '').trim();
    if (!text) return null;
    return { type: 'say', text };
  }

  if (name === 'clear') {
    return { type: 'clear' };
  }

  if (name === 'point' || name === 'point_on_screen') {
    const x = clampCoord(named.x ?? pos[0], 500);
    const y = clampCoord(named.y ?? pos[1], 500);
    const label = String(named.label ?? pos[2] ?? '').trim();
    return { type: 'point', x, y, label };
  }

  if (name === 'ring' || name === 'frame') {
    const x = clampCoord(named.x ?? pos[0], 300);
    const y = clampCoord(named.y ?? pos[1], 300);
    const w = clampSize(named.w ?? named.width ?? pos[2], 180);
    const h = clampSize(named.h ?? named.height ?? pos[3], 80);
    const label = String(named.label ?? pos[4] ?? '').trim();
    return { type: name, x, y, w, h, label };
  }

  if (name === 'arrow') {
    const from = Array.isArray(named.from) ? named.from : Array.isArray(pos[0]) ? pos[0] : [pos[0], pos[1]];
    const to = Array.isArray(named.to) ? named.to : Array.isArray(pos[1]) ? pos[1] : [pos[2], pos[3]];
    if (!from || !to || from.length < 2 || to.length < 2) {
      errors.push('arrow() expects from: [x1, y1], to: [x2, y2]');
      return null;
    }
    const label = String(named.label ?? (Array.isArray(pos[0]) ? pos[2] : pos[4]) ?? '').trim();
    const curve = Number.isFinite(Number(named.curve)) ? Number(named.curve) : undefined;
    return {
      type: 'arrow',
      from: [clampCoord(from[0], 200), clampCoord(from[1], 200)],
      to: [clampCoord(to[0], 600), clampCoord(to[1], 400)],
      label,
      curve,
    };
  }

  return null;
}

/**
 * Estimates natural speech duration (seconds) for a say() line at ~155 wpm.
 */
export function estimateSpeechDuration(text, rate = 1) {
  const words = (text || '').trim().split(/\s+/).filter(Boolean).length;
  const base = Math.max(1.35, (words / 2.65) + 0.45);
  return base / Math.max(0.5, Math.min(2.0, rate));
}

/**
 * Groups parsed calls into beats. Each say() opens a new beat k.
 * Marks emitted before any say() attach to beat 0 (silent intro beat).
 */
export function buildBeats(calls, speechRate = 1) {
  const beats = [];
  let current = null;
  let markUid = 1;

  for (const call of calls) {
    if (call.type === 'say') {
      current = {
        index: beats.length,
        text: call.text,
        duration: estimateSpeechDuration(call.text, speechRate),
        marks: [],
      };
      beats.push(current);
    } else {
      if (!current) {
        current = {
          index: 0,
          text: '',
          duration: 1.6 / Math.max(0.5, speechRate),
          marks: [],
        };
        beats.push(current);
      }
      current.marks.push({
        ...call,
        id: `m${markUid++}`,
        beatIndex: current.index,
        seed: (markUid * 2654435761) >>> 0,
      });
    }
  }

  // Compute cumulative timeline offsets for scrubbing & playback.
  let t = 0;
  for (const beat of beats) {
    beat.startTime = t;
    beat.endTime = t + beat.duration;
    t = beat.endTime;
  }

  return { beats, totalDuration: t };
}

/**
 * Computes mark draw-in timing and Beat-TTL opacity at any point `time` on the timeline.
 * Honors:
 *   - Beat stagger: marks in beat k stagger across beat duration D (draw-in clamped 0.24s..0.72s)
 *   - clear(): immediately dismisses all prior marks at its trigger time
 *   - Beat TTL: active beat k = 1.0, k-1 = 0.84, k-2 = 0.34, k-3 = fades out (0.25s)
 *   - Reduced motion: draw-in becomes crisp 0.12s opacity fade
 */
export function evaluateTimeline(beats, time, options = {}) {
  const {
    reducedMotion = false,
    scrollInvalidatedAt = null,
    bargeInAt = null,
    keepContextBeats = 2,
  } = options;

  if (!beats.length) {
    return { activeBeatIndex: -1, activeBeat: null, beatProgress: 0, visibleMarks: [], clearedReason: null };
  }

  const effectiveTime = Math.max(0, time);

  // Determine current active beat k.
  let activeBeatIndex = beats.length - 1;
  for (let b = 0; b < beats.length; b++) {
    if (effectiveTime < beats[b].endTime || b === beats.length - 1) {
      activeBeatIndex = b;
      break;
    }
  }

  const activeBeat = beats[activeBeatIndex];
  const beatProgress = activeBeat.duration > 0
    ? Math.max(0, Math.min(1, (effectiveTime - activeBeat.startTime) / activeBeat.duration))
    : 1;

  // Check if scroll or barge-in occurred.
  const interruptTime = Math.min(
    scrollInvalidatedAt ?? Infinity,
    bargeInAt ?? Infinity,
  );
  const interrupted = Number.isFinite(interruptTime) && effectiveTime >= interruptTime;
  const interruptFade = interrupted
    ? Math.max(0, 1 - (effectiveTime - interruptTime) / 0.24)
    : 1;

  const clearedReason = interrupted
    ? (scrollInvalidatedAt !== null && scrollInvalidatedAt <= (bargeInAt ?? Infinity)
        ? 'scroll'
        : 'barge-in')
    : null;

  // Collect all marks up through activeBeatIndex, respecting clear() barriers.
  let lastClearTime = -1;
  const scheduled = [];

  for (let b = 0; b <= activeBeatIndex; b++) {
    const beat = beats[b];
    const count = Math.max(beat.marks.length, 1);
    // Reserve ~10% lead-in after speech starts so the voice lands first, then stagger cleanly.
    const leadIn = Math.min(0.18, beat.duration * 0.1);
    const usable = Math.max(0.3, beat.duration * 0.82);
    const step = usable / count;

    beat.marks.forEach((mark, idx) => {
      const triggerAt = beat.startTime + leadIn + idx * step;
      if (effectiveTime < triggerAt) return;

      if (mark.type === 'clear') {
        lastClearTime = triggerAt;
        return;
      }

      const drawDuration = reducedMotion
        ? 0.12
        : Math.max(0.26, Math.min(0.68, step * 0.72));

      scheduled.push({ mark, beat, triggerAt, drawDuration });
    });
  }

  const visibleMarks = [];
  for (const item of scheduled) {
    const { mark, triggerAt, drawDuration } = item;

    // Fade out marks that existed before a clear() call.
    let clearFade = 1;
    if (lastClearTime > triggerAt) {
      clearFade = Math.max(0, 1 - (effectiveTime - lastClearTime) / 0.22);
      if (clearFade <= 0.005) continue;
    }

    const elapsed = effectiveTime - triggerAt;
    const rawProgress = Math.max(0, Math.min(1, elapsed / drawDuration));
    // Smooth easeOutCubic for stroke draw-in.
    const drawProgress = reducedMotion ? 1 : 1 - Math.pow(1 - rawProgress, 3);
    const entranceOpacity = reducedMotion ? rawProgress : Math.min(1, rawProgress * 3.5);

    // Beat-TTL dimming: k = 1.0, k-1 = 0.84, k-2 = 0.34, k-3+ fades out over 0.25s.
    const age = activeBeatIndex - mark.beatIndex;
    let ttlOpacity = 1;
    if (age === 1) ttlOpacity = 0.84;
    else if (age === 2) ttlOpacity = keepContextBeats >= 2 ? 0.34 : 0;
    else if (age >= 3) {
      const fadeBeat = beats[mark.beatIndex + 3];
      const sinceExpire = fadeBeat ? Math.max(0, effectiveTime - fadeBeat.startTime) : 1;
      ttlOpacity = Math.max(0, 0.34 * (1 - sinceExpire / 0.25));
    }

    const opacity = entranceOpacity * ttlOpacity * clearFade * interruptFade;
    if (opacity <= 0.005) continue;

    // Label enters slightly after stroke starts so the eye follows the mark first.
    const labelProgress = reducedMotion
      ? rawProgress
      : Math.max(0, Math.min(1, (rawProgress - 0.35) / 0.45));

    visibleMarks.push({
      mark,
      isActiveBeat: age === 0 && !interrupted,
      age,
      drawProgress,
      rawProgress,
      drawDuration,
      labelProgress,
      opacity,
      elapsed,
    });
  }

  return {
    activeBeatIndex,
    activeBeat,
    beatProgress,
    visibleMarks,
    clearedReason,
  };
}
