#!/usr/bin/env node
// Opt-in only. Targets an already-running disposable signed AppKit fixture.
// No personal apps, screenshot bytes, pointer input, window activation, or TCC changes.
import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { HostTestTransport } from './lib/host-test-transport.mjs';

if (process.env.COMPANION_SCREEN_CONTEXT_LIVE !== '1' || !process.argv.includes('--run'))
  throw new Error('Live fixture requires --run and COMPANION_SCREEN_CONTEXT_LIVE=1');
const configPath = process.env.COMPANION_UPSTREAM_ACCEPTANCE_CONFIG;
if (!configPath) throw new Error('COMPANION_UPSTREAM_ACCEPTANCE_CONFIG is required');
const config = JSON.parse(await readFile(configPath, 'utf8'));
const root = dirname(dirname(fileURLToPath(import.meta.url)));
const state = async () =>
  JSON.parse(await readFile(join(config.fixtureOracle, 'state.json'), 'utf8'));
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
async function until(check, step) {
  for (let i = 0; i < 120; i++) {
    const current = await state();
    if (check(current)) return current;
    await delay(25);
  }
  throw new Error(`Fixture never acknowledged ${step}`);
}
async function command(action, extra = {}) {
  const id = randomUUID();
  await writeFile(
    join(config.fixtureOracle, 'command.json'),
    JSON.stringify({ id, action, window: 0, ...extra }),
  );
  return until((result) => result.lastCommand === id, action);
}

const first = await state();
assert.equal(first.pid, config.fixturePid, 'Wrong fixture process');
assert.equal(first.windows[0].windowId, config.fixtureWindow, 'Wrong fixture window');
assert.match(first.windows[0].title, /Companion Native Fixture/);
// Refuse to take over an active fixture or initiate any foreground change.
assert.equal(first.active, false, 'Fixture is foreground; do not interrupt user workflow');

const transport = new HostTestTransport([join(root, 'dist/server.js')], {
  cwd: root,
  env: {
    HOME: process.env.HOME,
    PATH: process.env.PATH,
    TMPDIR: process.env.TMPDIR,
    COMPANION_CUA_HOME: join(config.output, 'screen-context-live'),
    COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
    COMPANION_CUA_UPSTREAM_EXECUTABLE:
      '/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local',
    COMPANION_CUA_UPSTREAM_SOCKET: config.socket,
    COMPANION_CUA_SELECTED_APPS: JSON.stringify(['dev.macvoicecompanion.computeruse.fixture']),
    COMPANION_CUA_DESKTOP_LEASE: join(
      process.env.HOME,
      'Library/Application Support/CompanionComputerUse/desktop-control.lock',
    ),
    COMPANION_CUA_COORDINATES: 'deny',
    COMPANION_CUA_HOST_FD: '3',
  },
});
const client = new Client({ name: 'screen-context-live-fixture-only', version: '1' });
let lease;
let outcome = 'inconclusive';
let nativeCalls = 0;
try {
  await client.connect(transport);
  lease = (
    await transport.control('begin', { turnId: 'screen-context-' + randomUUID(), ttlMs: 30000 })
  ).lease;
  // Only touch the disposable fixture after exclusive controller ownership.
  const opened = await command('showContextSignatureBackground');
  assert.equal(opened.contextSignature.visible, true);
  assert.equal(opened.contextSignature.key, false);
  assert.equal(opened.active, false);
  const labID = opened.contextSignature.windowId;
  assert(Number.isSafeInteger(labID) && labID > 0);
  const before = opened.contextSignature.controls;
  assert.deepEqual(
    before.map((f) => f.identifier),
    ['fixture.context.a', 'fixture.context.b', 'fixture.context.c'],
  );
  const code = `
    const a = await cua.getApp({pid:${config.fixturePid},windowId:${labID}});
    const found = (await a.query({name:'Message body'},{emit:false})).matches;
    if (found.length !== 3) throw Error('duplicate_field_count_unverified');
    const byID = (await a.query({name:'Message body',id:'fixture.context.b'},{emit:false})).matches;
    const byWithin = (await a.query({name:'Message body',within:'Compose B'},{emit:false})).matches;
    if (byID.length !== 1 || byID[0].id !== 'fixture.context.b' ||
        byWithin.length !== 1 || byWithin[0].id !== 'fixture.context.b')
      throw Error('exact_selector_resolution_failed');
    // Intentionally NO write. Both exact locators must distinguish B from
    // two same-named fields while the user's foreground app stays untouched.
    nodeRepl.write({status:'exact_selector_verified',candidates:found.length});
  `;
  const response = await client.callTool(
    { name: 'js', arguments: { code, lease, timeout_ms: 12000 } },
    undefined,
    { timeout: 18000 },
  );
  nativeCalls = response.structuredContent?.nativeCalls?.length ?? 0;
  const replied = response.content?.some(
    (part) => part.type === 'text' && part.text.includes('exact_selector_verified'),
  );
  const after = await state();
  assert.equal(response.isError === true, false, 'Real Driver query failed');
  assert.equal(replied, true, 'No verified native id/within selector response');
  assert.deepEqual(
    after.contextSignature.controls.map((f) => [f.oracleInstance, f.text]),
    before.map((f) => [f.oracleInstance, f.text]),
    'Read-only query must not modify any field',
  );
  assert.equal(after.contextSignature.key, false, 'Fixture must remain non-key');
  assert.equal(after.active, false, 'Fixture must remain background');
  outcome = 'exact_selector_verified_without_write';
} finally {
  if (lease) await transport.control('end', { lease, reason: 'turn_end' }).catch(() => {});
  await client.close().catch(() => {});
  await transport.close().catch(() => {});
}
console.log(
  JSON.stringify({
    mode: 'real-signed-disposable-fixture',
    outcome,
    nativeCalls,
    foregroundActivation: false,
    personalAppsTouched: false,
  }),
);
