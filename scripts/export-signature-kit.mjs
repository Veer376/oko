#!/usr/bin/env node
// The signature kit: everything another platform needs, in neutral formats.
// The sources stay where they are designed (Design/tokens.json and the design labs);
// this writes the parts that otherwise exist only as web modules or Swift.
//
//   node scripts/export-signature-kit.mjs            write Design/kit/
//   node scripts/export-signature-kit.mjs --check    fail if anything is stale or has drifted
//   node scripts/export-signature-kit.mjs --bundle <dir>   copy the whole kit, self-contained, to <dir>
import { copyFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const at = (...parts) => join(root, ...parts);
const read = (...parts) => readFileSync(at(...parts), 'utf8');

// The brand modules are written for a page. They need only this much of one.
globalThis.matchMedia ??= () => ({ matches: false, addEventListener() {} });
const { Eyes, DEFAULT_GEOMETRY, STATE_NAMES, GESTURE_NAMES, ACT_NAMES, TONES, eyePath } = await import(at('Design/eyes/engine.js'));
const { AGENT, NAME, NAME_BOX, K_PATH, K_STROKE } = await import(at('Design/brand/shapes.js'));
const { HELLO } = await import(at('Design/brand/mark.js'));
const { ICON_NAMES, iconArtwork } = await import(at('Design/icons/icons.js'));
const { replay, referenceRig } = await import(at('Design/kit/replay.mjs'));
const tokens = JSON.parse(read('Design/tokens.json'));

/// One settled frame of the rig, as path data.
function still(geometry) {
  const rig = new Eyes({ seed: 7, geometry });
  rig.advance(0.3);
  return { display: rig.frame('display').eyes.map(eyePath), micro: rig.frame('micro').eyes.map(eyePath) };
}
const rest = still(tokens.signature.eye), word = still({ ...tokens.signature.eye, ...tokens.signature.name });
const ink = `#${tokens.signature.colors.ink}`;
const svg = (box, body) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${box.join(' ')}" fill="${ink}">${body}</svg>\n`;
const EYES_BOX = [-112, -72, 224, 144];

const outputs = {
  'icons.json': `${JSON.stringify({
    grid: 16,
    stroke: { width: 1.5, cap: 'round', join: 'round', colour: 'the text colour' },
    parts: {
      plain: 'outline only',
      a: 'the acting part: filled, no stroke. It is the part that moves.',
      'a r': 'acting, filled, with a 1.3 stroke', 'a s': 'acting, stroke only, 1.9', 'a l': 'acting, stroke only, 1.5',
      'data-anchor': 'the point the acting part turns or scales about, in grid units',
    },
    motion: 'icon-motion.json holds the hover pose and the live sequence of each icon',
    icons: Object.fromEntries(ICON_NAMES.map((name) => [name, iconArtwork(name)])),
  }, null, 2)}\n`,
  'marks.json': `${JSON.stringify({
    unit: 'One resting eye is 100 units tall. The pair is centred on 0,0. y grows downward.',
    agent: { use: 'Oko itself: notch, capsule, app icon, tab icon, onboarding.', geometry: tokens.signature.eye, box: EYES_BOX, display: rest.display, micro: rest.micro, microUse: 'the small drawing: use it when the eyes are about 15 px tall or less' },
    name: { use: 'The name: headers, titles, share cards, installer, About, legal.', geometry: { ...tokens.signature.eye, ...tokens.signature.name }, box: NAME_BOX, eyes: word.display, k: { path: K_PATH, stroke: K_STROKE, join: 'round' } },
    rule: 'The eyes alone are the agent; the wordmark is the name. They never sit side by side.',
    between: 'One rig draws both: geometry moves from agent to name on a spring (omega 7.2, zeta 0.72). The k rises over the last 42% of the way and leaves first. As the name the eyes glance only 22% as far and play no idle bits.',
    hello: { note: 'Beats as [milliseconds, label or null, step].', ...HELLO },
    states: STATE_NAMES, gestures: GESTURE_NAMES, acts: ACT_NAMES,
    light: { note: 'The signal light: a gradient fixed to the surface and seen through both eyes. Colours repeat down its axis one band apart; drift is bands per second, negative rises.', axis: Eyes.lightAxis.map((v) => Math.round(v * 100) / 100),
      ...Object.fromEntries(Object.entries(TONES).map(([name, tone]) => [name, { colors: tone.colors.map((c) => '#' + c.map((v) => v.toString(16).padStart(2, '0')).join('').toUpperCase()), drift: tone.drift, rises: tone.rises }])) },
  }, null, 2)}\n`,
  'eyes.svg': svg(EYES_BOX, rest.display.map((d) => `<path d="${d}"/>`).join('')),
  'wordmark.svg': svg(NAME_BOX, `<path d="${K_PATH}" stroke="${ink}" stroke-width="${K_STROKE}" stroke-linejoin="round"/>${word.display.map((d) => `<path d="${d}"/>`).join('')}`),
};

// --- drift: the same numbers, written in more than one place ----------------------
const problems = [];
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const pick = (object, keys) => Object.fromEntries(keys.map((key) => [key, object[key]]));
const expect = (ok, message) => { if (!ok) problems.push(message); };
const eye = tokens.signature.eye, fixturePath = at('Design/kit/eyes.fixture.json');
expect(same(DEFAULT_GEOMETRY, eye), 'Design/eyes/engine.js DEFAULT_GEOMETRY differs from tokens signature.eye');
expect(same(AGENT, pick(eye, Object.keys(AGENT))), 'Design/brand/shapes.js AGENT differs from tokens signature.eye');
expect(same(NAME, tokens.signature.name), 'Design/brand/shapes.js NAME differs from tokens signature.name');
const fall = tokens.signature.notch.fall;
expect(read('Packages/DynamicNotchKit/Sources/DynamicNotchKit/Utility/WindowGlass.swift').includes(fall.map(([p, w]) => `(${p}, ${w})`).join(', ')), 'WindowGlass.swift does not use tokens signature.notch.fall');
expect(fall.every(([p, w]) => read('Website/site/site.css').includes(`* ${w})) calc(var(--band) + var(--below) * ${p})`)), 'Website/site/site.css does not use tokens signature.notch.fall');
if (!existsSync(fixturePath)) problems.push('Design/kit/eyes.fixture.json is missing: run node Design/eyes/export-parity.mjs');
else {
  const text = readFileSync(fixturePath, 'utf8'), fixture = JSON.parse(text);
  expect(same(fixture.geometry, eye), 'the eye fixture was recorded with other geometry: run node Design/eyes/export-parity.mjs');
  expect(read('Packages/Island/Tests/IslandUITests/SignatureEyesParityFixture.swift').includes(text.trim()), 'the Swift parity fixture and Design/kit/eyes.fixture.json differ: run node Design/eyes/export-parity.mjs');
  const result = replay(fixture, referenceRig(fixture));
  expect(!result.failures.length, `the rig no longer matches its fixture (${result.failures.length} differences): run node Design/eyes/export-parity.mjs, then port the change`);
}

const [mode, target] = process.argv.slice(2);
if (mode === '--check') {
  for (const [name, content] of Object.entries(outputs)) expect(existsSync(at('Design/kit', name)) && read('Design/kit', name) === content, `Stale signature kit: Design/kit/${name}`);
} else {
  for (const [name, content] of Object.entries(outputs)) writeFileSync(at('Design/kit', name), content);
}
if (problems.length) { for (const line of problems) console.error(line); process.exit(1); }

if (mode === '--bundle') {
  if (!target) { console.error('--bundle needs a folder'); process.exit(1); }
  const out = resolve(target), put = (from, to = from.split('/').pop()) => { mkdirSync(dirname(join(out, to)), { recursive: true }); copyFileSync(at(from), join(out, to)); };
  for (const name of ['eyes.fixture.json', ...Object.keys(outputs)]) put(`Design/kit/${name}`);
  put('Design/SIGNATURE.md'); put('Design/tokens.json'); put('Design/eyes/engine.js'); put('Design/icons/icon-motion.json');
  for (const font of ['Geist-Regular.ttf', 'Geist-Medium.ttf', 'Geist-SemiBold.ttf', 'GeistMono-Regular.ttf', 'Geist-OFL.txt']) put(`Packages/Island/Sources/IslandUI/Resources/${font}`, `fonts/${font}`);
  // In the bundle the rig sits beside its replayer.
  writeFileSync(join(out, 'README.md'), read('Design/kit/README.md').replaceAll('](../SIGNATURE.md)', '](SIGNATURE.md)').replaceAll('`../tokens.json`', '`tokens.json`').replaceAll('`Design/eyes/engine.js`', '`engine.js`').replaceAll('`Design/icons/icon-motion.json`', '`icon-motion.json`'));
  writeFileSync(join(out, 'replay.mjs'), read('Design/kit/replay.mjs').replace('../eyes/engine.js', './engine.js').replace('node Design/kit/replay.mjs', 'node replay.mjs').replace('Run it from the repository root:', 'Run it from this folder:'));
  console.log(`Signature kit bundled to ${out}`);
} else console.log(mode === '--check' ? 'Signature kit is current.' : `Signature kit written: ${Object.keys(outputs).join(', ')}`);
