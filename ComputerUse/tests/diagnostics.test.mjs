import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, readdir, rm, mkdir, writeFile, symlink, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { DiagnosticJournal, sanitizeDiagnosticEvent } from '../dist/diagnostics/journal.js';

test('native-only journal refuses archived browser events and strips browser-only metadata', () => {
  assert.equal(
    sanitizeDiagnosticEvent({ event: 'browser_dispatch', browserBackend: 'paired' }),
    undefined,
  );
  const result = sanitizeDiagnosticEvent({
    event: 'native_end',
    method: 'browser',
    tool: 'get_browser_state',
    browserBackend: 'openclaw-api',
    browserRelease: 'a'.repeat(64),
    browserOperation: 'tabs',
    browserAction: 'click',
    processRole: 'extension_worker',
    phase: 'browser_operation',
    route: 'dom',
  });
  assert.deepEqual(result, { event: 'native_end' });
});
const identity = { runtimeBuild: 'a'.repeat(64), configuredNativeBuild: 'b'.repeat(64) };
async function base(t) {
  const dir = await mkdtemp(join(tmpdir(), 'cua-diagnostics-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  return dir;
}
async function records(directory) {
  const result = [];
  for (const name of ['previous.jsonl', 'events.jsonl'])
    try {
      result.push(
        ...(await readFile(join(directory, name), 'utf8'))
          .trim()
          .split('\n')
          .filter(Boolean)
          .map(JSON.parse),
      );
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
  return result;
}
const event = {
  event: 'native_end',
  method: 'click',
  tool: 'click',
  outcome: 'unknown',
  reason: 'provider_error',
};

test('sanitizes every payload, owns correlation, flushes, closes once and refuses later appends', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, { ...identity, configuredNativeBuild: 'SECRET/path' });
  const hostile = {
    ...event,
    operationId: randomUUID(),
    generation: 3,
    execution: 2,
    pending: 1,
    elapsedMs: 4.5,
    late: true,
    moved: false,
    changedFields: ['title', 'SECRET', 'value', 'title'],
    route: 'accessibility',
    effect: 'unverifiable',
    actualDelivery: 'background',
    requestedDelivery: 'foreground',
    decision: 'identity_changed',
    code: 'SECRET',
    args: { text: 'SECRET' },
    error: 'SECRET',
    timestamp: 'SECRET',
    runId: 'SECRET',
    sequence: 'SECRET',
    runtimeBuild: 'SECRET',
    title: 'SECRET',
    url: 'SECRET',
  };
  Object.defineProperty(hostile, 'text', {
    get() {
      throw new Error('Accessor must not run');
    },
  });
  journal.record(hostile);
  journal.record({
    event: 'execution_end',
    method: 'SECRET',
    tool: 'SECRET',
    reason: 'SECRET',
    decision: 'SECRET',
    elapsedMs: Infinity,
    generation: -1,
    pending: 1.2,
    late: 'SECRET',
    changedFields: ['SECRET'],
    operationId: 'SECRET',
  });
  journal.record({ event: 'SECRET' });
  await journal.flush();
  const rows = await records(journal.directory);
  assert.equal(rows.length, 2);
  assert.ok(!JSON.stringify(rows).includes('SECRET'));
  assert.deepEqual(rows[0].changedFields, ['title', 'value']);
  assert.equal(rows[0].runId, journal.health().runId);
  assert.equal(rows[0].runtimeBuild, identity.runtimeBuild);
  assert.equal(rows[0].configuredNativeBuild, 'unavailable');
  assert.deepEqual(
    rows.map((row) => row.sequence),
    [1, 2],
  );
  assert.equal((await stat(journal.directory)).mode & 0o777, 0o700);
  assert.equal((await stat(join(journal.directory, 'events.jsonl'))).mode & 0o777, 0o600);
  assert.ok((await readdir(journal.directory)).includes('active.json'));
  await Promise.all([journal.close(), journal.close()]);
  assert.ok(!(await readdir(journal.directory)).includes('active.json'));
  journal.record(event);
  await journal.flush();
  assert.equal((await records(journal.directory)).length, 2);
  assert.equal(journal.health().dropped, 2);
});

test('opt-in live checkpoint authenticates the captured prefix without requiring process exit', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity);
  journal.record(event);
  journal.record({ ...event, outcome: 'completed' });
  assert.equal(await journal.checkpoint(), true);
  const inspect = () =>
    spawnSync(
      'python3',
      ['scripts/diagnostics.py', '--directory', dir, 'inspect', '--run', journal.health().runId],
      { encoding: 'utf8' },
    );
  let out = inspect();
  assert.equal(out.status, 0, out.stderr);
  let result = JSON.parse(out.stdout);
  assert.equal(result.incomplete, false);
  assert.equal(result.events, 2);
  assert.equal(result.captureHealthAtCheckpoint.written, 2);
  journal.record(event);
  await journal.flush();
  // Events appended after the barrier may not be used as capture evidence.
  out = inspect();
  assert.equal(out.status, 0, out.stderr);
  result = JSON.parse(out.stdout);
  assert.equal(result.incomplete, false);
  assert.equal(result.events, 2);
  const log = join(journal.directory, 'events.jsonl');
  const contents = await readFile(log, 'utf8');
  await writeFile(log, contents.replace('provider_error', 'provider_errxr'));
  out = inspect();
  assert.equal(out.status, 0, out.stderr);
  result = JSON.parse(out.stdout);
  assert.equal(result.incomplete, true);
  assert.ok(result.incompleteReasons.includes('checkpoint_invalid'));
  assert.equal(result.captureHealthAtCheckpoint, undefined);
  await journal.close();
});

test('checkpoint rejects symlink metadata and never certifies incomplete post-rotation runs', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity, { maxBytes: 800 });
  for (let n = 0; n < 12; n++) {
    journal.record(event);
    await journal.flush();
  }
  assert.equal(await journal.checkpoint(), false, 'older discarded events cannot be certified');
  const outside = join(dir, 'outside');
  await writeFile(outside, 'NOT DIAGNOSTIC DATA');
  await symlink(outside, join(journal.directory, 'checkpoint.json'));
  const inspect = spawnSync(
    'python3',
    ['scripts/diagnostics.py', '--directory', dir, 'inspect', '--run', journal.health().runId],
    { encoding: 'utf8' },
  );
  assert.equal(inspect.status, 0, inspect.stderr);
  assert.equal(JSON.parse(inspect.stdout).incomplete, true);
  assert.ok(!inspect.stdout.includes('NOT DIAGNOSTIC DATA'));
  await journal.close();
});

test('bounded synchronous bursts drop overflow without throwing or unbounded tasks', async (t) => {
  const journal = new DiagnosticJournal(await base(t), identity, { maxQueue: 2 });
  for (let i = 0; i < 20; i++) journal.record(event);
  assert.equal(journal.health().queued, 2);
  assert.equal(journal.health().dropped, 18);
  await journal.close();
  assert.equal(journal.health().written, 2);
  assert.equal(journal.health().queued, 0);
});

test('rotation keeps two independently bounded files and an increasing sequence', async (t) => {
  const journal = new DiagnosticJournal(await base(t), identity, { maxBytes: 800 });
  for (let i = 0; i < 12; i++) {
    journal.record(event);
    await journal.flush();
  }
  await journal.close();
  const rows = await records(journal.directory);
  assert.equal(journal.health().written, 12);
  assert.ok(rows.length < 12);
  assert.equal(rows.at(-1).sequence, 12);
  for (const file of ['events.jsonl', 'previous.jsonl'])
    assert.ok((await stat(join(journal.directory, file))).size <= 800);
  assert.deepEqual(
    rows.map((row) => row.sequence),
    rows.map((row) => row.sequence).sort((a, b) => a - b),
  );
});

test('oversized records are dropped instead of exceeding the configured file bound', async (t) => {
  const journal = new DiagnosticJournal(await base(t), identity, { maxBytes: 20 });
  journal.record(event);
  await journal.close();
  assert.equal(journal.health().written, 0);
  assert.equal(journal.health().dropped, 1);
});

test('concurrent pruning preserves active and unknown owners while pruning closed/dead runs', async (t) => {
  const dir = await base(t),
    a = new DiagnosticJournal(dir, identity, { keepClosed: 0 });
  a.record(event);
  await a.flush();
  const dead = join(dir, randomUUID());
  await mkdir(dead, { mode: 0o700 });
  await writeFile(
    join(dead, 'active.json'),
    JSON.stringify({ runId: dead.split('/').at(-1), pid: 2147483647 }),
  );
  const unknown = join(dir, randomUUID());
  await mkdir(unknown, { mode: 0o700 });
  await writeFile(join(unknown, 'active.json'), 'malformed');
  const unclassified = join(dir, randomUUID());
  await mkdir(unclassified, { mode: 0o700 });
  const closed = join(dir, randomUUID());
  await mkdir(closed, { mode: 0o700 });
  await writeFile(join(closed, 'closed.json'), JSON.stringify({ runId: closed.split('/').at(-1) }));
  const b = new DiagnosticJournal(dir, identity, { keepClosed: 0 }),
    c = new DiagnosticJournal(dir, identity, { keepClosed: 0 });
  await Promise.all([b.flush(), c.flush()]);
  assert.ok((await readdir(dir)).includes(a.health().runId));
  for (const path of [dead, closed]) await assert.rejects(stat(path), { code: 'ENOENT' });
  for (const path of [unknown, unclassified]) assert.ok((await stat(path)).isDirectory());
  a.record(event);
  await a.flush();
  assert.equal(a.health().written, 2);
  await Promise.all([a.close(), b.close(), c.close()]);
  for (const journal of [a, b, c])
    await assert.rejects(stat(journal.directory), { code: 'ENOENT' });
});

test('default retention keeps four closed runs and live PID leases are conservative', async (t) => {
  const dir = await base(t);
  for (let i = 0; i < 6; i++) {
    const journal = new DiagnosticJournal(dir, identity);
    await journal.close();
  }
  assert.equal((await readdir(dir)).length, 4);
  const live = join(dir, randomUUID());
  await mkdir(live, { mode: 0o700 });
  await writeFile(
    join(live, 'active.json'),
    JSON.stringify({ runId: live.split('/').at(-1), pid: process.pid }),
  );
  const journal = new DiagnosticJournal(dir, identity, { keepClosed: 0 });
  await journal.close();
  assert.deepEqual(await readdir(dir), [live.split('/').at(-1)]);
});

test('initial I/O failures stay in health, with no throwing flush/close', async (t) => {
  const dir = await base(t),
    blocked = join(dir, 'blocked');
  await writeFile(blocked, 'untouched');
  const journal = new DiagnosticJournal(blocked, identity);
  journal.record(event);
  await journal.flush();
  await journal.close();
  assert.equal(journal.health().writeErrors, 1);
  assert.equal(journal.health().dropped, 1);
  assert.equal(await readFile(blocked, 'utf8'), 'untouched');
});

test('rejects symlink base and rotation targets without changing the target', async (t) => {
  const dir = await base(t),
    target = join(dir, 'target');
  await mkdir(target, { mode: 0o700 });
  const linked = join(dir, 'linked');
  await symlink(target, linked);
  const bad = new DiagnosticJournal(linked, identity);
  bad.record(event);
  await bad.close();
  assert.equal(bad.health().writeErrors, 1);
  assert.deepEqual(await readdir(target), []);
  const journal = new DiagnosticJournal(dir, identity, { maxBytes: 800 });
  journal.record(event);
  await journal.flush();
  const secret = join(dir, 'secret');
  await writeFile(secret, 'untouched');
  await symlink(secret, join(journal.directory, 'previous.jsonl'));
  journal.record(event);
  journal.record(event);
  await journal.close();
  assert.equal(await readFile(secret, 'utf8'), 'untouched');
  assert.equal(journal.health().writeErrors, 1);
  assert.ok(journal.health().dropped > 0);
});

test('rejected run symlinks are retained and never followed by pruners', async (t) => {
  const dir = await base(t),
    outside = await base(t);
  await writeFile(join(outside, 'sentinel'), 'untouched');
  const run = join(dir, randomUUID());
  await symlink(outside, run);
  const journal = new DiagnosticJournal(dir, identity, { keepClosed: 0 });
  await journal.close();
  assert.equal(await readFile(join(outside, 'sentinel'), 'utf8'), 'untouched');
  assert.ok((await readdir(dir)).includes(run.split('/').at(-1)));
});

test('read-only CLI groups only failure signatures, retains run/late correlation and reports corrupt lines', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity);
  journal.record({ ...event, operationId: randomUUID(), late: true });
  journal.record({ ...event, late: false });
  journal.record({ event: 'recovery', method: 'click', decision: 'rebound' });
  journal.record({ event: 'recovery', method: 'click', decision: 'identity_changed' });
  await journal.close();
  const file = join(journal.directory, 'events.jsonl');
  await writeFile(file, (await readFile(file, 'utf8')) + '{broken\n');
  const summary = spawnSync('python3', ['scripts/diagnostics.py', '--directory', dir, 'summary'], {
    encoding: 'utf8',
  });
  assert.equal(summary.status, 0, summary.stderr);
  const result = JSON.parse(summary.stdout);
  assert.equal(result.runs[0].corruptLines, 1);
  assert.equal(result.failureGroups.length, 2);
  assert.equal(result.failureGroups[0].count, 2);
  assert.equal(result.failureGroups[0].late, 1);
  assert.equal(result.failureGroups[0].runs[journal.health().runId], 2);
  assert.ok(result.failureGroups.every((group) => group.fingerprint.decision !== 'rebound'));
  const inspect = spawnSync(
    'python3',
    [
      'scripts/diagnostics.py',
      '--directory',
      dir,
      'inspect',
      '--run',
      journal.health().runId,
      '--limit',
      '1',
    ],
    { encoding: 'utf8' },
  );
  assert.equal(inspect.status, 0, inspect.stderr);
  const inspected = JSON.parse(inspect.stdout);
  assert.equal(inspected.shown, 1);
  assert.equal(inspected.records[0].decision, 'identity_changed');
  assert.notEqual(
    spawnSync(
      'python3',
      ['scripts/diagnostics.py', '--directory', dir, 'inspect', '--run', '../escape'],
      { encoding: 'utf8' },
    ).status,
    0,
  );
});

test('CLI refuses symlink log files and strips hostile fields from otherwise valid rows', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity);
  journal.record(event);
  await journal.close();
  const file = join(journal.directory, 'events.jsonl'),
    row = JSON.parse((await readFile(file, 'utf8')).trim());
  await writeFile(
    file,
    JSON.stringify({
      ...row,
      sequence: 2,
      code: 'PRIVATE_CONTENT',
      error: 'PRIVATE_CONTENT',
      reason: 'PRIVATE_CONTENT',
      operationId: 'PRIVATE_CONTENT',
    }) + '\n',
  );
  const out = spawnSync(
    'python3',
    ['scripts/diagnostics.py', '--directory', dir, 'inspect', '--run', journal.health().runId],
    { encoding: 'utf8' },
  );
  assert.equal(out.status, 0, out.stderr);
  assert.ok(!out.stdout.includes('PRIVATE_CONTENT'));
  const secret = join(dir, 'secret');
  await writeFile(secret, 'PRIVATE_CONTENT');
  await symlink(secret, join(journal.directory, 'previous.jsonl'));
  const report = spawnSync('python3', ['scripts/diagnostics.py', '--directory', dir, 'summary'], {
    encoding: 'utf8',
  });
  assert.equal(report.status, 0, report.stderr);
  assert.ok(!report.stdout.includes('PRIVATE_CONTENT'));
  assert.equal(JSON.parse(report.stdout).runs[0].readErrors, 1);
});

test('queue health and bound include the write currently awaiting I/O; close persists capture health', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity, { maxQueue: 1 });
  await journal.flush();
  const original = journal.file.writeFile.bind(journal.file);
  let release, started;
  const blocked = new Promise((resolve) => {
    release = resolve;
  });
  const writing = new Promise((resolve) => {
    started = resolve;
  });
  journal.file.writeFile = async (line) => {
    started();
    await blocked;
    return original(line);
  };
  journal.record(event);
  await writing;
  assert.equal(journal.health().queued, 1);
  journal.record(event);
  assert.equal(journal.health().dropped, 1);
  assert.equal(journal.health().queued, 1);
  release();
  await journal.close();
  const marker = JSON.parse(await readFile(join(journal.directory, 'closed.json'), 'utf8'));
  assert.deepEqual(marker.captureHealth, journal.health());
  assert.equal(marker.captureHealth.written, 1);
  assert.equal(marker.captureHealth.queued, 0);
  const out = spawnSync('python3', ['scripts/diagnostics.py', '--directory', dir, 'summary'], {
    encoding: 'utf8',
  });
  assert.equal(out.status, 0, out.stderr);
  assert.equal(JSON.parse(out.stdout).runs[0].captureHealthAtClose.dropped, 1);
});

test('CLI correlates operation peer events, preserves evidence counts, and keeps independent execution failures', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity),
    operationId = randomUUID();
  const context = { operationId, execution: 1, generation: 2 };
  journal.record({ event: 'native_start', ...context, method: 'click' });
  journal.record({
    event: 'native_receipt',
    ...context,
    tool: 'click',
    outcome: 'unknown',
    late: true,
  });
  journal.record({ event: 'recovery', ...context, decision: 'incomplete_snapshot' });
  journal.record({
    event: 'native_end',
    ...context,
    method: 'click',
    outcome: 'unknown',
    reason: 'provider_error',
  });
  journal.record({
    event: 'execution_end',
    execution: 1,
    generation: 2,
    outcome: 'unknown',
    reason: 'provider_error',
  });
  journal.record({
    event: 'execution_end',
    execution: 2,
    generation: 2,
    outcome: 'failed',
    reason: 'startup_error',
  });
  // A native failure does not hide a separate lifecycle failure in that execution.
  journal.record({ event: 'revoke', execution: 1, generation: 2, reason: 'timeout' });
  await journal.close();
  const out = spawnSync('python3', ['scripts/diagnostics.py', '--directory', dir, 'summary'], {
    encoding: 'utf8',
  });
  assert.equal(out.status, 0, out.stderr);
  const report = JSON.parse(out.stdout);
  assert.equal(report.countUnit, 'correlated_incidents');
  assert.equal(report.failureGroups.length, 3);
  const operation = report.failureGroups.find(
    (group) => group.fingerprint.decision === 'incomplete_snapshot',
  );
  assert.equal(operation.count, 1);
  assert.equal(operation.failureEvents, 3);
  assert.equal(operation.fingerprint.method, 'click');
  assert.equal(operation.fingerprint.tool, 'click');
  assert.equal(operation.lateEvents, 1);
  assert.equal(operation.late, 1);
  assert.equal(report.runs[0].failureEvents, 6);
  assert.equal(report.runs[0].propagatedExecutionEndEvents, 1);
  assert.equal(
    report.failureGroups.find((group) => group.fingerprint.reason === 'startup_error').count,
    1,
  );
  assert.equal(
    report.failureGroups.find((group) => group.fingerprint.reason === 'timeout').count,
    1,
  );
});

test('CLI counts recurring correlated failures once per operation and separately across runs', async (t) => {
  const dir = await base(t);
  for (let run = 0; run < 2; run++) {
    const journal = new DiagnosticJournal(dir, identity);
    for (let execution = 1; execution <= 2; execution++) {
      const operationId = randomUUID();
      journal.record({ event: 'native_start', execution, operationId, method: 'click' });
      journal.record({ event: 'recovery', execution, operationId, decision: 'identity_changed' });
      journal.record({ ...event, execution, operationId });
      journal.record({ event: 'execution_end', execution, outcome: 'unknown' });
    }
    await journal.close();
  }
  const out = spawnSync('python3', ['scripts/diagnostics.py', '--directory', dir, 'summary'], {
    encoding: 'utf8',
  });
  assert.equal(out.status, 0, out.stderr);
  const report = JSON.parse(out.stdout);
  assert.equal(report.failureGroups.length, 1);
  assert.equal(report.failureGroups[0].count, 4);
  assert.equal(report.failureGroups[0].failureEvents, 8);
  assert.deepEqual(Object.values(report.failureGroups[0].runs), [2, 2]);
});

test('CLI refuses partial close health and never follows marker symlinks', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity);
  journal.record(event);
  await journal.close();
  const marker = join(journal.directory, 'closed.json');
  await writeFile(
    marker,
    JSON.stringify({
      runId: journal.health().runId,
      captureHealth: {
        written: 1,
        dropped: -1,
        queued: 0,
        writeErrors: 'PRIVATE',
        retentionErrors: Infinity,
        extra: 'PRIVATE',
      },
    }),
  );
  const inspect = () =>
    spawnSync(
      'python3',
      ['scripts/diagnostics.py', '--directory', dir, 'inspect', '--run', journal.health().runId],
      { encoding: 'utf8' },
    );
  let out = inspect();
  assert.equal(out.status, 0, out.stderr);
  assert.ok(!out.stdout.includes('PRIVATE'));
  // A partial marker is not evidence of a lossless journal. Its valid subset
  // may not silently stand in for omitted or malformed loss counters.
  assert.equal(JSON.parse(out.stdout).captureHealthAtClose, undefined);
  assert.ok(JSON.parse(out.stdout).incompleteReasons.includes('close_health_incomplete'));
  const outside = join(dir, 'outside');
  await writeFile(outside, 'PRIVATE');
  await rm(marker);
  await symlink(outside, marker);
  out = inspect();
  assert.equal(out.status, 0, out.stderr);
  assert.equal(JSON.parse(out.stdout).readErrors, 1);
  assert.ok(!out.stdout.includes('PRIVATE'));
});

test('host retirement reasons survive the metadata journal and read-only inspector without authority values', async (t) => {
  const dir = await base(t),
    journal = new DiagnosticJournal(dir, identity);
  for (const reason of ['host_stop', 'host_turn_end', 'host_expired', 'host_disconnect'])
    journal.record({ event: 'revoke', reason, lease: 'SECRET', turnId: 'SECRET' });
  await journal.close();
  const result = spawnSync(
    'python3',
    ['scripts/diagnostics.py', '--directory', dir, 'inspect', '--run', journal.health().runId],
    { encoding: 'utf8' },
  );
  assert.equal(result.status, 0, result.stderr);
  assert.doesNotMatch(result.stdout, /SECRET|lease|turnId/);
  assert.deepEqual(
    JSON.parse(result.stdout).records.map((x) => x.reason),
    ['host_stop', 'host_turn_end', 'host_expired', 'host_disconnect'],
  );
});
