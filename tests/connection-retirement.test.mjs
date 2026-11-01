import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, writeFile, readFile, rm, access, symlink } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { HostTestTransport } from '../scripts/lib/host-test-transport.mjs';
import { retireConnectionMarker } from '../dist/server.js';
const boot = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
test('connection marker retirement verifies exact owner, boot, release and private regular file', async (t) => {
  const root = await mkdtemp(join(tmpdir(), 'marker-owner-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const path = join(root, 'marker.json'),
    identity = { pid: 123, release: 'fixture', bootSessionUUID: boot };
  await writeFile(path, JSON.stringify(identity), { mode: 0o600 });
  for (const changed of [
    { pid: 124 },
    { release: 'other' },
    { bootSessionUUID: '11111111-2222-3333-4444-555555555555' },
  ]) {
    await assert.rejects(retireConnectionMarker(path, { ...identity, ...changed }), /changed/);
    assert.equal(JSON.parse(await readFile(path, 'utf8')).pid, 123);
  }
  const link = join(root, 'link.json');
  await symlink(path, link);
  await assert.rejects(retireConnectionMarker(link, identity));
  await retireConnectionMarker(path, identity);
  await assert.rejects(access(path), (e) => e.code === 'ENOENT');
});
async function child(t) {
  const root = await mkdtemp(join(tmpdir(), 'marker-child-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const marker = join(root, 'marker.json');
  const transport = new HostTestTransport(
    [new URL('../dist/server.js', import.meta.url).pathname],
    {
      env: {
        PATH: process.env.PATH,
        HOME: process.env.HOME,
        TMPDIR: process.env.TMPDIR,
        COMPANION_CUA_HOME: root,
        COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
        COMPANION_CUA_UPSTREAM_EXECUTABLE: process.execPath,
        COMPANION_CUA_HOST_FD: '3',
        COMPANION_CUA_CONNECTION_MARKER: marker,
        COMPANION_CUA_RELEASE: 'fixture',
        COMPANION_CUA_BOOT_SESSION_UUID: boot,
      },
    },
  );
  const client = new Client({ name: 'marker-child-test', version: '1' });
  await client.connect(transport);
  await writeFile(
    marker,
    JSON.stringify({ pid: transport.child.pid, release: 'fixture', bootSessionUUID: boot }),
    { mode: 0o600 },
  );
  return { transport, client, marker };
}
test('graceful EOF retires pending JavaScript and removes its exact reservation before successful exit', async (t) => {
  const f = await child(t),
    grant = await f.transport.control('begin', { turnId: 'fixture', ttlMs: 60000 });
  const pending = f.client
    .callTool({
      name: 'js',
      arguments: { lease: grant.lease, code: 'await new Promise(()=>{});nodeRepl.write("LATE")' },
    })
    .catch(() => undefined);
  await new Promise((r) => setTimeout(r, 30));
  await access(f.marker);
  await f.client.close();
  await f.transport.close();
  await pending;
  assert.equal(f.transport.exit.code, 0);
  await assert.rejects(access(f.marker), (e) => e.code === 'ENOENT');
});
test('changed reservation survives shutdown and prevents a successful exit claim', async (t) => {
  const f = await child(t);
  await writeFile(
    f.marker,
    JSON.stringify({ pid: f.transport.child.pid + 1, release: 'fixture', bootSessionUUID: boot }),
  );
  await assert.rejects(f.client.close(), /clean shutdown/);
  await assert.rejects(f.transport.close(), /clean shutdown/);
  assert.equal(f.transport.exit.code, 1);
  await access(f.marker);
});
test('crashed MCP process cannot claim retirement or remove its reservation', async (t) => {
  const f = await child(t);
  f.transport.child.kill('SIGKILL');
  await f.transport.exited;
  await f.client.close();
  await assert.rejects(f.transport.close(), /clean shutdown/);
  await access(f.marker);
});
