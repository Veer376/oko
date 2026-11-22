// The idea registry: one entry per stroke idea. Adding an idea is one entry here.
//
//   { id, section, verdict, title, line, call, cost, duration, still, draw(ctx, t, env) }
//
//   t        seconds into the idea's loop (0 … duration)
//   still    the representative moment shown when Reduce Motion is on
//   env      { W, H, u, dark, ink, muted, counter, palette, layered(alpha, draw) }
import {
  seg, easeOut, easeInOut, envelope, lerp, clamp01,
  loop, ellipse, roundRect, curve, pointAt,
  stroke, penTip, glowFor, pill, userPointer, okoPointer, paletteAt,
} from './hand.js';
import { settings, doc, editor, desktop, PRIVACY_CARDS } from './scenes.js';

export const SECTIONS = [
  { id: 'arrive', title: 'How a mark arrives', line: 'The stroke itself: its shape, its light, and when it lands.' },
  { id: 'between', title: 'Between marks', line: 'What connects one mark to the next, so the eye never has to hunt.' },
  { id: 'calls', title: 'New calls', line: 'Meanings drawn on the thing itself. Each is one new line in the oko block.' },
  { id: 'react', title: 'How marks react and leave', line: 'Marks that notice the user, and exits that say why they ended.' },
];

// ── Small shared pieces ─────────────────────────────────────────────────────

const center = (r) => [r.x + r.w / 2, r.y + r.h / 2];
const handRing = (r, u, { padX = 9, padY = 7, ...opts } = {}) =>
  loop(r.x + r.w / 2, r.y + r.h / 2, r.w / 2 + padX * u, r.h / 2 + padY * u, opts);
const frameAround = (r, u) => roundRect(r.x - 9 * u, r.y - 4 * u, r.w + 18 * u, r.h + 7 * u, 7 * u);
const tag = (ctx, env, text, alpha = 1) => pill(ctx, text, 14 * env.u, env.H - 18 * env.u, env, { mono: true, dot: false, alpha });

function chevron(ctx, env, x, y, angle, size, opts = {}) {
  const arm = (side) => [x - Math.cos(angle + side * 0.55) * size, y - Math.sin(angle + side * 0.55) * size];
  stroke(ctx, [arm(-1), [x, y], arm(1)], env, { width: 1.6, ...opts });
}

function check(x, y, u) {
  return [[x, y], [x + 4 * u, y + 4.5 * u], [x + 12 * u, y - 5.5 * u]];
}

/** How quiet an older mark has gone: 0 = current beat, 1 = one beat back, 2 = two back. */
function quietness(t, beatStarts, markBeat) {
  return beatStarts.slice(markBeat + 1).reduce((sum, start) => sum + easeOut(seg(t, start, start + 0.4)), 0);
}
function quietStyle(q) {
  return {
    alpha: 1 - 0.45 * Math.min(q, 1) - 0.3 * Math.max(0, q - 1),
    width: 1.7 - 0.6 * Math.min(q, 1),
    tone: q > 0.5 ? 'muted' : 'ink',
  };
}

// ── Ideas ───────────────────────────────────────────────────────────────────

export const IDEAS = [
  {
    id: 'hand-loop',
    section: 'arrive',
    verdict: 'next',
    title: 'A hand loop, not an ellipse',
    line: 'One confident stroke that hugs the control’s shape, overshoots its start and lifts off, leaning 3° like the eyes. Today’s precise ellipse plays first for comparison.',
    call: 'ring(x: 620, y: 300, w: 70, h: 40)',
    cost: 'Path math only: a superellipse with overshoot and a pressure taper. Same call.',
    duration: 4.4,
    still: 3.2,
    draw(ctx, t, env) {
      const { u } = env;
      const s = settings(ctx, env);
      const target = s.cards[0].control;
      const [cx, cy] = center(target);

      const todayAlpha = envelope(t, 0, 0.05, 1.75, 2.0);
      if (todayAlpha > 0) {
        env.layered(todayAlpha, (c) => {
          const rx = (target.w + 22 * u) * 0.52;
          const ry = (target.h + 20 * u) * 0.54;
          const p = easeOut(seg(t, 0.2, 1.0));
          stroke(c, ellipse(cx, cy, rx, ry), env, { to: p, width: 1.4 });
          if (p > 0.55) {
            c.globalAlpha = (p - 0.55) / 0.45;
            c.strokeStyle = env.palette.single;
            c.lineWidth = 1.2;
            c.beginPath();
            c.moveTo(cx, cy - ry - 6); c.lineTo(cx, cy - ry - 1.5);
            c.moveTo(cx, cy + ry + 1.5); c.lineTo(cx, cy + ry + 6);
            c.moveTo(cx - rx - 6, cy); c.lineTo(cx - rx - 1.5, cy);
            c.moveTo(cx + rx + 1.5, cy); c.lineTo(cx + rx + 6, cy);
            c.stroke();
          }
        });
        tag(ctx, env, 'TODAY', todayAlpha);
      }

      const handAlpha = envelope(t, 2.0, 2.05, 4.0, 4.3);
      if (handAlpha > 0) {
        env.layered(handAlpha, (c) => {
          stroke(c, handRing(target, u, { padX: 11, padY: 9 }), env, {
            to: easeInOut(seg(t, 2.1, 2.8)), taper: true, width: 1.9, glow: glowFor(t, 2.1, 2.8),
          });
        });
        tag(ctx, env, 'PROPOSED', handAlpha);
      }
    },
  },

  {
    id: 'nib-light',
    section: 'arrive',
    verdict: 'first',
    title: 'Light at the nib, ink at rest',
    line: 'Color travels only at the pen head while it draws, then settles into plain ink. One finish for every mark, and color always means “something is happening now”.',
    call: 'frame(x: 80, y: 160, w: 620, h: 240, label: "enqueueBeat()")',
    cost: 'One shared stroke renderer for ring, frame, arrow and underline. The head is a short gradient segment.',
    duration: 4.2,
    still: 1.25,
    draw(ctx, t, env) {
      const { u } = env;
      const code = editor(ctx, env);
      const block = code.lines(1, 4);
      const alpha = 1 - seg(t, 3.5, 3.9);
      env.layered(alpha, (c) => {
        stroke(c, frameAround(block, u), env, { to: easeInOut(seg(t, 0.3, 1.9)), width: 1.6, glow: glowFor(t, 0.3, 1.9, 0.8) });
      });
      const labelIn = easeOut(seg(t, 1.9, 2.2));
      pill(ctx, 'enqueueBeat()', block.x - 9 * u, block.y + block.h + 14 * u - (1 - labelIn) * 4 * u, env, { alpha: labelIn * alpha });
    },
  },

  {
    id: 'word-anchored',
    section: 'arrive',
    verdict: 'next',
    title: 'Lands on the word',
    line: 'A mark finishes exactly as its word is spoken, not somewhere in the sentence. The ring closes on “Security”, the next on “Oko”.',
    call: 'ring(x: 40, y: 300, w: 260, h: 50, on: "Privacy & Security")',
    cost: 'No word timings exist today; the player reports when a say() beat starts and how long it runs. Estimate a word’s time from its place in the sentence × the beat’s length.',
    duration: 6.4,
    still: 4.4,
    draw(ctx, t, env) {
      const { u, W, H } = env;
      const s = settings(ctx, env);
      const words = ['Open', 'Privacy', '&', 'Security,', 'then', 'turn', 'on', 'Oko.'];
      const total = words.join(' ').length;
      const speakStart = 0.5;
      const speakLen = 3.8;
      let offset = 0;
      const timed = words.map((w) => {
        const start = speakStart + speakLen * (offset / total);
        offset += w.length + 1;
        return { w, start, end: speakStart + speakLen * (Math.min(offset, total) / total) };
      });
      const fade = 1 - seg(t, 5.6, 6.0);
      const marks = [
        { rect: s.row('Privacy & Security'), word: 3, pad: [5, 5] },
        { rect: s.cards[0].control, word: 7, pad: [11, 9] },
      ];
      env.layered(fade, (c) => {
        for (const m of marks) {
          const end = timed[m.word].end;
          stroke(c, handRing(m.rect, u, { padX: m.pad[0], padY: m.pad[1] }), env, {
            to: easeInOut(seg(t, end - 0.55, end)), taper: true, width: 1.8, glow: glowFor(t, end - 0.55, end),
          });
        }
      });

      // Caption strip: spoken words in ink, anchor words in the accent, upcoming words faint.
      const capAlpha = envelope(t, 0.2, 0.4, 5.6, 6.0);
      if (capAlpha <= 0) return;
      const bar = { x: 16 * u, y: H - 34 * u, w: W - 32 * u, h: 24 * u };
      ctx.save();
      ctx.globalAlpha = capAlpha;
      ctx.fillStyle = 'rgba(17, 18, 21, 0.88)';
      ctx.beginPath();
      ctx.roundRect(bar.x, bar.y, bar.w, bar.h, 12 * u);
      ctx.fill();
      const speaking = t > speakStart && t < speakStart + speakLen;
      for (let i = 0; i < 4; i++) {
        const amp = speaking ? 0.35 + 0.65 * Math.abs(Math.sin(t * 9 + i * 1.7)) : 0.2;
        const bh = 10 * u * amp;
        ctx.fillStyle = 'rgba(244,243,238,0.8)';
        ctx.fillRect(bar.x + 12 * u + i * 4 * u, bar.y + bar.h / 2 - bh / 2, 2 * u, bh);
      }
      ctx.font = `500 ${10 * u}px Geist, system-ui, sans-serif`;
      ctx.textBaseline = 'middle';
      let x = bar.x + 36 * u;
      for (const [i, item] of timed.entries()) {
        const spoken = t >= item.start;
        const anchor = marks.some((m) => m.word === i);
        ctx.fillStyle = !spoken ? 'rgba(244,243,238,0.3)' : anchor ? paletteAt(env.palette.colors, 0.7) : '#F4F3EE';
        ctx.fillText(item.w, x, bar.y + bar.h / 2 + 0.5);
        x += ctx.measureText(item.w + ' ').width;
      }
      ctx.restore();
    },
  },

  {
    id: 'one-pen',
    section: 'between',
    verdict: 'first',
    title: 'One pen',
    line: 'The pen lifts after a mark and glides to the next, leaving a faint wake that fades. The eye follows one moving point instead of searching for the next mark.',
    call: 'No new call. The beat’s marks already arrive in order.',
    cost: 'Overlay only: animate the head between the end of one path and the start of the next.',
    duration: 5.8,
    still: 2.25,
    draw(ctx, t, env) {
      const { u } = env;
      const s = settings(ctx, env);
      const ringA = handRing(s.row('Privacy & Security'), u, { padX: 5, padY: 5 });
      const ringB = handRing(s.cards[0].control, u, { padX: 11, padY: 9 });
      const button = s.cards[1].control;
      const tipAt = [button.x + button.w * 0.55, button.y + button.h * 0.62];
      const travel1 = curve(ringA[ringA.length - 1], ringB[0], -26 * u);
      const travel2 = curve(ringB[ringB.length - 1], tipAt, 18 * u);
      const fade = 1 - seg(t, 4.9, 5.4);

      env.layered(fade, (c) => {
        stroke(c, ringA, env, { to: easeInOut(seg(t, 0.3, 1.1)), taper: true, width: 1.8, glow: glowFor(t, 0.3, 1.1) });
        stroke(c, ringB, env, { to: easeInOut(seg(t, 1.8, 2.5)), taper: true, width: 1.8, glow: glowFor(t, 1.8, 2.5) });
      });
      for (const [path, a, b] of [[travel1, 1.15, 1.8], [travel2, 2.55, 3.1]]) {
        const p = easeInOut(seg(t, a, b));
        const wake = 0.55 * (1 - seg(t, b, b + 0.8)) * fade;
        if (p > 0 && wake > 0) {
          env.layered(wake, (c) => stroke(c, path, env, { to: p, width: 1, dash: [1.5, 4.5], tone: 'muted' }));
        }
        if (p > 0 && p < 1) {
          const head = pointAt(path, p);
          penTip(ctx, head.x, head.y, env, fade);
        }
      }
      okoPointer(ctx, tipAt[0], tipAt[1], env, { alpha: easeOut(seg(t, 3.0, 3.2)) * fade });
    },
  },

  {
    id: 'eyes-follow',
    section: 'between',
    verdict: 'next',
    title: 'The eyes look where Oko draws',
    line: 'The notch eyes glance at each mark just before it draws and come back after. It ties the marks to Oko, and says “look there” without a word.',
    call: 'No new call.',
    cost: 'The eye rig already glances; it needs a target in screen space. Eyes here are simplified; the real rig reshapes on its sphere.',
    duration: 5.8,
    still: 1.3,
    draw(ctx, t, env) {
      const { u, W, H } = env;
      const gazeAt = (r) => {
        const [x, y] = center(r);
        return [Math.max(-1, Math.min(1, (x - W / 2) / (W * 0.42))), Math.min(1, y / (H * 0.8))];
      };
      const wA = envelope(t, 0.35, 0.75, 1.8, 2.2);
      const wB = envelope(t, 2.6, 3.0, 4.2, 4.6);
      const scene = desktop(ctx, env, {
        gaze: (tiles) => {
          const a = gazeAt(tiles[3].rect);
          const b = gazeAt(tiles[2].rect);
          return [a[0] * wA + b[0] * wB, a[1] * wA + b[1] * wB];
        },
      });
      const fade = 1 - seg(t, 5.0, 5.4);
      env.layered(fade, (c) => {
        stroke(c, handRing(scene.tiles[3].rect, u, { padX: 6, padY: 5 }), env, { to: easeInOut(seg(t, 0.8, 1.5)), taper: true, width: 1.8, glow: glowFor(t, 0.8, 1.5) });
        stroke(c, handRing(scene.tiles[2].rect, u, { padX: 6, padY: 5 }), env, { to: easeInOut(seg(t, 3.0, 3.7)), taper: true, width: 1.8, glow: glowFor(t, 3.0, 3.7) });
      });
    },
  },

  {
    id: 'quiet-older',
    section: 'between',
    verdict: 'next',
    title: 'Older beats go quiet, not just faint',
    line: 'When a new beat starts, earlier marks lose their light and weight and become thin muted ink. Only the current mark is bright, yet the path so far stays readable.',
    call: 'No new call. Changes the Beat-TTL table from opacity to weight + tone + opacity.',
    cost: 'A style table per beat age, in the overlay.',
    duration: 6.8,
    still: 4.9,
    draw(ctx, t, env) {
      const { u } = env;
      const code = editor(ctx, env);
      const beats = [0.3, 2.0, 4.0];
      const current = beats.filter((b) => t >= b).length;
      const fade = 1 - seg(t, 5.9, 6.4);
      const a = code.lines(1, 4);
      const b = code.lines(7, 9);
      const marks = [
        { beat: 0, path: frameAround(a, u), at: [0.3, 1.1] },
        // Routed round the right-hand side so it never crosses code.
        { beat: 1, path: curve([a.x + a.w + 14 * u, a.y + a.h / 2], [b.x + b.w + 14 * u, b.y + b.h / 2], -36 * u), at: [2.0, 2.5], arrow: true },
        { beat: 1, path: frameAround(b, u), at: [2.5, 3.2] },
        { beat: 2, path: handRing(code.token(8, 'release'), u, { padX: 7, padY: 6 }), at: [4.0, 4.6], hand: true },
      ];
      for (const m of marks) {
        const q = quietStyle(quietness(t, beats, m.beat));
        env.layered(q.alpha * fade, (c) => {
          const p = easeInOut(seg(t, m.at[0], m.at[1]));
          const glow = glowFor(t, m.at[0], m.at[1]) * (q.tone === 'ink' ? 1 : 0);
          stroke(c, m.path, env, { to: p, width: q.width, tone: q.tone, glow, taper: !!m.hand });
          if (m.arrow && p > 0.85) {
            const end = m.path[m.path.length - 1];
            const head = pointAt(m.path, 0.97);
            chevron(c, env, end[0], end[1], head.angle, 6.5 * u, { width: q.width, tone: q.tone });
          }
        });
      }
      if (current > 0) tag(ctx, env, `BEAT ${current}/3`, fade);
    },
  },

  {
    id: 'underline',
    section: 'calls',
    verdict: 'first',
    title: 'underline()',
    line: 'A quick marker sweep under a phrase that ends in a small flick. For “this word”, “this sentence”, the meaning drawn on the text itself.',
    call: 'underline(x: 210, y: 352, w: 390)',
    cost: 'New call. Needs a check: can the model place a line under text within ~3 pt from a 1280 px screenshot? If not, snap to the text line with Accessibility.',
    duration: 4.3,
    still: 2.5,
    draw(ctx, t, env) {
      const { u } = env;
      const page = doc(ctx, env);
      const fade = 1 - seg(t, 3.5, 3.9);
      const underline = (r) => {
        const y = r.baseline + 3.4 * u;
        const pts = curve([r.x - 1.5 * u, y], [r.x + r.w + 1 * u, y - 1 * u], -1.2 * u, 40);
        pts.push([r.x + r.w + 5 * u, y - 4 * u]);
        return pts;
      };
      const items = [
        { r: page.phrase(0, 'three-layer optical stack'), at: [0.4, 0.85], beat: 0 },
        { r: page.phrase(3, 'two windows side by side'), at: [1.9, 2.35], beat: 1 },
      ];
      for (const item of items) {
        const q = quietStyle(quietness(t, [0.4, 1.9], item.beat));
        env.layered(q.alpha * fade, (c) => {
          stroke(c, underline(item.r), env, {
            to: easeOut(seg(t, item.at[0], item.at[1])), taper: true, width: q.width + 0.2, tone: q.tone,
            glow: glowFor(t, item.at[0], item.at[1], 0.5) * (q.tone === 'ink' ? 1 : 0),
          });
        });
      }
    },
  },

  {
    id: 'highlight',
    section: 'calls',
    verdict: 'first',
    title: 'highlight()',
    line: 'A highlighter band laid behind the words, left to right, carrying the palette gradient. The one place color stays after drawing, because the color is the meaning.',
    call: 'highlight(x: 210, y: 300, w: 300, h: 40)',
    cost: 'New call. Blends with multiply on light pages and screen on dark ones, so text stays legible. Same aim caveat as underline.',
    duration: 4.4,
    still: 2.6,
    draw(ctx, t, env) {
      const { u } = env;
      const page = doc(ctx, env);
      const fade = 1 - seg(t, 3.6, 4.0);
      const bands = [
        { r: page.phrase(1, 'a directional gradient'), at: [0.4, 1.0], beat: 0 },
        { r: page.phrase(3, 'a dark terminal'), at: [1.8, 2.3], beat: 1 },
      ];
      for (const band of bands) {
        const p = easeOut(seg(t, band.at[0], band.at[1]));
        if (p <= 0) continue;
        const q = quietness(t, [0.4, 1.8], band.beat);
        const x = band.r.x - 3 * u;
        const y = band.r.baseline - 9.5 * u;
        const w = (band.r.w + 6 * u) * p;
        const h = 12.5 * u;
        ctx.save();
        ctx.globalCompositeOperation = env.dark ? 'screen' : 'multiply';
        ctx.globalAlpha = fade * (1 - 0.5 * Math.min(1, q));
        const g = ctx.createLinearGradient(x, 0, x + band.r.w + 6 * u, 0);
        env.palette.colors.forEach((col, i) => g.addColorStop(i / (env.palette.colors.length - 1), col));
        ctx.fillStyle = g;
        ctx.globalAlpha *= env.dark ? 0.42 : 0.34;
        ctx.beginPath();
        ctx.roundRect(x, y, w, h, 3 * u);
        ctx.fill();
        ctx.restore();
        if (p < 1) penTip(ctx, x + w, y + h / 2, env, fade);
      }
    },
  },

  {
    id: 'keys',
    section: 'calls',
    verdict: 'next',
    title: 'keys()',
    line: 'For “how do I take a screenshot of an area”: keycaps drop in under the notch as each is named, then press together. The eyes look down at them.',
    call: 'keys("⌘", "⇧", "4")',
    cost: 'New call, no screen coordinates. KeyComboParser already reads shortcuts for quick actions.',
    duration: 4.8,
    still: 2.2,
    draw(ctx, t, env) {
      const { u, W } = env;
      const look = envelope(t, 0.3, 0.6, 3.6, 4.0);
      const scene = desktop(ctx, env, { gaze: [0, 0.85 * look], tiles: false });
      const fade = 1 - seg(t, 3.8, 4.3);
      const glyphs = [['⌘', 0.5], ['⇧', 1.0], ['4', 1.5]];
      const size = 26 * u;
      const gap = 6 * u;
      const left = W / 2 - (glyphs.length * size + (glyphs.length - 1) * gap) / 2;
      const top = scene.notch.h + 16 * u;
      const press = envelope(t, 2.1, 2.2, 2.45, 2.6);
      glyphs.forEach(([glyph, at], i) => {
        const a = easeOut(seg(t, at, at + 0.25)) * fade;
        if (a <= 0) return;
        const x = left + i * (size + gap);
        const y = top - (1 - a) * 6 * u + press * 2 * u;
        ctx.save();
        ctx.globalAlpha = a;
        ctx.shadowColor = 'rgba(0,0,0,0.45)';
        ctx.shadowBlur = (1 - press) * 6 * u;
        ctx.shadowOffsetY = (1 - press) * 2 * u;
        ctx.fillStyle = 'rgba(20, 21, 25, 0.92)';
        ctx.beginPath();
        ctx.roundRect(x, y, size, size, 6 * u);
        ctx.fill();
        ctx.shadowColor = 'transparent';
        ctx.strokeStyle = 'rgba(255,255,255,0.14)';
        ctx.lineWidth = 0.75;
        ctx.stroke();
        ctx.fillStyle = '#F4F3EE';
        ctx.font = `500 ${12.5 * u}px Geist, system-ui, sans-serif`;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(glyph, x + size / 2, y + size / 2 + 0.5);
        ctx.restore();
      });
      if (press > 0) {
        const lineY = top + size + 7 * u;
        const width = glyphs.length * size + (glyphs.length - 1) * gap;
        const g = ctx.createLinearGradient(left, 0, left + width, 0);
        env.palette.colors.forEach((col, i) => g.addColorStop(i / (env.palette.colors.length - 1), col));
        ctx.save();
        ctx.globalAlpha = press * fade;
        ctx.fillStyle = g;
        ctx.beginPath();
        ctx.roundRect(left + width * 0.2, lineY, width * 0.6, 2 * u, u);
        ctx.fill();
        ctx.restore();
      }
    },
  },

  {
    id: 'steps',
    section: 'calls',
    verdict: 'later',
    title: 'Numbered steps that wait for you',
    line: 'Step 1 is ringed with its number. When you click it, the ring turns into a check, Oko looks again, and only then draws step 2.',
    call: 'ring(x: 40, y: 300, w: 260, h: 50, step: 1)',
    cost: 'Each step needs a new screenshot and model call after the click, because the click changes the screen; step 2’s position can’t be known in advance.',
    duration: 8,
    still: 4.4,
    draw(ctx, t, env) {
      const { u, W, H } = env;
      const s = settings(ctx, env, {
        main: t < 2.6 ? 'general' : 'privacy',
        toggles: { 0: easeInOut(seg(t, 5.75, 5.95)) },
      });
      const fade = 1 - seg(t, 7.0, 7.5);
      const row = s.row('Privacy & Security');
      const toggle = s.cards[0].control;
      const steps = [
        { n: 1, rect: row, pad: [5, 5], draw: [0.4, 1.1], click: 2.5 },
        { n: 2, rect: toggle, pad: [11, 9], draw: [3.8, 4.5], click: 5.7, after: 2.6 },
      ];
      for (const step of steps) {
        if (step.after && t < step.after) continue;
        const ringAlpha = (1 - seg(t, step.click + 0.05, step.click + 0.4)) * fade;
        const path = handRing(step.rect, u, { padX: step.pad[0], padY: step.pad[1] });
        env.layered(ringAlpha, (c) => {
          stroke(c, path, env, { to: easeInOut(seg(t, ...step.draw)), taper: true, width: 1.8, glow: glowFor(t, ...step.draw) });
        });
        const badgeIn = easeOut(seg(t, step.draw[0], step.draw[0] + 0.25)) * fade;
        if (badgeIn > 0) {
          const done = t >= step.click + 0.1;
          const bx = step.rect.x - step.pad[0] * u + 1 * u;
          const by = step.rect.y - step.pad[1] * u + 1 * u;
          ctx.save();
          ctx.globalAlpha = badgeIn;
          ctx.fillStyle = done ? (env.dark ? '#3a3b41' : '#c9c8c3') : env.palette.single;
          ctx.beginPath();
          ctx.arc(bx, by, 7 * u, 0, Math.PI * 2);
          ctx.fill();
          ctx.restore();
          if (done) {
            const k = easeOut(seg(t, step.click + 0.1, step.click + 0.4));
            const checkEnv = { ...env, ink: '#F4F3EE', counter: 'rgba(0,0,0,0)' };
            stroke(ctx, check(bx - 4 * u, by, u * 0.62), checkEnv, { to: k, width: 1.4 });
          } else {
            ctx.save();
            ctx.globalAlpha = badgeIn;
            ctx.fillStyle = '#08090a';
            ctx.font = `600 ${8.5 * u}px "Geist Mono", ui-monospace, monospace`;
            ctx.textAlign = 'center';
            ctx.textBaseline = 'middle';
            ctx.fillText(String(step.n), bx, by + 0.5);
            ctx.restore();
          }
        }
      }
      const looking = envelope(t, 2.7, 2.85, 3.6, 3.75);
      if (looking > 0) {
        const dots = '.'.repeat(1 + (Math.floor(t * 4) % 3));
        pill(ctx, `Looking again${dots}`, W / 2 + 40 * u, 22 * u, env, { alpha: looking, align: 'center' });
      }
      // The user's pointer: in, to step 1, click, to step 2, click.
      const startAt = [W * 0.9, H * 0.95];
      const at1 = [row.x + row.w * 0.6, row.y + row.h * 0.55];
      const at2 = [toggle.x + toggle.w * 0.5, toggle.y + toggle.h * 0.6];
      const k1 = easeInOut(seg(t, 1.3, 2.4));
      const k2 = easeInOut(seg(t, 4.7, 5.6));
      const px = lerp(lerp(startAt[0], at1[0], k1), at2[0], k2);
      const py = lerp(lerp(startAt[1], at1[1], k1), at2[1], k2);
      const pressed = (t > 2.45 && t < 2.6) || (t > 5.65 && t < 5.8);
      if (t > 1.2 && fade > 0) userPointer(ctx, px, py, { pressed });
    },
  },

  {
    id: 'offscreen',
    section: 'calls',
    verdict: 'later',
    title: 'It’s further down',
    line: 'When the thing is below the fold, a chevron bobs at the edge of the area to scroll. As you scroll it into view, the pen rings it.',
    call: 'ring(x: 620, y: 1080, w: 70, h: 40)   // y > 1000 = below the visible area',
    cost: 'The model sees only what is on screen. Knowing what is below needs the Accessibility tree or an earlier capture.',
    duration: 6.6,
    still: 1.8,
    draw(ctx, t, env) {
      const { u } = env;
      const cards = [
        ...PRIVACY_CARDS,
        { title: 'Input Monitoring', sub: 'Not needed', control: 'toggle' },
        { title: 'Microphone', sub: 'Oko', control: 'toggle' },
      ];
      const scroll = 84 * u * easeInOut(seg(t, 2.6, 3.6));
      const s = settings(ctx, env, { cards, scrollY: scroll });
      const fade = 1 - seg(t, 5.8, 6.3);
      const clip = s.mainClip;
      const cue = envelope(t, 0.4, 0.7, 2.6, 3.1) * fade;
      if (cue > 0) {
        const cx = clip.x + clip.w / 2;
        const cy = clip.y + clip.h - 12 * u + Math.sin(t * 5) * 2 * u;
        env.layered(cue, (c) => {
          stroke(c, [[cx - 6 * u, cy - 3 * u], [cx, cy + 3 * u], [cx + 6 * u, cy - 3 * u]], env, { width: 1.8, glow: 0.9, head: 40, tip: false });
        });
        pill(ctx, 'Microphone is below', cx, cy - 16 * u, env, { alpha: cue, align: 'center' });
      }
      const target = s.cards[4].control;
      env.layered(fade, (c) => {
        stroke(c, handRing(target, u, { padX: 11, padY: 9 }), env, {
          to: easeInOut(seg(t, 3.75, 4.45)), taper: true, width: 1.8, glow: glowFor(t, 3.75, 4.45),
        });
      });
      if (t > 2.1 && t < 4.4) {
        userPointer(ctx, clip.x + clip.w * 0.42, clip.y + clip.h * 0.55 - Math.sin(seg(t, 2.6, 3.6) * Math.PI) * 3 * u);
      }
    },
  },

  {
    id: 'not-this',
    section: 'calls',
    verdict: 'later',
    title: 'Not this one, this one',
    line: 'Two look-alike settings: a hand strike through the wrong name, then a ring on the right control. For the common “you’re in the wrong place”.',
    call: 'cross(x: 330, y: 250, w: 180, h: 30)\nring(x: 860, y: 430, w: 70, h: 40)',
    cost: 'New call cross(); pairs with ring(). Mostly useful when the user is already pointing at the wrong thing.',
    duration: 5.5,
    still: 2.6,
    draw(ctx, t, env) {
      const { u } = env;
      const s = settings(ctx, env, {
        cards: [
          { title: 'Screen Sharing', sub: 'Remote access', control: 'toggle' },
          { title: 'Screen & System Audio Recording', sub: 'Oko', control: 'toggle' },
          PRIVACY_CARDS[1],
        ],
      });
      const fade = 1 - seg(t, 4.6, 5.1);
      const wrong = s.cards[0].titleRect;
      const midY = wrong.y + wrong.h / 2 + 1 * u;
      const strike = curve([wrong.x - 3 * u, midY + 1.5 * u], [wrong.x + wrong.w + 4 * u, midY - 1.5 * u], 1 * u, 30);
      const q = quietStyle(quietness(t, [0.4, 1.7], 0));
      env.layered(q.alpha * fade, (c) => {
        stroke(c, strike, env, { to: easeOut(seg(t, 0.4, 0.85)), taper: true, width: q.width + 0.2, tone: q.tone, glow: glowFor(t, 0.4, 0.85) * (q.tone === 'ink' ? 1 : 0) });
      });
      const notIn = envelope(t, 0.85, 1.05, 1.7, 2.0) * fade;
      pill(ctx, 'Not this', wrong.x + wrong.w + 10 * u, midY, env, { alpha: notIn, dot: false });
      const right = s.cards[1].control;
      env.layered(fade, (c) => {
        stroke(c, handRing(right, u, { padX: 11, padY: 9 }), env, { to: easeInOut(seg(t, 1.7, 2.4)), taper: true, width: 1.8, glow: glowFor(t, 1.7, 2.4) });
      });
      const thisIn = easeOut(seg(t, 2.3, 2.55)) * fade;
      pill(ctx, 'This one', right.x + right.w / 2, right.y - 15 * u, env, { alpha: thisIn, align: 'center' });
    },
  },

  {
    id: 'answer-pointer',
    section: 'react',
    verdict: 'next',
    title: 'Answer the user’s pointer',
    line: 'As your pointer nears the ringed control the ring tightens and lights up: “yes, that one”. Clicking it turns the ring into a check and it leaves. Done, not stale.',
    call: 'No new call.',
    cost: 'Today any click clears Oko’s pointer as stale (ScreenPointerStaleWatch). Add a mouse-moved monitor and a hit test so a click on the target means done.',
    duration: 5.9,
    still: 2.9,
    draw(ctx, t, env) {
      const { u, W, H } = env;
      const s = settings(ctx, env, { toggles: { 0: easeInOut(seg(t, 3.3, 3.5)) } });
      const target = s.cards[0].control;
      const [cx, cy] = center(target);
      const fade = 1 - seg(t, 5.0, 5.5);
      const from = [W * 0.28, H * 0.92];
      const k = easeInOut(seg(t, 1.4, 3.1));
      const px = lerp(from[0], cx + 2 * u, k);
      const py = lerp(from[1], cy + 1 * u, k);
      const near = clamp01(1 - Math.hypot(px - cx, py - cy) / (95 * u));
      const clicked = t >= 3.3;
      const tighten = 1 - 0.08 * near;
      const ring = loop(cx, cy, (target.w / 2 + 11 * u) * tighten, (target.h / 2 + 9 * u) * tighten);
      env.layered((1 - seg(t, 3.3, 3.55)) * fade, (c) => {
        stroke(c, ring, env, {
          to: easeInOut(seg(t, 0.3, 1.0)), taper: true, width: 1.8 + 0.4 * near,
          glow: Math.max(glowFor(t, 0.3, 1.0), clicked ? 0 : 0.9 * near), head: near > 0.05 ? 1e4 : undefined,
        });
      });
      const checkAt = [target.x - 24 * u, cy];
      env.layered(fade, (c) => {
        stroke(c, check(checkAt[0], checkAt[1], u), env, { to: easeOut(seg(t, 3.45, 3.8)), width: 1.9, taper: true, glow: glowFor(t, 3.45, 3.8) });
      });
      const label = clicked ? 'Done' : 'Turn this on';
      const labelAlpha = (clicked ? easeOut(seg(t, 3.6, 3.85)) : envelope(t, 1.0, 1.25, 3.2, 3.3)) * fade;
      pill(ctx, label, cx, target.y - 15 * u, env, { alpha: labelAlpha, align: 'center' });
      if (t > 1.3 && fade > 0) userPointer(ctx, px, py, { pressed: t > 3.25 && t < 3.4 });
    },
  },

  {
    id: 'exits',
    section: 'react',
    verdict: 'next',
    title: 'Exits that say why',
    line: 'clear() retracts the stroke back along its path. A barge-in freezes it mid-stroke, drains it to muted ink and lets it go; never red. A scroll slips it away with the content.',
    call: 'clear()   ·   push-to-talk   ·   scroll ≥ 24 pt',
    cost: 'Same overlay, three exit curves instead of one fade.',
    duration: 9.6,
    still: 1.2,
    draw(ctx, t, env) {
      const { u } = env;
      const phase = Math.min(2, Math.floor(t / 3.2));
      const lt = t - phase * 3.2;
      const scroll = phase === 2 ? 34 * u * easeInOut(seg(lt, 1.4, 1.9)) : 0;
      const code = editor(ctx, env, { scrollY: scroll });
      const block = code.lines(1, 4);
      const frame = frameAround(block, u);
      const names = ['CLEAR() — RETRACT', 'BARGE-IN — FREEZE', 'SCROLL — SLIP'];
      if (phase === 0) {
        const drawn = easeInOut(seg(lt, 0.2, 0.9));
        const back = easeInOut(seg(lt, 1.6, 1.9));
        stroke(ctx, frame, env, { to: drawn * (1 - back), width: 1.6, glow: Math.max(glowFor(lt, 0.2, 0.9), back < 1 ? back * 2 : 0) });
      } else if (phase === 1) {
        const freezeAt = 0.85;
        const p = easeInOut(seg(Math.min(lt, freezeAt), 0.2, 1.4));
        const frozen = lt >= freezeAt;
        env.layered(1 - seg(lt, 1.25, 1.45), (c) => {
          stroke(c, frame, env, { to: p, width: 1.6, tone: frozen ? 'muted' : 'ink', glow: frozen ? 0 : 1 });
        });
      } else {
        env.layered(1 - clamp01(scroll / (24 * u)), (c) => {
          stroke(c, frame, env, { to: easeInOut(seg(lt, 0.2, 0.9)), width: 1.6, glow: glowFor(lt, 0.2, 0.9) });
        });
      }
      tag(ctx, env, names[phase], envelope(lt, 0, 0.15, 2.9, 3.15));
    },
  },
];
