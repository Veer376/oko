#!/usr/bin/env node
// Explicit opt-in: operates only the already-running disposable native fixture.
import assert from 'node:assert/strict';
import { readFile, writeFile, mkdir, readdir } from 'node:fs/promises';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID, createHash } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { HostTestTransport } from './lib/host-test-transport.mjs';
import { createFixtureEvidence, sampledForegroundPrecondition } from './lib/fixture-evidence.mjs';
if (!process.argv.includes('--run'))
  throw Error('Use --run with COMPANION_UPSTREAM_ACCEPTANCE_CONFIG for authorized fixture input');
const config = JSON.parse(await readFile(process.env.COMPANION_UPSTREAM_ACCEPTANCE_CONFIG, 'utf8'));
const root = dirname(dirname(fileURLToPath(import.meta.url)));
const evidence = join(
  root,
  'research/evidence/upstream-repl',
  new Date().toISOString().replaceAll(':', '-') + '-' + randomUUID(),
);
await mkdir(evidence, { recursive: true });
const oracle = async () =>
  JSON.parse(await readFile(join(config.fixtureOracle, 'state.json'), 'utf8'));
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(predicate, label) {
  for (let i = 0; i < 160; i++) {
    const s = await oracle();
    if (predicate(s)) return s;
    await wait(25);
  }
  throw Error('Timed out: ' + label);
}
async function command(action, extra = {}) {
  const id = randomUUID();
  await writeFile(
    join(config.fixtureOracle, 'command.json'),
    JSON.stringify({ id, action, window: 0, ...extra }),
  );
  return until((s) => s.lastCommand === id, action);
}
const checks = [],
  trace = [];
let client, transport, run, leased, baseline, failure;
const home = join(evidence, 'runtime');
// The configured executable's digest is a label, NOT attestation that a daemon
// previously listening on config.socket was launched from these same bytes.
const configuredExecutable =
  process.env.COMPANION_CUA_UPSTREAM_EXECUTABLE ??
  '/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local';
const configuredBuildID =
  'configured_' +
  createHash('sha256')
    .update(await readFile(configuredExecutable))
    .digest('hex')
    .slice(0, 20);
const evaluations = createFixtureEvidence(configuredBuildID);
const recordOracle = evaluations.record;
async function connect() {
  transport = new HostTestTransport([join(root, 'dist/server.js')], {
    cwd: root,
    env: {
      HOME: process.env.HOME,
      PATH: process.env.PATH,
      TMPDIR: process.env.TMPDIR,
      COMPANION_CUA_HOME: home,
      COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
      COMPANION_CUA_UPSTREAM_EXECUTABLE: configuredExecutable,
      COMPANION_CUA_UPSTREAM_SOCKET: config.socket,
      COMPANION_CUA_SELECTED_APPS: JSON.stringify(['dev.macvoicecompanion.computeruse.fixture']),
      COMPANION_CUA_DESKTOP_LEASE:
        process.env.COMPANION_CUA_DESKTOP_LEASE ??
        join(
          process.env.HOME,
          'Library/Application Support/CompanionComputerUse/desktop-control.lock',
        ),
      COMPANION_CUA_HOST_FD: '3',
    },
  });
  client = new Client({ name: 'companion-upstream-native-acceptance', version: '1' });
  await client.connect(transport);
}
async function begin() {
  run = 'upstream-' + randomUUID();
  const result = await transport.control('begin', { turnId: run, ttlMs: 60000 });
  leased = result.lease;
  return result;
}
async function cell(code, label, expectError = false) {
  const started = performance.now();
  const result = await client.callTool(
    { name: 'js', arguments: { code, lease: leased, timeout_ms: 15000 } },
    undefined,
    { timeout: 20000 },
  );
  trace.push({
    label,
    elapsedMs: performance.now() - started,
    result: {
      ...result,
      content: result.content.map((c) =>
        c.type === 'image'
          ? { type: 'image', mimeType: c.mimeType, bytes: Buffer.from(c.data, 'base64').length }
          : c,
      ),
    },
  });
  assert.equal(!!result.isError, expectError, label);
  return result;
}
const text = (result) =>
  result.content
    .filter((c) => c.type === 'text')
    .map((c) => c.text)
    .join('\n');
const refresh = `var state=await app.getAXState({emit:false});var rowFor=label=>{const hits=state.elements.filter(e=>e.label===label && e.element_token);if(hits.length!==1)throw Error("Missing or ambiguous fixture control: "+label);return hits[0].element_token};var field=rowFor("Fixture text A");var button=rowFor("Count click A");`;
async function events() {
  let all = [];
  for (const dir of await readdir(join(home, 'diagnostics'))) {
    try {
      all.push(
        ...(await readFile(join(home, 'diagnostics', dir, 'events.jsonl'), 'utf8'))
          .trim()
          .split('\n')
          .map(JSON.parse),
      );
    } catch {}
  }
  return all;
}
try {
  const initial = await oracle();
  assert.equal(initial.pid, config.fixturePid);
  assert.equal(initial.windows[0].windowId, config.fixtureWindow);
  assert.match(initial.windows[0].title, /Companion Native Fixture/);
  baseline = initial;
  await connect();
  await begin();
  await cell(
    `var app=await cua.getApp({pid:${config.fixturePid},windowId:${config.fixtureWindow}});var persisted={value:41};`,
    'bind',
  );
  assert.match(
    text(await cell('nodeRepl.write(persisted.value+1);' + refresh, 'persistence')),
    /42/,
  );
  checks.push('persistent variables and app object across cells');
  for (let i = 0; i < 5; i++) {
    const expected = (await oracle()).windows[0].clicks + 1;
    await cell(refresh + 'await app.click(button);', 'counter-' + i);
    const changed = await until((s) => s.windows[0].clicks === expected, 'one exact click');
    assert.equal(changed.windows[1].clicks, baseline.windows[1].clicks);
  }
  const afterFiveClicks = await oracle();
  recordOracle('native.exact_window_clicks', [
    ['target_clicks', baseline.windows[0].clicks + 5, afterFiveClicks.windows[0].clicks],
    ['sibling_clicks', baseline.windows[1].clicks, afterFiveClicks.windows[1].clicks],
  ]);
  checks.push('five exact-window clicks, sibling counter unchanged');
  await command('focus', { window: 1 });
  await until((s) => s.windows[1].key, 'sibling key window');
  const backgroundBefore = await oracle();
  await cell(refresh + 'await app.click(button);', 'background-pinned-window');
  const backgroundAfter = await until(
    (s) => s.windows[0].clicks === backgroundBefore.windows[0].clicks + 1,
    'background counter',
  );
  recordOracle(
    'native.background_window_target',
    [
      ['target_clicks', backgroundBefore.windows[0].clicks + 1, backgroundAfter.windows[0].clicks],
      ['sibling_clicks', backgroundBefore.windows[1].clicks, backgroundAfter.windows[1].clicks],
      ['sibling_remains_key', true, backgroundAfter.windows[1].key],
    ],
    'completed',
    'completed',
    sampledForegroundPrecondition(backgroundBefore, backgroundAfter),
  );
  assert.equal(backgroundAfter.windows[1].key, true);
  assert.equal(backgroundAfter.windows[1].clicks, backgroundBefore.windows[1].clicks);
  checks.push('pinned background window acts while sibling stays key');
  await command('focus', { window: 0 });
  const seed = 'Upstream REPL 👋 नमस्ते ' + randomUUID();
  await cell(refresh + 'await app.setValue(field,' + JSON.stringify(seed) + ');', 'set-value');
  await until((s) => s.windows[0].text === seed, 'field value');
  const afterSetValue = await oracle();
  assert.equal(afterSetValue.windows[1].text, baseline.windows[1].text);
  recordOracle('native.unicode_set_value', [
    ['target_value_matches', true, afterSetValue.windows[0].text === seed],
    ['sibling_value_unchanged', true, afterSetValue.windows[1].text === baseline.windows[1].text],
  ]);
  checks.push('Unicode setValue, sibling field unchanged');
  // This operation is deliberately absent from the official binary baseline.
  // The signed Veer376 fork must select exactly the requested text, and the
  // independent fixture oracle must confirm the UTF-16 range.
  await cell(
    refresh + 'await app.selectText(field,"REPL",{selection_type:"text"});',
    'select-text',
  );
  await until(
    (s) => s.windows[0].selection?.[0] === 9 && s.windows[0].selection?.[1] === 4,
    'fork select_text selected REPL',
  );
  const afterSelectText = await oracle();
  assert.deepEqual(afterSelectText.windows[1].selection, baseline.windows[1].selection);
  recordOracle('native.select_text', [
    ['selection_start_utf16', 9, afterSelectText.windows[0].selection?.[0]],
    ['selection_length_utf16', 4, afterSelectText.windows[0].selection?.[1]],
    [
      'sibling_selection_unchanged',
      true,
      JSON.stringify(afterSelectText.windows[1].selection) ===
        JSON.stringify(baseline.windows[1].selection),
    ],
  ]);
  checks.push('fork select_text, exact UTF-16 range, sibling selection unchanged');
  await cell('await app.hotkey(["cmd","a"]);', 'keyboard-select');
  await until((s) => s.windows[0].selection?.[1] === seed.length, 'select-all range');
  const typed = 'Typed upstream नमस्ते X';
  await cell('await app.typeText(' + JSON.stringify(typed) + ');', 'keyboard-type');
  await until((s) => s.windows[0].text === typed, 'typed value');
  const selection = (await oracle()).windows[0].selection;
  await cell('await app.pressKey("Left");', 'keyboard-left');
  const afterCaret = await until(
    (s) => s.windows[0].selection?.[0] === selection[0] - 1,
    'left caret',
  );
  recordOracle('native.keyboard_and_caret', [
    ['typed_value_matches', true, afterCaret.windows[0].text === typed],
    ['caret_start_utf16', selection[0] - 1, afterCaret.windows[0].selection?.[0]],
  ]);
  checks.push('native shortcut, Unicode typing and arrow key verified by target');
  const image = await cell('await app.getAXStateAndScreenshot();', 'screenshot');
  const png = image.content.find((c) => c.type === 'image');
  assert.ok(png);
  const bytes = Buffer.from(png.data, 'base64');
  assert.equal(bytes.subarray(1, 4).toString(), 'PNG');
  assert.ok(
    bytes.readUInt32BE(16) >= baseline.windows[0].frame.width * 0.9,
    'Capture must not be a Stage Manager thumbnail',
  );
  await writeFile(join(evidence, 'fixture.png'), bytes);
  checks.push('native accessibility plus full-window screenshot');
  const countBeforeRefusal = (await oracle()).windows[0].clicks;
  const unsupported = await cell(
    refresh + 'await app.click(button,{delivery_mode:"foreground"});',
    'unavailable-foreground',
    true,
  );
  assert.match(text(unsupported), /Foreground delivery is unavailable/);
  const afterRefusal = await oracle();
  assert.equal(afterRefusal.windows[0].clicks, countBeforeRefusal);
  recordOracle(
    'native.unsupported_action_refused',
    [['target_clicks_unchanged', countBeforeRefusal, afterRefusal.windows[0].clicks]],
    'refused',
    'refused',
  );
  checks.push('unsupported capability refuses explicitly');
  // Target-side stall establishes native work, then host Stop prevents the second action.
  await cell(refresh, 'prepare-stop');
  const beforeStop = await oracle();
  const id = randomUUID();
  await writeFile(
    join(config.fixtureOracle, 'command.json'),
    JSON.stringify({ id, action: 'block', durationMs: 2500, window: 0 }),
  );
  await until((s) => s.blocked === true, 'fixture blocked');
  const beforeEvents = (await events()).filter((e) => e.event === 'native_start').length;
  const running = cell(
    'await app.click(button);await app.click(button);nodeRepl.write("late");',
    'native-stop',
    true,
  );
  let admitted = false;
  for (let i = 0; i < 100; i++) {
    if ((await events()).filter((e) => e.event === 'native_start').length > beforeEvents) {
      admitted = true;
      break;
    }
    await wait(10);
  }
  assert.ok(admitted, 'Native operation must be admitted before Stop');
  const stopped = await transport.control('end', { lease: leased, reason: 'stop' });
  trace.push({ label: 'host-stop-receipt', result: stopped });
  assert.equal(stopped.cleanup, 'confirmed');
  await running;
  const afterStop = await until((s) => !s.blocked, 'fixture unblocked');
  assert.ok(
    afterStop.windows[0].clicks <= beforeStop.windows[0].clicks + 1,
    'No second click after Stop',
  );
  await wait(350);
  assert.equal(
    (await oracle()).windows[0].clicks,
    afterStop.windows[0].clicks,
    'No input after acknowledgement',
  );
  checks.push('host Stop drains admitted native work, fences follow-on input, confirms cleanup');
  recordOracle(
    'native.stop_after_dispatch',
    [
      [
        'no_second_click_after_stop',
        true,
        afterStop.windows[0].clicks <= beforeStop.windows[0].clicks + 1,
      ],
    ],
    'unknown',
  ); // Native effect after dispatch is not treated as a verified completion.
  await begin();
  assert.match(
    text(await cell('nodeRepl.write(typeof app+":"+typeof persisted)', 'cleared')),
    /undefined:undefined/,
  );
  const beforeRecovery = await oracle();
  await cell(
    `var app=await cua.getApp({pid:${config.fixturePid},windowId:${config.fixtureWindow}});` +
      refresh +
      'await app.click(button);',
    'recovery',
  );
  const afterRecovery = await until(
    (s) => s.windows[0].clicks === beforeRecovery.windows[0].clicks + 1,
    'fresh-run independent recovery click',
  );
  recordOracle('native.fresh_run_recovery', [
    ['target_clicks', beforeRecovery.windows[0].clicks + 1, afterRecovery.windows[0].clicks],
    ['sibling_clicks', beforeRecovery.windows[1].clicks, afterRecovery.windows[1].clicks],
  ]);
  checks.push('fresh accepted run rebinds and acts after Stop');
  await transport.control('end', { lease: leased, reason: 'turn_end' });
  leased = undefined;
  await client.close();
  client = undefined;
  await transport.close();
  // Process reconnect recreates evaluator and Driver session; no old variable or replay.
  const prior = (await oracle()).windows[0].clicks;
  await connect();
  await begin();
  assert.match(text(await cell('nodeRepl.write(typeof app)', 'reconnect')), /undefined/);
  assert.equal((await oracle()).windows[0].clicks, prior);
  recordOracle('native.reconnect_does_not_replay', [
    ['target_clicks_unchanged', prior, (await oracle()).windows[0].clicks],
  ]);
  checks.push('MCP process reconnect does not replay input or resurrect variables');
  await transport.control('end', { lease: leased, reason: 'turn_end' });
  leased = undefined;
} catch (error) {
  failure = String(error.stack ?? error);
  process.exitCode = 1;
} finally {
  try {
    if (leased) await transport.control('end', { lease: leased, reason: 'stop' });
  } catch (e) {
    failure ??= String(e);
    process.exitCode = 1;
  }
  try {
    await client?.close();
    await transport?.close();
  } catch (e) {
    failure ??= String(e);
    process.exitCode = 1;
  }
  // Restore only our exact disposable field; no clipboard or personal app state is touched.
  if (baseline)
    try {
      await command('set', { text: baseline.windows[0].text });
    } catch {}
  const files = [
    'src/native/provider.ts',
    'src/native/client.ts',
    'src/runtime/facade.ts',
    'src/server.ts',
    'src/native/contract.ts',
    'src/runtime/runtime.ts',
  ];
  const hashes = {};
  for (const file of files)
    hashes[file] = createHash('sha256')
      .update(await readFile(join(root, file)))
      .digest('hex');
  await writeFile(
    join(evidence, 'report.json'),
    JSON.stringify(
      {
        checks,
        failure,
        hashes,
        stopContract:
          'Future dispatch fenced immediately; admitted native input is uncertain until drained. No preemption claim.',
      },
      null,
      2,
    ) + '\n',
  );
  await writeFile(join(evidence, 'trace.json'), JSON.stringify(trace, null, 2) + '\n');
  await writeFile(
    join(evidence, 'evaluation-results.jsonl'),
    evaluations
      .rows()
      .map((row) => JSON.stringify(row))
      .join('\n') + '\n',
    { mode: 0o600 },
  );
  console.log(JSON.stringify({ checks, failure, evidence }));
}
