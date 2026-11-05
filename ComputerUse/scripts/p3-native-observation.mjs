// Read-only signed driver observation probe against one exact disposable fixture.
// Emits categorical status only, never AX text, screenshots or tool code.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { HostTestTransport } from './lib/host-test-transport.mjs';

if (process.env.COMPANION_P3_NATIVE_READ_ONLY !== '1' || !process.argv.includes('--run'))
  throw Error('Explicit read-only fixture opt-in required');
const cfg = JSON.parse(await readFile(process.env.COMPANION_P3_NATIVE_STOP_CONFIG, 'utf8'));
const fixture = JSON.parse(await readFile(join(cfg.fixtureOracle, 'state.json'), 'utf8'));
assert.equal(fixture.pid, cfg.fixturePid);
assert.equal(fixture.windows[0].windowId, cfg.fixtureWindow);
const root = dirname(dirname(fileURLToPath(import.meta.url)));
const transport = new HostTestTransport([join(root, 'dist/server.js')], {
  cwd: root,
  env: {
    HOME: process.env.HOME,
    PATH: process.env.PATH,
    TMPDIR: process.env.TMPDIR,
    COMPANION_CUA_HOME: join(cfg.output, 'read-only-observation'),
    COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
    COMPANION_CUA_UPSTREAM_EXECUTABLE:
      '/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local',
    COMPANION_CUA_UPSTREAM_SOCKET: cfg.socket,
    COMPANION_CUA_SELECTED_APPS: JSON.stringify(['dev.macvoicecompanion.computeruse.fixture']),
    COMPANION_CUA_DESKTOP_LEASE: join(
      process.env.HOME,
      'Library/Application Support/CompanionComputerUse/desktop-control.lock',
    ),
    COMPANION_CUA_HOST_FD: '3',
  },
});
const client = new Client({ name: 'p3-native-observation', version: '1' });
let lease;
try {
  await client.connect(transport);
  lease = (await transport.control('begin', { turnId: 'p3-read-' + randomUUID(), ttlMs: 20000 }))
    .lease;
  const code =
    `var target=await cua.getApp({pid:${fixture.pid},windowId:${fixture.windows[0].windowId}});` +
    'var state=await target.getAXState({emit:false,disableDiffing:true});nodeRepl.write(Boolean(state.includes("Count click A")));';
  const response = await client.callTool(
    { name: 'js', arguments: { code, lease, timeout_ms: 12000 } },
    undefined,
    { timeout: 17000 },
  );
  const recognized =
    response.content?.some((part) => part.type === 'text' && /\btrue\b/.test(part.text ?? '')) ??
    false;
  console.log(
    JSON.stringify({
      fixturePID: fixture.pid,
      active: fixture.active,
      key: fixture.windows[0].key,
      isError: response.isError === true,
      recognized,
    }),
  );
} finally {
  if (lease) await transport.control('end', { lease, reason: 'turn_end' }).catch(() => {});
  await client.close().catch(() => {});
  await transport.close().catch(() => {});
}
