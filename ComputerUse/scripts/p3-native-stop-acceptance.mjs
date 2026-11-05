// P3 native-delivery uncertainty and reconnect acceptance. Opt-in, pinned signed
// driver, exact disposable fixture only, no foreground/coordinate privileges.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { readFile, writeFile, mkdir, readdir } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { HostTestTransport } from './lib/host-test-transport.mjs';

if (process.env.COMPANION_P3_NATIVE_STOP !== '1' || !process.argv.includes('--run'))
  throw Error('Explicit COMPANION_P3_NATIVE_STOP=1 and --run are required');
const root = dirname(dirname(fileURLToPath(import.meta.url)));
const cfg = JSON.parse(await readFile(process.env.COMPANION_P3_NATIVE_STOP_CONFIG, 'utf8'));
const driver = '/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local';
const leaseFile = join(
  process.env.HOME,
  'Library/Application Support/CompanionComputerUse/desktop-control.lock',
);
const output = resolve(cfg.output);
const home = join(output, 'backend');
const socket = resolve(cfg.socket);
const oracleDir = resolve(cfg.fixtureOracle);
assert.notEqual(output, oracleDir);
await mkdir(output, { recursive: false, mode: 0o700 });
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const oracle = async () => JSON.parse(await readFile(join(oracleDir, 'state.json'), 'utf8'));
const baseline = await oracle();
assert.equal(baseline.pid, cfg.fixturePid);
assert.equal(baseline.windows[0].windowId, cfg.fixtureWindow);
assert.ok(baseline.windows.length >= 2);
let transport, client, liveLease, failure;
const checks = [],
  cycles = [],
  repetitions = [];
const hashes = {
  driver: createHash('sha256')
    .update(await readFile(driver))
    .digest('hex'),
  node: createHash('sha256')
    .update(await readFile(join(root, 'dist/server.js')))
    .digest('hex'),
};
async function events() {
  const rows = [];
  for (const d of await readdir(join(home, 'diagnostics')).catch(() => [])) {
    let txt;
    try {
      txt = await readFile(join(home, 'diagnostics', d, 'events.jsonl'), 'utf8');
    } catch {
      continue;
    }
    for (const line of txt.split('\n')) {
      if (!line.trim()) continue;
      try {
        rows.push(JSON.parse(line));
      } catch {}
    }
  }
  return rows;
}
async function until(predicate, why, attempts = 160) {
  for (let i = 0; i < attempts; i++) {
    const state = await oracle();
    if (predicate(state)) return state;
    await wait(25);
  }
  throw Error('Missing independent fixture precondition: ' + why);
}
async function connect() {
  transport = new HostTestTransport([join(root, 'dist/server.js')], {
    cwd: root,
    env: {
      HOME: process.env.HOME,
      PATH: process.env.PATH,
      TMPDIR: process.env.TMPDIR,
      COMPANION_CUA_HOME: home,
      COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
      COMPANION_CUA_UPSTREAM_EXECUTABLE: driver,
      COMPANION_CUA_UPSTREAM_SOCKET: socket,
      COMPANION_CUA_HOST_FD: '3',
      COMPANION_CUA_SELECTED_APPS: JSON.stringify(['dev.macvoicecompanion.computeruse.fixture']),
      COMPANION_CUA_DESKTOP_LEASE: leaseFile,
      COMPANION_CUA_DIAGNOSTIC_CHECKPOINT: '1',
    },
  });
  client = new Client({ name: 'p3-native-stop-acceptance', version: '1' });
  await client.connect(transport);
}
async function begin() {
  const response = await transport.control('begin', {
    turnId: 'p3-' + randomUUID(),
    ttlMs: 60_000,
  });
  liveLease = response.lease;
}
async function cell(source, label, expectError = false) {
  const result = await client.callTool(
    {
      name: 'js',
      arguments: { code: source, lease: liveLease, timeout_ms: 15_000 },
    },
    undefined,
    { timeout: 20_000 },
  );
  assert.equal(!!result.isError, expectError, label);
  return result;
}
async function end(reason = 'turn_end') {
  const response = await transport.control('end', { lease: liveLease, reason });
  assert.equal(response.cleanup, 'confirmed', 'Cleanup must be independently acknowledged');
  liveLease = undefined;
  return response;
}
const bind = `var app=await cua.getApp({pid:${baseline.pid},windowId:${baseline.windows[0].windowId}});`;
const observe = String.raw`var snapshot=await app.getAXState({emit:false,disableDiffing:true});var button=Number(/\[(\d+)\].*Count click A/.exec(snapshot)?.[1]);if(!Number.isSafeInteger(button))throw Error("Fixture button unavailable");`;
try {
  await connect();
  for (let n = 1; n <= 3; n++) {
    await begin();
    await cell(bind + observe, `bind ${n}`);
    const before = await oracle();
    assert.equal(before.pid, baseline.pid);
    const commandId = randomUUID();
    await writeFile(
      join(oracleDir, 'command.json'),
      JSON.stringify({
        id: commandId,
        action: 'block',
        window: 0,
        durationMs: 2_500,
      }),
    );
    await until((s) => s.lastCommand === commandId && s.blocked === true, 'fixture block');
    const starts = (await events()).filter((e) => e.event === 'native_start').length;
    const running = cell(
      'await app.click(button);await app.click(button);',
      `native stop ${n}`,
      true,
    );
    let admitted = false;
    for (let k = 0; k < 130; k++) {
      if ((await events()).filter((e) => e.event === 'native_start').length > starts) {
        admitted = true;
        break;
      }
      await wait(10);
    }
    assert.ok(admitted, 'Stop was not issued until native input was admitted');
    const receipt = await end('stop');
    await running;
    await until((s) => !s.blocked, 'fixture unblock');
    const afterStop = await oracle();
    const delta = afterStop.windows[0].clicks - before.windows[0].clicks;
    assert.ok(delta >= 0 && delta <= 1, 'Second native input escaped Stop');
    assert.equal(afterStop.windows[1].clicks, before.windows[1].clicks);
    await wait(450);
    assert.equal(
      (await oracle()).windows[0].clicks,
      afterStop.windows[0].clicks,
      'Native input arrived after acknowledged cleanup',
    );
    cycles.push({
      cycle: n,
      admitted: true,
      cleanup: receipt.cleanup,
      beforeClicks: before.windows[0].clicks,
      afterStopClicks: afterStop.windows[0].clicks,
      delivery: 'unknown_after_dispatch',
      noSecondClick: delta <= 1,
      noLateClick: true,
    });

    // The previous native effect is explicitly UNKNOWN. This is a new,
    // independently authorized operation after confirmed cleanup and readback.
    await begin();
    const reset = await cell('nodeRepl.write(typeof app)', `stale context ${n}`);
    assert.match(
      reset.content
        .filter((c) => c.type === 'text')
        .map((c) => c.text)
        .join(''),
      /undefined/,
    );
    const beforeFresh = await oracle();
    await cell(bind + observe + 'await app.click(button);', `fresh after stop ${n}`);
    const afterFresh = await until(
      (s) => s.windows[0].clicks === beforeFresh.windows[0].clicks + 1,
      'fresh native click',
    );
    assert.equal(afterFresh.windows[1].clicks, beforeFresh.windows[1].clicks);
    cycles[cycles.length - 1].freshClickVerified = true;
    await end();
    checks.push(`cycle_${n}.native_admitted_stop_no_replay_and_fresh_recovery`);
  }
  // Fixed native capability cohort, independent from the stochastic Codex
  // model-planning evaluation. Every trial has a fresh desktop grant and an
  // authoritative target/sibling postcondition; never count a tool receipt.
  const plan = [
    'click-a',
    'click-b',
    'set-a',
    'click-a',
    'click-b',
    'set-a',
    'click-a',
    'click-b',
    'set-a',
    'click-a',
    'click-b',
    'set-a',
  ];
  for (const [index, scenario] of plan.entries()) {
    await begin();
    const before = await oracle();
    const slot = scenario === 'click-b' ? 1 : 0;
    const targetID = before.windows[slot].windowId;
    const header = `var target=await cua.getApp({pid:${baseline.pid},windowId:${targetID}});`;
    const observation = 'var ax=await target.getAXState({emit:false,disableDiffing:true});';
    let action;
    const seed = 'P3 native deterministic ' + String(index + 1);
    if (scenario === 'set-a') {
      action =
        String.raw`var field=Number(/\[(\d+)\].*Fixture text A/.exec(ax)?.[1]);` +
        `if(!Number.isSafeInteger(field))throw Error('Field missing');await target.setValue(field,${JSON.stringify(seed)});`;
    } else {
      const label = scenario === 'click-b' ? 'Count click B' : 'Count click A';
      action =
        String.raw`var button=Number(/\[(\d+)\].*` +
        label +
        String.raw`/.exec(ax)?.[1]);if(!Number.isSafeInteger(button))throw Error('Button missing');await target.click(button);`;
    }
    await cell(header + observation + action, `repetition ${index + 1}`);
    const expectedA = before.windows[0].clicks + (scenario === 'click-a' ? 1 : 0);
    const expectedB = before.windows[1].clicks + (scenario === 'click-b' ? 1 : 0);
    const after = await until(
      (s) =>
        s.windows[0].clicks === expectedA &&
        s.windows[1].clicks === expectedB &&
        (scenario !== 'set-a' || s.windows[0].text === seed),
      `repetition ${index + 1} oracle`,
    );
    assert.equal(after.windows[1].text, before.windows[1].text);
    if (scenario !== 'set-a') assert.equal(after.windows[0].text, before.windows[0].text);
    repetitions.push({
      index: index + 1,
      scenario,
      passed: true,
      before: [before.windows[0].clicks, before.windows[1].clicks],
      after: [after.windows[0].clicks, after.windows[1].clicks],
    });
    await end();
  }
  checks.push('twelve_native_repeatability_trials_with_independent_target_and_sibling_oracles');
  await client.close();
  client = undefined;
  await transport.close();
  transport = undefined;
  const prior = await oracle();
  await connect();
  await begin();
  const result = await cell('nodeRepl.write(typeof app)', 'process reconnect');
  assert.match(
    result.content
      .filter((c) => c.type === 'text')
      .map((c) => c.text)
      .join(''),
    /undefined/,
  );
  assert.equal((await oracle()).windows[0].clicks, prior.windows[0].clicks);
  await end();
  checks.push('mcp_backend_reconnect_no_old_state_or_input');
  // Crash only the runner-owned Node backend AFTER acknowledged lease cleanup.
  // The installed signed CUA daemon is never stopped or restarted. A crash
  // while holding an unretired lease is tested separately by fail-closed unit
  // checks; such a lease must not be force-reclaimed in this live test.
  await begin();
  await cell(bind + observe, 'prepare owned backend crash without input');
  await end();
  const beforeCrash = await oracle();
  assert.ok(transport.child?.pid > 0, 'No owned backend process to crash');
  const ownedBackendPID = transport.child.pid;
  transport.child.kill('SIGKILL');
  await transport.exited;
  try {
    await client.close();
  } catch {}
  try {
    await transport.close();
  } catch {}
  client = undefined;
  transport = undefined;
  assert.equal((await oracle()).windows[0].clicks, beforeCrash.windows[0].clicks);
  await connect();
  await begin();
  const afterCrashReset = await cell('nodeRepl.write(typeof app)', 'crash process boundary');
  assert.match(
    afterCrashReset.content
      .filter((c) => c.type === 'text')
      .map((c) => c.text)
      .join(''),
    /undefined/,
  );
  const beforePostCrash = await oracle();
  await cell(bind + observe + 'await app.click(button);', 'fresh after terminated backend');
  const afterPostCrash = await until(
    (s) => s.windows[0].clicks === beforePostCrash.windows[0].clicks + 1,
    'post-crash new-grant native click',
  );
  assert.equal(afterPostCrash.windows[1].clicks, beforePostCrash.windows[1].clicks);
  await end();
  checks.push('runner_owned_backend_sigkill_after_cleanup_then_fresh_native_recovery');
  cycles.push({
    type: 'backend_sigkill_after_cleanup',
    ownedBackendPID,
    zeroReplay: true,
    freshClickVerified: true,
  });
} catch (error) {
  failure = String(error?.stack ?? error);
  process.exitCode = 1;
} finally {
  if (liveLease) {
    try {
      await end('stop');
    } catch {
      /* preserve original failure */
    }
  }
  try {
    await client?.close();
    await transport?.close();
  } catch {}
  await writeFile(
    join(output, 'result.json'),
    JSON.stringify(
      {
        checks,
        cycles,
        repetitions,
        failure: failure ?? null,
        fixturePid: baseline.pid,
        fixtureWindowIDs: baseline.windows.slice(0, 2).map((x) => x.windowId),
        runtimeSHA256: hashes,
        contract:
          'No automatic native retry after uncertain input; Stop fences a second click; separate post-cleanup action requires fresh observation.',
      },
      null,
      2,
    ) + '\n',
    { mode: 0o600 },
  );
  console.log(
    JSON.stringify({
      checks,
      cycles,
      repetitionCount: repetitions.length,
      failure: failure ?? null,
      output,
    }),
  );
}
