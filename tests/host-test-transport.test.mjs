import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { HostTestTransport } from '../scripts/lib/host-test-transport.mjs';
async function fixture(t) {
  const home = await mkdtemp(join(tmpdir(), 'native-host-transport-'));
  t.after(() => rm(home, { recursive: true, force: true }));
  const transport = new HostTestTransport(
    [new URL('../dist/server.js', import.meta.url).pathname],
    {
      env: {
        PATH: process.env.PATH,
        HOME: process.env.HOME,
        TMPDIR: process.env.TMPDIR,
        COMPANION_CUA_HOME: home,
        COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
        COMPANION_CUA_UPSTREAM_EXECUTABLE: process.execPath,
        COMPANION_CUA_HOST_FD: '3',
      },
    },
  );
  const client = new Client(
    { name: 'native-host-transport-test', version: '1' },
    { capabilities: {} },
  );
  t.after(() => transport.close());
  await client.connect(transport);
  return { transport, client };
}
test('acceptance transport separates host Stop from MCP cancellation and waits for process cleanup', async (t) => {
  const { client, transport } = await fixture(t),
    grant = await transport.control('begin', { turnId: 'one', ttlMs: 60000 });
  const pending = client.callTool({
    name: 'js',
    arguments: {
      lease: grant.lease,
      code: 'await new Promise(r=>setTimeout(r,5000));nodeRepl.write("late");',
    },
  });
  await new Promise((r) => setTimeout(r, 50));
  const stopped = await transport.control('end', { lease: grant.lease, reason: 'stop' });
  assert.equal(stopped.cleanup, 'confirmed');
  const result = await pending;
  assert.equal(result.isError, true);
  assert.doesNotMatch(result.content.map((x) => x.text ?? '').join('\n'), /late/);
  const fresh = await transport.control('begin', { turnId: 'two', ttlMs: 60000 });
  const old = await client.callTool({
    name: 'js',
    arguments: { lease: grant.lease, code: 'nodeRepl.write(1)' },
  });
  assert.equal(old.isError, true);
  const next = await client.callTool({
    name: 'js',
    arguments: { lease: fresh.lease, code: 'nodeRepl.write(42)' },
  });
  assert.equal(next.content[0].text, '42');
  await client.close();
  await transport.close();
  assert.equal(transport.exit.code, 0);
  assert.equal(transport.pending.size, 0);
});
test('acceptance transport fails closed when host control is refused and does not record capabilities', async (t) => {
  const { client, transport } = await fixture(t);
  await transport.control('begin', { turnId: 'one', ttlMs: 60000 });
  await assert.rejects(transport.control('begin', { turnId: 'two', ttlMs: 60000 }), /refused/);
  assert.equal(transport.pending.size, 0);
  await client.close();
  await transport.close();
  await assert.rejects(transport.control('status'), /unavailable/);
});

test('real server starts when the entry script is reached through a symlink', async (t) => {
  const { mkdtemp, symlink, rm } = await import('node:fs/promises');
  const { tmpdir } = await import('node:os');
  const { join, resolve } = await import('node:path');
  const root = await mkdtemp(join(tmpdir(), 'mcp-entry-alias-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const entry = join(root, 'server.js');
  await symlink(resolve('dist/server.js'), entry);
  const transport = new HostTestTransport([entry], {
    env: {
      PATH: process.env.PATH,
      HOME: process.env.HOME,
      COMPANION_CUA_HOST_FD: '3',
      COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
      COMPANION_CUA_UPSTREAM_EXECUTABLE: process.execPath,
      COMPANION_CUA_HOME: root,
    },
  });
  await transport.start();
  await transport.close();
});
