// When Oko acts for you: click(), type_text() and press_key() move the pointer or the keys
// themselves, so the marks have to show what Oko did and stop the moment you take over.
import { seg, easeOut, easeInOut, envelope, lerp, curve, pointAt, handLoop, stroke, pill, userPointer, okoPointer, keycap, inkText } from '../hand.js';
import { settings, desktop, notch, searchField } from '../scenes.js';
import { center, tag, check } from './kit.js';

/** Where Oko's pointer leaves from: just under the notch, where Oko lives. */
const fromNotch = (env) => [env.W / 2, 34 * env.u];

/** Gaze vector from the notch toward a point, in the eyes' −1…1 range. */
function gazeToward(env, [x, y]) {
  return [Math.max(-1, Math.min(1, (x - env.W / 2) / (env.W * 0.42))), Math.min(1, y / (env.H * 0.8))];
}

/** A flight along `path` over [a, b]: dashed wake behind, pointer at the head. Returns the head. */
function flight(ctx, env, path, t, a, b, { alpha = 1, wakeAlpha = 0.5 } = {}) {
  const k = easeInOut(seg(t, a, b));
  const wake = wakeAlpha * (1 - seg(t, b, b + 0.7)) * alpha;
  if (k > 0 && wake > 0) env.layered(wake, (c) => stroke(c, path, env, { to: k, width: 1, dash: [1.5, 4.5], tone: 'muted' }));
  return pointAt(path, k);
}

/** The click itself: a small loop drawn once around the point, then let go. */
function clickRipple(ctx, env, [x, y], t, at) {
  const { u } = env;
  const p = easeOut(seg(t, at, at + 0.3));
  const alpha = 1 - seg(t, at + 0.3, at + 0.75);
  if (p <= 0 || alpha <= 0) return;
  const r = (9 + 3 * p) * u;
  env.layered(alpha, (c) => stroke(c, handLoop(x, y, r, r, env.pen, { n: 2 }), env, { to: p, width: 1.3, taper: true, glow: 1 - p * 0.6, head: 20 }));
}

/** Two quick dips of the pointer: Oko's click gesture. */
const nudge = (t, at, u) => 1.6 * u * (Math.max(0, Math.sin(seg(t, at, at + 0.14) * Math.PI)) + Math.max(0, Math.sin(seg(t, at + 0.16, at + 0.3) * Math.PI)));

export default [
  {
    id: 'oko-clicks',
    section: 'acts',
    verdict: 'next',
    title: 'Oko clicks for you',
    line: 'The pointer leaves from the notch and flies to the target with the pen’s wake, dips twice and rings the click. Move your mouse mid-flight and it stops where it is, goes grey and leaves without clicking.',
    call: 'click(x: 880, y: 300, label: "Turn on Oko")',
    port: {
      status: 'small',
      today: 'The pointer slides in 18 pt beside the target over 0.28 s, clicks, and vanishes 0.45 s later. Moving the mouse more than 10 pt or pressing a key cancels it, and it just disappears.',
      needs: 'A flight path from the notch (or the last mark) with the wake, the drawn click, and a greyed exit on cancel. All inside performActionFlight.',
    },
    duration: 6.4,
    still: 1.35,
    draw(ctx, t, env) {
      const { u, W, H } = env;
      const phase = t < 3.2 ? 0 : 1;
      const lt = t - phase * 3.2;
      const s = settings(ctx, env, { toggles: { 0: phase === 0 ? easeInOut(seg(lt, 1.2, 1.35)) : 1 } });
      const target = phase === 0 ? s.cards[0].control : s.cards[1].control;
      const at = center(target);
      notch(ctx, env, { gaze: lt > 0.15 && lt < 1.6 ? gazeToward(env, at).map((v) => v * 0.8) : [0, 0] });
      const path = curve(fromNotch(env), at, 34 * u);

      if (phase === 0) {
        const head = flight(ctx, env, path, lt, 0.35, 1.05);
        const leave = 1 - seg(lt, 1.6, 1.95);
        if (lt > 0.35 && leave > 0) okoPointer(ctx, head.x, head.y + nudge(lt, 1.08, u), env, { alpha: leave });
        clickRipple(ctx, env, at, lt, 1.12);
        // The app's pointer label sits below-right; near the screen edge it flips to the left.
        pill(ctx, 'Turn on Oko', at[0] - 6 * u, at[1] + 22 * u, env, { alpha: easeOut(seg(lt, 1.0, 1.2)) * leave, align: 'right' });
        tag(ctx, env, 'CLICK', envelope(lt, 0.1, 0.25, 2.8, 3.1));
      } else {
        // You move the mouse mid-flight: Oko stops where it is, greys and leaves without clicking.
        const stopAt = 0.72;
        const head = flight(ctx, env, path, Math.min(lt, stopAt), 0.35, 1.05, { wakeAlpha: 0.5 * (1 - seg(lt, stopAt, stopAt + 0.3)) });
        const stopped = lt >= stopAt;
        const alpha = stopped ? 0.4 * (1 - seg(lt, stopAt + 0.25, stopAt + 0.7)) + 0.6 * (1 - seg(lt, stopAt, stopAt + 0.12)) : 1;
        if (lt > 0.35 && alpha > 0.01) okoPointer(ctx, head.x, head.y, env, { alpha });
        const k = easeInOut(seg(lt, 0.55, 1.4));
        userPointer(ctx, lerp(W * 0.86, W * 0.62, k), lerp(H * 0.9, H * 0.72, k));
        tag(ctx, env, 'YOU MOVED — OKO STOPS', envelope(lt, 0.1, 0.25, 2.8, 3.1));
      }
    },
  },

  {
    id: 'oko-types',
    section: 'acts',
    verdict: 'later',
    title: 'Oko types for you',
    line: 'After the click, a pill by the pointer writes out what Oko is typing, so you can read it before it lands. With submit, a ⏎ key presses and a check closes it.',
    call: 'type_text(text: "Privacy & Security", x: 500, y: 380, submit: true)',
    port: {
      status: 'small',
      today: 'The pointer flies to (x, y) and the text is pasted or typed, then checked with Accessibility. Nothing on screen says what was typed.',
      needs: 'A pill attached to the pointer that reveals the text, and the ⏎ keycap when submit is true. The app knows the text; it can’t know glyph positions in the field, so the pill, not an underline.',
    },
    duration: 4.6,
    still: 2.2,
    draw(ctx, t, env) {
      const { u } = env;
      const text = 'Privacy & Security';
      const typed = Math.round(text.length * seg(t, 1.3, 2.2));
      desktop(ctx, env, { tiles: false, gaze: t > 0.15 && t < 2.8 ? [0, 0.7] : [0, 0] });
      const gone = seg(t, 3.15, 3.4);
      ctx.save();
      ctx.globalAlpha = 1 - gone;
      const { field, textX } = searchField(ctx, env, { text: text.slice(0, typed), caret: t > 1.05 && t < 3.0 && Math.floor(t * 2.5) % 2 === 0 });
      ctx.restore();
      const at = [textX + 4 * u, field.y + field.h / 2];
      const path = curve(fromNotch(env), at, -30 * u);
      const head = flight(ctx, env, path, t, 0.3, 0.95);
      const leave = 1 - seg(t, 3.2, 3.6);
      if (t > 0.3 && leave > 0) okoPointer(ctx, head.x, head.y + nudge(t, 0.98, u), env, { alpha: leave });
      clickRipple(ctx, env, at, t, 1.0);
      const pillY = field.y + field.h + 22 * u;
      inkText(ctx, text, at[0] + 52 * u, pillY, env, { reveal: seg(t, 1.3, 2.2), glow: env.glow(t, 1.3, 2.2), size: 9.5 * u, style: 'pill', alpha: leave });
      const keyIn = easeOut(seg(t, 2.35, 2.55)) * leave;
      const keyX = at[0] + 52 * u + 52 * u;
      keycap(ctx, '⏎', keyX, pillY - 10 * u, 20 * u, env, { alpha: keyIn, press: envelope(t, 2.7, 2.75, 2.85, 2.95) });
      env.layered(leave, (c) => stroke(c, check(keyX + 26 * u, pillY, u * 0.8), env, { to: easeOut(seg(t, 2.95, 3.2)), width: 1.7, taper: true, glow: env.glow(t, 2.95, 3.2) }));
    },
  },

  {
    id: 'keys',
    section: 'acts',
    verdict: 'next',
    title: 'Keycaps for shortcuts',
    line: 'When Oko presses a shortcut, keycaps drop in under the notch and press together while the eyes look down. When it waits for you to press one, each key lights as you hold it, then a check.',
    call: 'press_key(keys: "cmd+shift+4")\nwait_for(event: "key", keys: "cmd+shift+4", label: "Screenshot an area")',
    port: {
      status: 'small',
      today: 'press_key() presses with no visual at all. wait_for(event: "key") shows only the island’s “Waiting for … · Esc to cancel”.',
      needs: 'A keycap row in the overlay built from KeyComboParser’s parsed combo. Lighting held keys also needs a modifier-change monitor; the watcher only sees key-down today.',
    },
    duration: 7.4,
    still: 1.55,
    draw(ctx, t, env) {
      const { u, W } = env;
      const phase = t < 3.4 ? 0 : 1;
      const lt = t - phase * 3.4;
      const look = envelope(lt, 0.3, 0.6, 2.4, 2.8);
      const scene = desktop(ctx, env, { gaze: [0, 0.85 * look], tiles: false });
      const leave = 1 - seg(lt, 2.6, 3.0);
      const glyphs = ['⌘', '⇧', '4'];
      const size = 26 * u;
      const gap = 6 * u;
      const rowW = glyphs.length * size + (glyphs.length - 1) * gap;
      const left = W / 2 - rowW / 2;
      const top = scene.notch.h + 16 * u;
      const press = phase === 0 ? envelope(lt, 1.3, 1.4, 1.65, 1.8) : envelope(lt, 2.0, 2.05, 2.2, 2.3);
      glyphs.forEach((glyph, i) => {
        const a = easeOut(seg(lt, 0.45 + i * 0.15, 0.7 + i * 0.15)) * leave;
        const lit = phase === 1 ? easeOut(seg(lt, 1.0 + i * 0.3, 1.15 + i * 0.3)) : 0;
        keycap(ctx, glyph, left + i * (size + gap), top - (1 - a) * 6 * u, size, env, { alpha: a, press, lit: lit * (1 - seg(lt, 2.1, 2.3)) });
      });
      const below = top + size + 14 * u;
      if (phase === 0) {
        // The pen's light sweeps under the keys as Oko presses them.
        const sweep = curve([left + rowW * 0.15, top + size + 7 * u], [left + rowW * 0.85, top + size + 7 * u], 0, 16);
        env.layered(leave, (c) => stroke(c, sweep, env, { to: easeOut(seg(lt, 1.3, 1.6)), width: 1.6, taper: true, glow: env.glow(lt, 1.3, 1.6) }));
        pill(ctx, 'Pressed ⌘⇧4', W / 2, below + 10 * u, env, { alpha: easeOut(seg(lt, 1.7, 1.9)) * leave, align: 'center' });
        tag(ctx, env, 'PRESS_KEY — OKO PRESSES', envelope(lt, 0.1, 0.25, 2.9, 3.2));
      } else {
        env.layered(leave, (c) => stroke(c, check(W / 2 - 6 * u, below + 4 * u, u), env, { to: easeOut(seg(lt, 2.25, 2.55)), width: 1.9, taper: true, glow: env.glow(lt, 2.25, 2.55) }));
        pill(ctx, 'Screenshot an area', W / 2, below + 24 * u, env, { alpha: easeOut(seg(lt, 0.8, 1.0)) * leave * (1 - seg(lt, 2.1, 2.3)), align: 'center' });
        tag(ctx, env, 'WAIT_FOR(KEY) — YOU PRESS', envelope(lt, 0.1, 0.25, 2.9, 3.2));
      }
    },
  },
];
