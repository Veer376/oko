// One living mark: two eyes that can be the agent or spell the name.
// As the agent they are narrow and close. To spell the name they part, widen
// into letters, and a k rises between them. One rig draws both, so the change
// is continuous and can be interrupted anywhere.
import { Eyes } from '../eyes/engine.js';
import { node, reduced, AGENT, NAME, NAME_BOX, kNode } from './shapes.js';

const lerp = (a, b, t) => a + (b - a) * t;
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
const smooth = (u) => { const t = clamp(u, 0, 1); return t * t * (3 - 2 * t); };

const NEVER = 1e12;
/// The hello moment, as beats: [milliseconds, name on the track or null, step].
/// "appear" and "settle" also belong to the page: it reveals the stage on the
/// first and shows the line on the second.
export const HELLO = {
  full: [[0, 'Dark', 'sleep'], [300, 'Closed', 'appear'], [750, 'Wakes', 'wakeSlowly'], [1350, 'Looks around', 'lookLeft'], [1750, null, 'lookRight'],
    [2150, 'Sees you', 'see'], [2600, 'Says its name', 'name'], [3500, 'Settles', 'settle'], [3900, null, 'release']],
  short: [[0, 'Closed', 'sleep'], [1, null, 'appear'], [200, 'Wakes', 'wake'], [600, 'Says its name', 'name'], [1250, 'Settles', 'settle'], [1400, null, 'release']],
};

export class LiveMark {
  constructor(host, { seed = 3, displayName = 'Oko' } = {}) {
    this.displayName = displayName;
    this.svg = node('svg', { viewBox: NAME_BOX.join(' '), class: 'wm', role: 'img', 'aria-label': `The ${displayName} eyes` }, host);
    this.k = kNode(this.svg);
    this.eyes = new Eyes({ seed, geometry: AGENT });
    this.eyes.setReducedMotion(reduced.matches);
    reduced.addEventListener('change', () => this.eyes.setReducedMotion(reduced.matches));
    this.eyes.addView(node('g', { fill: 'currentColor' }, this.svg), { optical: 'display' });
    this.m = 0; this.v = 0; this.target = 0; // m: 0 is the agent, 1 is the name
    this.pose();
    this.eyes.start();
    let last = performance.now();
    const frame = (now) => {
      requestAnimationFrame(frame);
      const dt = Math.min(0.05, (now - last) / 1000); last = now;
      if (document.hidden) return;
      // A lightly under-damped spring: it settles with one small overshoot.
      const omega = 7.2, zeta = 0.72;
      for (let left = dt; left > 1e-6; left -= 1 / 240) {
        const h = Math.min(1 / 240, left);
        this.v += (omega * omega * (this.target - this.m) - 2 * zeta * omega * this.v) * h;
        this.m += this.v * h;
      }
      this.pose();
    };
    requestAnimationFrame(frame);
  }

  /// Become the name (true) or the agent (false).
  spell(name, { instant = false } = {}) {
    // This artwork spells Oko; alternate display names still use the eyes.
    const wordmark = name && this.displayName === 'Oko';
    this.target = wordmark ? 1 : 0;
    this.svg.setAttribute('aria-label', `The ${this.displayName} ${wordmark ? 'wordmark' : 'eyes'}`);
    if (instant || reduced.matches) { this.m = this.target; this.v = 0; this.pose(); }
  }

  // --- the hello moment ------------------------------------------------------
  /// Closed, and with its idle life held still until release().
  sleep() {
    const { eyes } = this;
    this.spell(false, { instant: true });
    eyes.nextBlink = eyes.nextGaze = eyes.nextLid = NEVER;
    eyes.openTarget = [0, 0]; eyes.E.forEach((e) => { e.open.x = 0; e.open.v = 0; });
    eyes.look(0, 0, false);
  }
  wake(slowly = false) { this.eyes.openRate = [46, slowly ? 7 : 24]; this.eyes.openTarget = [1, 1]; }
  /// Hand the eyes back to their own idle life.
  release() { const { eyes } = this; eyes.openRate = [46, 24]; eyes.openTarget = [1, 1]; eyes.nextBlink = eyes.t + 2600; eyes.nextGaze = eyes.t + 1500; eyes.nextLid = eyes.t + 4200; }
  /// Play a cut. `on(step, ms)` is called at every beat. Returns a function that stops it.
  hello(cut, on = () => {}) {
    const { eyes } = this, steps = {
      sleep: () => this.sleep(), appear: () => {}, wake: () => this.wake(), wakeSlowly: () => this.wake(true),
      lookLeft: () => eyes.look(-0.7, 0, false), lookRight: () => eyes.look(0.7, -0.05, false),
      see: () => { eyes.look(0, 0, false); eyes.G.fs.v += 0.45; }, // the small pop every acknowledgement gets
      name: () => { eyes.blink({ hold: 30 }); this.spell(true); },
      settle: () => eyes.blink({ hold: 60 }), release: () => this.release(),
    };
    if (reduced.matches) { // no performance: only the result
      this.sleep(); this.spell(true, { instant: true }); this.release();
      for (const [ms, , step] of HELLO[cut]) on(step, ms);
      return () => {};
    }
    const timers = HELLO[cut].map(([ms, , step]) => setTimeout(() => { steps[step](); on(step, ms); }, ms));
    return () => timers.forEach(clearTimeout);
  }

  pose() {
    const { eyes, k, m } = this, t = clamp(m, -0.04, 1.06);
    eyes.geo.ratio = lerp(AGENT.ratio, NAME.ratio, t);
    eyes.geo.gap = Math.min(1.97, lerp(AGENT.gap, NAME.gap, t));
    eyes.geo.tilt = lerp(AGENT.tilt, NAME.tilt, t);
    eyes.geo.round = lerp(AGENT.round, NAME.round, clamp(t, 0, 1));
    // The k waits until the eyes have made room, and leaves before they close in.
    const rise = smooth((m - 0.58) / 0.42);
    k.setAttribute('transform', `translate(0 50) scale(${(0.92 + 0.08 * rise).toFixed(3)} ${Math.max(0.001, rise).toFixed(3)}) translate(0 -50)`);
    k.setAttribute('opacity', smooth(rise * 2.5).toFixed(3));
    k.style.display = rise < 0.004 ? 'none' : '';
  }
}
