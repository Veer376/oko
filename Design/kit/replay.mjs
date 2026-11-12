// How a port of the eye rig proves itself.
//
// eyes.fixture.json is one seeded script: set a state, play a gesture, advance
// the clock. After every advance it records, for both optical sizes and both
// eyes, eight numbers that summarise the outline:
//   points, meanX, meanY, minX, minY, maxX, maxY, alpha
// in rig units (one resting eye is 100 units tall, the pair is centred on 0,0).
// A port builds its rig with the fixture's seed and geometry, replays the steps
// and must match every number within `tolerance`. The point count must be equal.
//
// This file replays the fixture against the reference rig, and is the model to
// translate. Run it from the repository root:
//   node Design/kit/replay.mjs
import { readFileSync } from 'node:fs';
import { Eyes } from '../../Website/eyes/engine.js';

/// The eight numbers for one eye. `points` is the outline as [x, y] pairs.
export function summary(points, alpha) {
  if (!points.length) return [0, 0, 0, 0, 0, 0, 0, alpha];
  const xs = points.map((p) => p[0]), ys = points.map((p) => p[1]);
  const mean = (a) => a.reduce((s, v) => s + v, 0) / a.length;
  return [points.length, mean(xs), mean(ys), Math.min(...xs), Math.min(...ys), Math.max(...xs), Math.max(...ys), alpha];
}

/// Replays `fixture` through `rig` and returns { compared, worst, failures }.
/// A rig needs: setState(name), play(gesture), advance(seconds), and
/// outlines(optical) -> { points: [eye0, eye1], alpha: [a0, a1] }.
export function replay(fixture, rig) {
  let compared = 0, worst = 0;
  const failures = [];
  fixture.steps.forEach((step, index) => {
    if (step.set) { rig.setState(step.set); return; }
    if (step.play) { rig.play(step.play); return; }
    rig.advance(step.advance);
    for (const optical of ['display', 'micro']) {
      const frame = rig.outlines(optical);
      step[optical].forEach((want, eye) => {
        const got = summary(frame.points[eye], frame.alpha[eye]);
        if (got[0] !== want[0]) failures.push(`step ${index} ${optical} eye ${eye}: ${got[0]} points, expected ${want[0]}`);
        for (let k = 1; k < 8; k++) {
          const off = Math.abs(got[k] - want[k]);
          worst = Math.max(worst, off);
          if (off > fixture.tolerance) failures.push(`step ${index} ${optical} eye ${eye} ${fixture.summary[k]}: ${got[k]}, expected ${want[k]}`);
        }
        compared++;
      });
    }
  });
  return { compared, worst, failures };
}

/// The reference rig, wrapped in the four calls a port must offer.
export function referenceRig({ seed, geometry }) {
  const eyes = new Eyes({ seed, geometry }), stub = { setAttribute() {} };
  eyes.views.push({ paths: [stub, stub], optical: 'display' }, { paths: [stub, stub], optical: 'micro' });
  const points = (d) => { const n = (d.match(/-?\d+\.\d+/g) ?? []).map(Number); return Array.from({ length: n.length / 2 }, (_, i) => [n[2 * i], n[2 * i + 1]]); };
  return {
    setState: (name) => eyes.setState(name), play: (gesture) => eyes.play(gesture), advance: (seconds) => eyes.advance(seconds),
    outlines: (optical) => ({ points: eyes.paths[optical].d.map(points), alpha: eyes.paths[optical].alpha }),
  };
}

export const loadFixture = () => JSON.parse(readFileSync(new URL('./eyes.fixture.json', import.meta.url), 'utf8'));

if (process.argv[1] && import.meta.url.endsWith(process.argv[1].split('/').pop())) {
  const fixture = loadFixture(), result = replay(fixture, referenceRig(fixture));
  for (const line of result.failures.slice(0, 12)) console.error(line);
  console.log(`${result.compared} outlines compared, worst difference ${result.worst.toFixed(4)} units, ${result.failures.length} failures`);
  process.exit(result.failures.length ? 1 : 0);
}
