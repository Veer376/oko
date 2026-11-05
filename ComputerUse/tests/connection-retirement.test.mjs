import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, writeFile, readFile, readdir, rm, access, symlink } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { spawnSync } from 'node:child_process';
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
async function child(t, existingRoot = null, checkpointEnabled = false) {
  const root = existingRoot ?? (await mkdtemp(join(tmpdir(), 'marker-child-')));
  if (!existingRoot) t.after(() => rm(root, { recursive: true, force: true }));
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
        COMPANION_CUA_DIAGNOSTIC_CHECKPOINT: checkpointEnabled ? '1' : '0',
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
  return { transport, client, marker, root };
}

test('opt-in get_status records a verified live journal prefix through the actual MCP subprocess', async (t) => {
  const f = await child(t, null, true);
  const getStatus = () => f.client.callTool({ name: 'get_status', arguments: {} });
  const initialStatus = await getStatus();
  assert.notEqual(initialStatus.isError, true);
  const runs = (await readdir(join(f.root, 'diagnostics'))).filter((name) =>
    /^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(name),
  );
  assert.equal(runs.length, 1);
  assert.equal(initialStatus.structuredContent?.diagnostics?.runId?.toLowerCase(), runs[0]);
  const inspect = () => {
    const out = spawnSync(
      'python3',
      [
        'scripts/diagnostics.py',
        '--directory',
        join(f.root, 'diagnostics'),
        'inspect',
        '--run',
        runs[0],
      ],
      { encoding: 'utf8' },
    );
    assert.equal(out.status, 0, out.stderr);
    return JSON.parse(out.stdout);
  };
  const initial = inspect();
  assert.equal(initial.incomplete, false);
  assert.ok(initial.captureHealthAtCheckpoint.written >= 2);
  const grant = await f.transport.control('begin', { turnId: 'checkpoint-run', ttlMs: 60000 });
  assert.notEqual(
    (
      await f.client.callTool({
        name: 'js',
        arguments: { lease: grant.lease, code: 'nodeRepl.write(99)' },
      })
    ).isError,
    true,
  );
  const before = inspect();
  assert.equal(before.incomplete, false);
  assert.ok(
    before.captureHealthAtCheckpoint.written > initial.captureHealthAtCheckpoint.written,
    'the signed-Companion JS route must publish a new capture boundary automatically',
  );
  assert.notEqual((await getStatus()).isError, true);
  const after = inspect();
  assert.equal(after.incomplete, false);
  assert.ok(after.captureHealthAtCheckpoint.written > before.captureHealthAtCheckpoint.written);
  assert.equal(
    (await f.transport.control('end', { lease: grant.lease, reason: 'stop' })).cleanup,
    'confirmed',
  );
  await f.client.close();
  await f.transport.close();
  assert.equal(f.transport.exit.code, 0);
});

test('separate backend process reconnect requires fresh grant and cannot replay previous JS work', async (t) => {
  const first = await child(t);
  const firstGrant = await first.transport.control('begin', { turnId: 'one', ttlMs: 60000 });
  const firstResult = await first.client.callTool({
    name: 'js',
    arguments: {
      lease: firstGrant.lease,
      code: 'var oldValue=73; nodeRepl.write("first-completed")',
    },
  });
  assert.notEqual(firstResult.isError, true);
  assert.match(JSON.stringify(firstResult.content), /first-completed/);
  const retired = await first.transport.control('end', { lease: firstGrant.lease, reason: 'stop' });
  assert.equal(retired.cleanup, 'confirmed');
  assert.equal(retired.phase, 'idle');
  await first.client.close();
  await first.transport.close();
  assert.equal(first.transport.exit.code, 0);
  await assert.rejects(access(first.marker), (e) => e.code === 'ENOENT');

  // This is an actual second MCP subprocess using the same isolated runtime
  // root. It neither launches the signed Companion nor accesses the live CUA.
  const second = await child(t, first.root);
  const next = await second.transport.control('begin', { turnId: 'two', ttlMs: 60000 });
  const rejected = await second.client.callTool({
    name: 'js',
    arguments: { lease: firstGrant.lease, code: 'nodeRepl.write("stale-executed")' },
  });
  assert.equal(rejected.isError, true, 'retired authority must never cross process boundary');
  assert.doesNotMatch(JSON.stringify(rejected.content), /stale-executed/);
  const fresh = await second.client.callTool({
    name: 'js',
    arguments: { lease: next.lease, code: 'nodeRepl.write(typeof oldValue)' },
  });
  assert.notEqual(fresh.isError, true);
  assert.match(JSON.stringify(fresh.content), /undefined/);
  assert.doesNotMatch(JSON.stringify(fresh.content), /first-completed/);
  const final = await second.transport.control('end', { lease: next.lease, reason: 'stop' });
  assert.equal(final.cleanup, 'confirmed');
  await second.client.close();
  await second.transport.close();
  assert.equal(second.transport.exit.code, 0);
  await assert.rejects(access(second.marker), (e) => e.code === 'ENOENT');
});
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
