// The reel's opening shot, vertical. Oko is awake on the first frame, filling
// the screen; the black it sits on collapses into the notch of a MacBook as the
// camera pulls back, then the camera lands on the notch and Oko says hello in
// its own panel.
//
// The eyes are the reference rig (Design/eyes/engine.js) stepped at exact times,
// so the shot is the same character the app draws. The notch, its wings and the
// open panel use the product's own measures (Design/notch/styles.css). Each
// frame is an SVG, rasterised with rsvg-convert and encoded with ffmpeg.
//
//   node Demo/opening/reel.mjs [--frames <dir>] [--still <seconds>] [--scale <0...1>]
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

// The frame is laid out at 1080 x 1920 and rendered at twice that.
const FW = 1080, FH = 1920, MASTER = 2, FPS = 60;
const INK = '#F4F3EE';

// The cut, in seconds.
const SHOT = {
  length: 4.4,
  preroll: 0.54,                // of the wake act: the shot opens on the instant the eyes pop
  pull: [0.5, 1.2],             // the black collapses and the camera pulls back to the whole MacBook
  land: [1.42, 2.02],           // then lands on the notch
  open: 1.78,                   // the panel drops
  lines: [1.98, 2.5],           // Oko's two lines
  read: 2.2,                    // it looks down at what it said
};

// The MacBook, in screen points (a 14 inch display), origin at the screen's top left.
const MAC = { w: 1512, h: 982, bezel: 12, menu: 32 };
const NOTCH = { cx: MAC.w / 2, w: 184, h: 32, wing: 40, r: 10, open: 384, openR: 22, ear: 7, body: 106 };
const MARK = { inset: 20, y: 16, unit: 16 / 124 };  // the eyes: centre from the island's left edge, and points per rig unit
const SAY = [
  { text: 'Hi, I’m Oko.', y: 74, weight: 500, alpha: 1 },
  { text: 'I live in your notch.', y: 115, weight: 400, alpha: 0.6 },
];

const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
const lerp = (a, b, u) => a + (b - a) * u;
const smooth = (u) => { u = clamp(u, 0, 1); return u * u * (3 - 2 * u); };
const easeOut = (u) => 1 - Math.pow(1 - clamp(u, 0, 1), 3);
const easeInOut = (u) => { u = clamp(u, 0, 1); return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2; };
const spring = (s, omega = 16, zeta = 0.7) => {
  if (s <= 0) return 0;
  const wd = omega * Math.sqrt(1 - zeta * zeta);
  return 1 - Math.exp(-zeta * omega * s) * (Math.cos(wd * s) + ((zeta * omega) / wd) * Math.sin(wd * s));
};
const n = (v) => v.toFixed(2);

// --- camera ------------------------------------------------------------------
// A view is a zoom (frame pixels per screen point) and where one fixed point,
// the resting eyes, lands in the frame. Moving between views turns the zoom
// evenly in log space and carries the eyes along a straight line.
const REST = [NOTCH.cx - NOTCH.w / 2 - NOTCH.wing + MARK.inset, MARK.y];
const view = (zoom, focus, anchor) => ({ zoom, at: [(REST[0] - focus[0]) * zoom + anchor[0], (REST[1] - focus[1]) * zoom + anchor[1]] });
const VIEWS = {
  eyes: view(43, REST, [FW / 2, 860]),                          // the pair fills the frame
  mac: view(0.62, [MAC.w / 2, 470], [FW / 2, 900]),             // the whole MacBook
  notch: view(2.7, [NOTCH.cx, 0], [FW / 2, 520]),               // the notch, with room below for the panel
};
const between = (a, b, u) => ({ zoom: Math.exp(lerp(Math.log(a.zoom), Math.log(b.zoom), u)), at: [lerp(a.at[0], b.at[0], u), lerp(a.at[1], b.at[1], u)] });
function camera(t) {
  const v = t < SHOT.pull[1]
    ? between(VIEWS.eyes, VIEWS.mac, easeInOut((t - SHOT.pull[0]) / (SHOT.pull[1] - SHOT.pull[0])))
    : between(VIEWS.mac, VIEWS.notch, easeInOut((t - SHOT.land[0]) / (SHOT.land[1] - SHOT.land[0])));
  // Never quite still: a slow creep in before the pull and after the landing, about the frame's centre.
  const creep = t < SHOT.pull[0] ? 1 - 0.05 * (1 - t / SHOT.pull[0]) : 1 + 0.035 * smooth((t - SHOT.land[1]) / (SHOT.length - SHOT.land[1]));
  const zoom = v.zoom * creep, cx = FW / 2, cy = 700;
  return { zoom, x: cx + (v.at[0] - REST[0] * v.zoom - cx) * creep, y: cy + (v.at[1] - REST[1] * v.zoom - cy) * creep };
}

// --- the MacBook ---------------------------------------------------------------
const MACBOOK = (() => {
  const { w, h, bezel: b } = MAC, base = h + b + 1;
  const menu = (x, text, weight = 500, anchor = 'start') => `<text x="${x}" y="21" font-family="Geist" font-size="13" font-weight="${weight}" text-anchor="${anchor}" fill="${INK}" opacity="0.82">${text}</text>`;
  const names = [['File', 72], ['Edit', 112], ['View', 154], ['Mailbox', 198], ['Message', 264], ['Window', 336], ['Help', 400]];
  return `<defs>
<linearGradient id="sky" x1="0" y1="0" x2="0.35" y2="1"><stop offset="0" stop-color="#262a5c"/><stop offset="0.5" stop-color="#6b4a8a"/><stop offset="1" stop-color="#e0916a"/></linearGradient>
<radialGradient id="cool" cx="0.16" cy="0.06" r="0.7"><stop offset="0" stop-color="#4d6fe0" stop-opacity="0.75"/><stop offset="1" stop-color="#4d6fe0" stop-opacity="0"/></radialGradient>
<radialGradient id="warm" cx="0.86" cy="0.9" r="0.75"><stop offset="0" stop-color="#ffcf86" stop-opacity="0.85"/><stop offset="1" stop-color="#ffcf86" stop-opacity="0"/></radialGradient>
<radialGradient id="rose" cx="0.62" cy="0.3" r="0.5"><stop offset="0" stop-color="#c86aa8" stop-opacity="0.45"/><stop offset="1" stop-color="#c86aa8" stop-opacity="0"/></radialGradient>
<radialGradient id="floor" cx="0.5" cy="0.5" r="0.5"><stop offset="0" stop-color="#8a5a9a" stop-opacity="0.34"/><stop offset="1" stop-color="#8a5a9a" stop-opacity="0"/></radialGradient>
<linearGradient id="deck" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#4a4a50"/><stop offset="1" stop-color="#19191c"/></linearGradient>
<clipPath id="screen"><rect width="${w}" height="${h}" rx="11"/></clipPath>
</defs>
<ellipse cx="${w / 2}" cy="${base + 40}" rx="${w * 0.62}" ry="150" fill="url(#floor)"/>
<path d="M${-74} ${base}H${w + 74}V${base + 9}Q${w + 74} ${base + 20} ${w + 54} ${base + 20}H${-54}Q${-74} ${base + 20} ${-74} ${base + 9}Z" fill="url(#deck)"/>
<rect x="${w / 2 - 96}" y="${base}" width="192" height="6" rx="3" fill="#121214"/>
<rect x="${-b}" y="${-b}" width="${w + 2 * b}" height="${h + 2 * b}" rx="22" fill="#000" stroke="#303034" stroke-width="1.5"/>
<g clip-path="url(#screen)">
<rect width="${w}" height="${h}" fill="url(#sky)"/><rect width="${w}" height="${h}" fill="url(#cool)"/><rect width="${w}" height="${h}" fill="url(#rose)"/><rect width="${w}" height="${h}" fill="url(#warm)"/>
<rect width="${w}" height="${MAC.menu}" fill="#000" opacity="0.16"/>
${menu(22, 'Mail', 600)}${names.map(([name, x]) => menu(x, name)).join('')}
${menu(w - 20, 'Mon 16 Nov   9:41', 500, 'end')}
</g>`;
})();

/// A round loop is drawn as a curve through the midpoints of its sides, which sits a hair inside the
/// true circle. At notch size that is nothing; filling the frame it shows as a step where a cap
/// meets a straight side, so the shot pushes each round loop back out to its radius.
const full = (eye) => ({ ...eye, loops: eye.loops.map((loop) => {
  if (!loop.round) return loop;
  const cx = loop.pts.reduce((s, p) => s + p[0], 0) / loop.pts.length, cy = loop.pts.reduce((s, p) => s + p[1], 0) / loop.pts.length;
  const k = 1 / Math.cos(Math.PI / loop.pts.length);
  return { ...loop, pts: loop.pts.map((p) => [cx + (p[0] - cx) * k, cy + (p[1] - cy) * k]) };
}) });

/// One optical size of the eyes as SVG, in rig units.
function eyesSVG(frame, light, id, opacity) {
  if (opacity <= 0.002) return '';
  const defs = [], body = [];
  frame.eyes.forEach((eye, i) => {
    if (!eye || eye.alpha <= 0.002) return;
    let clip = '';
    if (eye.window && eye.window.length >= 3) {
      defs.push(`<clipPath id="${id}${i}"><path d="M${eye.window.map((p) => `${n(p[0])} ${n(p[1])}`).join('L')}Z"/></clipPath>`);
      clip = ` clip-path="url(#${id}${i})"`;
    }
    body.push(`<path d="${eyePath(full(eye))}" fill="${light ? 'url(#light)' : INK}" opacity="${eye.alpha.toFixed(3)}"${clip}/>`);
  });
  for (const mark of frame.marks) {
    if (mark.pts.length < 2 || mark.alpha <= 0.002) continue;
    body.push(`<path d="M${mark.pts.map((p) => `${n(p[0])} ${n(p[1])}`).join('L')}" fill="none" stroke="${INK}" stroke-width="${n(mark.width)}" stroke-linecap="round" stroke-linejoin="round" opacity="${mark.alpha.toFixed(3)}"/>`);
  }
  return `<defs>${defs.join('')}</defs><g opacity="${opacity.toFixed(3)}">${body.join('')}</g>`;
}

/// One frame of the shot as an SVG document. `eyes` has already been advanced to `t`.
function frameSVG(eyes, t) {
  const cam = camera(t), light = eyes.light();
  const toFrame = (x, y) => [x * cam.zoom + cam.x, y * cam.zoom + cam.y];
  const collapse = easeInOut((t - SHOT.pull[0]) / (0.82 * (SHOT.pull[1] - SHOT.pull[0])));
  const open = spring(t - SHOT.open);

  // The island: the notch and its wings, and the panel when it is open. Before
  // the pull it is the whole frame; it collapses onto its real outline.
  const width = lerp(NOTCH.w + 2 * NOTCH.wing, NOTCH.open, open), left = NOTCH.cx - width / 2;
  const [ix0, iy0] = toFrame(left, -MAC.bezel), [ix1, iy1] = toFrame(left + width, NOTCH.h + NOTCH.body * open);
  const x0 = lerp(-40, ix0, collapse), y0 = lerp(-40, iy0, collapse), x1 = lerp(FW + 40, ix1, collapse), y1 = lerp(FH + 40, iy1, collapse);
  const r = Math.min(lerp(NOTCH.r, NOTCH.openR, clamp(open, 0, 1)) * cam.zoom * collapse, (x1 - x0) / 2, (y1 - y0) / 2);
  const ear = NOTCH.ear * cam.zoom * collapse * collapse, top = lerp(-40, toFrame(0, 0)[1], collapse);
  const island = `<path fill="#000" d="M${n(x0)} ${n(y0)}H${n(x1)}V${n(y1 - r)}A${n(r)} ${n(r)} 0 0 1 ${n(x1 - r)} ${n(y1)}H${n(x0 + r)}A${n(r)} ${n(r)} 0 0 1 ${n(x0)} ${n(y1 - r)}Z`
    + `M${n(x0 - ear)} ${n(top)}H${n(x0)}V${n(top + ear)}A${n(ear)} ${n(ear)} 0 0 0 ${n(x0 - ear)} ${n(top)}Z`
    + `M${n(x1 + ear)} ${n(top)}H${n(x1)}V${n(top + ear)}A${n(ear)} ${n(ear)} 0 0 1 ${n(x1 + ear)} ${n(top)}Z"/>`;

  // The eyes sit where the product puts them: at the start of the left wing.
  // Filling the frame they are the display drawing; at notch size the heavier
  // small one takes over, under cover of the pull.
  const [ex, ey] = toFrame(left + MARK.inset, MARK.y), unit = MARK.unit * cam.zoom;
  const small = smooth((Math.log(120) - Math.log(100 * unit)) / (Math.log(120) - Math.log(50)));
  const mark = `<g transform="translate(${n(ex)} ${n(ey)}) scale(${unit.toFixed(5)})">${
    eyesSVG(eyes.frame('micro'), light, 'm', small)}${eyesSVG(eyes.frame('display'), light, 'd', small < 0.999 ? 1 : 0)}</g>`;

  // What Oko says, set in the panel as the app sets an answer.
  const said = SAY.map((line, k) => {
    const u = easeOut((t - SHOT.lines[k]) / 0.5);
    if (u <= 0) return '';
    return `<text x="${n(left + 26)}" y="${n(line.y + 7 * (1 - u))}" font-family="Geist" font-size="32" font-weight="${line.weight}" letter-spacing="-0.6" fill="${INK}" opacity="${(line.alpha * u).toFixed(3)}">${line.text}</text>`;
  }).join('');

  const defs = [];
  if (light) {
    const [gx1, gy1, gx2, gy2] = Eyes.lightAxis;
    defs.push(`<linearGradient id="light" gradientUnits="userSpaceOnUse" x1="${n(gx1)}" y1="${n(gy1)}" x2="${n(gx2)}" y2="${n(gy2)}">${
      light.map((s) => `<stop offset="${s.at.toFixed(4)}" stop-color="rgb(${s.rgb.map(Math.round).join(',')})"/>`).join('')}</linearGradient>`);
  }
  const world = `matrix(${cam.zoom.toFixed(5)} 0 0 ${cam.zoom.toFixed(5)} ${n(cam.x)} ${n(cam.y)})`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${FW * MASTER}" height="${FH * MASTER}" viewBox="0 0 ${FW} ${FH}">
<rect width="${FW}" height="${FH}" fill="#000"/>
<defs>${defs.join('')}</defs>
${collapse > 0 ? `<g transform="${world}">${MACBOOK}</g>` : ''}
${island}
${mark}
${said ? `<g transform="${world}">${said}</g>` : ''}
</svg>`;
}

/// The whole performance, frame by frame.
function* shot() {
  const eyes = new Eyes({ seed: 7 });
  eyes.idleBits = false;                       // rest holds still beside the lines; no stray bit
  eyes.setState('sleep');
  eyes.advance(1.5);
  eyes.act('wake');
  eyes.advance(SHOT.preroll);                  // skip the failed first try: awake on the first frame
  const total = Math.round(SHOT.length * FPS);
  const cues = [[SHOT.read, () => eyes.act('lookDown')]];
  for (let k = 0; k < total; k++) {
    const t = k / FPS;
    while (cues.length && t >= cues[0][0] - 1e-9) cues.shift()[1]();
    yield { k, t, svg: frameSVG(eyes, t) };
    eyes.advance(1 / FPS);
  }
}

// The words are set in Geist, the site's face; point fontconfig at the copy in the repository.
const work = flag('frames') ? resolve(flag('frames')) : join(tmpdir(), 'oko-reel-frames');
mkdirSync(work, { recursive: true });
const fonts = join(work, 'fonts.conf');
writeFileSync(fonts, `<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig><dir>${join(root, 'Website/assets/fonts')}</dir><cachedir>${join(work, 'fontcache')}</cachedir></fontconfig>`);
const env = { ...process.env, FONTCONFIG_FILE: fonts, PANGOCAIRO_BACKEND: 'fontconfig' }; // pango's default on a Mac ignores fontconfig
const scale = Number(flag('scale') ?? 1);
const raster = (svg, png) => {
  writeFileSync(svg.path, svg.text);
  return run('rsvg-convert', ['-w', String(Math.round(FW * MASTER * scale)), '-h', String(Math.round(FH * MASTER * scale)), '-o', png, svg.path], { env });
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
  const out = join(here, 'oko-opening-reel.mp4');
  await run('ffmpeg', ['-y', '-loglevel', 'error', '-framerate', String(FPS), '-i', join(work, 'png', '%04d.png'),
    '-vf', 'noise=alls=4:allf=u', // a still dither: a smooth gradient bands in 8 bits without it
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '16', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', out]);
  console.log(`${jobs.length} frames -> ${out}`);
}
