// How a mark arrives: the stroke's shape, its light, when it lands, and text written in.
import { seg, easeOut, easeInOut, envelope, ellipse, stroke, pill, paletteAt, inkText } from '../hand.js';
import { settings, doc, editor } from '../scenes.js';
import { center, handRing, frameAround, tag } from './kit.js';

export default [
  {
    id: 'hand-loop',
    section: 'arrive',
    verdict: 'first',
    title: 'A hand loop, not an ellipse',
    line: 'One confident stroke that hugs the control’s shape, overshoots its start and lifts off, leaning 3° like the eyes. Today’s ring plays first for comparison.',
    call: 'ring(x: 620, y: 300, w: 70, h: 40)',
    port: {
      status: 'ready',
      today: 'ring() draws an ellipse 4% wider than the box with a light wobble and a 4% wash inside.',
      needs: 'Swap the ring’s point builder for the hand loop and drop the wash. Same call, renderer only.',
    },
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
          c.save();
          c.globalAlpha = 0.04 * Math.min(1, p * 1.3);
          c.fillStyle = env.ink;
          c.beginPath();
          c.ellipse(cx, cy, rx, ry, 0, 0, Math.PI * 2);
          c.fill();
          c.restore();
          stroke(c, ellipse(cx, cy, rx, ry), env, { to: p, width: 1.2 });
        });
        tag(ctx, env, 'TODAY', todayAlpha);
      }

      const handAlpha = envelope(t, 2.0, 2.05, 4.0, 4.3);
      if (handAlpha > 0) {
        env.layered(handAlpha, (c) => {
          stroke(c, handRing(target, env), env, {
            to: easeInOut(seg(t, 2.1, 2.8)), taper: true, width: 1.9, glow: env.glow(t, 2.1, 2.8),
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
    port: {
      status: 'ready',
      today: 'Every mark strokes ink over a dark counter line. Color appears at rest in four places: the arrow’s bead, point()’s dot and halo, highlight()’s wash and the pointer’s repeating sheen.',
      needs: 'One shared stroke function in StageOverlayController for ring, frame, arrow and line, with a gradient head from PointerPalette and a cool-down after drawDuration. The Canvas already redraws every frame. Adaptive ink (dark on light pages) is one small hook beside it: the app always draws light ink today, so read the brightness under each mark from the turn’s saved screenshot.',
    },
    duration: 4.2,
    still: 1.25,
    draw(ctx, t, env) {
      const { u } = env;
      const code = editor(ctx, env);
      const block = code.lines(1, 4);
      const alpha = 1 - seg(t, 3.5, 3.9);
      env.layered(alpha, (c) => {
        stroke(c, frameAround(block, u), env, { to: easeInOut(seg(t, 0.3, 1.9)), width: 1.6, glow: env.glow(t, 0.3, 1.9) });
      });
      const labelIn = easeOut(seg(t, 1.9, 2.2));
      pill(ctx, 'enqueueBeat()', block.x - 9 * u, block.y + block.h + 14 * u - (1 - labelIn) * 4 * u, env, { alpha: labelIn * alpha });
    },
  },

  {
    id: 'text-written',
    section: 'arrive',
    verdict: 'next',
    title: 'text() written in',
    line: 'Letters settle in left to right under the nib’s light, then cool into ink like any stroke. Plain sits beside the thing it explains on a soft shadow; pill puts the words on glass inside a capsule the pen draws around them. Labels use the same pill.',
    call: 'text(x: 640, y: 352, text: "halo · gradient · core", style: "plain")\ntext(x: 300, y: 500, text: "Light at the nib", style: "pill")',
    port: {
      status: 'ready',
      today: 'text() exists (pill or plain). It fades in with a 5 pt lift; plain text gets two black shadows instead of the pen’s halo.',
      needs: 'Draw letter by letter: each one rises 0.3 em as it lands and carries the palette until the light cools. Plain swaps the two black shadows for one soft counter shadow; pill draws its capsule with the shared stroke over adaptive glass. Same call.',
    },
    duration: 4.6,
    still: 3.0,
    draw(ctx, t, env) {
      const { u, W } = env;
      const page = doc(ctx, env);
      const fade = 1 - seg(t, 3.9, 4.3);
      const anchor = page.phrase(0, 'three-layer optical stack');
      const plainY = anchor.baseline - 4 * u + 19 * u * 3 + 26 * u;
      inkText(ctx, 'halo · gradient · core', W * 0.62, plainY, env, {
        reveal: easeInOut(seg(t, 0.4, 1.3)), glow: env.glow(t, 0.4, 1.3), size: 10.5 * u, alpha: fade,
      });
      inkText(ctx, 'Light at the nib', W * 0.3, plainY, env, {
        reveal: easeInOut(seg(t, 1.8, 2.85)), glow: env.glow(t, 1.8, 2.85), size: 9.5 * u, style: 'pill', alpha: fade,
      });
      tag(ctx, env, t < 1.7 ? 'STYLE: PLAIN' : 'STYLE: PILL', envelope(t, 0.2, 0.4, 3.9, 4.2));
    },
  },

  {
    id: 'word-anchored',
    section: 'arrive',
    verdict: 'later',
    title: 'Lands on the word',
    line: 'A mark finishes as its word is spoken, not somewhere in the sentence. The ring closes on “Security”, the next on “Oko”.',
    call: 'ring(x: 40, y: 300, w: 260, h: 50, on: "Security")',
    port: {
      status: 'new',
      today: 'The pacer spreads a beat’s marks evenly over 82% of the beat. Speech reports when a beat starts and how long it runs, but not when each word plays.',
      needs: 'An on: argument and a pacer estimate from the word’s place in the sentence. It stays an estimate until speech gives word timings.',
    },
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
        { rect: s.cards[0].control, word: 7 },
      ];
      env.layered(fade, (c) => {
        for (const m of marks) {
          const end = timed[m.word].end;
          stroke(c, handRing(m.rect, env, m.pad ? { padX: m.pad[0], padY: m.pad[1] } : {}), env, {
            to: easeInOut(seg(t, end - 0.55, end)), taper: true, width: 1.8, glow: env.glow(t, end - 0.55, end),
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
];
