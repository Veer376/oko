import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, writeFile, readFile, chmod, symlink, mkdir, rm } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createHash, randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { createServer, verifyConfiguration } from '../dist/server.js';
import { DesktopLease } from '../dist/lifecycle/desktop-lease.js';
import { DiagnosticJournal } from '../dist/diagnostics/journal.js';

const hash = (bytes) => createHash('sha256').update(bytes).digest('hex');
const deferred = () => {
  let resolve;
  const promise = new Promise((r) => (resolve = r));
  return { promise, resolve };
};
const text = (result) =>
  result.content
    .filter((part) => part.type === 'text')
    .map((part) => part.text)
    .join('\n');
const identity = { runtimeBuild: 'a'.repeat(64), configuredNativeBuild: 'b'.repeat(64) };

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'configuration-SECRET-path-')),
    profile = join(root, 'connection.json'),
    desktopPath = join(root, 'desktop.lock'),
    connections = [];
  const original = JSON.stringify({
    version: 1,
    nativeMode: 'upstream',
    configurationGeneration: randomUUID(),
    privateFixtureField: 'SECRET_PROFILE_CONTENT',
  });
  await writeFile(profile, original, { mode: 0o600 });
  t.after(async () => {
    for (const item of connections.reverse()) {
      await item.client.close();
      await item.closeRuntime();
    }
    await rm(root, { recursive: true, force: true });
  });
  async function connect({ expected = hash(original), validate, hostControlled = false } = {}) {
    let validations = 0,
      nativeCalls = 0;
    const order = [],
      desktop = new DesktopLease(desktopPath),
      journal = new DiagnosticJournal(join(root, 'diagnostics-' + randomUUID()), identity);
    const resources = createServer(
      {
        async call() {
          nativeCalls++;
          order.push('native');
          return [];
        },
        async revoke() {},
        async close() {},
      },
      journal,
      {
        desktopLease: desktop,
        hostControlled,
        validateConfiguration: async () => {
          validations++;
          order.push('validate');
          if (validate) await validate();
          await verifyConfiguration(profile, expected);
          order.push('validated');
        },
      },
    );
    const client = new Client({ name: 'configuration-admission', version: '1' }),
      [ct, st] = InMemoryTransport.createLinkedPair();
    await resources.server.connect(st);
    await client.connect(ct);
    const result = {
      ...resources,
      client,
      desktop,
      journal,
      order,
      validations: () => validations,
      nativeCalls: () => nativeCalls,
      call: (code, lease) =>
        client.callTool({ name: 'js', arguments: { code, ...(lease ? { lease } : {}) } }),
      events: async () => {
        await journal.flush();
        try {
          return (await readFile(join(journal.directory, 'events.jsonl'), 'utf8'))
            .trim()
            .split('\n')
            .filter(Boolean)
            .map(JSON.parse);
        } catch (error) {
          if (error.code === 'ENOENT') return [];
          throw error;
        }
      },
    };
    connections.push(result);
    return result;
  }
  return {
    root,
    profile,
    original,
    desktopPath,
    connect,
    change: async () => {
      const bytes = JSON.stringify({
        version: 1,
        nativeMode: 'upstream-v2',
        configurationGeneration: randomUUID(),
        privateFixtureField: 'SECRET_CHANGED_CONTENT',
      });
      await writeFile(profile, bytes, { mode: 0o600 });
      return bytes;
    },
  };
}

function privateFailure(error, excluded = []) {
  assert.equal(error.issue?.code, 'invalid_configuration');
  assert.equal(error.issue?.phase, 'readiness');
  assert.equal(error.issue?.delivery, 'not_dispatched');
  assert.equal(error.issue?.cleanup, 'not_required');
  assert.equal(error.issue?.recovery, 'reconnect');
  for (const value of excluded)
    assert.equal(
      JSON.stringify({ message: error.message, issue: error.issue }).includes(value),
      false,
    );
  return true;
}
function refused(result, excluded = []) {
  assert.equal(result.isError, true, text(result));
  assert.equal(result.structuredContent.error.code, 'invalid_configuration');
  assert.equal(result.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(result.structuredContent.error.cleanup, 'not_required');
  for (const value of excluded) assert.equal(JSON.stringify(result).includes(value), false);
}

test('first controller acquisition validates the private profile before evaluator or native dispatch', async (t) => {
  const f = await fixture(t),
    entered = deferred(),
    release = deferred();
  const c = await f.connect({
    validate: async () => {
      entered.resolve();
      await release.promise;
    },
  });
  const work = c.call(
    'var admittedBinding=42;await cua.listApps({emit:false});nodeRepl.write(admittedBinding);',
  );
  try {
    await entered.promise;
    assert.equal((await c.desktop.status()).ownedByConnection, true);
    assert.equal(c.nativeCalls(), 0);
    assert.equal(
      (await c.events()).some((row) => row.event === 'execution_start'),
      false,
    );
  } finally {
    release.resolve();
  }
  const result = await work;
  assert.equal(result.isError, undefined, text(result));
  assert.match(text(result), /42/);
  assert.deepEqual(c.order, ['validate', 'validated', 'native']);
  assert.equal(c.validations(), 1);
  assert.equal(c.nativeCalls(), 1);
  assert.equal((await c.desktop.status()).busy, true);
  const released = await c.client.callTool({ name: 'release_control', arguments: {} });
  assert.equal(released.structuredContent.cleanup, 'confirmed');
});

test('an admitted host controller finishes its pinned generation; a stale fresh acquisition refuses without evaluating', async (t) => {
  const f = await fixture(t),
    c = await f.connect({ hostControlled: true }),
    grant = c.authority.begin('original-generation', 60000);
  const first = await c.call('var pinnedValue=41;await cua.listApps({emit:false});', grant.lease);
  assert.equal(first.isError, undefined, text(first));
  await f.change();
  const continuation = await c.call(
    'nodeRepl.write(pinnedValue+1);await cua.listApps({emit:false});',
    grant.lease,
  );
  assert.equal(continuation.isError, undefined, text(continuation));
  assert.match(text(continuation), /42/);
  assert.equal(c.validations(), 1);
  assert.equal(c.nativeCalls(), 2);
  assert.equal((await c.authority.end(grant.lease, 'turn_end')).cleanup, 'confirmed');
  assert.equal((await c.desktop.status()).busy, false);
  const next = c.authority.begin('stale-next-generation', 60000),
    before = (await c.events()).filter((row) => row.event === 'execution_start').length;
  const denied = await c.call(
    'throw Error("SECRET_MUST_NOT_EVALUATE");await cua.listApps();',
    next.lease,
  );
  refused(denied, [
    f.root,
    f.profile,
    'SECRET_PROFILE_CONTENT',
    'SECRET_CHANGED_CONTENT',
    'SECRET_MUST_NOT_EVALUATE',
  ]);
  assert.equal(c.validations(), 2);
  assert.equal(c.nativeCalls(), 2);
  assert.equal((await c.desktop.status()).busy, false);
  assert.equal((await c.events()).filter((row) => row.event === 'execution_start').length, before);
  assert.equal((await c.authority.end(next.lease, 'turn_end')).cleanup, 'confirmed');
});

test('stale standalone clients release an unconsumed acquisition and cannot strand the new configuration owner', async (t) => {
  const f = await fixture(t),
    stale = await f.connect(),
    changed = await f.change(),
    fresh = await f.connect({ expected: hash(changed) });
  const denied = await stale.call('await cua.listApps({emit:false});');
  refused(denied, [f.profile, 'SECRET_CHANGED_CONTENT']);
  assert.equal(stale.nativeCalls(), 0);
  assert.equal((await stale.desktop.status()).busy, false);
  const admitted = await fresh.call(
    'await cua.listApps({emit:false});nodeRepl.write("fresh configuration admitted");',
  );
  assert.equal(admitted.isError, undefined, text(admitted));
  assert.equal(fresh.nativeCalls(), 1);
  await stale.client.close();
  await stale.closeRuntime();
  assert.equal((await fresh.desktop.status()).ownedByConnection, true);
  const status = await fresh.client.callTool({ name: 'get_status', arguments: {} });
  assert.equal(status.structuredContent.control.owned, true);
  await fresh.client.callTool({ name: 'release_control', arguments: {} });
  assert.equal((await fresh.desktop.status()).busy, false);
});

test('configuration failures preserve closed diagnostics without profile paths or contents', async (t) => {
  const f = await fixture(t),
    c = await f.connect();
  await f.change();
  const result = await c.call('nodeRepl.write("SECRET_EVALUATOR_TEXT");');
  refused(result, [f.root, 'SECRET_CHANGED_CONTENT', 'SECRET_EVALUATOR_TEXT']);
  const rows = await c.events(),
    encoded = JSON.stringify(rows);
  assert.ok(rows.some((row) => row.event === 'tool_end' && row.code === 'invalid_configuration'));
  for (const value of [
    f.root,
    f.profile,
    'SECRET_PROFILE_CONTENT',
    'SECRET_CHANGED_CONTENT',
    'SECRET_EVALUATOR_TEXT',
  ])
    assert.equal(encoded.includes(value), false);
  assert.equal(
    rows.some((row) => row.event === 'execution_start'),
    false,
  );
  assert.equal((await c.desktop.status()).busy, false);
});

test('the verifier accepts the exact bytes of an owned private regular profile', async (t) => {
  const f = await fixture(t);
  await verifyConfiguration(f.profile, hash(f.original));
});

for (const kind of ['symlink', 'public-file', 'missing', 'tampered', 'directory'])
  test(`the verifier refuses ${kind} with private no-dispatch metadata`, async (t) => {
    const f = await fixture(t);
    let path = f.profile;
    if (kind === 'symlink') {
      path = join(f.root, 'SECRET-profile-link');
      await symlink(f.profile, path);
    }
    if (kind === 'public-file') await chmod(f.profile, 0o644);
    if (kind === 'missing') path = join(f.root, 'SECRET-missing-profile');
    if (kind === 'tampered') await f.change();
    if (kind === 'directory') {
      path = join(f.root, 'SECRET-directory');
      await mkdir(path, { mode: 0o700 });
    }
    await assert.rejects(verifyConfiguration(path, hash(f.original)), (error) =>
      privateFailure(error, [f.root, path, 'SECRET_PROFILE_CONTENT', 'SECRET_CHANGED_CONTENT']),
    );
  });

test('invalid profile identity inputs and oversized files refuse without echoing their values', async (t) => {
  const f = await fixture(t),
    expected = hash(f.original);
  for (const [path, pin] of [
    ['SECRET-relative-profile', expected],
    [f.profile, 'SECRET-invalid-pin'],
  ])
    await assert.rejects(verifyConfiguration(path, pin), (error) =>
      privateFailure(error, [path, pin]),
    );
  const large = join(f.root, 'SECRET-large-profile');
  await writeFile(large, Buffer.alloc(16 * 1024 * 1024 + 1), { mode: 0o600 });
  await assert.rejects(verifyConfiguration(large, expected), (error) =>
    privateFailure(error, [large]),
  );
});
