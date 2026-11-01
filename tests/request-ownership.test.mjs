import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm, mkdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { createServer } from '../dist/server.js';
import { DesktopLease } from '../dist/lifecycle/desktop-lease.js';
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((a, b) => {
    resolve = a;
    reject = b;
  });
  return { promise, resolve, reject };
};
async function until(predicate) {
  for (let i = 0; i < 400; i++) {
    if (await predicate()) return;
    await new Promise((r) => setTimeout(r, 5));
  }
  throw Error('Fixture condition timeout');
}
const text = (result) =>
  result.content
    .filter((x) => x.type === 'text')
    .map((x) => x.text)
    .join('\n');
async function fixture(t, provider = {}, options = {}) {
  const root = await mkdtemp(join(tmpdir(), 'request-ownership-')),
    lease = options.desktopLease ?? new DesktopLease(join(root, 'lease'));
  const f = createServer(
    {
      async call() {
        return [];
      },
      async revoke() {},
      ...provider,
    },
    undefined,
    { desktopLease: lease, ...options },
  );
  const client = new Client({ name: 'request-ownership-test', version: '1' }),
    [ct, st] = InMemoryTransport.createLinkedPair();
  await f.server.connect(st);
  await client.connect(ct);
  const grant = f.authority?.begin('fixture', 60000);
  const fields = grant ? { lease: grant.lease } : {};
  const cell = (code, signal) =>
    client.callTool(
      { name: 'js', arguments: { ...fields, code } },
      undefined,
      signal ? { signal } : undefined,
    );
  const reset = () => client.callTool({ name: 'js_reset', arguments: fields });
  const status = async () =>
    (await client.callTool({ name: 'get_status', arguments: {} })).structuredContent;
  t.after(async () => {
    await client.close();
    await f.closeRuntime();
    await rm(root, { recursive: true, force: true });
  });
  return { ...f, client, lease, root, grant, cell, reset, status };
}
test('same-client refusal preserves an evaluating request and its desktop lock', async (t) => {
  const f = await fixture(t, {}, { hostControlled: true });
  const first = f.cell('await new Promise(()=>{});nodeRepl.write("FORBIDDEN_LATE")');
  await until(async () => (await f.status()).request.phase === 'evaluating');
  const second = await f.cell('nodeRepl.write("SECOND")');
  assert.equal(second.structuredContent.error.code, 'competing_client');
  assert.equal(second.structuredContent.error.blocker.kind, 'executing_request');
  assert.equal((await f.lease.status()).busy, true);
  assert.equal((await f.status()).request.phase, 'evaluating');
  assert.equal((await f.authority.end(f.grant.lease, 'stop')).cleanup, 'confirmed');
  assert.equal((await first).isError, true);
  assert.equal((await f.lease.status()).busy, false);
  const grant = f.authority.begin('fresh', 60000),
    result = await f.client.callTool({
      name: 'js',
      arguments: { lease: grant.lease, code: 'nodeRepl.write("FRESH")' },
    });
  assert.equal(text(result), 'FRESH');
});
test('refused overlap cannot overwrite admission tracked by Stop', async (t) => {
  const entered = deferred(),
    inspect = deferred();
  let calls = 0;
  const f = await fixture(
    t,
    {
      async call() {
        calls++;
        return [];
      },
    },
    {
      hostControlled: true,
      validateConfiguration: async () => {
        entered.resolve();
        return inspect.promise;
      },
    },
  );
  const first = f.cell('await cua.listApps()');
  await entered.promise;
  assert.equal(
    (await f.cell('nodeRepl.write("SECOND")')).structuredContent.error.code,
    'competing_client',
  );
  let acknowledged = false;
  const stop = f.authority.end(f.grant.lease, 'stop').then((r) => {
    acknowledged = true;
    return r;
  });
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(acknowledged, false);
  assert.equal((await f.lease.status()).busy, true);
  inspect.resolve('valid');
  await first;
  assert.equal((await stop).cleanup, 'confirmed');
  assert.equal(calls, 0);
  assert.equal((await f.lease.status()).busy, false);
});
test('reset joins pending admission and refuses a new cell until that admission drains', async (t) => {
  const entered = deferred(),
    inspect = deferred();
  let checks = 0,
    calls = 0;
  const f = await fixture(
    t,
    {
      async call() {
        calls++;
        return [];
      },
    },
    {
      validateConfiguration: async () => {
        if (++checks === 1) {
          entered.resolve();
          return inspect.promise;
        }
        return 'valid';
      },
    },
  );
  const first = f.cell('await cua.listApps()');
  await entered.promise;
  let resetDone = false;
  const reset = f.reset().then((r) => {
    resetDone = true;
    return r;
  });
  await until(async () => (await f.status()).request.phase === 'retiring');
  assert.equal(
    (await f.cell('nodeRepl.write("SECOND")')).structuredContent.error.code,
    'competing_client',
  );
  assert.equal(resetDone, false);
  assert.equal((await f.lease.status()).busy, true);
  inspect.resolve('valid');
  await first;
  assert.notEqual((await reset).isError, true);
  assert.equal(calls, 0);
  assert.equal((await f.lease.status()).busy, false);
  assert.equal(text(await f.cell('nodeRepl.write("FRESH")')), 'FRESH');
});
test('MCP cancellation during admission cannot evaluate code or release ownership early', async (t) => {
  const entered = deferred(),
    inspect = deferred();
  let checks = 0,
    calls = 0;
  const f = await fixture(
    t,
    {
      async call() {
        calls++;
        return [];
      },
    },
    {
      validateConfiguration: async () => {
        if (++checks === 1) {
          entered.resolve();
          return inspect.promise;
        }
        return 'valid';
      },
    },
  );
  const controller = new AbortController(),
    first = f.cell('await cua.listApps()', controller.signal).catch(() => undefined);
  await entered.promise;
  controller.abort();
  await first;
  assert.equal((await f.lease.status()).busy, true);
  assert.equal(
    (await f.cell('nodeRepl.write("SECOND")')).structuredContent.error.code,
    'competing_client',
  );
  inspect.resolve('valid');
  await until(async () => (await f.status()).request.phase === 'idle');
  assert.equal(calls, 0);
  assert.equal((await f.lease.status()).busy, false);
  assert.equal(text(await f.cell('nodeRepl.write("FRESH")')), 'FRESH');
});
test('failed native cleanup retains exact desktop owner until explicit host retry confirms retirement', async (t) => {
  const entered = deferred(),
    reply = deferred();
  let fail = true;
  const f = await fixture(
    t,
    {
      async call() {
        entered.resolve();
        return reply.promise;
      },
      async revoke() {
        if (fail) throw Error('fixture cleanup failure');
      },
    },
    { hostControlled: true },
  );
  const first = f.cell('await cua.listApps({emit:false})');
  await entered.promise;
  const stop = f.authority.end(f.grant.lease, 'stop');
  reply.resolve([]);
  assert.equal((await first).isError, true);
  assert.equal((await stop).cleanup, 'unconfirmed');
  assert.equal((await f.lease.status()).busy, true);
  assert.equal((await f.status()).request.phase, 'cleanup_failed');
  fail = false;
  assert.equal((await f.authority.end(f.grant.lease, 'stop')).cleanup, 'confirmed');
  assert.equal((await f.lease.status()).busy, false);
  assert.equal((await f.status()).request.phase, 'idle');
});
test('disconnect during admission drains the exact request and never evaluates it', async (t) => {
  const entered = deferred(),
    inspect = deferred();
  let calls = 0;
  const f = await fixture(
    t,
    {
      async call() {
        calls++;
        return [];
      },
    },
    {
      validateConfiguration: async () => {
        entered.resolve();
        return inspect.promise;
      },
    },
  );
  const first = f.cell('await cua.listApps()').catch(() => undefined);
  await entered.promise;
  let closed = false;
  const close = f.closeRuntime().then(() => {
    closed = true;
  });
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(closed, false);
  assert.equal((await f.lease.status()).busy, true);
  inspect.resolve('valid');
  await close;
  await first;
  assert.equal(calls, 0);
  assert.equal((await f.lease.status()).busy, false);
});
test('host Stop joining reset clears module authority and waits for pending native cleanup', async (t) => {
  const entered = deferred(),
    reply = deferred();
  const f = await fixture(
    t,
    {
      async call() {
        entered.resolve();
        return reply.promise;
      },
    },
    { hostControlled: true },
  );
  const modules = join(f.root, 'node_modules');
  await mkdir(join(modules, 'owned-module'), { recursive: true });
  await writeFile(
    join(modules, 'owned-module/package.json'),
    JSON.stringify({ name: 'owned-module', type: 'module', exports: './index.js' }),
  );
  await writeFile(join(modules, 'owned-module/index.js'), 'export const value=42;');
  assert.notEqual(
    (
      await f.client.callTool({
        name: 'js_add_node_module_dir',
        arguments: { lease: f.grant.lease, path: modules },
      })
    ).isError,
    true,
  );
  assert.equal(
    text(await f.cell('const mod=await import("owned-module");nodeRepl.write(mod.value)')),
    '42',
  );
  const first = f.cell('await cua.listApps({emit:false})');
  await entered.promise;
  const reset = f.reset(),
    stop = f.authority.end(f.grant.lease, 'stop');
  reply.resolve([]);
  await first;
  await reset;
  assert.equal((await stop).cleanup, 'confirmed');
  const next = f.authority.begin('next', 60000),
    result = await f.client.callTool({
      name: 'js',
      arguments: { lease: next.lease, code: 'await import("owned-module")' },
    });
  assert.equal(result.isError, true);
});
test('ordinary reset preserves registered module roots while clearing evaluated bindings', async (t) => {
  const f = await fixture(t);
  const modules = join(f.root, 'node_modules');
  await mkdir(join(modules, 'reset-module'), { recursive: true });
  await writeFile(
    join(modules, 'reset-module/package.json'),
    JSON.stringify({ name: 'reset-module', type: 'module', exports: './index.js' }),
  );
  await writeFile(join(modules, 'reset-module/index.js'), 'export const value=42;');
  await f.client.callTool({ name: 'js_add_node_module_dir', arguments: { path: modules } });
  await f.cell('let prior=1');
  await f.reset();
  assert.equal(
    text(
      await f.cell(
        'nodeRepl.write(typeof prior);const m=await import("reset-module");nodeRepl.write(m.value)',
      ),
    ),
    'undefined\n42',
  );
});
