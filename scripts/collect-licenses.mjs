// Collects the licence texts of everything Oko ships into Resources/Licenses, one file for each part
// in THIRD_PARTY_NOTICES.md. The app carries that folder. Run it after a pinned version changes, and
// after scripts/setup.sh, because Cargo has to know the packages inside the driver.
//
//   node scripts/collect-licenses.mjs
//
//   the version is pinned in               what is inside it                      written to
//   Oko.xcodeproj/…/Package.resolved       fonts, older projects                  MarkdownUI.txt, SwiftMath.txt, …
//   Workers/Speech/Package.resolved        its own list, and a Rust library       FluidAudio.txt
//   Design/present/canvas/bundle.mjs       the packages in its source map         mermaid.txt, KaTeX.txt, …
//   ComputerUse/sources.lock.json          the packages Cargo builds in           cua-driver.txt
//   Packages/…                             nothing                                DynamicNotchKit.txt, Geist.txt
//
// A text that several packages share is written once, under all their names. Codex.txt, Phonon.txt and
// Parakeet-Ultra.txt are written by hand; this script leaves them alone.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const read = (path) => readFileSync(join(root, path), 'utf8');
const CDN = 'https://cdn.jsdelivr.net/npm/';
const LINE = '='.repeat(80);

async function get(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${url}: HTTP ${response.status}`);
  return response.text();
}
const github = (repo, ref, path) => get(`https://raw.githubusercontent.com/${repo}/${ref}/${path}`);

/** parts: [{ who: 'd3-array 3.2.4, ISC', text }], the part itself first. */
function write(name, title, link, parts) {
  const texts = new Map();
  for (const { who, text } of parts) {
    const key = text.replace(/\s+/g, ' ').trim();
    if (!texts.has(key)) texts.set(key, { text: text.replace(/\r/g, '').replace(/[ \t]+$/gm, '').replace(/^\n+|\s+$/g, ''), who: [] });
    if (!texts.get(key).who.includes(who)) texts.get(key).who.push(who);
  }
  const body = [...texts.values()].map(({ text, who }) => `${LINE}\n${who.join('\n')}\n${LINE}\n\n${text}\n`);
  writeFileSync(join(root, 'Resources/Licenses', `${name}.txt`),
    `${title}\n${link}\n\nMade by scripts/collect-licenses.mjs. Do not edit.\n\n${body.join('\n')}`);
  console.log(`${name}.txt: ${title}, ${new Set(parts.map((p) => p.who)).size} parts, ${texts.size} texts`);
}

// ── Swift packages ──────────────────────────────────────────────────────────

const pins = (path) => new Map(JSON.parse(read(path)).pins.map((p) =>
  [p.identity, { repo: p.location.replace(/^https:\/\/github\.com\/|\.git$/g, ''), ...p.state }]));

async function swiftPackages() {
  const app = pins('Oko.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved');
  const fonts = 'Sources/SwiftMath/mathFonts.bundle/';
  for (const [name, id, files] of [
    ['MarkdownUI', 'swift-markdown-ui', { LICENSE: 'MarkdownUI, MIT' }],
    ['NetworkImage', 'networkimage', { LICENSE: 'NetworkImage, MIT' }],
    ['swift-cmark', 'swift-cmark', { COPYING: 'swift-cmark, BSD-2-Clause, and the projects it took code from' }],
    ['SwiftMath', 'swiftmath', {
      LICENSE: 'SwiftMath, MIT',
      [`${fonts}LICENSE`]: 'iosMath, which SwiftMath was translated from, MIT',
      [`${fonts}OFL.txt`]: 'Ten of its fonts, OFL-1.1. Each font file names its own authors',
      [`${fonts}GUST-FONT-LICENSE.txt`]: 'Latin Modern Math and TeX Gyre Termes Math, GUST Font License',
    }],
  ]) {
    const { repo, revision, version } = app.get(id);
    write(name, `${name} ${version}`, `https://github.com/${repo}/tree/${version}`,
      await Promise.all(Object.entries(files).map(async ([path, who]) => ({ who, text: await github(repo, revision, path) }))));
  }
}

async function fluidAudio() {
  const { repo, revision } = pins('Workers/Speech/Package.resolved').get('fluidaudio');
  const tree = JSON.parse(await get(`https://api.github.com/repos/${repo}/git/trees/${revision}?recursive=1`)).tree;
  const inside = tree.filter((f) => f.type === 'blob' && f.path.startsWith('ThirdPartyLicenses/')).map((f) => f.path);
  const parts = [{ who: 'FluidAudio, Apache-2.0', text: await github(repo, revision, 'LICENSE') }];
  for (const path of inside) parts.push({ who: `From FluidAudio's own list: ${path}`, text: await github(repo, revision, path) });

  // Its text rules are a finished Rust library, so the packages inside come from that project's lock file.
  const rules = 'FluidInference/text-processing-rs';
  const tag = (await github(repo, revision, 'Package.swift')).match(/text-processing-rs\/releases\/download\/(v[\d.]+)\//)[1];
  const folder = mkdtempSync(join(tmpdir(), 'oko-licenses-'));
  try {
    execFileSync('git', ['clone', '-q', '--depth', '1', '-c', 'advice.detachedHead=false', '--branch', tag, `https://github.com/${rules}`, folder]);
    for (const file of ['NOTICE', 'THIRD-PARTY-LICENSES.md']) {
      parts.push({ who: `text-processing-rs ${tag.slice(1)}, Apache-2.0: ${file}`, text: readFileSync(join(folder, file), 'utf8') });
    }
    parts.push(...await rustPackages(join(folder, 'Cargo.toml'), 'text-processing-rs', ['--features', 'ffi,fst-engine']));
  } finally { rmSync(folder, { recursive: true, force: true }); }
  write('FluidAudio', `FluidAudio ${revision.slice(0, 8)}`, `https://github.com/${repo}/tree/${revision}`, parts);
}

// ── Canvas libraries ────────────────────────────────────────────────────────

const LICENCE_FILE = /^\/[^/]*(licen[sc]e|copying|notice)[^/]*(?<!\.js)$/i;

async function npm(id) {
  const about = JSON.parse(await get(`${CDN}${id}/package.json`));
  const { files } = JSON.parse(await get(`https://data.jsdelivr.com/v1/packages/npm/${id}?structure=flat`));
  const names = files.map((f) => f.name).filter((f) => LICENCE_FILE.test(f));
  if (!names.length) throw new Error(`${id} brings no licence text`);
  const who = `${about.name} ${about.version}${about.license ? `, ${about.license}` : ''}`;
  return Promise.all(names.map(async (name) => ({ who, text: await get(`${CDN}${id}${name}`) })));
}

async function canvasLibraries() {
  const bundle = read('Design/present/canvas/bundle.mjs');
  const version = (name) => bundle.match(new RegExp(`source: \`\\$\\{CDN\\}${name}@([\\d.]+)/`))[1];

  // .pnpm/@chevrotain+utils@11.0.3/node_modules/… → @chevrotain/utils@11.0.3
  const map = JSON.parse(await get(`${CDN}mermaid@${version('mermaid')}/dist/mermaid.min.js.map`));
  const inside = new Set(['path-browserify@1.0.1']); // vscode-uri packs it in, so the map does not give its version
  for (const source of map.sources) {
    const id = [...source.matchAll(/\.pnpm\/([^/]+)\/node_modules/g)].pop()?.[1];
    if (id) inside.add(id.split(/[(_]/)[0].replace(/^@([^+]+)\+/, '@$1/'));
  }

  // KaTeX says this only inside the font files.
  const fonts = {
    who: 'The KaTeX fonts, OFL-1.1',
    text: 'Copyright (c) 2009-2010, Design Science, Inc. (<www.mathjax.org>)\n'
      + 'Copyright (c) 2014-2018 Khan Academy (<www.khanacademy.org>),\nwith Reserved Font Names KaTeX_AMS, KaTeX_Caligraphic, KaTeX_Fraktur, KaTeX_Main,\n'
      + 'KaTeX_Math, KaTeX_SansSerif, KaTeX_Script, KaTeX_Size1, KaTeX_Size2, KaTeX_Size3,\nKaTeX_Size4 and KaTeX_Typewriter.\n\n'
      + read('Packages/Island/Sources/IslandUI/Resources/Geist-OFL.txt').replace(/^Copyright.*\n+/, ''),
  };
  for (const [name, id, more] of [
    ['mermaid', 'mermaid', (await Promise.all([...inside].sort().map(npm))).flat()], ['marked', 'marked', []],
    ['KaTeX', 'katex', [fonts]], ['lucide', 'lucide', []],
  ]) {
    write(name, `${name} ${version(id)}`, `https://www.npmjs.com/package/${id}/v/${version(id)}`,
      [...await npm(`${id}@${version(id)}`), ...more]);
  }
}

// ── Rust packages ───────────────────────────────────────────────────────────

const lock = JSON.parse(read('ComputerUse/sources.lock.json'));
const tools = join(root, 'ComputerUse/tools');
if (!existsSync(join(tools, 'cargo/bin/cargo'))) throw new Error('Run scripts/setup.sh first. Cargo has to know the packages inside the driver.');

// These projects leave the text out of their packages, so it comes from their repositories.
const LEFT_OUT = {
  'madsmtm/objc2': ['LICENSE.md', 'LICENSE-MIT.txt'],
  'Stranger6667/jsonschema': ['LICENSE'],
  'DelSkayn/rquickjs': ['LICENSE'],
  'mozilla/uniffi-rs': ['LICENSE'],
  'Nugine/simd': ['LICENSE'],
  'Garvys/rustfst': ['LICENSE-MIT'],
};

/** Every licence file of a package: at the top, in a folder for licences, and beside code it took from others. */
function licenceFiles(folder) {
  return readdirSync(folder, { recursive: true, withFileTypes: true })
    .filter((f) => f.isFile()).map((f) => relative(folder, join(f.parentPath, f.name)))
    .filter((f) => /licen[sc]e|copying|copyright|notice|third.?party/i.test(f) && !/^(tests|benches|examples)\/|\.(rs|c|h|S|asm|pl|py|js|json|toml|ya?ml)$/i.test(f))
    .sort();
}

/** "MIT OR Apache-2.0" lets us choose. MIT is the short text, so the others in that folder can go. */
function chosen(files, licence) {
  const other = /apache|zlib|unlicense|boost|bsl|0bsd|llvm|isc|copying/i;
  return files.filter((f) => {
    const top = dirname(f) === '.';
    if (top && /\bAND\b/.test(licence)) return true;
    const beside = files.filter((g) => dirname(g) === dirname(f));
    return !other.test(basename(f)) || !beside.some((g) => !other.test(basename(g)) && /mit|^licen[sc]e(\.\w+)?$/i.test(basename(g)));
  });
}

async function rustPackages(manifest, name, options = []) {
  const { packages, resolve: graph } = JSON.parse(execFileSync(join(tools, 'cargo/bin/cargo'),
    ['metadata', '--format-version', '1', '--locked', '--filter-platform', 'aarch64-apple-darwin', '--manifest-path', manifest, ...options],
    { env: { ...process.env, CARGO_HOME: join(tools, 'cargo'), RUSTUP_HOME: join(tools, 'rustup'), RUSTUP_TOOLCHAIN: lock.tooling.rust }, maxBuffer: 1 << 28, stdio: ['ignore', 'pipe', 'inherit'] }));
  const nodes = new Map(graph.nodes.map((n) => [n.id, n]));
  const built = new Set();
  const visit = (id) => {
    if (built.has(id)) return;
    built.add(id);
    for (const dep of nodes.get(id).deps) if (dep.dep_kinds.some((k) => k.kind === null)) visit(dep.pkg);
  };
  visit(packages.find((p) => p.name === name).id);

  const parts = [];
  for (const p of packages.filter((p) => built.has(p.id) && p.source).sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))) {
    const who = `${p.name} ${p.version}, ${p.license}`, folder = dirname(p.manifest_path), files = licenceFiles(folder);
    for (const file of chosen(files, p.license)) {
      parts.push({ who: /^(licen[sc]es\/)?[^/]+$/i.test(file) ? who : `${who}: ${file}`, text: readFileSync(join(folder, file), 'utf8') });
    }
    if (files.some((f) => /^(licen[sc]es\/)?[^/]+$/i.test(f))) continue;
    const repo = p.repository?.match(/github\.com\/([^/]+\/[^/]+?)(\.git)?(\/|$)/)?.[1];
    if (!LEFT_OUT[repo]) throw new Error(`${p.name} ${p.version} brings no licence text. Add its repository to LEFT_OUT: ${p.repository}`);
    for (const file of LEFT_OUT[repo]) parts.push({ who, text: await github(repo, 'HEAD', file) });
  }
  parts.push({
    who: `The Rust ${lock.tooling.rust} standard library, MIT OR Apache-2.0. Copyright (c) The Rust Project Contributors`,
    text: readFileSync(join(tools, `rustup/toolchains/${lock.tooling.rust}-aarch64-apple-darwin/share/doc/rust/licenses/MIT.txt`), 'utf8'),
  });
  return parts;
}

async function driver() {
  const { repository, commit, path, version } = lock.sources.native_driver;
  const source = 'ComputerUse/vendor/veer376-cua';
  write('cua-driver', `cua-driver ${version}`, `${repository}/tree/${commit}`, [
    { who: 'cua-driver, MIT', text: read(`${source}/LICENSE.md`) },
    { who: 'Code that cua-driver took from others, from its own list', text: read(`${source}/${path}/rust/THIRD_PARTY_NOTICES.md`) },
    ...await rustPackages(join(root, source, path, 'rust/Cargo.toml'), 'cua-driver'),
  ]);
}

// ── In this repository ──────────────────────────────────────────────────────

function ownCopies() {
  write('DynamicNotchKit', 'DynamicNotchKit cd0b3e52, changed for Oko', 'https://github.com/MrKai77/DynamicNotchKit',
    [{ who: 'DynamicNotchKit, MIT', text: read('Packages/DynamicNotchKit/LICENSE') }]);
  write('Geist', 'Geist and Geist Mono', 'https://github.com/vercel/geist-font',
    [{ who: 'Geist and Geist Mono, OFL-1.1', text: read('Packages/Island/Sources/IslandUI/Resources/Geist-OFL.txt') }]);
}

ownCopies();
await swiftPackages();
await canvasLibraries();
await driver();
await fluidAudio();
