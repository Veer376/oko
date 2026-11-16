// The demo's opening shot: Oko asleep on black, it wakes, and two lines say what it is.
//
// The eyes are the reference rig (Design/eyes/engine.js) stepped at exact times,
// so the shot is the same character the app draws. Each frame is an SVG,
// rasterised with rsvg-convert and encoded with ffmpeg.
//
//   node Demo/opening/render.mjs [--frames <dir>] [--still <seconds>] [--scale <0...1>]
//
// --still writes one PNG at that time instead of the whole shot; --scale renders smaller (review).
import { execFile } from 'node:child_process';
import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { cpus, tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { Eyes, eyePath } from '../../Design/eyes/engine.js';

const run = promisify(execFile);
const here = dirname(fileURLToPath(import.meta.url)), root = resolve(here, '../..');
const flag = (name) => { const k = process.argv.indexOf(`--${name}`); return k < 0 ? null : process.argv[k + 1]; };

const W = 3840, H = 2160, FPS = 60;
const INK = '#F4F3EE';
// The cut, in seconds.
const SHOT = { length: 5.6, fadeIn: 0.45, z: 0.1, wake: 1.2, line1: 2.0, line2: 2.95 };
const EYES = { unit: 6.6, y: 850 };           // pixels per rig unit, and where the pair sits
const PUSH = { from: 1, to: 1.07 };           // the slow move in, over the whole shot
const LINES = [
  { text: 'This is Oko.', at: SHOT.line1, y: 1580, size: 150, weight: 500, alpha: 1 },
  { text: 'It lives in your notch.', at: SHOT.line2, y: 1780, size: 150, weight: 400, alpha: 0.56 },
];

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
const smooth = (u) => { u = clamp(u, 0, 1); return u * u * (3 - 2 * u); };
const easeOut = (u) => 1 - Math.pow(1 - clamp(u, 0, 1), 3);
const n = (v) => v.toFixed(2);
/// A round loop is drawn as a curve through the midpoints of its sides, which sits a hair inside the
/// true circle. At notch size that is nothing; this large it shows as a step where a cap meets a
/// straight side, so the shot pushes each round loop back out to its radius.
const full = (eye) => ({ ...eye, loops: eye.loops.map((loop) => {
  if (!loop.round) return loop;
  const cx = loop.pts.reduce((s, p) => s + p[0], 0) / loop.pts.length, cy = loop.pts.reduce((s, p) => s + p[1], 0) / loop.pts.length;
  const k = 1 / Math.cos(Math.PI / loop.pts.length);
  return { ...loop, pts: loop.pts.map((p) => [cx + (p[0] - cx) * k, cy + (p[1] - cy) * k]) };
}) });

/// One frame of the shot as an SVG document. `eyes` has already been advanced to `t`.
function frameSVG(eyes, t) {
  const frame = eyes.frame('display'), light = eyes.light();
  const push = PUSH.from + (PUSH.to - PUSH.from) * smooth(t / SHOT.length);
  const fade = smooth(t / SHOT.fadeIn);
  const defs = [], body = [];
  if (light) {
    const [x1, y1, x2, y2] = Eyes.lightAxis;
    defs.push(`<linearGradient id="light" gradientUnits="userSpaceOnUse" x1="${n(x1)}" y1="${n(y1)}" x2="${n(x2)}" y2="${n(y2)}">${
      light.map((s) => `<stop offset="${s.at.toFixed(4)}" stop-color="rgb(${s.rgb.map(Math.round).join(',')})"/>`).join('')}</linearGradient>`);
  }
  frame.eyes.forEach((eye, i) => {
    if (!eye || eye.alpha <= 0.002) return;
    let clip = '';
    if (eye.window && eye.window.length >= 3) {
      defs.push(`<clipPath id="lid${i}"><path d="M${eye.window.map((p) => `${n(p[0])} ${n(p[1])}`).join('L')}Z"/></clipPath>`);
      clip = ` clip-path="url(#lid${i})"`;
    }
    body.push(`<path d="${eyePath(full(eye))}" fill="${light ? 'url(#light)' : INK}" opacity="${eye.alpha.toFixed(3)}"${clip}/>`);
  });
  for (const mark of frame.marks) {
    if (mark.pts.length < 2 || mark.alpha <= 0.002) continue;
    body.push(`<path d="M${mark.pts.map((p) => `${n(p[0])} ${n(p[1])}`).join('L')}" fill="none" stroke="${INK}" stroke-width="${n(mark.width)}" stroke-linecap="round" stroke-linejoin="round" opacity="${mark.alpha.toFixed(3)}"/>`);
  }
  const lines = LINES.map((line) => {
    const u = easeOut((t - line.at) / 0.6);
    if (u <= 0) return '';
    return `<text x="${W / 2}" y="${n(line.y + 26 * (1 - u))}" text-anchor="middle" font-family="Geist" font-size="${line.size}" font-weight="${line.weight}" letter-spacing="-3.6" fill="${INK}" opacity="${(line.alpha * u).toFixed(3)}">${line.text}</text>`;
  }).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">
<rect width="${W}" height="${H}" fill="#000"/>
<defs>${defs.join('')}</defs>
<g transform="translate(${W / 2} ${H / 2}) scale(${push.toFixed(5)}) translate(${-W / 2} ${-H / 2})" opacity="${fade.toFixed(3)}">
<g transform="translate(${W / 2} ${EYES.y}) scale(${EYES.unit})">${body.join('')}</g>
${lines}
</g>
</svg>`;
}

/// The whole performance, frame by frame: asleep, one z, then the wake act.
function* shot() {
  const eyes = new Eyes({ seed: 7 });
  eyes.idleBits = false;                       // rest holds still under the lines; no stray bit
  eyes.setState('sleep');
  eyes.advance(1.5);                           // already asleep when the shot opens
  const total = Math.round(SHOT.length * FPS);
  const cues = [[SHOT.z, () => eyes.z()], [SHOT.wake, () => eyes.act('wake')]];
  for (let k = 0; k < total; k++) {
    const t = k / FPS;
    while (cues.length && t >= cues[0][0] - 1e-9) cues.shift()[1]();
    yield { k, t, svg: frameSVG(eyes, t) };
    eyes.advance(1 / FPS);
  }
}

// The captions are set in Geist, the site's face; point fontconfig at the copy in the repository.
const work = flag('frames') ? resolve(flag('frames')) : join(tmpdir(), 'oko-opening-frames');
mkdirSync(work, { recursive: true });
const fonts = join(work, 'fonts.conf');
writeFileSync(fonts, `<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig><dir>${join(root, 'Website/assets/fonts')}</dir><cachedir>${join(work, 'fontcache')}</cachedir></fontconfig>`);
const env = { ...process.env, FONTCONFIG_FILE: fonts, PANGOCAIRO_BACKEND: 'fontconfig' }; // pango's default on a Mac ignores fontconfig
const scale = Number(flag('scale') ?? 1);
const raster = (svg, png) => {
  writeFileSync(svg.path, svg.text);
  return run('rsvg-convert', ['-w', String(Math.round(W * scale)), '-h', String(Math.round(H * scale)), '-o', png, svg.path], { env });
};

const still = flag('still');
if (still !== null) {
  const want = Number(still);
  for (const { t, svg } of shot()) {
    if (t + 1e-9 < want) continue;
    const png = join(work, `still-${want.toFixed(2)}.png`);
    await raster({ path: join(work, 'still.svg'), text: svg }, png);
    console.log(png);
    break;
  }
} else {
  for (const name of ['svg', 'png']) { rmSync(join(work, name), { recursive: true, force: true }); mkdirSync(join(work, name)); }
  const jobs = [...shot()], lanes = Math.max(2, cpus().length - 2);
  let next = 0;
  await Promise.all(Array.from({ length: lanes }, async () => {
    while (next < jobs.length) {
      const { k, svg } = jobs[next++], id = String(k).padStart(4, '0');
      await raster({ path: join(work, 'svg', `${id}.svg`), text: svg }, join(work, 'png', `${id}.png`));
    }
  }));
  const out = join(here, 'oko-opening.mp4');
  await run('ffmpeg', ['-y', '-loglevel', 'error', '-framerate', String(FPS), '-i', join(work, 'png', '%04d.png'),
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '12', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', out]);
  console.log(`${jobs.length} frames -> ${out}`);
}
