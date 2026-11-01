import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createServer } from '../dist/server.js';
import { DesktopLease } from '../dist/lifecycle/desktop-lease.js';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
test('competing MCP clients refuse until Stop drains pending input; closing an idle competitor cannot release ownership', async (t) => {
  const root = await mkdtemp(join(tmpdir(), 'desktop-mcp-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  let delivered, reply;
  const seen = new Promise((r) => (delivered = r)),
    pending = new Promise((r) => (reply = r));
  async function connect(provider) {
    const f = createServer(provider, undefined, {
      desktopLease: new DesktopLease(join(root, 'lease')),
      hostControlled: true,
    });
    const c = new Client({ name: 'desktop-test', version: '1' }),
      [ct, st] = InMemoryTransport.createLinkedPair();
    await f.server.connect(st);
    await c.connect(ct);
    return { ...f, c };
  }
  const a = await connect({
    async revoke() {},
    async call() {
      delivered();
      return pending;
    },
  });
  const b = await connect({
    async revoke() {},
    async call() {
      throw Error('competing input reached provider');
    },
  });
  const ga = a.authority.begin('a', 60000),
    gb = b.authority.begin('b', 60000);
  const running = a.c.callTool({
    name: 'js',
    arguments: { lease: ga.lease, code: 'await cua.listApps({emit:false})' },
  });
  await seen;
  const busy = await b.c.callTool({
    name: 'js',
    arguments: { lease: gb.lease, code: 'await cua.listApps()' },
  });
  assert.equal(busy.isError, true);
  assert.match(busy.content[0].text, /busy/);
  let stopped = false;
  const stop = a.authority.end(ga.lease).then((x) => {
    stopped = true;
    return x;
  });
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(stopped, false);
  await b.c.close();
  await b.closeRuntime();
  assert.equal((await new DesktopLease(join(root, 'lease')).status()).busy, true);
  reply([]);
  assert.equal((await stop).cleanup, 'confirmed');
  assert.equal((await running).isError, true);
  assert.equal((await new DesktopLease(join(root, 'lease')).status()).busy, false);
  await a.c.close();
  await a.closeRuntime();
});
