#!/usr/bin/env node
/**
 * Round 2 Item 2 verification:
 *   1. Runs Design/present/canvas/test-html-browser.js in Chromium and WebKit (6 unit checks + 21 recorded sequences).
 *   2. Renders all 21 recorded html()/add() sequences before P3 (unlayered + top-level id only) vs after P3
 *      (cascade layers + nested id replacement) in both Chromium and WebKit, screenshots each, and computes pixel diffs.
 *
 * Usage:
 *   node evals/visual-formats/check_p3.mjs [--out DIR]
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const require = createRequire(import.meta.url);

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
};

function loadPlaywright() {
  if (process.env.PLAYWRIGHT_MODULE) return require(process.env.PLAYWRIGHT_MODULE);
  try { return require('playwright'); } catch {}
  const npxRoot = path.join(os.homedir(), '.npm', '_npx');
  if (fs.existsSync(npxRoot)) {
    const candidates = fs.readdirSync(npxRoot)
      .map((d) => path.join(npxRoot, d, 'node_modules', 'playwright'))
      .filter((p) => fs.existsSync(p));
    for (const c of candidates) {
      try {
        const mod = require(c);
        if (fs.existsSync(mod.chromium.executablePath())) return mod;
      } catch {}
    }
    if (candidates.length) return require(candidates[0]);
  }
  throw new Error('Playwright not found');
}

function cachedExecutable(engine) {
  const cache = path.join(os.homedir(), 'Library', 'Caches', 'ms-playwright');
  if (!fs.existsSync(cache)) return undefined;
  const entries = fs.readdirSync(cache).sort().reverse();
  if (engine === 'chromium') {
    for (const name of entries) {
      if (!name.startsWith('chromium-')) continue;
      const p = path.join(cache, name, 'chrome-mac-arm64', 'Google Chrome for Testing.app', 'Contents', 'MacOS', 'Google Chrome for Testing');
      if (fs.existsSync(p)) return p;
    }
  } else if (engine === 'webkit') {
    for (const name of entries) {
      if (!name.startsWith('webkit-')) continue;
      const p = path.join(cache, name, 'pw_run.sh');
      if (fs.existsSync(p)) return p;
    }
  }
  return undefined;
}

async function launchBrowser(pw, engine) {
  const btype = pw[engine];
  const def = btype.executablePath();
  if (fs.existsSync(def)) return btype.launch({ headless: true });
  const fallback = cachedExecutable(engine);
  if (fallback) return btype.launch({ headless: true, executablePath: fallback });
  return btype.launch({ headless: true });
}

function findPythonWithPil() {
  for (const py of ['/Library/Frameworks/Python.framework/Versions/3.14/bin/python3', 'python3']) {
    const r = spawnSync(py, ['-c', 'import PIL'], { encoding: 'utf8' });
    if (r.status === 0) return py;
  }
  throw new Error('No python3 with Pillow found');
}

function diffPairsWithPil(py, pairs, channelTol = 8) {
  const script = `
import json, sys
from PIL import Image, ImageChops

req = json.loads(sys.stdin.read())
tol = req["tol"]
out = []
for item in req["pairs"]:
    a = Image.open(item["a"]).convert("RGBA")
    b = Image.open(item["b"]).convert("RGBA")
    sa, sb = a.size, b.size
    w, h = max(sa[0], sb[0]), max(sa[1], sb[1])
    if sa != (w, h):
        ca = Image.new("RGBA", (w, h), (0, 0, 0, 0)); ca.paste(a, (0, 0)); a = ca
    if sb != (w, h):
        cb = Image.new("RGBA", (w, h), (0, 0, 0, 0)); cb.paste(b, (0, 0)); b = cb
    diff = ImageChops.difference(a, b)
    total = w * h
    changed = 0
    max_d = 0
    for r, g, bl, al in diff.getdata():
        d = max(r, g, bl, al)
        if d > max_d: max_d = d
        if d > tol: changed += 1
    if changed > 0:
        diff.save(item["diff"])
    out.append({
        "id": item["id"],
        "beforeSize": list(sa),
        "afterSize": list(sb),
        "sizeMismatch": sa != sb,
        "totalPixels": total,
        "changedPixels": changed,
        "diffPct": round((changed / total * 100.0) if total else 0.0, 3),
        "maxChannelDelta": max_d,
        "diffPath": item["diff"] if changed > 0 else None,
    })
print(json.dumps(out))
`;
  const r = spawnSync(py, ['-c', script], {
    input: JSON.stringify({ tol: channelTol, pairs }),
    encoding: 'utf8',
    maxBuffer: 20 * 1024 * 1024,
  });
  if (r.status !== 0) throw new Error(`PIL diff failed: ${r.stderr}`);
  return JSON.parse(r.stdout);
}

// Pre-P3 HtmlParts implementation (commit c0a2c9b6: unlayered CSS + top-level id replacement only).
const HTML_BEFORE_JS = `
import { HTML_PART_BASE, sanitizeFragment, importantCss } from '/Design/present/canvas/html.js';
const sameChunk = (a, b) => a.text === b.text && a.into === b.into;
export class HtmlPartsBefore {
  constructor() { this.cache = new Map(); }
  build(key, chunks, container, onSettle) {
    const kept = this.cache.get(key);
    const extends_ = kept && kept.chunks.length <= chunks.length && kept.chunks.every((c, i) => sameChunk(c, chunks[i]));
    if (extends_) {
      container.append(kept.node);
      kept.onSettle = onSettle;
      void kept.node.offsetHeight;
      chunks.slice(kept.chunks.length).forEach((chunk) => {
        if (!appendBefore(kept.shadow, chunk, true)) kept.missing.push(chunk);
      });
      kept.chunks = [...chunks];
      return { node: kept.node, missing: kept.missing };
    }
    const node = document.createElement('div');
    container.append(node);
    const shadow = node.attachShadow({ mode: 'open' });
    const base = document.createElement('style');
    base.textContent = HTML_PART_BASE;
    shadow.append(base);
    const entry = { node, shadow, chunks: [...chunks], missing: [], onSettle };
    shadow.addEventListener('transitionend', () => entry.onSettle?.());
    chunks.forEach((chunk, i) => { if (!appendBefore(shadow, chunk, i > 0)) entry.missing.push(chunk); });
    this.cache.set(key, entry);
    return { node, missing: entry.missing };
  }
}
function appendBefore(shadow, { text, into }, isLater) {
  const frag = sanitizeFragment(text);
  if (isLater) frag.querySelectorAll('style').forEach((s) => { s.textContent = importantCss(s.textContent); });
  for (const e of [...frag.children]) {
    const shown = e.id && shadow.getElementById(e.id);
    if (shown) shown.replaceWith(e);
  }
  const target = into ? shadow.getElementById(into) : null;
  (target || shadow).append(frag);
  return !into || !!target;
}
`;

const COMPARE_PAGE_JS = `
import { HtmlParts } from '/Design/present/canvas/html.js';
import { HtmlPartsBefore } from '/__p3/html-before.js';

async function waitForTransitions(shadowRoot) {
  await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
  const anims = typeof shadowRoot.getAnimations === 'function' ? shadowRoot.getAnimations() : [];
  if (anims.length) await Promise.allSettled(anims.map((a) => a.finished));
  await new Promise((r) => requestAnimationFrame(r));
}

window.__okoRenderSeq = async (mode, seq) => {
  const stage = document.getElementById('stage');
  stage.innerHTML = '';
  const parts = mode === 'before' ? new HtmlPartsBefore() : new HtmlParts();
  const built = [];
  let res = null;
  for (const chunk of seq.chunks) {
    built.push(chunk);
    res = parts.build(seq.key, built, stage);
    await waitForTransitions(res.node.shadowRoot);
  }
  const rect = stage.getBoundingClientRect();
  return { w: Math.round(rect.width), h: Math.round(rect.height), missing: res ? res.missing.length : 0 };
};
`;

const COMPARE_PAGE_HTML = [
  '<!doctype html><html><head><meta charset="utf-8">',
  '<link rel="stylesheet" href="/Design/oko.css">',
  '<link rel="stylesheet" href="/Design/present/canvas/canvas.css">',
  '<style>body{margin:0;padding:16px;background:#f3f2ee;} #stage{width:460px;min-height:40px;background:#fff;padding:14px;border-radius:10px;box-sizing:border-box;}</style>',
  '</head><body><div id="stage"></div>',
  '<scr' + 'ipt type="module" src="/__p3/compare.js"></scr' + 'ipt>',
  '</body></html>',
].join('\n');

function startStaticServer() {
  return new Promise((resolve) => {
    const server = http.createServer((req, res) => {
      const urlPath = (req.url || '/').split('?')[0];
      if (urlPath === '/__p3/html-before.js') {
        res.writeHead(200, { 'Content-Type': MIME['.js'] });
        return res.end(HTML_BEFORE_JS);
      }
      if (urlPath === '/__p3/compare.js') {
        res.writeHead(200, { 'Content-Type': MIME['.js'] });
        return res.end(COMPARE_PAGE_JS);
      }
      if (urlPath === '/__p3/compare.html') {
        res.writeHead(200, { 'Content-Type': MIME['.html'] });
        return res.end(COMPARE_PAGE_HTML);
      }
      const fsPath = path.resolve(ROOT, '.' + urlPath);
      if (!fsPath.startsWith(ROOT) || !fs.existsSync(fsPath) || fs.statSync(fsPath).isDirectory()) {
        res.writeHead(404);
        return res.end('Not found');
      }
      const ext = path.extname(fsPath);
      res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
      fs.createReadStream(fsPath).pipe(res);
    });
    server.listen(0, '127.0.0.1', () => resolve({ server, port: server.address().port }));
  });
}

async function main() {
  const outIdx = process.argv.indexOf('--out');
  const outDir = outIdx >= 0 && process.argv[outIdx + 1] ? process.argv[outIdx + 1] : '/tmp/oko-canvas-p3-diff';
  fs.mkdirSync(outDir, { recursive: true });

  const extRun = spawnSync('node', [path.join(__dirname, 'extract_html_sequences.mjs')], { cwd: ROOT, encoding: 'utf8', maxBuffer: 20 * 1024 * 1024 });
  if (extRun.status !== 0) throw new Error(extRun.stderr);
  const sequences = JSON.parse(extRun.stdout);
  const totalChunks = sequences.reduce((a, s) => a + s.chunks.length, 0);

  const pw = loadPlaywright();
  const py = findPythonWithPil();
  const { server, port } = await startStaticServer();
  const baseUrl = `http://127.0.0.1:${port}`;

  const report = {
    sequencesCount: sequences.length,
    chunksCount: totalChunks,
    engines: {},
  };

  try {
    for (const engine of ['chromium', 'webkit']) {
      const engDir = path.join(outDir, engine);
      fs.mkdirSync(engDir, { recursive: true });
      const browser = await launchBrowser(pw, engine);
      const context = await browser.newContext({ viewport: { width: 640, height: 900 }, deviceScaleFactor: 1 });
      const page = await context.newPage();

      // 1. Run Design/present/canvas/test-html-browser.html
      await page.goto(`${baseUrl}/Design/present/canvas/test-html-browser.html`, { waitUntil: 'networkidle' });
      await page.waitForFunction(() => typeof window.__okoRunAll === 'function');
      const testRes = await page.evaluate((seqs) => window.__okoRunAll(seqs), sequences);

      // 2. Render all 21 sequences before vs after P3 and screenshot
      await page.goto(`${baseUrl}/__p3/compare.html`, { waitUntil: 'networkidle' });
      await page.waitForFunction(() => typeof window.__okoRenderSeq === 'function');
      const pairs = [];
      for (let i = 0; i < sequences.length; i++) {
        const seq = sequences[i];
        const id = `${String(i).padStart(2, '0')}-${seq.run}__${seq.task}__${seq.key}`.replace(/[^a-zA-Z0-9._-]+/g, '_');
        const beforePath = path.join(engDir, `${id}.before.png`);
        const afterPath = path.join(engDir, `${id}.after.png`);
        const diffPath = path.join(engDir, `${id}.diff.png`);
        await page.evaluate((s) => window.__okoRenderSeq('before', s), seq);
        await page.locator('#stage').screenshot({ path: beforePath });
        await page.evaluate((s) => window.__okoRenderSeq('after', s), seq);
        await page.locator('#stage').screenshot({ path: afterPath });
        pairs.push({ id, run: seq.run, task: seq.task, key: seq.key, chunks: seq.chunks.length, a: beforePath, b: afterPath, diff: diffPath });
      }
      await browser.close();

      const diffs = diffPairsWithPil(py, pairs);
      const changed = diffs.filter((d) => d.changedPixels > 0);
      report.engines[engine] = {
        unitPassed: testRes.unit.filter((u) => u.ok).length,
        unitTotal: testRes.unit.length,
        unit: testRes.unit,
        replay: testRes.replay,
        compareTotal: diffs.length,
        compareChangedCount: changed.length,
        compareMaxDiffPct: Math.max(0, ...diffs.map((d) => d.diffPct)),
        diffs,
      };
    }
  } finally {
    server.close();
  }

  fs.writeFileSync(path.join(outDir, 'report.json'), JSON.stringify(report, null, 2) + '\n');
  for (const engine of ['chromium', 'webkit']) {
    const e = report.engines[engine];
    console.log(`\n=== ${engine.toUpperCase()} ===`);
    console.log(`Unit checks: ${e.unitPassed}/${e.unitTotal}`);
    for (const u of e.unit) console.log(`  [${u.ok ? 'PASS' : 'FAIL'}] ${u.name}: ${u.detail}`);
    console.log(`Recorded replay: ${e.replay.passed}/${e.replay.total} passed, failures=${e.replay.failures.length}, duplicateIds=${e.replay.duplicateIds}`);
    console.log(`Before vs After P3 screenshots: ${e.compareChangedCount}/${e.compareTotal} changed (max diff ${e.compareMaxDiffPct.toFixed(3)}%)`);
    for (const d of e.diffs.filter((x) => x.changedPixels > 0)) {
      console.log(`  DIFF ${d.id}: ${d.diffPct.toFixed(3)}% (${d.changedPixels} px, size ${JSON.stringify(d.beforeSize)} vs ${JSON.stringify(d.afterSize)})`);
    }
  }
}

main().catch((err) => { console.error(err); process.exit(1); });
