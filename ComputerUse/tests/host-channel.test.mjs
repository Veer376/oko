import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createInterface } from 'node:readline';
import { mkdtemp, rm } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { LATEST_PROTOCOL_VERSION } from '@modelcontextprotocol/sdk/types.js';
import { hostDescriptor, writeHostFrame } from '../dist/lifecycle/host-channel.js';
const pause = (ms) => new Promise((r) => setTimeout(r, ms));
const wait = async (predicate) => {
  for (let n = 0; n < 400; n++) {
    if (predicate()) return;
    await pause(5);
  }
  throw Error('Process fixture condition timed out');
};
test('accepted host frame under socket backpressure is not mistaken for a lost channel', () => {
  const frames = [];
  const fakeSocket = {
    destroyed: false,
    writableLength: 0,
    write(frame) {
      frames.push(frame);
      return false;
    },
  };
  assert.equal(writeHostFrame(fakeSocket, { id: 1, result: { cleanup: 'confirmed' } }), 'written');
  assert.equal(frames.length, 1, 'false return still means the frame was accepted');
  fakeSocket.writableLength = 256 * 1024;
  assert.equal(writeHostFrame(fakeSocket, { id: 2 }), 'overflow');
  assert.equal(frames.length, 1, 'bounded queue refuses excessive buffered output');
  fakeSocket.destroyed = true;
  assert.equal(writeHostFrame(fakeSocket, { id: 3 }), 'closed');
});
function peer(stream) {
  let sequence = 0;
  const pending = new Map(),
    events = [];
  createInterface({ input: stream }).on('line', (line) => {
    const message = JSON.parse(line);
    if (pending.has(message.id)) {
      const done = pending.get(message.id);
      pending.delete(message.id);
      done(message);
    } else events.push(message);
  });
  return {
    events,
    send(method, params = {}, id = ++sequence) {
      return new Promise((resolve) => {
        pending.set(id, resolve);
        stream.write(JSON.stringify({ id, method, ...params }) + '\n');
      });
    },
    notify(message) {
      stream.write(JSON.stringify(message) + '\n');
    },
  };
}
async function fixture(t) {
  const home = await mkdtemp(join(tmpdir(), 'companion-host-test-'));
  const child = spawn(process.execPath, [new URL('../dist/server.js', import.meta.url).pathname], {
    env: {
      PATH: process.env.PATH,
      HOME: process.env.HOME,
      TMPDIR: process.env.TMPDIR,
      COMPANION_CUA_HOME: home,
      COMPANION_CUA_NATIVE_PROVIDER: 'upstream',
      COMPANION_CUA_UPSTREAM_EXECUTABLE: process.execPath,
      COMPANION_CUA_HOST_FD: '3',
    },
    stdio: ['pipe', 'pipe', 'pipe', 'pipe'],
  });
  let stderr = '';
  child.stderr.on('data', (c) => {
    stderr += c;
  });
  t.after(async () => {
    if (child.exitCode === null) {
      child.kill('SIGTERM');
      await wait(() => child.exitCode !== null || child.signalCode !== null).catch(() =>
        child.kill('SIGKILL'),
      );
    }
    child.stdin.destroy();
    child.stdio[3].destroy();
    await rm(home, { recursive: true, force: true });
  });
  const host = peer(child.stdio[3]);
  let sequence = 0;
  const pending = new Map();
  createInterface({ input: child.stdout }).on('line', (line) => {
    const message = JSON.parse(line);
    const done = pending.get(message.id);
    if (done) {
      pending.delete(message.id);
      done(message);
    }
  });
  const mcp = (method, params = {}) =>
    new Promise((resolve) => {
      const id = ++sequence;
      pending.set(id, resolve);
      child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
    });
  await wait(() => host.events.some((x) => x.event === 'ready'));
  assert.deepEqual(host.events[0], { event: 'ready', protocol: 1 });
  const initialized = await mcp('initialize', {
    protocolVersion: LATEST_PROTOCOL_VERSION,
    capabilities: {},
    clientInfo: { name: 'trusted-host-fixture', version: '1' },
  });
  assert.ok(initialized.result);
  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' }) + '\n');
  return {
    host,
    child,
    mcp,
    stderr: () => stderr,
    cell: (lease, code) => mcp('tools/call', { name: 'js', arguments: { lease, code } }),
  };
}
const text = (r) =>
  r.result.content
    .filter((x) => x.type === 'text')
    .map((x) => x.text)
    .join('\n');
test('descriptor opt-in rejects stdin/stdout/stderr, malformed and absent descriptors', () => {
  assert.equal(hostDescriptor(undefined), undefined);
  for (const value of ['', '0', '1', '2', '03', 'abc', '3x', '1025', '999'])
    assert.throws(() => hostDescriptor(value), /host|Host|descriptor/);
});
test(
  'real inherited host pipe controls the stdio MCP, with idempotent grants and stale-turn refusal',
  { timeout: 10000 },
  async (t) => {
    const f = await fixture(t),
      grant = await f.host.send('begin', { turnId: 'one', ttlMs: 60000 }, 1);
    const replay = await f.host.send('begin', { turnId: 'one', ttlMs: 60000 }, 1);
    assert.deepEqual(replay, grant);
    const lease = grant.result.lease;
    const result = await f.cell(
      lease,
      'let saved=42;nodeRepl.write(saved);nodeRepl.write(typeof process);',
    );
    assert.equal(text(result), '42\nundefined');
    assert.equal(
      (
        await f.mcp('tools/call', {
          name: 'js',
          arguments: { code: 'nodeRepl.write("unauthorized")' },
        })
      ).result.isError,
      true,
    );
    assert.equal(
      (await f.host.send('end', { lease, reason: 'stop' }, 2)).result.cleanup,
      'confirmed',
    );
    const next = (await f.host.send('begin', { turnId: 'two', ttlMs: 60000 }, 3)).result;
    assert.equal((await f.cell(lease, 'nodeRepl.write("stale")')).result.isError, true);
    assert.equal(text(await f.cell(next.lease, 'nodeRepl.write(typeof saved)')), 'undefined');
    assert.equal(
      (await f.host.send('end', { lease, reason: 'stop' }, 4)).error,
      'Host control request refused',
    );
    assert.equal(
      text(await f.cell(next.lease, 'nodeRepl.write("still authorized")')),
      'still authorized',
    );
    f.child.stdio[3].end();
    await wait(() => f.child.exitCode !== null);
    assert.equal(f.child.exitCode, 0, f.stderr());
    assert.doesNotMatch(f.stderr(), new RegExp(lease));
  },
);
test(
  'host expiry terminates pending evaluator work and permits only a fresh grant',
  { timeout: 10000 },
  async (t) => {
    const f = await fixture(t),
      grant = (await f.host.send('begin', { turnId: 'short', ttlMs: 300 })).result;
    const pending = f.cell(
      grant.lease,
      'await new Promise(resolve=>setTimeout(resolve,5000));nodeRepl.write("must not publish");',
    );
    const result = await pending;
    assert.equal(result.result.isError, true);
    assert.doesNotMatch(text(result), /must not publish/);
    let status;
    for (let n = 0; n < 100; n++) {
      status = (await f.host.send('status')).result;
      if (status.phase === 'idle') break;
      await pause(5);
    }
    assert.equal(status.phase, 'idle');
    const next = (await f.host.send('begin', { turnId: 'fresh', ttlMs: 60000 })).result;
    assert.equal(text(await f.cell(next.lease, 'nodeRepl.write("fresh")')), 'fresh');
  },
);
test(
  'host loss retires an active evaluator and its process, including an idle retained binding',
  { timeout: 10000 },
  async (t) => {
    const f = await fixture(t),
      grant = (await f.host.send('begin', { turnId: 'one', ttlMs: 60000 })).result;
    await f.cell(grant.lease, 'let bound=1;');
    const rows = (await promisify(execFile)('/bin/ps', ['-axo', 'pid=,ppid='])).stdout
      .trim()
      .split('\n')
      .map((s) => s.trim().split(/\s+/).map(Number));
    const owned = rows.filter(([, ppid]) => ppid === f.child.pid).map(([pid]) => pid);
    assert.ok(owned.length >= 1);
    f.child.stdio[3].destroy();
    await wait(() => f.child.exitCode !== null);
    assert.equal(f.child.exitCode, 0, f.stderr());
    await wait(() =>
      owned.every((pid) => {
        try {
          process.kill(pid, 0);
          return false;
        } catch {
          return true;
        }
      }),
    );
  },
);
test(
  'conflicting control request IDs fail closed without minting a second grant',
  { timeout: 10000 },
  async (t) => {
    const f = await fixture(t);
    await f.host.send('begin', { turnId: 'one', ttlMs: 60000 }, 1);
    f.child.stdio[3].write(
      JSON.stringify({ id: 1, method: 'begin', turnId: 'conflict', ttlMs: 60000 }) + '\n',
    );
    await wait(() => f.child.exitCode !== null);
    assert.equal(f.child.exitCode, 1, f.stderr());
  },
);
test('evicted receipt IDs never replay host operations', { timeout: 10000 }, async (t) => {
  const f = await fixture(t),
    grant = await f.host.send('begin', { turnId: 'one', ttlMs: 60000 }, 1);
  for (let id = 2; id < 260; id++) await f.host.send('status', {}, id);
  assert.match(
    (await f.host.send('begin', { turnId: 'one', ttlMs: 60000 }, 1)).error,
    /not replayed/,
  );
  assert.equal((await f.host.send('status', {}, 260)).result.epoch, 1);
  assert.equal(text(await f.cell(grant.result.lease, 'nodeRepl.write(42)')), '42');
});
test(
  'oversized partial host frames fail closed and retire the process',
  { timeout: 10000 },
  async (t) => {
    const f = await fixture(t);
    await f.host.send('begin', { turnId: 'one', ttlMs: 60000 });
    f.child.stdio[3].write('x'.repeat(9000));
    await wait(() => f.child.exitCode !== null);
    assert.equal(f.child.exitCode, 1, f.stderr());
  },
);
test(
  'MCP stdin EOF retires the evaluator and closes the owned host pipe without waiting for host EOF',
  { timeout: 10000 },
  async (t) => {
    const f = await fixture(t),
      grant = (await f.host.send('begin', { turnId: 'one', ttlMs: 60000 })).result;
    await f.cell(grant.lease, 'let retained=42;');
    const rows = (await promisify(execFile)('/bin/ps', ['-axo', 'pid=,ppid='])).stdout
      .trim()
      .split('\n')
      .map((s) => s.trim().split(/\s+/).map(Number));
    const owned = rows.filter(([, ppid]) => ppid === f.child.pid).map(([pid]) => pid);
    assert.ok(owned.length >= 1);
    // Deliberately leave our host endpoint open. The server must close its endpoint.
    f.child.stdin.end();
    await wait(() => f.child.exitCode !== null);
    assert.equal(f.child.exitCode, 0, f.stderr());
    await wait(() =>
      owned.every((pid) => {
        try {
          process.kill(pid, 0);
          return false;
        } catch {
          return true;
        }
      }),
    );
  },
);
