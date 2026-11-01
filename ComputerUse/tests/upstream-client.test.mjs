import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { UpstreamClient, upstreamData } from '../dist/native/client.js';
import { NoDispatchError } from '../dist/native/contract.js';

const fixture = fileURLToPath(new URL('./upstream-fixture.mjs', import.meta.url));
async function setup(t, mode = 'normal', options = {}) {
  const root = await mkdtemp(join(tmpdir(), 'upstream-client-')),
    journal = join(root, 'events.jsonl');
  const client = new UpstreamClient({
    command: process.execPath,
    args: [fixture, mode, journal],
    requestTimeoutMs: 1000,
    cleanupTimeoutMs: 1000,
    ...options,
  });
  t.after(async () => {
    try {
      await client.close();
    } catch {
      if (client.pid)
        try {
          process.kill(client.pid, 'SIGTERM');
        } catch {}
    }
    await rm(root, { recursive: true, force: true });
  });
  const events = async () => {
    try {
      return (await readFile(journal, 'utf8'))
        .trim()
        .split('\n')
        .filter(Boolean)
        .map((line) => JSON.parse(line));
    } catch {
      return [];
    }
  };
  async function seen(predicate) {
    const end = Date.now() + 1500;
    while (Date.now() < end) {
      const rows = await events();
      if (predicate(rows)) return rows;
      await new Promise((resolve) => setTimeout(resolve, 5));
    }
    throw new Error('Fixture did not observe expected event');
  }
  return { client, events, seen };
}

test('reuses one MCP proxy and session; confirmed retirement advances generation without replay', async (t) => {
  const { client, events } = await setup(t);
  const a = upstreamData(await client.call('echo', { value: 1 })),
    b = upstreamData(await client.call('echo', { value: 2 }));
  assert.equal(a.session, b.session);
  const pid = client.pid,
    generation = client.generation;
  await client.revoke();
  assert.equal(client.generation, generation + 1);
  const c = upstreamData(await client.call('echo', { value: 3 }));
  assert.notEqual(c.session, a.session);
  assert.equal(client.pid, pid);
  const rows = await events();
  assert.equal(rows.filter((row) => row.event === 'started').length, 1);
  assert.deepEqual(
    rows.filter((row) => row.event === 'request' && row.tool === 'echo').map((row) => row.session),
    [a.session, a.session, c.session],
  );
});

test('caller cannot override transport session or invoke session lifecycle through action lane', async (t) => {
  const { client, events } = await setup(t);
  for (const [tool, args] of [
    ['echo', { session: 'foreign' }],
    ['echo', { _transport_session_id: 'foreign' }],
    ['end_session', {}],
    ['start_session', {}],
  ])
    await assert.rejects(client.call(tool, args), NoDispatchError);
  assert.equal(client.pid, null);
  assert.deepEqual(await events(), []);
});

test('an already aborted call never starts a proxy', async (t) => {
  const { client } = await setup(t);
  const controller = new AbortController();
  controller.abort();
  await assert.rejects(client.call('echo', {}, controller.signal), NoDispatchError);
  assert.equal(client.pid, null);
});

test('concurrent upstream can receive termination before late reply; cleanup still waits for final receipt', async (t) => {
  const { client, events, seen } = await setup(t);
  const controller = new AbortController();
  const pending = client.call('slow', {}, controller.signal);
  const outcome = assert.rejects(pending, (error) => error.issue?.delivery === 'unknown');
  await seen((rows) => rows.some((row) => row.event === 'request' && row.tool === 'slow'));
  const old = client.session;
  controller.abort();
  await outcome;
  await client.revoke();
  const rows = await events(),
    requestEnd = rows.findIndex((row) => row.event === 'request' && row.tool === 'end_session'),
    actionReply = rows.findIndex((row) => row.event === 'action_reply');
  assert.ok(requestEnd >= 0 && requestEnd < actionReply);
  assert.equal(rows[actionReply].ending, true);
  assert.equal(rows.filter((row) => row.event === 'request' && row.tool === 'slow').length, 1);
  assert.ok(
    rows.filter((row) => row.event === 'request' && row.tool === 'end_session').length >= 2,
  );
  assert.notEqual(client.session, old);
  assert.equal(upstreamData(await client.call('echo')).tool, 'echo');
});

test('serial Cua proxy completes admitted work before end; Stop remains pending and future dispatch is fenced', async (t) => {
  const { client, events, seen } = await setup(t, 'serial');
  const controller = new AbortController();
  const pending = client.call('slow', {}, controller.signal),
    outcome = assert.rejects(pending, (error) => error.issue?.delivery === 'unknown');
  await seen((rows) => rows.some((row) => row.event === 'request' && row.tool === 'slow'));
  controller.abort();
  let acknowledged = false;
  const retired = client.revoke().then(() => {
    acknowledged = true;
  });
  await seen((rows) => rows.some((row) => row.event === 'received' && row.tool === 'end_session'));
  assert.equal(acknowledged, false);
  await assert.rejects(client.call('echo'), NoDispatchError);
  await outcome;
  await retired;
  assert.equal(acknowledged, true);
  const rows = await events(),
    end = rows.findIndex((row) => row.event === 'request' && row.tool === 'end_session'),
    reply = rows.findIndex((row) => row.event === 'action_reply');
  assert.ok(reply >= 0 && reply < end);
  assert.equal(rows[reply].ending, false, 'admitted effect was not preempted');
  assert.equal(rows.filter((row) => row.event === 'request' && row.tool === 'slow').length, 1);
  assert.equal(upstreamData(await client.call('echo')).tool, 'echo');
});

test('cleanup-hook failure blocks admission and retry uses exact old session', async (t) => {
  const { client, events } = await setup(t, 'cleanup-partial');
  await client.call('echo');
  const old = client.session;
  await assert.rejects(client.revoke(), (error) => error.issue?.cleanup === 'unconfirmed');
  await assert.rejects(client.call('echo'), NoDispatchError);
  assert.equal(client.session, old);
  await client.revoke();
  assert.notEqual(client.session, old);
  const ends = (await events()).filter(
    (row) => row.event === 'request' && row.tool === 'end_session',
  );
  assert.deepEqual(
    ends.map((row) => row.session),
    [old, old],
  );
});

test('cleanup deadline retains pending request and session for exact retry', async (t) => {
  const { client, events, seen } = await setup(t, 'late', { cleanupTimeoutMs: 30 });
  const pending = client.call('slow');
  const outcome = assert.rejects(pending, (error) => error.issue?.delivery === 'unknown');
  await seen((rows) => rows.some((row) => row.event === 'request' && row.tool === 'slow'));
  const old = client.session;
  await assert.rejects(client.revoke(), (error) => error.issue?.cleanup === 'unconfirmed');
  await assert.rejects(client.call('echo'), NoDispatchError);
  assert.equal(client.session, old);
  await outcome;
  await client.revoke();
  assert.notEqual(client.session, old);
  assert.equal(
    (await events()).filter((row) => row.event === 'request' && row.tool === 'slow').length,
    1,
  );
});

test('transport crash fences reuse and never reconnects or claims cleanup', async (t) => {
  const { client, events } = await setup(t);
  await client.call('echo');
  const old = client.session;
  await assert.rejects(client.call('crash'), (error) => error.issue?.delivery === 'unknown');
  await assert.rejects(client.revoke(), (error) => error.issue?.cleanup === 'unconfirmed');
  await assert.rejects(client.call('echo'), NoDispatchError);
  assert.equal(client.session, old);
  assert.equal((await events()).filter((row) => row.event === 'started').length, 1);
});

test('tool-level error remains visible and is not mistaken for transport failure', async (t) => {
  const { client } = await setup(t);
  const result = await client.call('error');
  assert.equal(result.isError, true);
  assert.equal(upstreamData(result).code, 'invalid_target');
  assert.equal(upstreamData(await client.call('echo')).tool, 'echo');
});

test('rejects wrong server before any session or action dispatch', async (t) => {
  const { client, events } = await setup(t, 'wrong-server');
  await assert.rejects(client.call('echo'), /not CuaDriver/);
  await assert.rejects(client.call('echo'), NoDispatchError);
  await client.revoke();
  await assert.rejects(client.call('echo'), NoDispatchError);
  assert.equal((await events()).filter((row) => row.event === 'request').length, 0);
});

test('tool availability comes from the connected catalog and is cached across sessions', async (t) => {
  const { client, events } = await setup(t, 'selection');
  assert.equal(client.hasTool('select_text'), false);
  await client.call('echo');
  assert.equal(client.hasTool('select_text'), true);
  await client.revoke();
  await client.call('echo');
  assert.equal(client.hasTool('select_text'), true);
  assert.equal((await events()).filter((e) => e.event === 'catalog').length, 1);
});

test('discovery follows catalog pages without granting authority to a missing tool', async (t) => {
  const { client, events } = await setup(t, 'catalog-paged');
  await client.call('echo');
  assert.equal(client.hasTool('select_text'), true);
  assert.equal(client.hasTool('absent'), false);
  assert.deepEqual(
    (await events()).filter((e) => e.event === 'catalog').map((e) => e.cursor),
    [undefined, 'second'],
  );
});
test('a looping catalog refuses before starting a session or action', async (t) => {
  const { client, events } = await setup(t, 'catalog-cycle');
  await assert.rejects(client.call('echo'), NoDispatchError);
  assert.equal((await events()).filter((e) => e.event === 'request').length, 0);
  await client.revoke();
});
test('retirement during discovery never starts a native session or action', async (t) => {
  const { client, events, seen } = await setup(t, 'catalog-slow');
  const controller = new AbortController();
  const pending = client.call('echo', {}, controller.signal),
    outcome = assert.rejects(pending, NoDispatchError);
  await seen((rows) => rows.some((e) => e.event === 'catalog'));
  controller.abort();
  await outcome;
  await client.revoke();
  assert.equal((await events()).filter((e) => e.event === 'request').length, 0);
});
