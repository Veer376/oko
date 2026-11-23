// How marks react and leave: guided steps that wait for the user, and exits that say why.
import { seg, easeOut, easeInOut, envelope, lerp, clamp01, handLoop, stroke, pill, userPointer, keycap } from '../hand.js';
import { settings, editor } from '../scenes.js';
import { center, handRing, frameAround, tag, check, islandStatus } from './kit.js';

/** The numbered badge on a step's loop; turns into a check once the step is done. */
function stepBadge(ctx, env, x, y, n, alpha, done, doneT) {
  const { u } = env;
  if (alpha <= 0) return;
  ctx.save();
  ctx.globalAlpha = alpha;
  ctx.fillStyle = done ? (env.dark ? '#3a3b41' : '#c9c8c3') : env.ink;
  ctx.beginPath();
  ctx.arc(x, y, 7 * u, 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();
  if (done) {
    const checkEnv = { ...env, ink: env.dark ? '#F4F3EE' : '#111216', counter: 'rgba(0,0,0,0)' };
    stroke(ctx, check(x - 4 * u, y, u * 0.62), checkEnv, { to: easeOut(doneT), width: 1.4 });
    return;
  }
  ctx.save();
  ctx.globalAlpha = alpha;
  ctx.fillStyle = env.dark ? '#08090a' : '#fbfaf7';
  ctx.font = `600 ${8.5 * env.u}px "Geist Mono", ui-monospace, monospace`;
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(String(n), x, y + 0.5);
  ctx.restore();
}

export default [
  {
    id: 'steps',
    section: 'react',
    verdict: 'first',
    title: 'Guided steps that wait for you',
    line: 'Step 1 is looped with its number. When you click it, the number turns into a check, Oko looks again, and only then draws step 2.',
    call: 'say("First, open Privacy & Security.")\nring(x: 40, y: 230, w: 250, h: 40)\nwait_for(event: "click", region: [40, 230, 250, 40], id: "step_1", label: "Privacy & Security")',
    port: {
      status: 'small',
      today: 'This flow works now. wait_for() watches for the click, ignores clicks elsewhere, then wakes the agent with a fresh screenshot for step 2. The marks just fade; the island says “Waiting: … · Esc to cancel”.',
      needs: 'A “done” path in the overlay: badge number from wait_for’s id, and the check before the marks leave.',
    },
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
        { n: 1, rect: row, pad: [5, 5], draw: [0.4, 1.1], click: 2.5, label: 'Privacy & Security' },
        { n: 2, rect: toggle, draw: [3.8, 4.5], click: 5.7, after: 2.6, label: 'Oko' },
      ];
      for (const step of steps) {
        if (step.after && t < step.after) continue;
        const ringAlpha = (1 - seg(t, step.click + 0.05, step.click + 0.4)) * fade;
        const path = handRing(step.rect, env, step.pad ? { padX: step.pad[0], padY: step.pad[1] } : {});
        env.layered(ringAlpha, (c) => {
          stroke(c, path, env, { to: easeInOut(seg(t, ...step.draw)), taper: true, width: 1.8, glow: env.glow(t, ...step.draw) });
        });
        const padX = (step.pad ? step.pad[0] : env.pen.padX) * u;
        const padY = (step.pad ? step.pad[1] : env.pen.padY) * u;
        const badgeIn = easeOut(seg(t, step.draw[0], step.draw[0] + 0.25)) * fade * (1 - seg(t, step.click + 0.9, step.click + 1.2));
        stepBadge(ctx, env, step.rect.x - padX + 1 * u, step.rect.y - padY + 1 * u, step.n, badgeIn, t >= step.click + 0.1, seg(t, step.click + 0.1, step.click + 0.4));
      }
      const waiting1 = envelope(t, 1.1, 1.3, 2.5, 2.6);
      const looking = envelope(t, 2.7, 2.85, 3.6, 3.75);
      const waiting2 = envelope(t, 4.5, 4.7, 5.7, 5.8);
      islandStatus(ctx, env, 'Waiting: Privacy & Security · Esc to cancel', waiting1 * fade);
      islandStatus(ctx, env, `Looking again${'.'.repeat(1 + (Math.floor(t * 4) % 3))}`, looking * fade);
      islandStatus(ctx, env, 'Waiting: Oko · Esc to cancel', waiting2 * fade);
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
    id: 'wait-outcomes',
    section: 'react',
    verdict: 'next',
    title: 'Three ways a wait ends',
    line: 'The step’s loop answers how it ended. Your click closes it into a check. Esc pulls it back along its path. A timeout drains it to muted ink and lets it go; never red.',
    call: 'wait_for(event: "click", region: [860, 300, 70, 40], timeout: 30, label: "Turn on Oko")',
    port: {
      status: 'small',
      today: 'All three end the same way: the marks fade in 0.18 s (0.25 s on timeout) and the island status clears.',
      needs: 'Pass the outcome to the overlay with the clear (StageCoordinator already has it), and three exit curves in the renderer.',
    },
    duration: 10.2,
    still: 2.45,
    draw(ctx, t, env) {
      const { u, W, H } = env;
      const phase = Math.min(2, Math.floor(t / 3.4));
      const lt = t - phase * 3.4;
      const clicked = phase === 0 && lt >= 2.1;
      const s = settings(ctx, env, { toggles: { 0: clicked ? easeInOut(seg(lt, 2.1, 2.3)) : 0 } });
      const target = s.cards[0].control;
      const [cx, cy] = center(target);
      const ring = handRing(target, env);
      const drawn = easeInOut(seg(lt, 0.2, 0.9));
      const glow = env.glow(lt, 0.2, 0.9);
      const leave = 1 - seg(lt, 2.95, 3.3);
      const label = 'Turn on Oko';
      let labelAlpha = easeOut(seg(lt, 0.9, 1.15));

      if (phase === 0) {
        // Clicked: the loop lets go as a check strokes in beside the control.
        env.layered((1 - seg(lt, 2.15, 2.4)) * leave, (c) => stroke(c, ring, env, { to: drawn, taper: true, width: 1.8, glow }));
        env.layered(leave, (c) => {
          stroke(c, check(target.x - 24 * u, cy, u), env, { to: easeOut(seg(lt, 2.2, 2.55)), width: 1.9, taper: true, glow: env.glow(lt, 2.2, 2.55) });
        });
        labelAlpha *= 1 - seg(lt, 2.1, 2.3);
        pill(ctx, 'Done', cx, target.y - 23 * u, env, { alpha: easeOut(seg(lt, 2.35, 2.6)) * leave, align: 'center' });
        const k = easeInOut(seg(lt, 1.0, 2.0));
        const px = lerp(W * 0.3, cx + 2 * u, k);
        const py = lerp(H * 0.92, cy + 1 * u, k);
        if (lt > 0.95 && leave > 0) userPointer(ctx, px, py, { pressed: lt > 2.05 && lt < 2.2 });
      } else if (phase === 1) {
        // Esc: the loop retracts back along its path.
        const back = easeInOut(seg(lt, 1.75, 2.1));
        env.layered(1, (c) => stroke(c, ring, env, { to: drawn * (1 - back), taper: true, width: 1.8, glow: Math.max(glow, back > 0 && back < 1 ? 0.8 : 0) }));
        labelAlpha *= 1 - seg(lt, 1.7, 1.9);
        const keyIn = envelope(lt, 1.3, 1.45, 2.4, 2.6);
        keycap(ctx, 'esc', W - 44 * u, H - 44 * u, 24 * u, env, { alpha: keyIn, press: envelope(lt, 1.6, 1.65, 1.8, 1.9) });
      } else {
        // Timeout: the loop drains to muted ink, then goes. Never red.
        const drain = seg(lt, 1.7, 2.1);
        env.layered(1 - seg(lt, 2.2, 3.1), (c) => stroke(c, ring, env, { to: drawn, taper: true, width: 1.8 - 0.6 * drain, tone: drain > 0.4 ? 'muted' : 'ink', glow: glow * (1 - drain) }));
        labelAlpha *= 1 - seg(lt, 1.8, 2.3);
      }
      pill(ctx, label, cx, target.y - 23 * u, env, { alpha: labelAlpha, align: 'center' });
      const waitingEnd = phase === 0 ? 2.1 : phase === 1 ? 1.7 : 1.7;
      const status = phase === 2 && lt > 1.2 ? 'Waiting: Turn on Oko · 0:00' : 'Waiting: Turn on Oko · Esc to cancel';
      islandStatus(ctx, env, status, envelope(lt, 0.9, 1.1, waitingEnd, waitingEnd + 0.15));
      const names = ['CLICKED — CHECK', 'ESC — RETRACT', 'TIMEOUT — DRAIN'];
      tag(ctx, env, names[phase], envelope(lt, 0, 0.15, 3.1, 3.35));
    },
  },

  {
    id: 'answer-pointer',
    section: 'react',
    verdict: 'next',
    title: 'Answer the user’s pointer',
    line: 'As your pointer nears the looped control the loop tightens and lights up: “yes, that one”. Clicking it turns into a check and it leaves.',
    call: 'wait_for(event: "click", region: [860, 300, 70, 40], label: "Turn this on")',
    port: {
      status: 'small',
      today: 'Nothing reacts to the pointer. While a click wait is armed, the watcher listens for mouse-down only (and clicks no longer clear the marks as stale).',
      needs: 'Pass the wait’s target box to the overlay. The overlay redraws every frame while marks are up, so it can read the pointer’s position each frame (no new permission) and turn the distance into a “near” value the loop reads.',
    },
    duration: 5.9,
    still: 2.9,
    draw(ctx, t, env) {
      const { u, W, H, pen } = env;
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
      const ring = handLoop(cx, cy, (target.w / 2 + pen.padX * u) * tighten, (target.h / 2 + pen.padY * u) * tighten, pen);
      env.layered((1 - seg(t, 3.3, 3.55)) * fade, (c) => {
        stroke(c, ring, env, {
          to: easeInOut(seg(t, 0.3, 1.0)), taper: true, width: 1.8 + 0.4 * near,
          glow: Math.max(env.glow(t, 0.3, 1.0), clicked ? 0 : 0.9 * near), head: near > 0.05 ? 1e4 : undefined,
        });
      });
      env.layered(fade, (c) => {
        stroke(c, check(target.x - 24 * u, cy, u), env, { to: easeOut(seg(t, 3.45, 3.8)), width: 1.9, taper: true, glow: env.glow(t, 3.45, 3.8) });
      });
      const label = clicked ? 'Done' : 'Turn this on';
      const labelAlpha = (clicked ? easeOut(seg(t, 3.6, 3.85)) : envelope(t, 1.0, 1.25, 3.2, 3.3)) * fade;
      pill(ctx, label, cx, target.y - 23 * u, env, { alpha: labelAlpha, align: 'center' });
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
    port: {
      status: 'small',
      today: 'clear() fades everything in 0.22 s. Barge-in, Stop, a steer, a scroll of 24 pt and an app switch all fade everything in 0.18 s.',
      needs: 'A reason passed with the clear; retract and freeze are renderer curves. Slip also needs the scroll’s direction, which the stale watch adds up but doesn’t keep.',
    },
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
        stroke(ctx, frame, env, { to: drawn * (1 - back), width: 1.6, glow: Math.max(env.glow(lt, 0.2, 0.9), back > 0 && back < 1 ? 0.8 : 0) });
      } else if (phase === 1) {
        const freezeAt = 0.85;
        const p = easeInOut(seg(Math.min(lt, freezeAt), 0.2, 1.4));
        const frozen = lt >= freezeAt;
        env.layered(1 - seg(lt, 1.25, 1.45), (c) => {
          stroke(c, frame, env, { to: p, width: 1.6, tone: frozen ? 'muted' : 'ink', glow: frozen ? 0 : 1 });
        });
      } else {
        env.layered(1 - clamp01(scroll / (24 * u)), (c) => {
          stroke(c, frame, env, { to: easeInOut(seg(lt, 0.2, 0.9)), width: 1.6, glow: env.glow(lt, 0.2, 0.9) });
        });
      }
      tag(ctx, env, names[phase], envelope(lt, 0, 0.15, 2.9, 3.15));
    },
  },
];
