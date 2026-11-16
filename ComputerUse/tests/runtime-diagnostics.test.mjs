import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, access } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Runtime } from './fixture-runtime.mjs';
import { DiagnosticJournal } from '../dist/diagnostics/journal.js';
async function fixture(t, provider) {
  const dir = await mkdtemp(join(tmpdir(), 'runtime-journal-'));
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
    read: async () =>
      JSON.parse(
        '[' +
          (await readFile(join(journal.directory, 'events.jsonl'), 'utf8'))
            .trim()
            .split('\n')
            .join(',') +
          ']',
      ),
  };
}
test('runtime correlates recovery and native receipts without evaluated content or raw errors', async (t) => {
  const f = await fixture(t, {
    async call(method, args, context) {
      context.recordDiagnostic({
        event: 'recovery',
        decision: 'identity_changed',
        changedFields: ['help'],
        text: 'PRIVATE_DIAGNOSTIC',
      });
      context.recordNativeCall({
        tool: 'click',
        effect: 'refused',
        requestedDelivery: 'background',
        actualDelivery: 'unknown',
        text: 'PRIVATE_RECEIPT',
      });
      throw new Error('PRIVATE_ERROR');
    },
  });
  const result = await f.runtime.execute(
    'await cua.getApp("PRIVATE_TARGET").then(app=>app.click(2));',
  );
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'unknown');
  assert.ok(result.structuredContent.diagnostics.runId);
  await f.journal.flush();
  const rows = await f.read();
  assert.ok(!JSON.stringify(rows).includes('PRIVATE'));
  const start = rows.find((r) => r.event === 'native_start' && r.method === 'click'),
    recovery = rows.find((r) => r.event === 'recovery'),
    receipt = rows.find((r) => r.event === 'native_receipt'),
    end = rows.find((r) => r.event === 'native_end' && r.method === 'click');
  for (const row of [recovery, receipt, end]) {
    assert.equal(row.operationId, start.operationId);
    assert.equal(row.execution, start.execution);
    assert.equal(row.generation, start.generation);
  }
  assert.equal(recovery.decision, 'identity_changed');
  assert.equal(end.reason, 'provider_error');
});
test('retirement preserves late receipts and closes the journal after pending native cleanup', async (t) => {
  let entered, release;
  const admitted = new Promise((r) => (entered = r)),
    pending = new Promise((r) => (release = r));
  const f = await fixture(t, {
    async call(method, args, context) {
      entered();
      await pending;
      context.recordNativeCall({
        tool: 'type_text',
        effect: 'partial',
        actualDelivery: 'background',
      });
    },
    async revoke() {
      await pending;
    },
    async close() {
      await pending;
    },
  });
  const execution = f.runtime.execute(
    'await cua.getApp("fixture").then(app=>app.typeText("PRIVATE_INPUT"));',
  );
  await admitted;
  await f.runtime.reset();
  const result = await execution;
  assert.equal(result.structuredContent.outcome, 'unknown');
  assert.equal(result.structuredContent.nativePending, 1);
  const closing = f.runtime.close();
  await f.journal.flush();
  await assert.rejects(access(join(f.journal.directory, 'closed.json')), { code: 'ENOENT' });
  release();
  await closing;
  const rows = await f.read();
  const start = rows.find((r) => r.event === 'native_start' && r.method === 'type_text'),
    late = rows.find((r) => r.event === 'native_receipt');
  assert.equal(late.operationId, start.operationId);
  assert.equal(late.late, true);
  assert.equal(late.effect, 'partial');
  assert.ok(late.sequence > rows.find((r) => r.event === 'execution_end').sequence);
  assert.equal(rows.at(-1).reason, 'cleanup_confirmed');
  assert.ok(!JSON.stringify(rows).includes('PRIVATE'));
  const closed = JSON.parse(await readFile(join(f.journal.directory, 'closed.json'), 'utf8'));
  assert.equal(closed.captureHealth.queued, 0);
  assert.equal(closed.captureHealth.dropped, 0);
});

test('observation receipts identify returned images without logging their state or bytes', async (t) => {
  const f = await fixture(t, {
    async call(method, args) {
      assert.equal(method, 'get_app_state');
      return {
        state: { tree_markdown: 'PRIVATE_OBSERVATION' },
        ...(args.include_screenshot ? { screenshotBytes: [137, 80, 78, 71, 13, 10, 26, 10] } : {}),
      };
    },
  });
  const result = await f.runtime.execute(
    'var app=await cua.getApp("fixture");await app.getAXState({emit:false});await app.getScreenshot({emit:false})',
  );
  assert.equal(result.isError, undefined);
  await f.journal.flush();
  const rows = await f.read();
  assert.deepEqual(
    rows
      .filter((r) => r.event === 'native_end' && r.method === 'get_app_state')
      .map((r) => r.imageReturned),
    [false, true],
  );
  assert.equal(JSON.stringify(rows).includes('PRIVATE_OBSERVATION'), false);
  assert.equal(JSON.stringify(rows).includes('screenshotBytes'), false);
});
