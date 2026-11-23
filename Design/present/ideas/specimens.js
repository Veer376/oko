// What the stroke lab can draw: one specimen per mark, each on the mock screen it belongs to.
//
//   { id, label, call, scene, span(pen), render(c, env, look, sc), anchor(sc, env) }
//
//   span     seconds of drawing (marks + pen travel), so the lab can place rest, age and exit after it
//   look     { drawT, glowT, q, muted }: the lab's lifecycle, already resolved for this frame
//            drawT  seconds into the drawing (runs backwards while a mark retracts)
//            glowT  seconds used for the nib light, so it cools after the stroke completes
//            q      beat age, 0 = current … 2 = two beats back
//   anchor   where the "done" check goes when the exit is Check
import { seg, easeOut, easeInOut, curve, pointAt, stroke, penTip, glowFor, inkText, okoPointer } from './hand.js';
import { handRing, frameAround, chevron, check, quietStyle, underlinePath, drawPin } from './cards/kit.js';

/** One stroke drawn over [at, at + dur] of the specimen's time, styled by beat age. */
function penStroke(c, env, path, look, at, { dur = env.pen.drawTime, width = 1.8, taper = true, dash, head } = {}) {
  const p = easeInOut(seg(look.drawT, at, at + dur));
  if (p <= 0) return 0;
  const qs = quietStyle(look.q, env.pen);
  const muted = look.muted || qs.tone === 'muted';
  const glow = muted ? 0 : glowFor(look.glowT, at, at + dur, env.pen.coolDown);
  stroke(c, path, env, { to: p, width: (width * qs.width) / 1.7, tone: muted ? 'muted' : 'ink', glow, taper, dash, head });
  return p;
}

/** The pen gliding between marks: a dashed wake that fades, with the nib at its head. */
function penTravel(c, env, path, look, at) {
  const T = env.pen.travelTime;
  const k = easeInOut(seg(look.drawT, at, at + T));
  const wake = 0.5 * (1 - seg(look.glowT, at + T, at + T + 0.7));
  if (k > 0 && wake > 0) {
    c.save();
    c.globalAlpha *= wake;
    stroke(c, path, env, { to: k, width: 1, dash: [1.5, 4.5], tone: 'muted' });
    c.restore();
  }
  if (k > 0 && k < 1 && !look.muted) {
    const head = pointAt(path, k);
    penTip(c, head.x, head.y, env, 1);
  }
}

const ink = (env, look) => (look.muted || look.q > 0.5 ? { ...env, ink: env.muted } : env);
const nibGlow = (env, look, at, dur) => (look.muted || look.q > 0.5 ? 0 : glowFor(look.glowT, at, at + dur, env.pen.coolDown));

export const SPECIMENS = [
  {
    id: 'ring',
    label: 'Ring',
    call: 'ring(x: 620, y: 300, w: 70, h: 40)',
    scene: 'settings',
    span: (pen) => pen.drawTime,
    render(c, env, look, sc) {
      penStroke(c, env, handRing(sc.cards[0].control, env), look, 0, { width: 1.9 });
    },
    anchor: (sc, env) => [sc.cards[0].control.x - 24 * env.u, sc.cards[0].control.y + sc.cards[0].control.h / 2],
  },
  {
    id: 'frame',
    label: 'Frame',
    call: 'frame(x: 80, y: 160, w: 620, h: 240)',
    scene: 'editor',
    span: (pen) => pen.drawTime * 1.6,
    render(c, env, look, sc) {
      penStroke(c, env, frameAround(sc.lines(1, 4), env.u), look, 0, { dur: env.pen.drawTime * 1.6, width: 1.6, taper: false });
    },
    anchor: (sc, env) => {
      const r = sc.lines(1, 4);
      return [r.x + r.w + 18 * env.u, r.y + r.h / 2];
    },
  },
  {
    id: 'arrow',
    label: 'Arrow',
    call: 'arrow(from: [560, 250], to: [520, 640])',
    scene: 'editor',
    span: (pen) => pen.drawTime,
    render(c, env, look, sc) {
      const { u } = env;
      const a = sc.lines(1, 4);
      const b = sc.lines(7, 9);
      const path = curve([a.x + a.w + 14 * u, a.y + a.h / 2], [b.x + b.w + 14 * u, b.y + b.h / 2], -36 * u);
      const p = penStroke(c, env, path, look, 0, { width: 1.6, taper: false });
      if (p > 0.85) {
        const qs = quietStyle(look.q, env.pen);
        const end = path[path.length - 1];
        chevron(c, env, end[0], end[1], pointAt(path, 0.97).angle, 6.5 * u, { width: (1.6 * qs.width) / 1.7, tone: look.muted || qs.tone === 'muted' ? 'muted' : 'ink' });
      }
    },
    anchor: (sc, env) => {
      const b = sc.lines(7, 9);
      return [b.x + b.w + 26 * env.u, b.y + b.h / 2];
    },
  },
  {
    id: 'underline',
    label: 'Underline',
    call: 'line(from: [210, 352], to: [600, 352])',
    scene: 'doc',
    span: (pen) => pen.drawTime * 0.7,
    render(c, env, look, sc) {
      penStroke(c, env, underlinePath(sc.phrase(0, 'three-layer optical stack'), env.u), look, 0, { dur: env.pen.drawTime * 0.7, width: 2 });
    },
    anchor: (sc, env) => {
      const r = sc.phrase(0, 'three-layer optical stack');
      return [r.x + r.w + 12 * env.u, r.baseline - 3 * env.u];
    },
  },
  {
    id: 'strike',
    label: 'Strike',
    call: 'line(from: [300, 510], to: [450, 510])',
    scene: 'doc',
    span: (pen) => pen.drawTime * 0.6,
    render(c, env, look, sc) {
      const { u } = env;
      const r = sc.phrase(3, 'a dark terminal');
      const path = curve([r.x - 2 * u, r.baseline - 3 * u], [r.x + r.w + 2 * u, r.baseline - 3.8 * u], 0.6 * u, 24);
      penStroke(c, env, path, look, 0, { dur: env.pen.drawTime * 0.6, width: 1.7 });
    },
    anchor: (sc, env) => {
      const r = sc.phrase(3, 'a dark terminal');
      return [r.x + r.w + 10 * env.u, r.baseline - 3 * env.u];
    },
  },
  {
    id: 'margin',
    label: 'Margin bar',
    call: 'line(from: [70, 300], to: [70, 400])',
    scene: 'doc',
    span: (pen) => pen.drawTime * 0.7,
    render(c, env, look, sc) {
      const { u } = env;
      const x = sc.phrase(0, 'Oko').x - 9 * u;
      const path = curve([x, sc.phrase(0, 'Oko').y], [x - 0.5 * u, sc.phrase(1, 'grounding').baseline + 3 * u], 0.8 * u, 24);
      penStroke(c, env, path, look, 0, { dur: env.pen.drawTime * 0.7, width: 2.1 });
    },
    anchor: (sc, env) => [sc.phrase(0, 'Oko').x - 30 * env.u, sc.phrase(0, 'Oko').baseline + 6 * env.u],
  },
  {
    id: 'guide',
    label: 'Dotted guide',
    call: 'line(from: [700, 540], to: [700, 680], style: "dotted")',
    scene: 'doc',
    span: (pen) => pen.drawTime * 0.8,
    render(c, env, look, sc) {
      const { u } = env;
      const r = sc.phrase(3, 'two windows side by side');
      const x = r.x + r.w / 2;
      const path = curve([x, r.baseline + 5 * u], [x + 2 * u, r.baseline + 34 * u], -2 * u, 24);
      penStroke(c, env, path, look, 0, { dur: env.pen.drawTime * 0.8, width: 1.2, taper: false, dash: [3.5, 3], head: 18 });
    },
    anchor: (sc, env) => {
      const r = sc.phrase(3, 'two windows side by side');
      return [r.x + r.w / 2 + 12 * env.u, r.baseline + 30 * env.u];
    },
  },
  {
    id: 'highlight',
    label: 'Highlight',
    call: 'highlight(x: 210, y: 300, w: 300, h: 40)',
    scene: 'doc',
    span: (pen) => pen.drawTime,
    render(c, env, look, sc) {
      const { u, pen } = env;
      const r = sc.phrase(1, 'a directional gradient');
      const p = easeOut(seg(look.drawT, 0, pen.drawTime));
      if (p <= 0) return;
      const x = r.x - 3 * u;
      const y = r.baseline - 9.5 * u;
      const w = (r.w + 6 * u) * p;
      const h = 12.5 * u;
      c.save();
      c.globalAlpha *= (env.dark ? 0.34 : 0.3) * (look.muted || look.q > 0.5 ? 0.6 : 1);
      const g = c.createLinearGradient(x, 0, x + r.w + 6 * u, 0);
      env.palette.colors.forEach((col, i) => g.addColorStop(i / (env.palette.colors.length - 1), col));
      c.fillStyle = g;
      c.beginPath();
      c.roundRect(x, y, w, h, 3 * u);
      c.fill();
      c.restore();
      if (p < 1 && !look.muted) penTip(c, x + w, y + h / 2, env, 1);
    },
    anchor: (sc, env) => {
      const r = sc.phrase(1, 'a directional gradient');
      return [r.x + r.w + 10 * env.u, r.baseline - 3 * env.u];
    },
  },
  {
    id: 'text',
    label: 'Text',
    call: 'text(x: 640, y: 352, text: "halo · gradient · core", style: "plain")',
    scene: 'doc',
    span: (pen) => pen.drawTime * 1.3,
    render(c, env, look, sc) {
      const dur = env.pen.drawTime * 1.3;
      inkText(c, 'halo · gradient · core', env.W * 0.6, sc.phrase(3, 'PDF').baseline + 32 * env.u, ink(env, look), {
        reveal: easeInOut(seg(look.drawT, 0, dur)), glow: nibGlow(env, look, 0, dur), size: 10.5 * env.u,
      });
    },
    anchor: (sc, env) => [env.W * 0.6 + 64 * env.u, sc.phrase(3, 'PDF').baseline + 32 * env.u],
  },
  {
    id: 'text-pill',
    label: 'Text pill',
    call: 'text(x: 500, y: 720, text: "Light at the nib", style: "pill")',
    scene: 'doc',
    span: (pen) => pen.drawTime * 1.5,
    render(c, env, look, sc) {
      const dur = env.pen.drawTime * 1.5;
      inkText(c, 'Light at the nib', env.W * 0.5, sc.phrase(3, 'PDF').baseline + 34 * env.u, env, {
        reveal: easeInOut(seg(look.drawT, 0, dur)), glow: nibGlow(env, look, 0, dur), size: 9.5 * env.u, style: 'pill',
      });
    },
    anchor: (sc, env) => [env.W * 0.5 + 54 * env.u, sc.phrase(3, 'PDF').baseline + 34 * env.u],
  },
  {
    id: 'pins',
    label: 'Pins',
    call: 'point(x: 170, y: 330)\npoint(x: 830, y: 330)\npoint(x: 500, y: 560)',
    scene: 'desktop',
    span: (pen) => 3 * pen.drawTime * 0.6 + 2 * pen.travelTime,
    render(c, env, look, sc) {
      const { u, pen } = env;
      const dur = pen.drawTime * 0.6;
      const spots = [0, 2, 4].map((i) => [sc.tiles[i].rect.x + sc.tiles[i].rect.w / 2, sc.tiles[i].rect.y + 13 * u]);
      const qs = quietStyle(look.q, pen);
      const muted = look.muted || qs.tone === 'muted';
      spots.forEach((spot, i) => {
        const at = i * (dur + pen.travelTime);
        const p = easeInOut(seg(look.drawT, at, at + dur));
        if (p > 0) drawPin(c, spot[0], spot[1], env, p, muted ? 0 : glowFor(look.glowT, at, at + dur, pen.coolDown), { width: (1.5 * qs.width) / 1.7, tone: muted ? 'muted' : 'ink' });
        if (i < spots.length - 1) penTravel(c, env, curve([spot[0] + 6 * u, spot[1]], [spots[i + 1][0] - 6 * u, spots[i + 1][1]], 14 * u), look, at + dur);
      });
    },
    anchor: (sc, env) => [sc.tiles[4].rect.x + sc.tiles[4].rect.w / 2 + 14 * env.u, sc.tiles[4].rect.y + 13 * env.u],
  },
  {
    id: 'check',
    label: 'Check',
    call: 'wait_for(event: "click", region: [860, 300, 70, 40])   // matched',
    scene: 'settings',
    span: (pen) => pen.drawTime * 0.55,
    render(c, env, look, sc) {
      const t = sc.cards[0].control;
      penStroke(c, env, check(t.x - 24 * env.u, t.y + t.h / 2, env.u), look, 0, { dur: env.pen.drawTime * 0.55, width: 1.9 });
    },
    anchor: (sc, env) => [sc.cards[0].control.x - 46 * env.u, sc.cards[0].control.y + sc.cards[0].control.h / 2],
  },
  {
    id: 'one-pen',
    label: 'One pen',
    call: 'ring(x: 40, y: 230, w: 250, h: 40)\nring(x: 860, y: 300, w: 70, h: 40)\npoint_cursor(x: 880, y: 470)',
    scene: 'settings',
    span: (pen) => 2 * pen.drawTime + 2 * pen.travelTime + 0.2,
    render(c, env, look, sc) {
      const { u, pen } = env;
      const D = pen.drawTime;
      const T = pen.travelTime;
      const ringA = handRing(sc.row('Privacy & Security'), env, { padX: 5, padY: 5 });
      const ringB = handRing(sc.cards[0].control, env);
      const button = sc.cards[1].control;
      const tipAt = [button.x + button.w * 0.55, button.y + button.h * 0.62];
      penStroke(c, env, ringA, look, 0);
      penTravel(c, env, curve(ringA[ringA.length - 1], ringB[0], -26 * u), look, D);
      penStroke(c, env, ringB, look, D + T);
      penTravel(c, env, curve(ringB[ringB.length - 1], tipAt, 18 * u), look, 2 * D + T);
      const pointerIn = easeOut(seg(look.drawT, 2 * D + 2 * T - 0.05, 2 * D + 2 * T + 0.15));
      if (pointerIn > 0) okoPointer(c, tipAt[0], tipAt[1], env, { alpha: pointerIn * (look.muted ? 0.5 : 1) });
    },
    anchor: (sc, env) => [sc.cards[1].control.x - 18 * env.u, sc.cards[1].control.y + sc.cards[1].control.h / 2],
  },
];
