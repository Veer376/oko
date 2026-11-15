// How a port of the eye rig proves itself.
//
// eyes.fixture.json is one seeded script. A step either tells the rig something
// (state, tool, act, signal, level, pointer) or advances the clock. After every
// advance it records:
//   display, micro   for each optical size and each eye, eleven numbers:
//                    points, meanX, meanY, minX, minY, maxX, maxY, alpha of the
//                    outline (all loops together), then windowPoints,
//                    windowMeanX, windowMeanY of the lid's clip (zeros if none)
//   light            the signal light as [at, r, g, b] per gradient stop
//   marks            the small marks (a z) as [x, y, alpha] each
// in rig units (one resting eye is 100 units tall, the pair is centred on 0,0).
// A port builds its rig with the fixture's seed and geometry, replays the steps
// and must match every number within `tolerance`. Counts must be equal.
//
// This file replays the fixture against the reference rig, and is the model to
// translate. Run it from the repository root:
//   node Design/kit/replay.mjs
import { readFileSync } from 'node:fs';
import { Eyes } from '../eyes/engine.js';

const round = (v) => Math.round(v * 1000) / 1000;
const mean = (a) => a.reduce((s, v) => s + v, 0) / a.length;

/// The eleven numbers for one eye of a frame (null when the eye is hidden).
export function summary(eye) {
  if (!eye) return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
  const pts = eye.loops.flatMap((loop) => loop.pts), xs = pts.map((p) => p[0]), ys = pts.map((p) => p[1]);
  const w = eye.window ?? [];
  return [pts.length, mean(xs), mean(ys), Math.min(...xs), Math.min(...ys), Math.max(...xs), Math.max(...ys), eye.alpha,
    w.length, w.length ? mean(w.map((p) => p[0])) : 0, w.length ? mean(w.map((p) => p[1])) : 0];
}

/// What one advance leaves behind, as the fixture stores it.
export function record(rig) {
  const frames = { display: rig.frame('display'), micro: rig.frame('micro') };
  return {
    display: frames.display.eyes.map((eye) => summary(eye).map(round)), micro: frames.micro.eyes.map((eye) => summary(eye).map(round)),
    light: (rig.light() ?? []).map((stop) => [stop.at, ...stop.rgb].map(round)),
    marks: frames.display.marks.map((mark) => [mean(mark.pts.map((p) => p[0])), mean(mark.pts.map((p) => p[1])), mark.alpha].map(round)),
  };
}

/// Replays `fixture` through `rig` and returns { compared, worst, failures }.
/// A rig needs: state(name), tool(name or null), act(name), signal(name or
/// null), level(0...1 or null), pointer([x, y] or null), advance(seconds),
/// frame(optical) and light(), shaped as the reference rig's are.
export function replay(fixture, rig) {
  let compared = 0, worst = 0;
  const failures = [];
  const check = (where, got, want, counts = 1) => {
    if (got.length !== want.length) { failures.push(`${where}: ${got.length} values, expected ${want.length}`); return; }
    got.forEach((value, k) => {
      const off = Math.abs(value - want[k]), limit = k < counts ? 0 : fixture.tolerance;
      if (k >= counts) worst = Math.max(worst, off);
      if (off > limit) failures.push(`${where} value ${k}: ${value}, expected ${want[k]}`);
    });
  };
  fixture.steps.forEach((step, index) => {
    if (step.advance === undefined) { const [name] = Object.keys(step); rig[name](step[name]); return; }
    rig.advance(step.advance);
    const got = record(rig);
    for (const optical of ['display', 'micro']) step[optical].forEach((want, eye) => { check(`step ${index} ${optical} eye ${eye}`, got[optical][eye], want); compared++; });
    if (got.light.length !== step.light.length) failures.push(`step ${index} light: ${got.light.length} stops, expected ${step.light.length}`);
    else step.light.forEach((want, k) => check(`step ${index} light stop ${k}`, [got.light[k][0], ...got.light[k].slice(1).map((c) => c / 10)], [want[0], ...want.slice(1).map((c) => c / 10)], 0));
    if (got.marks.length !== step.marks.length) failures.push(`step ${index} marks: ${got.marks.length}, expected ${step.marks.length}`);
    else step.marks.forEach((want, k) => check(`step ${index} mark ${k}`, got.marks[k], want, 0));
  });
  return { compared, worst, failures };
}

/// The reference rig, wrapped in the calls a port must offer.
export function referenceRig({ seed, geometry }) {
  const eyes = new Eyes({ seed, geometry });
  return {
    state: (name) => eyes.setState(name), tool: (name) => eyes.setTool(name), act: (name) => eyes.act(name),
    signal: (name) => eyes.setSignal(name), level: (value) => eyes.setLevel(value),
    pointer: (at) => (at ? eyes.setPointer(at[0], at[1]) : eyes.clearPointer()),
    advance: (seconds) => eyes.advance(seconds), frame: (optical) => eyes.frame(optical), light: () => eyes.light(),
  };
}

export const loadFixture = () => JSON.parse(readFileSync(new URL('./eyes.fixture.json', import.meta.url), 'utf8'));

if (process.argv[1] && import.meta.url.endsWith(process.argv[1].split('/').pop())) {
  const fixture = loadFixture(), result = replay(fixture, referenceRig(fixture));
  for (const line of result.failures.slice(0, 12)) console.error(line);
  console.log(`${result.compared} outlines compared, worst difference ${result.worst.toFixed(4)} units, ${result.failures.length} failures`);
  process.exit(result.failures.length ? 1 : 0);
}
