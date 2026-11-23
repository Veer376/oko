// Between marks: what connects one mark to the next, and how earlier marks step back.
import { seg, easeOut, easeInOut, envelope, curve, pointAt, stroke, penTip, pill, okoPointer } from '../hand.js';
import { settings, editor, desktop } from '../scenes.js';
import { center, handRing, frameAround, tag, chevron, quietness, quietStyle, drawPin } from './kit.js';

export default [
  {
    id: 'one-pen',
    section: 'between',
    verdict: 'first',
    title: 'One pen',
    line: 'The pen lifts after a mark and glides to the next, leaving a faint wake that fades. The eye follows one moving point instead of searching for the next mark.',
    call: 'ring(x: 40, y: 230, w: 250, h: 40)\nring(x: 860, y: 300, w: 70, h: 40)\npoint_cursor(x: 880, y: 470)',
    port: {
      status: 'ready',
      today: 'Only point_cursor() travels: it glides from where it was. Every other mark appears in place.',
      needs: 'The overlay remembers where the last stroke ended and spends the first ~30% of each draw travelling from there, with a dashed wake. No pacer or call change.',
    },
    duration: 5.8,
    still: 2.25,
    draw(ctx, t, env) {
      const { u } = env;
      const s = settings(ctx, env);
      const ringA = handRing(s.row('Privacy & Security'), env, { padX: 5, padY: 5 });
      const ringB = handRing(s.cards[0].control, env);
      const button = s.cards[1].control;
      const tipAt = [button.x + button.w * 0.55, button.y + button.h * 0.62];
      const travel1 = curve(ringA[ringA.length - 1], ringB[0], -26 * u);
      const travel2 = curve(ringB[ringB.length - 1], tipAt, 18 * u);
      const fade = 1 - seg(t, 4.9, 5.4);

      env.layered(fade, (c) => {
        stroke(c, ringA, env, { to: easeInOut(seg(t, 0.3, 1.1)), taper: true, width: 1.8, glow: env.glow(t, 0.3, 1.1) });
        stroke(c, ringB, env, { to: easeInOut(seg(t, 1.8, 2.5)), taper: true, width: 1.8, glow: env.glow(t, 1.8, 2.5) });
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
    id: 'pins',
    section: 'between',
    verdict: 'next',
    title: 'point() pins in the same hand',
    line: 'Several spots at once: each pin is a tiny loop with an ink dot, dropped by the one pen in order. Ink at rest, so three pins never compete with the thing being said.',
    call: 'point(x: 170, y: 330, label: "Budget")\npoint(x: 830, y: 330, label: "Trip")\npoint(x: 500, y: 560, label: "Invoice")',
    port: {
      status: 'ready',
      today: 'point() draws an ink ring with an accent dot, and an accent halo while its beat is current.',
      needs: 'Draw the pin with the shared stroke; keep color for the nib only. Same call.',
    },
    duration: 5.2,
    still: 3.4,
    draw(ctx, t, env) {
      const { u } = env;
      const scene = desktop(ctx, env);
      const fade = 1 - seg(t, 4.4, 4.9);
      const spots = [0, 2, 4].map((i) => {
        const r = scene.tiles[i].rect;
        return { at: [r.x + r.w / 2, r.y + 13 * u], name: scene.tiles[i].name.split('.')[0] };
      });
      const times = [[0.3, 0.75], [1.35, 1.8], [2.4, 2.85]];
      spots.forEach((spot, i) => {
        const [a, b] = times[i];
        const p = easeInOut(seg(t, a, b));
        env.layered(fade, (c) => drawPin(c, spot.at[0], spot.at[1], env, p, env.glow(t, a, b)));
        const labelIn = easeOut(seg(t, b, b + 0.25)) * fade;
        pill(ctx, spot.name, spot.at[0], spot.at[1] - 17 * u, env, { alpha: labelIn, align: 'center' });
        if (i < spots.length - 1) {
          const next = spots[i + 1].at;
          const path = curve([spot.at[0] + 6 * u, spot.at[1]], [next[0] - 6 * u, next[1]], 14 * u);
          const ta = b + 0.05;
          const tb = times[i + 1][0];
          const k = easeInOut(seg(t, ta, tb));
          const wake = 0.5 * (1 - seg(t, tb, tb + 0.7)) * fade;
          if (k > 0 && wake > 0) env.layered(wake, (c) => stroke(c, path, env, { to: k, width: 1, dash: [1.5, 4.5], tone: 'muted' }));
          if (k > 0 && k < 1) {
            const head = pointAt(path, k);
            penTip(ctx, head.x, head.y, env, fade);
          }
        }
      });
    },
  },

  {
    id: 'eyes-follow',
    section: 'between',
    verdict: 'next',
    title: 'The eyes look where Oko draws',
    line: 'The notch eyes glance at each mark just before it draws and come back after. It ties the marks to Oko, and says “look there” without a word.',
    call: 'No new call.',
    port: {
      status: 'new',
      today: 'The eye engine has gaze springs and acts like point and lookDown, but nothing outside the Island package can aim its gaze, and stage marks never reach it.',
      needs: 'A gaze target in SignatureEyes facts, wiring from StageCoordinator to the island, and the parity fixture in Design/eyes. Eyes here are simplified.',
    },
    duration: 5.8,
    still: 1.3,
    draw(ctx, t, env) {
      const { W, H } = env;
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
        stroke(c, handRing(scene.tiles[3].rect, env, { padX: 6, padY: 5 }), env, { to: easeInOut(seg(t, 0.8, 1.5)), taper: true, width: 1.8, glow: env.glow(t, 0.8, 1.5) });
        stroke(c, handRing(scene.tiles[2].rect, env, { padX: 6, padY: 5 }), env, { to: easeInOut(seg(t, 3.0, 3.7)), taper: true, width: 1.8, glow: env.glow(t, 3.0, 3.7) });
      });
    },
  },

  {
    id: 'quiet-older',
    section: 'between',
    verdict: 'next',
    title: 'Older beats go quiet, not just faint',
    line: 'When a new beat starts, earlier marks lose their light and weight and become thin muted ink. Only the current mark is bright, yet the path so far stays readable.',
    call: 'No new call.',
    port: {
      status: 'ready',
      today: 'Beat age sets opacity only: 1 → 0.84 → 0.34 → gone. Ring and frame corners already thin a little once their beat is past.',
      needs: 'Map beat age to weight, muted tone and opacity in the renderer, using the lab’s age settings. The pacer stays as it is.',
    },
    duration: 6.8,
    still: 4.9,
    draw(ctx, t, env) {
      const { u, pen } = env;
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
        { beat: 2, path: handRing(code.token(8, 'release'), env, { padX: 7, padY: 6 }), at: [4.0, 4.6], hand: true },
      ];
      for (const m of marks) {
        const q = quietStyle(quietness(t, beats, m.beat), pen);
        env.layered(q.alpha * fade, (c) => {
          const p = easeInOut(seg(t, m.at[0], m.at[1]));
          const glow = env.glow(t, m.at[0], m.at[1]) * (q.tone === 'ink' ? 1 : 0);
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
];
