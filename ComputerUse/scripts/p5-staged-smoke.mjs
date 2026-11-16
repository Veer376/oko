/**
 * Release smoke of the frozen P5 bundle, NOT the source tree or signed desktop.
 * No actual native provider is created; the injected provider is synthetic.
 *
 * Usage: node scripts/p5-staged-smoke.mjs /private/path/connection.json
 */
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile, realpath, stat } from 'node:fs/promises';
import { isAbsolute, join, relative, resolve, sep } from 'node:path';
import { pathToFileURL } from 'node:url';

const profileFile = process.argv[2];
if (process.argv.length !== 3 || !profileFile || !isAbsolute(profileFile)) {
  throw new Error('An absolute path to an isolated candidate connection.json is required');
}

const profile = JSON.parse(await readFile(profileFile, 'utf8'));
assert.equal(profile.provider, 'upstream');
assert.deepEqual(profile.selectedApps, ['dev.macvoicecompanion.computeruse.fixture']);
assert.equal(profile.driverRepository, 'https://github.com/Veer376/cua');
assert.equal(typeof profile.driverSHA256, 'string');
assert.equal(typeof profile.release, 'string');
// P5.4 is testing the *unchanged* P3 signed fork, not an arbitrary executable.
assert.equal(
  profile.driverSHA256,
  '90fb4c50beec61c4b44e5711cbc8b456804eb2c18cc8efe529a53a0856954d23',
);

const runtimeRoot = await realpath(profile.runtime);
assert.equal(isAbsolute(runtimeRoot), true);
assert.equal((await stat(runtimeRoot)).isDirectory(), true);
const expectedFiles = profile.files;
assert.ok(expectedFiles && typeof expectedFiles === 'object' && !Array.isArray(expectedFiles));

const digest = (bytes) => createHash('sha256').update(bytes).digest('hex');
assert.equal(digest(await readFile(profile.node)), profile.nodeSHA256);
assert.equal(digest(await readFile(profile.driver)), profile.driverSHA256);
let checkedFiles = 0;
for (const [name, expected] of Object.entries(expectedFiles)) {
  assert.equal(typeof name, 'string');
  assert.match(expected, /^[a-f0-9]{64}$/);
  const file = resolve(runtimeRoot, name);
  // Never trust relative names or symlinks in a release inventory.
  assert.ok(relative(runtimeRoot, file) && !relative(runtimeRoot, file).startsWith(`..${sep}`));
  assert.ok(file.startsWith(runtimeRoot + sep));
  assert.equal(await realpath(file), file);
  assert.equal(digest(await readFile(file)), expected, `Frozen file mismatch: ${name}`);
  checkedFiles++;
}

assert.ok(checkedFiles > 50, 'Candidate inventory is unexpectedly small');
const worker = join(runtimeRoot, 'dist/runtime/worker.js');
assert.equal(digest(await readFile(worker)), expectedFiles['dist/runtime/worker.js']);

// Import the frozen copy from the release. The source checkout must not be
// accidentally substituted via module resolution; the forked worker path is
// anchored at the imported runtime module's own URL.
const { Runtime } = await import(pathToFileURL(join(runtimeRoot, 'dist/runtime/runtime.js')).href);
const summary = { frozenFilesVerified: checkedFiles, scenariosPassed: 0, syntheticNativeCalls: 0 };
const text = (result) =>
  result.content
    .filter((part) => part.type === 'text')
    .map((part) => part.text)
    .join('\n');
const run = async (provider, scenario) => {
  const engine = new Runtime(provider);
  try {
    await scenario(engine);
    summary.scenariosPassed++;
  } finally {
    await engine.close();
  }
};

await run(
  {
    async call() {
      throw Error('native provider must not be called');
    },
  },
  async (engine) => {
    const baseline = await engine.execute(
      '"use strict";function thisValue(){return this};nodeRepl.write(thisValue()===undefined)',
      800,
    );
    assert.equal(baseline.isError, undefined);
    assert.equal(text(baseline), 'true');
    const timer = await engine.execute(
      'setTimeout(()=>{globalThis.stale=7},50);nodeRepl.write("closed")',
      800,
    );
    assert.equal(timer.isError, undefined);
    await new Promise((resolve) => setTimeout(resolve, 85));
    assert.equal(text(await engine.execute('nodeRepl.write(typeof stale)', 800)), 'undefined');
  },
);

await run(
  {
    async call() {
      throw Error('native provider must not be called');
    },
  },
  async (engine) => {
    const exception = await engine.execute(
      'await new Promise(()=>setTimeout(()=>{throw Error("SECRET_TIMER")},10))',
      400,
    );
    assert.equal(exception.isError, true);
    assert.deepEqual(exception.structuredContent.failureOrigin, {
      kind: 'js_exception',
      stage: 'execute',
    });
    assert.equal(exception.structuredContent.error.delivery, 'not_dispatched');
    assert.equal(text(exception).includes('SECRET_TIMER'), false);
    const rejection = await engine.execute(
      'Promise.reject(Error("SECRET_REJECTION"));await new Promise(()=>{})',
      400,
    );
    assert.equal(rejection.isError, true);
    assert.deepEqual(rejection.structuredContent.failureOrigin, {
      kind: 'js_rejection',
      stage: 'settle',
    });
    assert.equal(rejection.structuredContent.error.delivery, 'not_dispatched');
    assert.equal(text(rejection).includes('SECRET_REJECTION'), false);
  },
);

await run(
  {
    async call(method) {
      summary.syntheticNativeCalls++;
      assert.equal(method, 'list_apps');
      return [];
    },
  },
  async (engine) => {
    const code = 'await cua.listApps({emit:false}); nodeRepl.write("read completed")';
    const completed = await engine.execute(code, 800);
    assert.equal(completed.isError, undefined);
    assert.equal(text(completed), 'read completed');
  },
);

let releaseNative;
let nativeStarted;
const entered = new Promise((resolve) => {
  nativeStarted = resolve;
});
const native = new Promise((resolve) => {
  releaseNative = resolve;
});
await run(
  {
    async call(method) {
      if (method === 'get_app') return { handle: 'fixture', pid: 1, windowId: 2, capabilities: {} };
      summary.syntheticNativeCalls++;
      assert.equal(method, 'type_text');
      nativeStarted();
      await native;
      return undefined;
    },
  },
  async (engine) => {
    try {
      const running = engine.execute(
        'setTimeout(()=>{throw Error("SECRET_PENDING")},30);await (await cua.getApp("fixture")).typeText("SYNTHETIC")',
        700,
      );
      await entered;
      const failed = await running;
      assert.equal(failed.isError, true);
      assert.equal(failed.structuredContent.outcome, 'unknown');
      assert.equal(failed.structuredContent.error.delivery, 'unknown');
      assert.deepEqual(failed.structuredContent.failureOrigin, {
        kind: 'js_exception',
        stage: 'execute',
      });
      assert.equal(text(failed).includes('SECRET_PENDING'), false);
      const blocked = await engine.execute(
        'await (await cua.getApp("fixture")).typeText("REPLAY")',
        600,
      );
      assert.equal(blocked.isError, true);
      assert.equal(summary.syntheticNativeCalls, 2, 'An uncertain native effect must not replay');
    } finally {
      releaseNative();
    }
    await engine.settle();
  },
);

assert.equal(summary.scenariosPassed, 4);
assert.equal(summary.syntheticNativeCalls, 2);
console.log(JSON.stringify({ status: 'PASS', ...summary, mode: 'frozen-runtime-synthetic-only' }));
