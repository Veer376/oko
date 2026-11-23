// Drawing on the thing itself: line() as underline, strike, margin bar and guide; highlight(); compositions.
import { seg, easeOut, easeInOut, envelope, curve, stroke, penTip, pill, userPointer, inkText } from '../hand.js';
import { settings, doc, PRIVACY_CARDS } from '../scenes.js';
import { handRing, tag, quietness, quietStyle, underlinePath } from './kit.js';

export default [
  {
    id: 'underline',
    section: 'drawing',
    verdict: 'first',
    title: 'line() as an underline',
    line: 'A quick marker sweep under a phrase that ends in a small flick. For “this word”, “this sentence”: the meaning drawn on the text itself.',
    call: 'line(from: [210, 352], to: [600, 352])',
    port: {
      status: 'ready',
      today: 'line() exists: a straight 1.65 pt stroke with a light wobble and an accent dot at its tip while drawing.',
      needs: 'The shared stroke, plus the flick when the line is near-horizontal. Still unproven: whether the model can aim within ~3 pt of a text baseline from the screenshot.',
    },
    duration: 4.3,
    still: 2.5,
    draw(ctx, t, env) {
      const { u, pen } = env;
      const page = doc(ctx, env);
      const fade = 1 - seg(t, 3.5, 3.9);
      const items = [
        { r: page.phrase(0, 'three-layer optical stack'), at: [0.4, 0.85], beat: 0 },
        { r: page.phrase(3, 'two windows side by side'), at: [1.9, 2.35], beat: 1 },
      ];
      for (const item of items) {
        const q = quietStyle(quietness(t, [0.4, 1.9], item.beat), pen);
        env.layered(q.alpha * fade, (c) => {
          stroke(c, underlinePath(item.r, u), env, {
            to: easeOut(seg(t, item.at[0], item.at[1])), taper: true, width: q.width + 0.2, tone: q.tone,
            glow: env.glow(t, item.at[0], item.at[1]) * (q.tone === 'ink' ? 1 : 0),
          });
        });
      }
    },
  },

  {
    id: 'line-styles',
    section: 'drawing',
    verdict: 'next',
    title: 'line() as strike, margin bar and guide',
    line: 'The same call covers three more meanings: a strike through what’s wrong, a bar in the margin beside a paragraph, and a dotted guide from a phrase to a note.',
    call: 'line(from: [300, 510], to: [450, 510])\nline(from: [70, 300], to: [70, 400])\nline(from: [700, 540], to: [700, 680], style: "dotted")\ntext(x: 700, y: 720, text: "split view", style: "plain")',
    port: {
      status: 'ready',
      today: 'line(style: "solid" | "dotted") exists; dotted is 3.5 pt dashes with 3 pt gaps.',
      needs: 'The shared stroke; dotted lines keep the nib at the head while drawing. Same call.',
    },
    duration: 5.8,
    still: 3.9,
    draw(ctx, t, env) {
      const { u } = env;
      const page = doc(ctx, env);
      const fade = 1 - seg(t, 5.0, 5.4);
      const wrong = page.phrase(3, 'a dark terminal');
      const strike = curve([wrong.x - 2 * u, wrong.baseline - 3 * u], [wrong.x + wrong.w + 2 * u, wrong.baseline - 3.8 * u], 0.6 * u, 24);
      const top = page.phrase(0, 'Oko').y;
      const bottom = page.phrase(1, 'grounding').baseline + 3 * u;
      const bar = curve([page.phrase(0, 'Oko').x - 9 * u, top], [page.phrase(0, 'Oko').x - 9.5 * u, bottom], 0.8 * u, 24);
      const from = page.phrase(3, 'two windows side by side');
      const guideX = from.x + from.w / 2;
      const guide = curve([guideX, from.baseline + 5 * u], [guideX + 2 * u, from.baseline + 30 * u], -2 * u, 24);

      env.layered(fade, (c) => {
        stroke(c, strike, env, { to: easeOut(seg(t, 0.3, 0.75)), taper: true, width: 1.6, glow: env.glow(t, 0.3, 0.75) });
        stroke(c, bar, env, { to: easeInOut(seg(t, 1.4, 1.9)), taper: true, width: 2, glow: env.glow(t, 1.4, 1.9) });
        stroke(c, guide, env, { to: easeInOut(seg(t, 2.5, 3.0)), width: 1.1, dash: [3.5, 3], glow: env.glow(t, 2.5, 3.0), head: 18 });
      });
      inkText(ctx, 'split view', guideX + 2 * u, from.baseline + 40 * u, env, {
        reveal: easeInOut(seg(t, 3.0, 3.5)), glow: env.glow(t, 3.0, 3.5), size: 9.5 * u, alpha: fade,
      });
      const phase = t < 1.3 ? 'STRIKE' : t < 2.4 ? 'MARGIN BAR' : 'DOTTED GUIDE + TEXT';
      tag(ctx, env, phase, envelope(t, 0.15, 0.3, 5.0, 5.3));
    },
  },

  {
    id: 'highlight',
    section: 'drawing',
    verdict: 'first',
    title: 'highlight() as a highlighter',
    line: 'A band laid behind the words, left to right, carrying the palette gradient. The one place color stays after drawing, because here the color is the meaning.',
    call: 'highlight(x: 210, y: 300, w: 300, h: 40)',
    port: {
      status: 'ready',
      today: 'highlight() exists: a 26% accent wash with an accent edge underneath, sweeping left to right. Its box is the model’s, so it can sit loose around the words.',
      needs: 'Restyle to a gradient band hugging the text line. Blend modes can’t reach apps under Oko’s overlay window, so the band stays a plain translucent fill (as drawn here).',
    },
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
        ctx.globalAlpha = fade * (1 - 0.5 * Math.min(1, q)) * (env.dark ? 0.34 : 0.3);
        const g = ctx.createLinearGradient(x, 0, x + band.r.w + 6 * u, 0);
        env.palette.colors.forEach((col, i) => g.addColorStop(i / (env.palette.colors.length - 1), col));
        ctx.fillStyle = g;
        ctx.beginPath();
        ctx.roundRect(x, y, w, h, 3 * u);
        ctx.fill();
        ctx.restore();
        if (p < 1) penTip(ctx, x + w, y + h / 2, env, fade);
      }
    },
  },

  {
    id: 'not-this',
    section: 'drawing',
    verdict: 'later',
    title: 'Not this one, this one',
    line: 'Two look-alike settings: a strike through the wrong name, then a loop on the right control. For the common “you’re in the wrong place”.',
    call: 'line(from: [330, 262], to: [510, 262], label: "Not this")\nring(x: 860, y: 430, w: 70, h: 40, label: "This one")',
    port: {
      status: 'ready',
      today: 'Already possible: line() can strike and ring() can circle. The agent just isn’t told to pair them.',
      needs: 'Nothing in the overlay. One example in the prompt if you want the agent to use it.',
    },
    duration: 5.5,
    still: 2.6,
    draw(ctx, t, env) {
      const { u, pen } = env;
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
      const q = quietStyle(quietness(t, [0.4, 1.7], 0), pen);
      env.layered(q.alpha * fade, (c) => {
        stroke(c, strike, env, { to: easeOut(seg(t, 0.4, 0.85)), taper: true, width: q.width + 0.2, tone: q.tone, glow: env.glow(t, 0.4, 0.85) * (q.tone === 'ink' ? 1 : 0) });
      });
      const notIn = envelope(t, 0.85, 1.05, 1.7, 2.0) * fade;
      pill(ctx, 'Not this', wrong.x + wrong.w + 10 * u, midY, env, { alpha: notIn });
      const right = s.cards[1].control;
      env.layered(fade, (c) => {
        stroke(c, handRing(right, env), env, { to: easeInOut(seg(t, 1.7, 2.4)), taper: true, width: 1.8, glow: env.glow(t, 1.7, 2.4) });
      });
      const thisIn = easeOut(seg(t, 2.3, 2.55)) * fade;
      pill(ctx, 'This one', right.x + right.w / 2, right.y - 23 * u, env, { alpha: thisIn, align: 'center' });
    },
  },

  {
    id: 'offscreen',
    section: 'drawing',
    verdict: 'later',
    title: 'It’s further down',
    line: 'When the thing is below the fold, a chevron bobs at the edge of the area to scroll. As you scroll it into view, the pen rings it.',
    call: 'ring(x: 620, y: 1080, w: 70, h: 40)   // y > 1000 = below the visible area',
    port: {
      status: 'blocked',
      today: 'The model sees only the screenshot, and coordinates are clamped to 0…1000, so “below the visible area” can’t be said. Scrolling also clears every mark as stale.',
      needs: 'Knowing what’s below needs the Accessibility tree or an earlier capture, and the scroll watch would have to keep this mark.',
    },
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
        stroke(c, handRing(target, env), env, {
          to: easeInOut(seg(t, 3.75, 4.45)), taper: true, width: 1.8, glow: env.glow(t, 3.75, 4.45),
        });
      });
      if (t > 2.1 && t < 4.4) {
        userPointer(ctx, clip.x + clip.w * 0.42, clip.y + clip.h * 0.55 - Math.sin(seg(t, 2.6, 3.6) * Math.PI) * 3 * u);
      }
    },
  },
];
