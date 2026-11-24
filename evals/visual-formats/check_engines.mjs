#!/usr/bin/env node
/**
 * Compare the canvas specimens page and eval viewer in Chromium and WebKit.
 *
 * Usage:
 *   node evals/visual-formats/check_engines.mjs [--out DIR] [--run RUN] [--tasks FILE1,FILE2]
 *
 * Starts evals/visual-formats/serve.py on a local port, renders
 * Design/present/canvas/index.html (all specimens) and
 * evals/visual-formats/viewer/ (selected recorded answers) in both Chromium and
 * WebKit, computes per-screenshot pixel differences via Pillow, and writes
 * report.json plus diff PNGs into --out.
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { spawn, spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');
const require = createRequire(import.meta.url);

const DEFAULT_VIEWER_TASKS = [
  ['2026-11-24-all51-html-sol', '19-html-1.json'],
  ['2026-11-24-all51-html-sol', '21-html-1.json'],
  ['2026-11-24-all51-html-sol', '26-html-1.json'],
  ['2026-11-24-all51-html-sol', '33-html-1.json'],
  ['2026-11-24-all51-html-sol', '51-html-1.json'],
  ['2026-11-24-all51-html-sol', '05-html-1.json'],
  ['2026-11-24-all51-html-sol', '18-html-1.json'],
  ['2026-11-24-all51-html-sol', '41-html-1.json'],
];

function parseArgs(argv) {
  const out = { outDir: '/tmp/oko-canvas-engines-diff', run: null, tasks: null, motion: false };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--out' && argv[i + 1]) out.outDir = argv[++i];
    else if (argv[i] === '--run' && argv[i + 1]) out.run = argv[++i];
    else if (argv[i] === '--tasks' && argv[i + 1]) out.tasks = argv[++i];
    else if (argv[i] === '--motion') out.motion = true;
  }
  return out;
}

function loadPlaywright() {
  if (process.env.PLAYWRIGHT_MODULE) return require(process.env.PLAYWRIGHT_MODULE);
  try { return require('playwright'); } catch {}
  const npxRoot = path.join(os.homedir(), '.npm', '_npx');
  if (fs.existsSync(npxRoot)) {
    const candidates = fs.readdirSync(npxRoot)
      .map((d) => path.join(npxRoot, d, 'node_modules', 'playwright'))
      .filter((p) => fs.existsSync(p));
    // Prefer the install whose Chromium executable exists on disk.
    for (const c of candidates) {
      try {
        const mod = require(c);
        if (fs.existsSync(mod.chromium.executablePath())) return mod;
      } catch {}
    }
    if (candidates.length) return require(candidates[0]);
  }
  throw new Error('Playwright not found. Set PLAYWRIGHT_MODULE or install playwright.');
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

function freePort() {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.listen(0, '127.0.0.1', () => {
      const { port } = srv.address();
      srv.close(() => resolve(port));
    });
    srv.on('error', reject);
  });
}

async function startServePy(port) {
  const proc = spawn('python3', ['-u', path.join(__dirname, 'serve.py'), '--port', String(port)], {
    cwd: ROOT,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('serve.py startup timeout')), 10000);
    proc.stdout.on('data', (d) => {
      if (String(d).includes('Serving')) { clearTimeout(timer); resolve(); }
    });
    proc.on('exit', (code) => { clearTimeout(timer); reject(new Error(`serve.py exited ${code}`)); });
  });
  return proc;
}

function findPythonWithPil() {
  for (const py of ['/Library/Frameworks/Python.framework/Versions/3.14/bin/python3', 'python3']) {
    const r = spawnSync(py, ['-c', 'import PIL'], { encoding: 'utf8' });
    if (r.status === 0) return py;
  }
  throw new Error('No python3 with Pillow (PIL) found for PNG comparison.');
}

function diffPairsWithPil(py, pairs, channelTol = 8) {
  const script = `
import json, sys
from pathlib import Path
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
        "chromiumSize": list(sa),
        "webkitSize": list(sb),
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

async function captureSpecimens(pw, baseUrl, outDir) {
  const shotDir = path.join(outDir, 'specimens');
  fs.mkdirSync(shotDir, { recursive: true });
  const slugsByEngine = {};
  const errorsByEngine = {};

  for (const engine of ['chromium', 'webkit']) {
    const browser = await launchBrowser(pw, engine);
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, deviceScaleFactor: 1 });
    const page = await context.newPage();
    const errs = [];
    page.on('pageerror', (e) => errs.push(String(e)));
    page.on('console', (m) => { if (m.type() === 'error') errs.push(m.text()); });

    await page.goto(`${baseUrl}/Design/present/canvas/index.html`, { waitUntil: 'networkidle' });
    await page.waitForTimeout(1500);

    const sections = page.locator('section.specimen');
    const count = await sections.count();
    const slugs = [];
    for (let i = 0; i < count; i++) {
      const sec = sections.nth(i);
      const title = (await sec.locator('h2').innerText()).trim();
      const slug = `${String(i).padStart(2, '0')}-${title.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '')}`;
      slugs.push(slug);
      const frame = sec.locator('.frame');
      await frame.scrollIntoViewIfNeeded();
      await page.waitForTimeout(120);
      await frame.screenshot({ path: path.join(shotDir, `${slug}.${engine}.png`) });
    }
    slugsByEngine[engine] = slugs;
    errorsByEngine[engine] = errs;
    await browser.close();
  }

  const pairs = (slugsByEngine.chromium || []).map((slug) => ({
    id: slug,
    a: path.join(shotDir, `${slug}.chromium.png`),
    b: path.join(shotDir, `${slug}.webkit.png`),
    diff: path.join(shotDir, `${slug}.diff.png`),
  })).filter((p) => fs.existsSync(p.a) && fs.existsSync(p.b));

  return { pairs, errorsByEngine };
}

async function captureViewer(pw, baseUrl, outDir, targets) {
  const shotDir = path.join(outDir, 'viewer');
  fs.mkdirSync(shotDir, { recursive: true });
  const errorsByItem = {};

  for (const engine of ['chromium', 'webkit']) {
    const browser = await launchBrowser(pw, engine);
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
    const page = await context.newPage();

    for (const [runName, answerFile] of targets) {
      const taskId = answerFile.split('-')[0];
      const key = `${runName}__${answerFile.replace('.json', '')}`;
      const errs = [];
      const onPageErr = (e) => errs.push(String(e));
      page.on('pageerror', onPageErr);

      await page.goto('about:blank');
      await page.goto(`${baseUrl}/evals/visual-formats/viewer/#run=${encodeURIComponent(runName)}&task=${encodeURIComponent(taskId)}&mode=html&repeat=1&zoom=canvases`, { waitUntil: 'networkidle' });
      await page.waitForTimeout(1000);
      const toEnd = page.locator('#toEnd');
      if (await toEnd.count() > 0) await toEnd.click();
      await page.waitForTimeout(1200);
      await page.locator('#stages').screenshot({ path: path.join(shotDir, `${key}.${engine}.png`) });

      page.off('pageerror', onPageErr);
      errorsByItem[key] = errorsByItem[key] || {};
      errorsByItem[key][engine] = errs;
    }
    await browser.close();
  }

  const pairs = targets.map(([runName, answerFile]) => {
    const key = `${runName}__${answerFile.replace('.json', '')}`;
    return {
      id: key,
      run: runName,
      answer: answerFile,
      a: path.join(shotDir, `${key}.chromium.png`),
      b: path.join(shotDir, `${key}.webkit.png`),
      diff: path.join(shotDir, `${key}.diff.png`),
    };
  }).filter((p) => fs.existsSync(p.a) && fs.existsSync(p.b));

  return { pairs, errorsByItem };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  fs.mkdirSync(args.outDir, { recursive: true });
  const targets = args.run && args.tasks
    ? args.tasks.split(',').map((t) => [args.run, t.trim()]).filter((x) => x[1])
    : DEFAULT_VIEWER_TASKS;

  const pw = loadPlaywright();
  const port = await freePort();
  const srv = await startServePy(port);
  const baseUrl = `http://127.0.0.1:${port}`;

  try {
    if (args.motion) {
      const results = {};
      let failed = false;
      for (const engine of ['chromium', 'webkit']) {
        const browser = await launchBrowser(pw, engine);
        const context = await browser.newContext({ viewport: { width: 1200, height: 900 }, deviceScaleFactor: 1 });
        const page = await context.newPage();
        const pageErrors = [];
        page.on('pageerror', (e) => pageErrors.push(String(e)));
        await page.goto(`${baseUrl}/Design/present/canvas/test-motion-browser.html`, { waitUntil: 'networkidle' });
        const resEl = page.locator('#oko-motion-result');
        await resEl.waitFor({ state: 'attached', timeout: 30000 });
        const data = JSON.parse(await resEl.innerText());
        await browser.close();
        const s = data.studyResult || {};
        const e = data.engineChecks || {};
        const ok = !data.error && pageErrors.length === 0 && s.frameCount > 30 && s.canvasSettled && s.cardSettled && !s.canvasUnexpectedDrop && !s.cardUnexpectedDrop && s.finalHasA === false && s.finalCapText === 'Everyone moves up' && s.arrowPathLength === '1' && e.sameNodesAt100ms && e.animationStarts === 1 && e.restartsAfterInitial === 0 && e.arrivalsFinished && e.inPlaceIdKept && e.item1Removed && e.siblingMovedUp && e.c2Leaving && e.c2Gone && e.missingReported && e.reduceOk;
        if (!ok) failed = true;
        results[engine] = { ok, pageErrors, ...data };
        console.log(`\n=== ${engine.toUpperCase()} (${ok ? 'PASS' : 'FAIL'}) ===`);
        console.log('pageErrors:', pageErrors.length);
        console.log('studyResult:', JSON.stringify(s));
        console.log('engineChecks:', JSON.stringify(e));
      }
      fs.writeFileSync(path.join(args.outDir, 'motion-report.json'), JSON.stringify(results, null, 2) + '\n');
      if (failed) process.exitCode = 1;
      return;
    }
    const py = findPythonWithPil();
    const specCap = await captureSpecimens(pw, baseUrl, args.outDir);
    const viewCap = await captureViewer(pw, baseUrl, args.outDir, targets);

    const specDiffs = diffPairsWithPil(py, specCap.pairs).map((d) => ({
      specimen: d.id,
      chromiumErrors: specCap.errorsByEngine.chromium.length,
      webkitErrors: specCap.errorsByEngine.webkit.length,
      ...d,
    }));
    const viewDiffs = diffPairsWithPil(py, viewCap.pairs).map((d) => {
      const meta = viewCap.pairs.find((p) => p.id === d.id);
      const errs = viewCap.errorsByItem[d.id] || {};
      return {
        run: meta.run,
        answer: meta.answer,
        chromiumErrors: (errs.chromium || []).length,
        webkitErrors: (errs.webkit || []).length,
        ...d,
      };
    });

    const report = {
      specimens: specDiffs,
      viewer: viewDiffs,
      summary: {
        specimensCount: specDiffs.length,
        specimensMaxDiffPct: Math.max(0, ...specDiffs.map((s) => s.diffPct)),
        specimensSizeMismatches: specDiffs.filter((s) => s.sizeMismatch).length,
        viewerCount: viewDiffs.length,
        viewerMaxDiffPct: Math.max(0, ...viewDiffs.map((v) => v.diffPct)),
        viewerSizeMismatches: viewDiffs.filter((v) => v.sizeMismatch).length,
        totalErrors:
          specCap.errorsByEngine.chromium.length + specCap.errorsByEngine.webkit.length +
          viewDiffs.reduce((a, v) => a + v.chromiumErrors + v.webkitErrors, 0),
      },
    };
    fs.writeFileSync(path.join(args.outDir, 'report.json'), JSON.stringify(report, null, 2) + '\n');
    console.log(JSON.stringify(report.summary, null, 2));
    console.log('\nSpecimens:');
    for (const s of specDiffs) {
      console.log(`  ${s.specimen.padEnd(36)} diff=${s.diffPct.toFixed(3).padStart(6)}%  size=${JSON.stringify(s.chromiumSize)} vs ${JSON.stringify(s.webkitSize)}`);
    }
    console.log('\nViewer:');
    for (const v of viewDiffs) {
      console.log(`  ${v.answer.padEnd(24)} diff=${v.diffPct.toFixed(3).padStart(6)}%  size=${JSON.stringify(v.chromiumSize)} vs ${JSON.stringify(v.webkitSize)}`);
    }
  } finally {
    srv.kill();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
