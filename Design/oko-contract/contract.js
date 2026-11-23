(() => {
  const INK = '#F4F3EE';
  const ATTENTION = '#F2B25C';
  const SUCCESS = '#71D69A';
  const CITRUS = ['#FFE42A', '#B9F522', '#55F094', '#21D9EF'];
  const AURORA = ['#63F5B5', '#42D7F5', '#8E8CFF', '#E88DFF'];
  const SODIUM = ['#FFB07A', '#FF7CA6', '#A283FF', '#6CC4FF'];
  const WALK = [[0,1],[1,0],[1,1],[2,0],[2,1],[1,2],[1,1],[0,2]];

  // Locked to user's tuned Thinking geometry
  const tuned = {
    pitch: 4.20,
    dot: 0.90,
    stroke: 1.70,
    bloom: 1.00,
    speed: 0.27,
  };

  let strokeVariant = 'pen_random_loop'; // 'pen_random_loop' | 'pen_loop' | 'pen_nib_outline'
  let waitVariant = 'arrow_outline';     // 'arrow_outline' | 'arrow_sweep' | 'arrow_ring_check'

  // --- EXACT CANONICAL CURSOR FROM Design/cursor/arrow.js ---
  const OKO_ARROW_PATH = (() => {
    const units = 24, arrowSize = 22, radius = 3.5;
    const tip = [0, 0], shoulder = [24, 12.7], elbow = [11.8, 14.8], foot = [4.1, 24];
    const dir = (a, b) => {
      const dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy);
      return [dx / len, dy / len];
    };
    const centerOffset = (before, corner, after) => {
      const a = dir(corner, before), b = dir(corner, after);
      const sine = Math.abs(a[0] * b[1] - a[1] * b[0]);
      return [(a[0] + b[0]) / sine, (a[1] + b[1]) / sine];
    };
    const shoulderLoss = -centerOffset(tip, shoulder, elbow)[0] - 1;
    const footLoss = -centerOffset(elbow, foot, tip)[1] - 1;
    const tipCenter = centerOffset(foot, tip, shoulder);
    const tipAxis = dir(tip, tipCenter);
    const r = radius * units / arrowSize;
    const ax = (tipAxis[0] - tipCenter[0]) * r;
    const ay = (tipAxis[1] - tipCenter[1]) * r;
    const widthLoss = shoulderLoss + tipCenter[0] - 1;
    const heightLoss = footLoss + tipCenter[1] - 1;
    const exp = 1 + Math.min(widthLoss, heightLoss) * r / units;
    const [b, c, d] = [shoulder, elbow, foot].map(([x, y]) => [x * exp + ax, y * exp + ay]);
    const p = new Path2D();
    p.moveTo((ax + b[0]) / 2, (ay + b[1]) / 2);
    p.arcTo(b[0], b[1], c[0], c[1], r);
    p.arcTo(c[0], c[1], d[0], d[1], r * 1.3);
    p.arcTo(d[0], d[1], ax, ay, r);
    p.arcTo(ax, ay, b[0], b[1], r);
    p.closePath();
    return p;
  })();

  const STROKE_CONCEPTS = [
    {
      id: 'pen_random_loop',
      tag: 'CONCEPT A · IMPROVED LOOP',
      title: 'Pen.js Light-Nib · Varied Random Gestures',
      desc: 'Draws a continuous shuffled loop of 7 organic hand-drawn gestures (ring, curved arrow, frame, underline, figure-8, check flourish, wave) with subtle angle/scale jitter, glowing nib head, and cool-down into ink.',
    },
    {
      id: 'pen_loop',
      tag: 'CONCEPT B · SINGLE MARK',
      title: 'Pen.js Light-Nib · Superellipse Ring Only',
      desc: 'Focused single-gesture version: Oko’s glowing gradient nib continuously draws a hand-drawn superellipse ring with 34° overshoot and cool-down.',
    },
    {
      id: 'pen_nib_outline',
      tag: 'CONCEPT C · 1.5 PX NIB',
      title: 'Fine 1.5 px Nib Outline + Cooling Ink',
      desc: 'Minimal 1.5 px outlined nib carrying the glowing tip along a tapered stroke inside the 16×16 grid.',
    },
  ];

  const WAIT_CONCEPTS = [
    {
      id: 'arrow_outline',
      tag: 'CONCEPT A · CANONICAL ARROW',
      title: 'Oko Arrow Outline → Solid Click Detent',
      desc: 'Uses the exact rounded Design/cursor/arrow.js silhouette as a calm outline hovering over a soft target dot. The instant you click, it snaps solid warm-white with a press detent and tip ripple.',
    },
    {
      id: 'arrow_sweep',
      tag: 'CONCEPT B · ARROW.JS SWEEP',
      title: 'Oko Arrow + Light Sweep → Click Ripple',
      desc: 'Exact arrow.js rimmed dark cursor with a soft traveling light sheen across its face while waiting for you; your click lands a physical press detent and crisp ripple.',
    },
    {
      id: 'arrow_ring_check',
      tag: 'CONCEPT C · ARROW → CHECK',
      title: 'Oko Arrow Over Target → Click & Check',
      desc: 'Exact arrow.js cursor poised calmly over a breathing target ring; when you click, it taps down with a ripple and cleanly resolves into Oko’s single-stroke checkmark.',
    },
  ];

  const ACTIONS = [
    {
      id: 'thinking',
      label: 'Thinking (Tuned)',
      badge: 'LIVE WORK',
      title: 'Thinking — Tuned Inference Trace',
      desc: 'Locked to your tuned values: 4.20 pitch, 0.90 dot radius, 1.70 filament stroke, 1.00 bloom, 0.27 s cadence.',
      eyePose: 'thinking',
      cueLabel: '',
      triggerLabel: 'Pulse cycle',
      contract: {
        kind: 'phase: .working',
        eyes: 'Soft focused scan',
        glyph: 'SignatureThinkingIcon (4.20 / 0.90 / 1.70)',
        cue: 'Compact wing only',
      },
    },
    {
      id: 'sketch',
      label: 'Strokes / Pen',
      badge: 'STAGE · STROKES',
      title: 'Strokes — Random Gesture Loop (pen.js)',
      desc: 'Oko’s luminous light-nib sketches varied hand-drawn gestures in a shuffled loop, cooling from gradient light into warm-white ink.',
      eyePose: 'sketch',
      cueLabel: '',
      triggerLabel: 'Next random gesture',
      contract: {
        kind: 'ring, frame, arrow, highlight, line, text',
        eyes: '.sketch tracking glance',
        glyph: 'SignaturePenStrokeIcon (random gesture loop)',
        cue: 'Compact wing while drawing',
      },
    },
    {
      id: 'wait_click',
      label: 'wait_for(click)',
      badge: 'STAGE · GUIDED WAIT',
      title: 'wait_for(click) — Canonical Oko Cursor',
      desc: 'Uses the exact Design/cursor/arrow.js rounded cursor. Click the button to feel your click land on the right wing.',
      eyePose: 'wait',
      cueLabel: '',
      triggerLabel: 'Click here to satisfy wait_for()',
      isWait: true,
      contract: {
        kind: 'wait_for(click | key | app_switch)',
        eyes: 'Attentive wait → satisfied nod',
        glyph: 'Canonical arrow.js cursor → click ack',
        cue: 'Right-wing ack ("Clicked")',
      },
    },
    {
      id: 'say',
      label: 'say()',
      badge: 'STAGE · VOICE',
      title: 'say() — Beat-Synced Citrus Tide Signal',
      desc: 'Driven directly by StagePacer beats so the right wing stays alive with Citrus Tide bars and soft speaking eye cadence.',
      eyePose: 'speaking',
      cueLabel: '',
      triggerLabel: 'Next speech beat',
      contract: {
        kind: 'OkoActionKind.say',
        eyes: '.speaking rhythmic blink',
        glyph: 'IslandSignal (Citrus Tide)',
        cue: 'Compact wing during speech',
      },
    },
    {
      id: 'copy',
      label: 'copy_to_clipboard',
      badge: 'DESKTOP · CLIPBOARD',
      title: 'copy_to_clipboard() — Capsule-to-Check Morph',
      desc: 'Approved: bespoke SignatureCopyIcon morphing smoothly into a crisp checkmark.',
      eyePose: 'done',
      cueLabel: 'Copied',
      triggerLabel: 'Trigger copy morph',
      contract: {
        kind: 'OkoActionKind.copyToClipboard',
        eyes: 'Quick satisfied nod',
        glyph: 'SignatureCopyIcon (morph → check)',
        cue: 'Tight "Copied" cue or pure morph',
      },
    },
    {
      id: 'insert',
      label: 'insert_here',
      badge: 'DESKTOP · INSERT',
      title: 'insert_here() — Caret Drop-In',
      desc: 'Approved: eyes glance down while the insertion beam drops into the baseline alongside the destination app badge.',
      eyePose: 'lookDown',
      cueLabel: 'Inserted',
      triggerLabel: 'Replay drop-in',
      contract: {
        kind: 'OkoActionKind.insertHere',
        eyes: '.lookDown glance',
        glyph: 'SignatureInsertIcon + 18 pt app icon',
        cue: '"Inserted" + destination app badge',
      },
    },
    {
      id: 'click',
      label: 'click()',
      badge: 'DESKTOP · INPUT',
      title: 'click() — Existing SignaturePointerIcon',
      desc: 'Approved: reuses Oko’s exact rounded arrow.js cursor with tip contact ripple.',
      eyePose: 'point',
      cueLabel: '',
      triggerLabel: 'Fire click detent',
      contract: {
        kind: 'OkoActionKind.quickClick',
        eyes: '.point directed glance',
        glyph: 'SignaturePointerIcon (arrow.js)',
        cue: 'Compact wing + tip ripple',
      },
    },
    {
      id: 'type',
      label: 'type_text()',
      badge: 'DESKTOP · INPUT',
      title: 'type_text() — Live Caret & Ink Pills',
      desc: 'Approved: vertical caret steps across two lines laying down warm-white text pills.',
      eyePose: 'type',
      cueLabel: '',
      triggerLabel: 'Replay typing burst',
      contract: {
        kind: 'OkoActionKind.quickTypeText',
        eyes: '.type horizontal scan',
        glyph: 'SignatureTypeIcon (20 pt)',
        cue: 'Compact wing while typing',
      },
    },
    {
      id: 'key',
      label: 'press_key()',
      badge: 'DESKTOP · INPUT',
      title: 'press_key() — Tactile Keycap Detent',
      desc: 'Chamfered mini keycap depresses with a crisp flash for keyboard shortcuts.',
      eyePose: 'done',
      cueLabel: '',
      triggerLabel: 'Press keycap',
      contract: {
        kind: 'OkoActionKind.quickPressKey',
        eyes: 'Quick tap beat',
        glyph: 'SignatureKeycapIcon (20 pt)',
        cue: 'Compact wing keycap press',
      },
    },
  ];

  let activeId = 'sketch';
  let triggerTime = 0;
  let gestureSeedOffset = 0;
  let waitMatchedAt = null;
  let conceptWaitMatched = { arrow_outline: -10, arrow_sweep: -10, arrow_ring_check: -10 };
  let copyMorphStart = 0;

  function lerp(a, b, t) { return a + (b - a) * t; }
  function clamp(v, lo, hi) { return Math.min(hi, Math.max(lo, v)); }
  function easeOutCubic(x) { const u = 1 - clamp(x, 0, 1); return 1 - u * u * u; }
  function easeInOutCubic(x) { const c = clamp(x, 0, 1); return c < 0.5 ? 4 * c * c * c : 1 - Math.pow(-2 * c + 2, 3) / 2; }

  // Deterministic pseudo-random per gesture index so every cycle feels fresh & organic
  function hash01(n) {
    const x = Math.sin(n * 127.1 + 311.7) * 43758.5453;
    return x - Math.floor(x);
  }

  function dynamicPalette(t) {
    const sets = [CITRUS, AURORA, SODIUM];
    return sets[Math.floor((t * 0.22) % sets.length)];
  }

  function roundPill(ctx, x, y, w, h) {
    const r = Math.min(w, h) / 2;
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, r);
    ctx.fill();
  }

  function hexToRgb(hex) {
    const v = parseInt(hex.slice(1), 16);
    return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
  }

  function mixColor(hexA, hexB, f) {
    const a = hexToRgb(hexA), b = hexToRgb(hexB);
    return `rgb(${Math.round(lerp(a[0], b[0], f))},${Math.round(lerp(a[1], b[1], f))},${Math.round(lerp(a[2], b[2], f))})`;
  }

  // --- LEFT WING: SIGNATURE EYES ---
  function drawEyes(ctx, w, h, t, pose) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const scale = Math.min(w / 28, h / 26);
    ctx.translate(w / 2, h / 2);
    ctx.scale(scale, scale);

    const blinkCycle = t % 4.2;
    const blink = (blinkCycle > 3.92 && blinkCycle < 4.08)
      ? Math.sin(((blinkCycle - 3.92) / 0.16) * Math.PI) : 0;

    let lx = -5.1, rx = 5.1, ly = 0, ry = 0;
    let lw = 5.6, lh = 9.2, rw = 5.6, rh = 9.2;
    let color = INK;

    if (pose === 'thinking') {
      const sway = Math.sin(t * 1.9) * 1.1;
      lx += sway; rx += sway; ly -= 0.4; ry -= 0.4;
    } else if (pose === 'sketch') {
      lx += Math.sin(t * 2.7) * 1.45; rx += Math.sin(t * 2.7) * 1.45;
      ly += Math.cos(t * 2.7) * 0.75 + 0.35; ry += Math.cos(t * 2.7) * 0.75 + 0.35;
      lh = 8.4; rh = 8.4;
    } else if (pose === 'speaking') {
      const bob = Math.sin(t * 6.5) * 0.6;
      lh = 8.8 + bob; rh = 8.8 + bob;
    } else if (pose === 'wait') {
      if (waitMatchedAt !== null && t - waitMatchedAt < 1.1) {
        const u = clamp((t - waitMatchedAt) / 0.30, 0, 1);
        const hop = Math.sin(u * Math.PI) * -1.7;
        ly += hop; ry += hop;
      } else {
        const breath = Math.sin(t * 2.0) * 0.35;
        ly += 0.4 + breath * 0.3; ry += 0.4 + breath * 0.3;
        lx += 0.8; rx += 0.8;
        const grad = ctx.createLinearGradient(0, -6, 0, 6);
        grad.addColorStop(0, INK);
        grad.addColorStop(0.55, INK);
        grad.addColorStop(1, ATTENTION);
        color = grad;
      }
    } else if (pose === 'lookDown') {
      const dt = (t - triggerTime) % 2.4;
      const dip = dt < 0.7 ? Math.sin((dt / 0.7) * Math.PI) : 0;
      ly += 2.6 * dip; ry += 2.6 * dip; lh = 9.2 - 1.4 * dip; rh = 9.2 - 1.4 * dip;
    } else if (pose === 'point') {
      lx += 1.4; rx += 1.4; ly += 0.6; ry += 0.6;
    } else if (pose === 'type') {
      const scan = Math.sin(t * 5.2) * 1.5;
      lx += scan; rx += scan; ly += 0.8; ry += 0.8; lh = 8.0; rh = 8.0;
    } else if (pose === 'done') {
      const dt = (t - triggerTime) % 2.2;
      const nod = dt < 0.45 ? Math.sin((dt / 0.45) * Math.PI) : 0;
      ly -= 1.3 * nod; ry -= 1.3 * nod;
    }

    lh = Math.max(1.6, lh * (1 - 0.86 * blink));
    rh = Math.max(1.6, rh * (1 - 0.86 * blink));
    ctx.fillStyle = color;
    roundPill(ctx, lx - lw / 2, ly - lh / 2, lw, lh);
    roundPill(ctx, rx - rw / 2, ry - rh / 2, rw, rh);
    ctx.restore();
  }

  // --- 1. THINKING ICON ---
  function drawThinking(ctx, w, h, t, cfg) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);

    const raw = t / cfg.speed;
    const idx = Math.floor(raw), f = raw - idx;
    const u = idx + f - 0.68 * Math.sin(2 * Math.PI * f) / (2 * Math.PI);
    const tail = u - 1.65, head = u;

    const gridPt = (c, r) => [8 + (c - 1) * cfg.pitch, 8 + (r - 1) * cfg.pitch];
    const wrap8 = (v) => ((v % 8) + 8) % 8;
    const walkPt = (pos) => {
      const p = wrap8(pos), i = Math.floor(p) % 8, fr = p - Math.floor(p);
      const a = gridPt(WALK[i][0], WALK[i][1]);
      const b = gridPt(WALK[(i + 1) % 8][0], WALK[(i + 1) % 8][1]);
      return [a[0] + (b[0] - a[0]) * fr, a[1] + (b[1] - a[1]) * fr];
    };

    const colors = dynamicPalette(t);
    const radAngle = (-45 + (t * 48) % 360) * Math.PI / 180;
    const dx = 7 * Math.cos(radAngle), dy = 7 * Math.sin(radAngle);
    const grad = ctx.createLinearGradient(8 - dx, 8 - dy, 8 + dx, 8 + dy);
    colors.forEach((c, i) => grad.addColorStop(i / (colors.length - 1), c));

    ctx.fillStyle = INK;
    ctx.globalAlpha = 0.22;
    for (let r = 0; r < 3; r++) {
      for (let c = 0; c < 3; c++) {
        const [px, py] = gridPt(c, r);
        ctx.beginPath(); ctx.arc(px, py, cfg.dot, 0, Math.PI * 2); ctx.fill();
      }
    }

    ctx.globalAlpha = 0.98;
    ctx.strokeStyle = grad;
    ctx.lineWidth = cfg.stroke;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    const [sx, sy] = walkPt(tail);
    ctx.moveTo(sx, sy);
    for (let k = Math.floor(tail) + 1; k <= Math.floor(head); k++) {
      const [kx, ky] = walkPt(k); ctx.lineTo(kx, ky);
    }
    const [hx, hy] = walkPt(head);
    ctx.lineTo(hx, hy);
    ctx.stroke();

    const energy = new Array(9).fill(0);
    for (let k = 0; k < WALK.length; k++) {
      const behind = wrap8(head - k), ahead = 8 - behind;
      const focal = Math.max(0, 1 - Math.min(behind, ahead) / 0.5);
      const trail = behind < 2.3 ? (1 - behind / 2.3) * 0.58 : 0;
      const cellIdx = WALK[k][1] * 3 + WALK[k][0];
      energy[cellIdx] = Math.max(energy[cellIdx], focal, trail);
    }
    ctx.fillStyle = grad;
    for (let cell = 0; cell < 9; cell++) {
      if (energy[cell] <= 0.01) continue;
      const [px, py] = gridPt(cell % 3, Math.floor(cell / 3));
      const rad = cfg.dot + cfg.bloom * energy[cell];
      ctx.globalAlpha = energy[cell];
      ctx.beginPath(); ctx.arc(px, py, rad, 0, Math.PI * 2); ctx.fill();
    }
    ctx.restore();
  }

  // --- PEN.JS LUMINOUS STROKE RENDERER ---
  function renderPenJsStroke(ctx, points, drawP, coolP, fadeP, palette) {
    if (points.length < 2 || drawP <= 0.01) return null;
    const totalSegs = points.length - 1;
    const headF = drawP * totalSegs;
    const headIdx = Math.min(totalSegs, Math.ceil(headF));
    const headSpan = totalSegs * 0.40;

    for (let i = 0; i < headIdx; i++) {
      const p0 = points[i];
      const p1 = (i === headIdx - 1 && headF < headIdx)
        ? [lerp(points[i][0], points[i + 1][0], headF - i), lerp(points[i][1], points[i + 1][1], headF - i)]
        : points[i + 1];

      const u = i / totalSegs;
      const taper = u < 0.14 ? lerp(0.48, 1.0, u / 0.14) : (u > 0.86 ? lerp(1.0, 0.56, (u - 0.86) / 0.14) : 1.0);
      const distFromHead = Math.max(0, headF - i);
      const heat = clamp(1 - distFromHead / headSpan, 0, 1) * (1 - coolP);

      const paletteColor = palette[Math.min(palette.length - 1, Math.floor((1 - heat) * (palette.length - 1)))];
      ctx.strokeStyle = heat > 0.04 ? mixColor(INK, paletteColor, heat) : INK;
      ctx.globalAlpha = lerp(0.86, 1.0, heat) * fadeP;
      ctx.lineWidth = (1.6 + 0.35 * heat) * taper;
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.beginPath();
      ctx.moveTo(p0[0], p0[1]);
      ctx.lineTo(p1[0], p1[1]);
      ctx.stroke();
    }

    const i0 = Math.min(totalSegs - 1, Math.floor(headF));
    const frac = headF - i0;
    const nibX = lerp(points[i0][0], points[i0 + 1][0], clamp(frac, 0, 1));
    const nibY = lerp(points[i0][1], points[i0 + 1][1], clamp(frac, 0, 1));

    const nibHeat = (1 - coolP) * fadeP;
    if (nibHeat > 0.02) {
      const glow = ctx.createRadialGradient(nibX, nibY, 0.2, nibX, nibY, 3.1);
      glow.addColorStop(0, palette[0]);
      glow.addColorStop(0.45, palette[2] + '88');
      glow.addColorStop(1, 'rgba(0,0,0,0)');
      ctx.fillStyle = glow;
      ctx.globalAlpha = 0.90 * nibHeat;
      ctx.beginPath();
      ctx.arc(nibX, nibY, 3.1, 0, Math.PI * 2);
      ctx.fill();

      ctx.fillStyle = '#FFFFFF';
      ctx.globalAlpha = 0.98 * nibHeat;
      ctx.beginPath();
      ctx.arc(nibX, nibY, 0.95, 0, Math.PI * 2);
      ctx.fill();
    }
    return [nibX, nibY];
  }

  // --- 7 VARIED ORGANIC GESTURE GENERATORS (EACH WITH SUBTLE ORGANIC JITTER) ---
  function transformPoints(pts, seed) {
    const angle = (hash01(seed * 3.1) - 0.5) * 0.24; // +-7 deg organic tilt
    const scale = 0.92 + hash01(seed * 5.7) * 0.14;
    const ox = (hash01(seed * 7.3) - 0.5) * 0.8;
    const oy = (hash01(seed * 9.1) - 0.5) * 0.8;
    const ca = Math.cos(angle), sa = Math.sin(angle);
    return pts.map(([x, y]) => {
      const dx = (x - 8) * scale, dy = (y - 8) * scale;
      return [8 + ox + dx * ca - dy * sa, 8 + oy + dx * sa + dy * ca];
    });
  }

  function buildGesture(kind, seed) {
    const pts = [];
    if (kind === 0) {
      // 1. Hand-drawn superellipse ring (34° overshoot)
      const startA = -Math.PI * 0.72 + (hash01(seed) - 0.5) * 0.6;
      const sweep = Math.PI * 2 + (34 * Math.PI / 180);
      const rx = 5.1, ry = 4.6, exp = 2 / 2.6;
      for (let i = 0; i <= 42; i++) {
        const u = i / 42, a = startA + sweep * u, g = 1 + 0.08 * (u - 0.5);
        const ca = Math.cos(a), sa = Math.sin(a);
        pts.push([8 + Math.sign(ca) * Math.pow(Math.abs(ca), exp) * rx * g,
                  8 + Math.sign(sa) * Math.pow(Math.abs(sa), exp) * ry * g]);
      }
    } else if (kind === 1) {
      // 2. Curved pointer arrow (single continuous flourish with head)
      for (let i = 0; i <= 20; i++) {
        const u = i / 20;
        pts.push([2.6 + u * 9.6, 11.4 - Math.sin(u * Math.PI * 0.85) * 4.8 - u * 2.2]);
      }
      // Crisp arrowhead loop
      pts.push([9.4, 4.2], [12.2, 4.4], [11.6, 7.6]);
    } else if (kind === 2) {
      // 3. Rounded hand-drawn frame / box
      const corners = [[3.2, 4.0], [12.8, 3.8], [12.5, 12.2], [3.4, 12.0], [3.2, 4.6]];
      for (let seg = 0; seg < corners.length - 1; seg++) {
        const [x0, y0] = corners[seg], [x1, y1] = corners[seg + 1];
        for (let i = 0; i <= 9; i++) {
          const u = i / 9;
          const bow = Math.sin(u * Math.PI) * 0.35;
          pts.push([lerp(x0, x1, u) + (seg % 2 === 1 ? bow : 0),
                    lerp(y0, y1, u) + (seg % 2 === 0 ? -bow : 0)]);
        }
      }
    } else if (kind === 3) {
      // 4. Expressive double-wave highlight / scribble
      for (let i = 0; i <= 34; i++) {
        const u = i / 34;
        const x = 2.4 + u * 11.2;
        const y = 8.4 + Math.sin(u * Math.PI * 3.1) * 2.6 - u * 0.8;
        pts.push([x, y]);
      }
    } else if (kind === 4) {
      // 5. Continuous figure-8 / infinity loop
      for (let i = 0; i <= 44; i++) {
        const u = (i / 44) * Math.PI * 2;
        const x = 8 + Math.sin(u) * 5.2;
        const y = 8 + Math.sin(u * 2) * 3.1;
        pts.push([x, y]);
      }
    } else if (kind === 5) {
      // 6. Quick swooping underline + accent flick
      for (let i = 0; i <= 24; i++) {
        const u = i / 24;
        pts.push([2.3 + u * 11.4, 10.6 - Math.sin(u * Math.PI) * 1.45 - u * 0.9]);
      }
      for (let i = 1; i <= 10; i++) {
        const u = i / 10;
        pts.push([lerp(13.7, 5.0, u), lerp(9.7, 12.6, u) + Math.sin(u * Math.PI) * 0.5]);
      }
    } else {
      // 7. Spiral / lasso curl
      for (let i = 0; i <= 40; i++) {
        const u = i / 40;
        const a = u * Math.PI * 3.2 - 0.6;
        const r = lerp(1.3, 5.2, u);
        pts.push([8 + Math.cos(a) * r, 8 + Math.sin(a) * r * 0.92]);
      }
    }
    return transformPoints(pts, seed);
  }

  // Shuffled non-repeating gesture order
  const GESTURE_ORDER = [0, 3, 1, 4, 2, 5, 6];
  const RING_PTS = buildGesture(0, 1);

  // --- 2. PEN STROKES CONCEPTS ---
  function drawStrokeConcept(variant, ctx, w, h, t) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);

    const palette = dynamicPalette(t);

    if (variant === 'pen_random_loop') {
      const period = 1.65;
      const elapsed = Math.max(0, t - triggerTime);
      const step = Math.floor(elapsed / period) + gestureSeedOffset;
      const p = (elapsed % period) / period;
      const drawP = p < 0.56 ? easeInOutCubic(p / 0.56) : 1;
      const coolP = p < 0.56 ? 0 : easeOutCubic(clamp((p - 0.56) / 0.24, 0, 1));
      const fadeP = p < 0.84 ? 1 : 1 - easeOutCubic((p - 0.84) / 0.16);
      const kind = GESTURE_ORDER[((step % GESTURE_ORDER.length) + GESTURE_ORDER.length) % GESTURE_ORDER.length];
      const pts = buildGesture(kind, step + 1);
      renderPenJsStroke(ctx, pts, drawP, coolP, fadeP, palette);

    } else if (variant === 'pen_loop') {
      const period = 2.0;
      const p = (((t - triggerTime) % period) + period) % period / period;
      const drawP = p < 0.56 ? easeInOutCubic(p / 0.56) : 1;
      const coolP = p < 0.56 ? 0 : easeOutCubic(clamp((p - 0.56) / 0.26, 0, 1));
      const fadeP = p < 0.84 ? 1 : 1 - easeOutCubic((p - 0.84) / 0.16);
      renderPenJsStroke(ctx, RING_PTS, drawP, coolP, fadeP, palette);

    } else {
      const period = 2.0;
      const p = (((t - triggerTime) % period) + period) % period / period;
      const drawP = p < 0.58 ? easeInOutCubic(p / 0.58) : 1;
      const coolP = p < 0.58 ? 0 : easeOutCubic(clamp((p - 0.58) / 0.24, 0, 1));
      const fadeP = p < 0.84 ? 1 : 1 - easeOutCubic((p - 0.84) / 0.16);
      const pts = [];
      for (let i = 0; i <= 26; i++) {
        const u = i / 26;
        pts.push([2.4 + u * 8.2, 12.6 - Math.sin(u * Math.PI * 1.5) * 1.4]);
      }
      const nib = renderPenJsStroke(ctx, pts, drawP, coolP, fadeP, palette) || pts[0];
      ctx.save();
      ctx.translate(nib[0], nib[1]);
      ctx.rotate(-Math.PI / 4);
      ctx.strokeStyle = INK;
      ctx.globalAlpha = 0.92 * fadeP;
      ctx.lineWidth = 1.35;
      ctx.lineJoin = 'round';
      ctx.beginPath();
      ctx.moveTo(0.4, 0); ctx.lineTo(2.6, -1.65); ctx.lineTo(5.8, -1.0);
      ctx.lineTo(5.8, 1.0); ctx.lineTo(2.6, 1.65); ctx.closePath();
      ctx.stroke();
      ctx.restore();
    }
    ctx.restore();
  }

  // --- 3. WAIT_FOR CONCEPTS (ALL USING CANONICAL Design/cursor/arrow.js) ---
  function drawCanonicalArrow(ctx, tipX, tipY, arrowPtSize, mode, opts = {}) {
    const sc = arrowPtSize / 24;
    ctx.save();
    ctx.translate(tipX, tipY);
    ctx.scale(sc, sc);

    if (mode === 'outline') {
      ctx.strokeStyle = opts.stroke || INK;
      ctx.globalAlpha = opts.alpha ?? 0.88;
      ctx.lineWidth = (opts.lineWidth || 1.45) / sc;
      ctx.lineJoin = 'round';
      ctx.stroke(OKO_ARROW_PATH);
    } else if (mode === 'solid') {
      ctx.fillStyle = opts.fill || INK;
      ctx.globalAlpha = opts.alpha ?? 1.0;
      ctx.fill(OKO_ARROW_PATH);
    } else if (mode === 'sweep') {
      // Matches arrow.js dark body + traveling palette sweep + crisp white rim
      ctx.fillStyle = '#181B20';
      ctx.globalAlpha = opts.alpha ?? 1.0;
      ctx.fill(OKO_ARROW_PATH);

      const phase = opts.phase ?? 0;
      if (phase > 0 && phase < 1) {
        ctx.save();
        ctx.clip(OKO_ARROW_PATH);
        const colors = opts.colors || CITRUS;
        const center = 26 - 30 * phase;
        const grad = ctx.createLinearGradient(center - 9, center - 9, center + 9, center + 9);
        grad.addColorStop(0, 'rgba(0,0,0,0)');
        grad.addColorStop(0.32, colors[0]);
        grad.addColorStop(0.55, colors[2]);
        grad.addColorStop(0.75, colors[3]);
        grad.addColorStop(1, 'rgba(0,0,0,0)');
        ctx.globalAlpha = Math.sin(phase * Math.PI) * 0.9;
        ctx.fillStyle = grad;
        ctx.fillRect(-4, -4, 32, 32);
        ctx.restore();
      }

      ctx.strokeStyle = INK;
      ctx.globalAlpha = 0.94;
      ctx.lineWidth = 1.35 / sc;
      ctx.lineJoin = 'round';
      ctx.stroke(OKO_ARROW_PATH);
    }
    ctx.restore();
  }

  function drawWaitConcept(variant, ctx, w, h, t, matchedElapsed) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);

    const matched = matchedElapsed >= 0 && matchedElapsed < 1.35;
    const breath = 0.5 + 0.5 * Math.sin(t * 2.3);
    const tipX = 2.9, tipY = 2.5;

    if (variant === 'arrow_outline') {
      // Concept A: Exact arrow.js outline hovering over target -> snaps solid + tip ripple on click
      if (matched) {
        const u = clamp(matchedElapsed / 0.44, 0, 1);
        const detent = matchedElapsed < 0.26 ? Math.sin((matchedElapsed / 0.26) * Math.PI) : 0;

        // Expanding click ripple at tip
        ctx.strokeStyle = INK;
        ctx.globalAlpha = 0.85 * Math.pow(1 - u, 1.5);
        ctx.lineWidth = 1.3 - 0.5 * u;
        ctx.beginPath();
        ctx.arc(tipX, tipY, 0.7 + 3.2 * easeOutCubic(u), 0, Math.PI * 2);
        ctx.stroke();

        // Solid canonical arrow press
        drawCanonicalArrow(ctx, tipX + 0.45 * detent, tipY + 0.45 * detent, 11.4 * (1 - 0.08 * detent), 'solid', {
          fill: INK, alpha: 1,
        });
      } else {
        // Subtle warm amber target point under tip
        ctx.strokeStyle = ATTENTION;
        ctx.globalAlpha = 0.32 + 0.42 * breath;
        ctx.lineWidth = 1.2;
        ctx.beginPath();
        ctx.arc(tipX, tipY, 1.5 + 0.55 * breath, 0, Math.PI * 2);
        ctx.stroke();

        // Canonical rounded arrow.js outline poised gently
        const hover = 0.55 * breath;
        drawCanonicalArrow(ctx, tipX + 0.7 + hover, tipY + 0.7 + hover, 11.0, 'outline', {
          stroke: INK, alpha: 0.70 + 0.25 * breath, lineWidth: 1.35,
        });
      }

    } else if (variant === 'arrow_sweep') {
      // Concept B: Exact arrow.js rimmed cursor with traveling light sweep -> click detent + ripple
      if (matched) {
        const u = clamp(matchedElapsed / 0.44, 0, 1);
        const detent = matchedElapsed < 0.26 ? Math.sin((matchedElapsed / 0.26) * Math.PI) : 0;

        ctx.strokeStyle = INK;
        ctx.globalAlpha = 0.88 * Math.pow(1 - u, 1.5);
        ctx.lineWidth = 1.35 - 0.55 * u;
        ctx.beginPath();
        ctx.arc(tipX, tipY, 0.7 + 3.4 * easeOutCubic(u), 0, Math.PI * 2);
        ctx.stroke();

        drawCanonicalArrow(ctx, tipX + 0.45 * detent, tipY + 0.45 * detent, 11.6 * (1 - 0.09 * detent), 'solid', {
          fill: INK, alpha: 1,
        });
      } else {
        const sweepCycle = (t % 2.1) / 2.1;
        const sweepPhase = sweepCycle < 0.58 ? sweepCycle / 0.58 : 0;
        const floatY = Math.sin(t * 2.2) * 0.45;
        drawCanonicalArrow(ctx, tipX + 0.4, tipY + 0.4 + floatY, 11.5, 'sweep', {
          phase: sweepPhase, colors: dynamicPalette(t),
        });
      }

    } else {
      // Concept C: Canonical arrow.js poised over breathing target ring -> click tap -> check resolve
      if (matched) {
        if (matchedElapsed < 0.34) {
          // Phase 1: crisp tap detent + ripple
          const u = matchedElapsed / 0.34;
          const detent = Math.sin(u * Math.PI);
          ctx.strokeStyle = INK;
          ctx.globalAlpha = 0.85 * (1 - u);
          ctx.lineWidth = 1.3;
          ctx.beginPath();
          ctx.arc(tipX, tipY, 0.8 + 3.2 * easeOutCubic(u), 0, Math.PI * 2);
          ctx.stroke();

          drawCanonicalArrow(ctx, tipX + 0.5 * detent, tipY + 0.5 * detent, 11.2 * (1 - 0.10 * detent), 'solid', {
            fill: INK, alpha: 1 - Math.max(0, (u - 0.55) / 0.45),
          });
        } else {
          // Phase 2: clean Oko single-stroke check settle
          const cu = easeOutCubic(clamp((matchedElapsed - 0.32) / 0.26, 0, 1));
          ctx.strokeStyle = INK;
          ctx.globalAlpha = 1;
          ctx.lineWidth = 1.75;
          ctx.lineCap = 'round';
          ctx.lineJoin = 'round';
          ctx.beginPath();
          ctx.moveTo(3.8, 8.4);
          if (cu < 0.42) {
            const k = cu / 0.42;
            ctx.lineTo(lerp(3.8, 6.7, k), lerp(8.4, 11.2, k));
          } else {
            const k = (cu - 0.42) / 0.58;
            ctx.lineTo(6.7, 11.2);
            ctx.lineTo(lerp(6.7, 12.2, k), lerp(11.2, 5.2, k));
          }
          ctx.stroke();
        }
      } else {
        // Soft breathing target ring at tip + poised canonical arrow
        ctx.strokeStyle = INK;
        ctx.globalAlpha = 0.28 + 0.32 * breath;
        ctx.lineWidth = 1.25;
        ctx.beginPath();
        ctx.arc(tipX + 0.2, tipY + 0.2, 1.7 + 0.55 * breath, 0, Math.PI * 2);
        ctx.stroke();

        const hover = 0.5 * breath;
        drawCanonicalArrow(ctx, tipX + 0.7 + hover, tipY + 0.7 + hover, 10.8, 'solid', {
          fill: INK, alpha: 0.78 + 0.18 * breath,
        });
      }
    }

    ctx.restore();
  }

  // --- APPROVED SIGNATURE ICONS ---
  function drawSay(ctx, w, h, t) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);
    const rises = [6.2, 10.6, 12.6, 7.6];
    const barW = 2.35, pitch = 3.7, totalW = pitch * 3 + barW, left = (16 - totalW) / 2;
    const grad = ctx.createLinearGradient(left, 0, left + totalW, 0);
    CITRUS.forEach((c, i) => grad.addColorStop(i / 3, c));
    ctx.fillStyle = grad;
    rises.forEach((rise, i) => {
      const level = (Math.sin(t * 7.8 + i * 1.55) + 1) / 2;
      const bh = 3.2 + rise * level;
      roundPill(ctx, left + i * pitch, (16 - bh) / 2, barW, bh);
    });
    ctx.restore();
  }

  function drawCopy(ctx, w, h, t) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);
    const cyc = (t - copyMorphStart) % 2.4;
    const m = cyc < 0.5 ? 0 : cyc < 1.0 ? easeOutCubic((cyc - 0.5) / 0.36) : cyc < 1.9 ? 1 : 1 - easeOutCubic((cyc - 1.9) / 0.38);
    ctx.save();
    ctx.translate(lerp(12.2, 6.9, m), lerp(13.4, 11.1, m));
    ctx.rotate(m * Math.PI / 4);
    ctx.strokeStyle = m > 0.6 ? SUCCESS : INK;
    ctx.globalAlpha = lerp(0.55, 1.0, m);
    ctx.lineWidth = 1.85;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(-4.8, 0);
    ctx.arcTo(0, 0, 0, -8.4, Math.max(0.5, lerp(2.4, 0.5, m)));
    ctx.lineTo(0, -8.4);
    ctx.stroke();
    ctx.restore();
    const capA = clamp(1 - (m - 0.72) / 0.28, 0, 1);
    if (capA > 0.01) {
      const cw = Math.max(1.7, lerp(5.6, 1.7, m)), ch = Math.max(1.7, lerp(8.8, 1.7, m));
      const cx = lerp(6.0, 6.9, m), cy = lerp(6.0, 11.1, m);
      ctx.fillStyle = INK; ctx.globalAlpha = capA;
      roundPill(ctx, cx - cw / 2, cy - ch / 2, cw, ch);
    }
    ctx.restore();
  }

  function drawInsert(ctx, w, h, t) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);
    const cyc = (t - triggerTime) % 2.0;
    const drop = cyc < 0.45 ? easeOutCubic(cyc / 0.45) : 1;
    const flash = (cyc >= 0.42 && cyc < 0.85) ? Math.sin(((cyc - 0.42) / 0.43) * Math.PI) : 0;
    ctx.strokeStyle = INK; ctx.globalAlpha = 0.42 + 0.5 * flash; ctx.lineWidth = 1.8; ctx.lineCap = 'round';
    ctx.beginPath(); ctx.moveTo(2.4, 13.0); ctx.lineTo(13.6, 13.0); ctx.stroke();
    const yOff = (1 - drop) * -4.2;
    ctx.fillStyle = flash > 0.2 ? SUCCESS : INK; ctx.globalAlpha = 0.25 + 0.75 * drop;
    roundPill(ctx, 7.0, 2.2 + yOff, 2.0, 8.6);
    ctx.strokeStyle = flash > 0.2 ? SUCCESS : INK; ctx.lineWidth = 1.65;
    ctx.beginPath(); ctx.moveTo(5.2, 2.6 + yOff); ctx.lineTo(10.8, 2.6 + yOff); ctx.stroke();
    ctx.restore();
  }

  function drawClick(ctx, w, h, t) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);
    const raw = (t - triggerTime) % 1.45;
    const phase = raw < 0.46 ? raw / 0.46 : 0;
    const detent = phase > 0 ? Math.sin(phase * Math.PI) : 0;
    if (phase > 0.16) {
      const u = (phase - 0.16) / 0.84;
      ctx.strokeStyle = INK; ctx.globalAlpha = 0.78 * Math.pow(1 - u, 1.5); ctx.lineWidth = 1.15 - 0.45 * u;
      ctx.beginPath(); ctx.arc(2.8, 2.6, 0.55 + 2.1 * easeOutCubic(u), 0, Math.PI * 2); ctx.stroke();
    }
    drawCanonicalArrow(ctx, 2.8 + 0.4 * detent, 2.6 + 0.4 * detent, 11.4 * (1 - 0.09 * detent), 'solid', {
      fill: INK, alpha: 0.96,
    });
    ctx.restore();
  }

  function drawType(ctx, w, h, t) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);
    const p = ((t - triggerTime) % 1.5) / 1.5;
    const w1 = p < 0.45 ? lerp(1.5, 9.6, easeOutCubic(p / 0.45)) : 9.6;
    const w2 = p < 0.48 ? 0 : lerp(1.2, 7.2, easeOutCubic(clamp((p - 0.48) / 0.42, 0, 1)));
    ctx.fillStyle = INK; ctx.globalAlpha = 0.42; roundPill(ctx, 2.2, 3.6, w1, 2.1);
    ctx.globalAlpha = 0.96; if (w2 > 0.2) roundPill(ctx, 2.2, 8.6, w2, 2.1);
    const caretX = p < 0.48 ? 2.2 + w1 + 1.2 : 2.2 + w2 + 1.2;
    const caretY = p < 0.48 ? 2.6 : 7.6;
    ctx.globalAlpha = (Math.sin(t * 14) > -0.3) ? 1 : 0.35;
    roundPill(ctx, Math.min(13.2, caretX), caretY, 1.7, 4.2);
    ctx.restore();
  }

  function drawKeycap(ctx, w, h, t) {
    ctx.clearRect(0, 0, w, h);
    ctx.save();
    const s = Math.min(w, h) / 16;
    ctx.translate((w - 16 * s) / 2, (h - 16 * s) / 2);
    ctx.scale(s, s);
    const raw = (t - triggerTime) % 1.4;
    const press = raw < 0.36 ? Math.sin((raw / 0.36) * Math.PI) : 0;
    const yOff = 1.4 * press;
    ctx.strokeStyle = INK; ctx.globalAlpha = 0.32; ctx.lineWidth = 1.5;
    ctx.beginPath(); ctx.roundRect(2.2, 4.4, 11.6, 9.2, 2.6); ctx.stroke();
    ctx.fillStyle = press > 0.35 ? INK : 'rgba(244, 243, 238, 0.14)';
    ctx.strokeStyle = INK; ctx.globalAlpha = 0.96; ctx.lineWidth = 1.55;
    ctx.beginPath(); ctx.roundRect(2.2, 2.4 + yOff, 11.6, 9.0, 2.5); ctx.fill(); ctx.stroke();
    ctx.strokeStyle = press > 0.35 ? '#000' : INK; ctx.lineWidth = 1.5; ctx.lineCap = 'round'; ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(10.2, 5.2 + yOff); ctx.lineTo(10.2, 7.6 + yOff); ctx.lineTo(5.8, 7.6 + yOff);
    ctx.moveTo(7.1, 6.3 + yOff); ctx.lineTo(5.8, 7.6 + yOff); ctx.lineTo(7.1, 8.9 + yOff);
    ctx.stroke(); ctx.restore();
  }

  function drawActionIcon(id, ctx, w, h, t, forGallery = false) {
    switch (id) {
      case 'thinking': drawThinking(ctx, w, h, t, tuned); break;
      case 'sketch': drawStrokeConcept(strokeVariant, ctx, w, h, t); break;
      case 'say': drawSay(ctx, w, h, t); break;
      case 'wait_click': {
        const elapsed = forGallery ? (t % 2.4) : (waitMatchedAt !== null ? t - waitMatchedAt : -1);
        drawWaitConcept(waitVariant, ctx, w, h, t, elapsed);
        break;
      }
      case 'copy': drawCopy(ctx, w, h, t); break;
      case 'insert': drawInsert(ctx, w, h, t); break;
      case 'click': drawClick(ctx, w, h, t); break;
      case 'type': drawType(ctx, w, h, t); break;
      case 'key': drawKeycap(ctx, w, h, t); break;
    }
  }

  // --- BUILD CONCEPT LAB CARDS ---
  const strokeCardsEl = document.getElementById('stroke-concepts');
  const waitCardsEl = document.getElementById('wait-concepts');
  const strokeCanvases = [];
  const waitCanvases = [];

  STROKE_CONCEPTS.forEach((c) => {
    const el = document.createElement('div');
    el.className = 'concept-card' + (c.id === strokeVariant ? ' is-picked' : '');
    el.dataset.strokeId = c.id;
    el.innerHTML = `
      <div class="concept-card__head"><span class="label">${c.tag}</span></div>
      <div class="concept-card__preview" title="Click to preview in live notch">
        <canvas class="c-1x" width="80" height="80"></canvas>
        <canvas class="c-3x" width="232" height="232"></canvas>
      </div>
      <div><h4>${c.title}</h4><p>${c.desc}</p></div>
      <div class="concept-card__actions">
        <button type="button" class="concept-btn concept-btn--primary">Preview in notch</button>
      </div>
    `;
    const pick = () => {
      strokeVariant = c.id;
      document.querySelectorAll('[data-stroke-id]').forEach((n) => n.classList.toggle('is-picked', n.dataset.strokeId === c.id));
      selectAction('sketch');
    };
    el.querySelector('.concept-card__preview').addEventListener('click', pick);
    el.querySelector('button').addEventListener('click', pick);
    strokeCardsEl.appendChild(el);
    strokeCanvases.push({ id: c.id, c1: el.querySelector('.c-1x').getContext('2d'), c3: el.querySelector('.c-3x').getContext('2d') });
  });

  WAIT_CONCEPTS.forEach((c) => {
    const el = document.createElement('div');
    el.className = 'concept-card' + (c.id === waitVariant ? ' is-picked' : '');
    el.dataset.waitId = c.id;
    el.innerHTML = `
      <div class="concept-card__head"><span class="label">${c.tag}</span></div>
      <div class="concept-card__preview" title="Click to preview in live notch">
        <canvas class="c-1x" width="80" height="80"></canvas>
        <canvas class="c-3x" width="232" height="232"></canvas>
      </div>
      <div><h4>${c.title}</h4><p>${c.desc}</p></div>
      <div class="concept-card__actions">
        <button type="button" class="concept-btn concept-btn--primary js-sim">Simulate my click</button>
        <button type="button" class="concept-btn js-preview">Send to notch</button>
      </div>
    `;
    const pick = () => {
      waitVariant = c.id;
      document.querySelectorAll('[data-wait-id]').forEach((n) => n.classList.toggle('is-picked', n.dataset.waitId === c.id));
      selectAction('wait_click');
    };
    el.querySelector('.concept-card__preview').addEventListener('click', pick);
    el.querySelector('.js-preview').addEventListener('click', pick);
    el.querySelector('.js-sim').addEventListener('click', () => {
      const now = performance.now() / 1000;
      conceptWaitMatched[c.id] = now;
      waitVariant = c.id;
      document.querySelectorAll('[data-wait-id]').forEach((n) => n.classList.toggle('is-picked', n.dataset.waitId === c.id));
      if (activeId === 'wait_click') {
        waitMatchedAt = now;
        cueLabelEl.textContent = 'Clicked';
        cueLabelEl.classList.add('is-visible');
        setTimeout(() => { if (activeId === 'wait_click') cueLabelEl.classList.remove('is-visible'); }, 1350);
      }
    });
    waitCardsEl.appendChild(el);
    waitCanvases.push({ id: c.id, c1: el.querySelector('.c-1x').getContext('2d'), c3: el.querySelector('.c-3x').getContext('2d') });
  });

  // --- BUILD PILLS & GALLERY ---
  const pillsEl = document.getElementById('action-pills');
  const galleryEl = document.getElementById('gallery-grid');
  const triggerBtn = document.getElementById('trigger-btn');
  const cueLabelEl = document.getElementById('notch-cue-label');
  const specEl = document.getElementById('contract-spec');
  const galleryCanvases = [];

  ACTIONS.forEach((act) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'action-pill' + (act.id === activeId ? ' is-active' : '');
    btn.textContent = act.label;
    btn.dataset.id = act.id;
    btn.addEventListener('click', () => selectAction(act.id));
    pillsEl.appendChild(btn);

    const card = document.createElement('button');
    card.type = 'button';
    card.className = 'gallery-card' + (act.id === activeId ? ' is-selected' : '');
    card.dataset.id = act.id;
    card.innerHTML = `
      <div class="gallery-card__top"><span class="label">${act.badge}</span></div>
      <div class="gallery-card__preview">
        <canvas class="sz-1x" width="80" height="80"></canvas>
        <canvas class="sz-3x" width="216" height="216"></canvas>
      </div>
      <h3>${act.label}</h3>
      <p>${act.desc}</p>
    `;
    card.addEventListener('click', () => {
      selectAction(act.id);
      document.querySelector('.hero-stage').scrollIntoView({ behavior: 'smooth', block: 'nearest' });
    });
    galleryEl.appendChild(card);
    galleryCanvases.push({ id: act.id, c1: card.querySelector('.sz-1x').getContext('2d'), c3: card.querySelector('.sz-3x').getContext('2d') });
  });

  function selectAction(id) {
    activeId = id;
    const now = performance.now() / 1000;
    triggerTime = now;
    copyMorphStart = now;
    waitMatchedAt = null;

    const act = ACTIONS.find((a) => a.id === id);
    document.querySelectorAll('.action-pill').forEach((el) => el.classList.toggle('is-active', el.dataset.id === id));
    document.querySelectorAll('.gallery-card').forEach((el) => el.classList.toggle('is-selected', el.dataset.id === id));

    document.getElementById('playground-badge').textContent = act.badge;
    document.getElementById('playground-title').textContent = act.title;
    document.getElementById('playground-desc').textContent = act.desc;
    document.getElementById('eyes-meta').textContent = 'Eyes: ' + act.contract.eyes;
    document.getElementById('icon-meta').textContent = 'Glyph: ' + act.contract.glyph;

    triggerBtn.textContent = act.triggerLabel;
    triggerBtn.classList.toggle('is-wait-target', Boolean(act.isWait));
    triggerBtn.classList.remove('is-matched');
    cueLabelEl.textContent = act.cueLabel;
    cueLabelEl.classList.toggle('is-visible', Boolean(act.cueLabel));

    specEl.innerHTML = `
      <dt>Actions</dt><dd>${act.contract.kind}</dd>
      <dt>Left wing</dt><dd>${act.contract.eyes}</dd>
      <dt>Right wing</dt><dd>${act.contract.glyph}</dd>
      <dt>Cue policy</dt><dd>${act.contract.cue}</dd>
    `;
  }

  triggerBtn.addEventListener('click', () => {
    const now = performance.now() / 1000;
    if (activeId === 'wait_click') {
      waitMatchedAt = now;
      cueLabelEl.textContent = 'Clicked';
      cueLabelEl.classList.add('is-visible');
      triggerBtn.textContent = 'Matched — handing off to next step…';
      triggerBtn.classList.remove('is-wait-target');
      triggerBtn.classList.add('is-matched');
      setTimeout(() => {
        if (activeId === 'wait_click') {
          waitMatchedAt = null;
          cueLabelEl.classList.remove('is-visible');
          triggerBtn.textContent = 'Click here to satisfy wait_for()';
          triggerBtn.classList.add('is-wait-target');
          triggerBtn.classList.remove('is-matched');
        }
      }, 1500);
    } else if (activeId === 'sketch') {
      gestureSeedOffset += 1;
      triggerTime = now;
    } else {
      triggerTime = now;
      copyMorphStart = now;
    }
  });

  document.querySelectorAll('.zoom-toggle .chip').forEach((btn) => {
    btn.addEventListener('click', () => {
      const dark = btn.dataset.backdrop === 'dark';
      document.querySelectorAll('.zoom-toggle .chip').forEach((b) => b.classList.toggle('is-active', b === btn));
      const frame = document.getElementById('desktop-frame');
      frame.classList.toggle('is-dark', dark);
      frame.classList.toggle('is-light', !dark);
    });
  });

  function bindSlider(id, key) {
    const el = document.getElementById(id), out = document.getElementById('val-' + key);
    el.addEventListener('input', () => {
      tuned[key] = parseFloat(el.value);
      out.textContent = tuned[key].toFixed(2);
      updateTunedReadout();
    });
  }
  bindSlider('sl-pitch', 'pitch');
  bindSlider('sl-dot', 'dot');
  bindSlider('sl-stroke', 'stroke');
  bindSlider('sl-bloom', 'bloom');
  bindSlider('sl-speed', 'speed');

  function updateTunedReadout() {
    document.getElementById('tuned-readout').textContent =
      `pitch ${tuned.pitch.toFixed(2)} · dot ${tuned.dot.toFixed(2)} · stroke ${tuned.stroke.toFixed(2)}`;
    const maxRad = tuned.dot + tuned.bloom;
    const span = (tuned.pitch * 2 + maxRad * 2);
    const pct = Math.round((span / 16) * 100);
    const margin = Math.max(0, (16 - span) / 2);
    document.getElementById('tuned-fill-note').innerHTML =
      `Optical ink span: <strong>${span.toFixed(1)} × ${span.toFixed(1)} pt</strong> inside 16 pt (${pct}% fill, ${margin.toFixed(1)} pt safe bleed).`;
  }

  document.getElementById('copy-swift-btn').addEventListener('click', (e) => {
    const snippet = [
      `// SignatureThinkingIcon tuned internal geometry (16 pt coordinate space)`,
      `let pitch: Double = engaged ? ${(tuned.pitch + 0.25).toFixed(2)} : ${tuned.pitch.toFixed(2)}`,
      `let pinRadius: Double = ${tuned.dot.toFixed(2)}`,
      `let filamentLineWidth: Double = ${tuned.stroke.toFixed(2)}`,
      `let focalBloomDelta: Double = ${tuned.bloom.toFixed(2)}`,
      `let stepCadence: Double = ${tuned.speed.toFixed(2)}`,
    ].join('\n');
    navigator.clipboard?.writeText(snippet);
    const btn = e.currentTarget;
    btn.textContent = 'Copied Swift constants';
    setTimeout(() => { btn.textContent = 'Copy Swift constants'; }, 1600);
  });

  const eyes1x = document.getElementById('notch-eyes-1x').getContext('2d');
  const icon1x = document.getElementById('notch-icon-1x').getContext('2d');
  const eyes3x = document.getElementById('notch-eyes-3x').getContext('2d');
  const icon3x = document.getElementById('notch-icon-3x').getContext('2d');

  const oldCfg = { pitch: 4.5, dot: 0.72, stroke: 1.5, bloom: 0.63, speed: 0.30 };
  const thinkOld16 = document.getElementById('think-old-16').getContext('2d');
  const thinkOld20 = document.getElementById('think-old-20').getContext('2d');
  const thinkOld64 = document.getElementById('think-old-64').getContext('2d');
  const thinkNew16 = document.getElementById('think-new-16').getContext('2d');
  const thinkNew20 = document.getElementById('think-new-20').getContext('2d');
  const thinkNew64 = document.getElementById('think-new-64').getContext('2d');

  selectAction('sketch');
  updateTunedReadout();

  function frame(ms) {
    const t = ms / 1000;
    const act = ACTIONS.find((a) => a.id === activeId);

    drawEyes(eyes1x, 112, 104, t, act.eyePose);
    drawEyes(eyes3x, 216, 144, t, act.eyePose);
    drawActionIcon(activeId, icon1x, 112, 104, t, false);
    drawActionIcon(activeId, icon3x, 216, 144, t, false);

    drawThinking(thinkOld16, 64, 64, t, oldCfg);
    drawThinking(thinkOld20, 80, 80, t, oldCfg);
    drawThinking(thinkOld64, 256, 256, t, oldCfg);
    drawThinking(thinkNew16, 64, 64, t, tuned);
    drawThinking(thinkNew20, 80, 80, t, tuned);
    drawThinking(thinkNew64, 256, 256, t, tuned);

    for (const s of strokeCanvases) {
      drawStrokeConcept(s.id, s.c1, 80, 80, t);
      drawStrokeConcept(s.id, s.c3, 232, 232, t);
    }
    for (const w of waitCanvases) {
      const elapsed = t - conceptWaitMatched[w.id];
      drawWaitConcept(w.id, w.c1, 80, 80, t, elapsed);
      drawWaitConcept(w.id, w.c3, 232, 232, t, elapsed);
    }
    for (const g of galleryCanvases) {
      drawActionIcon(g.id, g.c1, 80, 80, t, true);
      drawActionIcon(g.id, g.c3, 216, 216, t, true);
    }

    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
})();
