import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Runtime } from '../dist/runtime/runtime.js';
import { DiagnosticJournal, sanitizeDiagnosticEvent } from '../dist/diagnostics/journal.js';
import { normalizeFailureOrigin } from '../dist/shared/failure-origin.js';

const makeRuntime = async (t, provider = { async call() {} }) => {
  const dir = await mkdtemp(join(tmpdir(), 'p5-failure-origin-'));
  const journal = new DiagnosticJournal(dir, {
    runtimeBuild: 'a'.repeat(64),
    configuredNativeBuild: 'b'.repeat(64),
  });
  const runtime = new Runtime(provider, journal);
  t.after(async () => {
    await runtime.close();
    await rm(dir, { recursive: true, force: true });
  });
  return {
    runtime,
    journal,
    read: async () => {
      await journal.flush();
      return (await readFile(join(journal.directory, 'events.jsonl'), 'utf8'))
        .trim()
        .split('\n')
        .map((line) => JSON.parse(line));
    },
  };
};

test('syntax failure is classified without dispatch, leakage or changed MCP error contract', async (t) => {
  let dispatches = 0;
  const { runtime, read } = await makeRuntime(t, {
    async call() {
      dispatches++;
    },
  });
  const failed = await runtime.execute('const = "PRIVATE_SOURCE"');
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.error.code, 'execution_failed');
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'source_syntax',
    stage: 'transform',
  });
  assert.equal(dispatches, 0);
  const rows = await read();
  assert.deepEqual(rows.find((row) => row.event === 'execution_end').failureOrigin, {
    kind: 'source_syntax',
    stage: 'transform',
  });
  assert.equal(JSON.stringify(rows).includes('PRIVATE_SOURCE'), false);
});

test('rejected JavaScript cell is classified while retaining persistent bindings', async (t) => {
  const { runtime, read } = await makeRuntime(t);
  const failed = await runtime.execute('let retained=23;throw new Error("PRIVATE_EXCEPTION")');
  assert.equal(failed.isError, true);
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'js_rejection',
    stage: 'settle',
  });
  const next = await runtime.execute('nodeRepl.write(retained)');
  assert.equal(next.isError, undefined);
  assert.equal(next.content[0]?.text, '23');
  assert.equal(JSON.stringify(await read()).includes('PRIVATE_EXCEPTION'), false);
});

test('native refusal retains its original ControlIssue and is not relabeled as a parser error', async (t) => {
  const { NoDispatchError } = await import('../dist/native/contract.js');
  const { runtime, read } = await makeRuntime(t, {
    async call() {
      throw new NoDispatchError('PRIVATE_NATIVE_FAILURE');
    },
  });
  const failed = await runtime.execute('await cua.listApps({emit:false})');
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'native_refusal',
    stage: 'native',
  });
  assert.equal(JSON.stringify(await read()).includes('PRIVATE_NATIVE_FAILURE'), false);
});

test('facade option validation is classified before a native call', async (t) => {
  let calls = 0;
  const { runtime, read } = await makeRuntime(t, {
    async call() {
      calls++;
    },
  });
  const failed = await runtime.execute('await cua.listApps({emit:"PRIVATE_BAD_OPTION"})');
  assert.equal(failed.isError, true);
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'facade_validation',
    stage: 'facade',
  });
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(calls, 0);
  assert.equal(JSON.stringify(await read()).includes('PRIVATE_BAD_OPTION'), false);
});

test('native argument validation remains an explicit no-dispatch refusal', async (t) => {
  let calls = 0;
  const { runtime } = await makeRuntime(t, {
    async call() {
      calls++;
    },
  });
  const failed = await runtime.execute(
    'await cua.computer.click({app:"fixture",element_index:-1})',
  );
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'native_refusal',
    stage: 'native',
  });
  assert.equal(calls, 0);
});

test('an uncertain native failure stays unknown and is never automatically replayed', async (t) => {
  let calls = 0;
  const { runtime, read } = await makeRuntime(t, {
    async call() {
      calls++;
      throw new Error('PRIVATE_PROVIDER_ERROR');
    },
  });
  const failed = await runtime.execute('await cua.listApps({emit:false})');
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.outcome, 'unknown');
  assert.equal(failed.structuredContent.error.delivery, 'unknown');
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'native_uncertain',
    stage: 'native',
  });
  assert.equal(calls, 1);
  assert.equal(JSON.stringify(await read()).includes('PRIVATE_PROVIDER_ERROR'), false);
});

test('caught native refusal followed by a different JS failure does not invent its cause', async (t) => {
  const { NoDispatchError } = await import('../dist/native/contract.js');
  const { runtime } = await makeRuntime(t, {
    async call() {
      throw new NoDispatchError('synthetic refusal');
    },
  });
  const failed = await runtime.execute(
    'try { await cua.listApps({emit:false}) } catch {} throw new Error("new JS failure")',
  );
  assert.equal(failed.isError, true);
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'js_rejection',
    stage: 'settle',
  });
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
});

test('supervisor timeout receives a deadline category and can start a clean kernel', async (t) => {
  const { runtime, read } = await makeRuntime(t);
  const failed = await runtime.execute('while(true){}', 250);
  assert.equal(failed.isError, true);
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'deadline',
    stage: 'worker',
  });
  assert.equal(JSON.stringify(await read()).includes('while(true)'), false);
  const recovered = await runtime.execute('nodeRepl.write(typeof retained)');
  assert.equal(recovered.isError, undefined);
});

test('failure-origin sanitization accepts only own allowlisted enum values', () => {
  assert.deepEqual(normalizeFailureOrigin({ kind: 'js_rejection', stage: 'settle' }), {
    kind: 'js_rejection',
    stage: 'settle',
  });
  assert.equal(normalizeFailureOrigin({ kind: 'PRIVATE_DATA', stage: 'settle' }), undefined);
  assert.equal(normalizeFailureOrigin({ kind: 'js_rejection', stage: 'PRIVATE_DATA' }), undefined);
  assert.equal(
    normalizeFailureOrigin(Object.create({ kind: 'js_rejection', stage: 'settle' })),
    undefined,
  );
  const trap = Object.defineProperties(
    {},
    {
      kind: {
        get() {
          throw new Error('PRIVATE_GETTER');
        },
      },
      stage: { value: 'settle' },
    },
  );
  assert.equal(normalizeFailureOrigin(trap), undefined);
  const row = sanitizeDiagnosticEvent({
    event: 'execution_end',
    failureOrigin: { kind: 'js_rejection', stage: 'settle' },
    code: 'PRIVATE_DATA',
    source: 'PRIVATE_DATA',
    error: 'PRIVATE_DATA',
  });
  assert.deepEqual(row.failureOrigin, { kind: 'js_rejection', stage: 'settle' });
  assert.equal(JSON.stringify(row).includes('PRIVATE_DATA'), false);
});
