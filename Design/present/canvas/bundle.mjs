// Packs the canvas renderer for Oko's web view: native.js and every module it imports as one
// classic script, which Oko runs in its own content world while the page's scripts are off, plus
// the libraries the viewer loads from jsDelivr, fetched once at their pinned versions and checked
// against the hashes below. Nothing here changes how the viewer runs.
//
//   node Design/present/canvas/bundle.mjs [out]          out defaults to build/canvas-web
//
//   out/renderer.js    (() => {
//                        const __m = {};
//                        __m['present/canvas/spec.js'] = (() => { …the module…; return { parseName, … }; })();
//                        …every module once, the ones it imports first…
//                      })();
//                      import { a as b } from './x.js'   →  const { a: b } = __m['present/canvas/x.js'];
//                      import(a pinned library's URL)    →  that library, which Oko injects into the same world
//   out/vendor/        mermaid.min.js, marked.umd.js, katex.min.js, lucide.min.js: classic scripts that set
//                      globalThis.mermaid, .marked, .katex and .lucide; katex/katex.min.css and its fonts
//   out/manifest.json  every file Oko injects or serves, with its size and sha256
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const design = resolve(here, '..', '..');
const root = resolve(design, '..');
const out = resolve(process.argv[2] || join(root, 'build', 'canvas-web'));
const CDN = 'https://cdn.jsdelivr.net/npm/';

// The viewer's import() URL → the classic build Oko injects instead, and what that build defines.
const LIBRARIES = [
  {
    name: 'mermaid',
    imports: `${CDN}mermaid@11.4.1/dist/mermaid.esm.min.mjs`,
    source: `${CDN}mermaid@11.4.1/dist/mermaid.min.js`,
    file: 'vendor/mermaid.min.js',
    sha256: 'a43bc1afd446f9c4cc66ac5dd45d02e8d65e26fc5344ec0ef787f88d6ddb6f9e',
    present: 'globalThis.mermaid',
    module: '({ default: globalThis.mermaid })',
  },
  {
    name: 'marked',
    imports: `${CDN}marked@12.0.2/lib/marked.esm.js`,
    source: `${CDN}marked@12.0.2/lib/marked.umd.js`,
    file: 'vendor/marked.umd.js',
    sha256: '27ade2eccd4d58ab5edeb4f046eae71f204979547c4575fa11e294332d30a291',
    present: 'globalThis.marked',
    module: 'globalThis.marked',
  },
  {
    name: 'katex',
    imports: `${CDN}katex@0.16.11/dist/katex.mjs`,
    source: `${CDN}katex@0.16.11/dist/katex.min.js`,
    file: 'vendor/katex.min.js',
    sha256: 'e6bfe5deebd4c7ccd272055bab63bd3ab2c73b907b6e6a22d352740a81381fd4',
    present: 'globalThis.katex',
    module: '({ default: globalThis.katex })',
  },
  {
    name: 'lucide',
    imports: `${CDN}lucide@0.460.0/+esm`,
    source: `${CDN}lucide@0.460.0/dist/umd/lucide.min.js`,
    file: 'vendor/lucide.min.js',
    sha256: '1b22c6c04a1c69b75a41c64c7ea992657e8f628dabd6324984ffc61c3761a56a',
    present: 'globalThis.lucide',
    module: 'globalThis.lucide',
  },
];

// Stylesheets the viewer links from jsDelivr → the same file served as an app file.
const STYLES = [
  {
    url: `${CDN}katex@0.16.11/dist/katex.min.css`,
    file: 'vendor/katex/katex.min.css',
    sha256: '717bc9ae7853b61f0f76455dddf0ecd4f527a783f42de2ac24684899c1c46258',
    served: '/vendor/katex/katex.min.css',
  },
];

const sha256 = (bytes) => createHash('sha256').update(bytes).digest('hex');

async function vendor(url, file, expected) {
  const path = join(out, file);
  if (existsSync(path) && (!expected || sha256(readFileSync(path)) === expected)) return readFileSync(path);
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${url}: HTTP ${response.status}`);
  const bytes = Buffer.from(await response.arrayBuffer());
  if (expected && sha256(bytes) !== expected) throw new Error(`${url}: sha256 ${sha256(bytes)}, pinned ${expected}`);
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, bytes);
  return bytes;
}

// ── Modules ─────────────────────────────────────────────────────────────────

const IMPORT = /^import\s*\{([^}]*)\}\s*from\s*'(\.{1,2}\/[^']+)';?\s*$/gm;
const REEXPORT = /^export\s*\{([^}]*)\}\s*from\s*'(\.{1,2}\/[^']+)';?\s*$/gm;
const EXPORT = /^export\s+(?:async\s+)?(?:function\*?|class|const|let|var)\s+([A-Za-z_$][\w$]*)/gm;

/** Each module once, the ones it imports first; keys are paths under Design/. */
function collect(entry) {
  const order = [];
  const seen = new Set();
  const visit = (path) => {
    const key = relative(design, path);
    if (seen.has(key)) return;
    seen.add(key);
    const source = readFileSync(path, 'utf8');
    for (const [, , spec] of source.matchAll(IMPORT)) visit(resolve(dirname(path), spec));
    for (const [, , spec] of source.matchAll(REEXPORT)) visit(resolve(dirname(path), spec));
    order.push({ key, path, source });
  };
  visit(entry);
  return order;
}

function wrap({ key, path, source }) {
  const withoutReexports = source.replace(REEXPORT, '');
  if (/^\s*export\s*(\{|default\b|\*)/m.test(withoutReexports) || /^\s*import\s+[^{(]/m.test(withoutReexports)) {
    throw new Error(`${key}: only "import/export { … } from './x.js'" and "export function|class|const" are packed`);
  }
  const names = [...source.matchAll(EXPORT)].map((m) => m[1]);
  let body = source.replace(REEXPORT, (_, list, spec) => {
    const from = relative(design, resolve(dirname(path), spec));
    const items = list.split(',').map((s) => s.trim()).filter(Boolean);
    for (const s of items) {
      const m = s.match(/^([A-Za-z_$][\w$]*)\s+as\s+([A-Za-z_$][\w$]*)$/);
      if (m) names.push(`${m[2]}: __m[${JSON.stringify(from)}].${m[1]}`);
      else names.push(`${s}: __m[${JSON.stringify(from)}].${s}`);
    }
    return '';
  });
  body = body.replace(IMPORT, (_, list, spec) => {
    const from = relative(design, resolve(dirname(path), spec));
    const bindings = list.split(',').map((s) => s.trim()).filter(Boolean).map((s) => s.replace(/\s+as\s+/, ': '));
    return `const { ${bindings.join(', ')} } = __m[${JSON.stringify(from)}];`;
  });
  body = body.replace(/^export\s+/gm, '');
  body = body.replace(/\bimport\(/g, '__okoImport(');
  for (const style of STYLES) body = body.split(style.url).join(style.served);
  return `__m[${JSON.stringify(key)}] = (() => {\n${body}\nreturn { ${names.join(', ')} };\n})();\n`;
}

/**
 * import() of a pinned library: the library Oko already injected into this world, or one it
 * injects on request (`{ type: 'library', name }`, answered with __okoLibraryLoaded(name)).
 * Any other URL is refused; the page loads no code.
 */
function prelude() {
  const table = LIBRARIES.map((l) => `  ${JSON.stringify(l.imports)}: { name: ${JSON.stringify(l.name)}, present: () => !!${l.present}, module: () => ${l.module} },`).join('\n');
  return `const __m = {};
const __okoLibraries = {
${table}
};
const __okoWaiting = new Map();
globalThis.__okoLibraryLoaded = (name) => { const done = __okoWaiting.get(name); __okoWaiting.delete(name); done?.(); };
const __okoImport = (url) => {
  const library = __okoLibraries[url];
  if (!library) return Promise.reject(new Error(\`Oko loads no code from \${url}\`));
  if (library.present()) return Promise.resolve(library.module());
  return new Promise((resolve, reject) => {
    __okoWaiting.set(library.name, () => (library.present() ? resolve(library.module()) : reject(new Error(\`\${library.name} didn't load\`))));
    globalThis.webkit?.messageHandlers?.oko?.postMessage({ type: 'library', name: library.name });
  });
};
`;
}

// ── Build ───────────────────────────────────────────────────────────────────

const manifest = { built: new Date().toISOString(), files: {} };
const record = (file, bytes) => { manifest.files[file] = { bytes: bytes.length, sha256: sha256(bytes) }; };

for (const l of LIBRARIES) record(l.file, await vendor(l.source, l.file, l.sha256));
for (const s of STYLES) {
  const css = await vendor(s.url, s.file, s.sha256);
  record(s.file, css);
  // Its fonts sit beside it under the same pinned version; the stylesheet's hash pins their names.
  const base = s.url.slice(0, s.url.lastIndexOf('/') + 1);
  const dir = s.file.slice(0, s.file.lastIndexOf('/') + 1);
  for (const font of new Set(css.toString().match(/fonts\/[\w-]+\.woff2/g) || [])) record(`${dir}${font}`, await vendor(`${base}${font}`, `${dir}${font}`));
}

const modules = collect(join(here, 'native.js'));
const renderer = Buffer.from(`// Generated by Design/present/canvas/bundle.mjs from ${modules.map((m) => m.key).join(', ')}.\n(() => {\n${prelude()}\n${modules.map(wrap).join('\n')}})();\n`);
mkdirSync(out, { recursive: true });
writeFileSync(join(out, 'renderer.js'), renderer);
record('renderer.js', renderer);
writeFileSync(join(out, 'manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`);
console.log(`${relative(root, out)}/renderer.js: ${modules.length} modules, ${renderer.length} bytes; ${Object.keys(manifest.files).length} files in manifest.json`);
