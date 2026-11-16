import test from 'node:test';
import assert from 'node:assert/strict';
import { Runtime } from './fixture-runtime.mjs';
import { toolSchemas } from '../dist/native/contract.js';
import { imageOutput } from '../dist/runtime/image-output.js';

function fixture(t, provider = { async call() {} }) {
  const runtime = new Runtime(provider);
  t.after(() => runtime.close());
  return runtime;
}
const text = (result) =>
  result.content
    .filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n');

test('P5 limits: schema and runtime reject excessive execution deadlines and code', async (t) => {
  assert.equal(toolSchemas.js.safeParse({ code: '1', timeout_ms: 90001 }).success, false);
  assert.equal(toolSchemas.js.safeParse({ code: '1', timeout_ms: 90000 }).success, true);
  assert.equal(toolSchemas.js.safeParse({ code: 'x'.repeat(262145) }).success, false);
  assert.equal(toolSchemas.js.safeParse({ code: 'π'.repeat(140000) }).success, false);
  const runtime = fixture(t);
  await assert.rejects(runtime.execute('1', 90001), /timeout|limit/i);
  await assert.rejects(runtime.execute('x'.repeat(262145)), /code|limit/i);
  assert.equal((await runtime.execute('nodeRepl.write("alive")')).isError, undefined);
});

test('P5 limits: large text output resets cell without publishing oversized data', async (t) => {
  const runtime = fixture(t);
  const result = await runtime.execute('nodeRepl.write("x".repeat(262144))', 1000);
  assert.equal(result.isError, true);
  assert.match(text(result), /output|limit/i);
  assert.ok(result.content.every((item) => item.type !== 'text' || item.text.length < 262144));
  const next = await runtime.execute('nodeRepl.write("recovered")');
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'recovered');
});

test('P5 limits: repeated output cannot exhaust aggregate result budget', async (t) => {
  const runtime = fixture(t);
  const result = await runtime.execute(
    'for(let i=0;i<100;i++)nodeRepl.write("x".repeat(32768))',
    1000,
  );
  assert.equal(result.isError, true);
  assert.ok(
    result.content
      .filter((item) => item.type === 'text')
      .reduce((n, item) => n + item.text.length, 0) <
      2 * 1024 * 1024,
  );
});

test('P5 limits: image decoder rejects oversized byte buffers and data URLs before decoding', () => {
  const oversized = new Uint8Array(2 * 1024 * 1024 + 1);
  oversized.set([137, 80, 78, 71, 13, 10, 26, 10]);
  assert.throws(() => imageOutput(oversized), /image|limit|size/i);
  assert.throws(
    () => imageOutput('data:image/png;base64,' + 'A'.repeat(3 * 1024 * 1024)),
    /image|limit|size/i,
  );
});

test('P5 limits: an oversized native response cannot be transported into the worker', async (t) => {
  const runtime = fixture(t, {
    async call() {
      return { text: 'x'.repeat(13 * 1024 * 1024) };
    },
  });
  const result = await runtime.execute('await cua.listApps({emit:false})', 1500);
  assert.equal(result.isError, true);
  assert.match(text(result), /response|limit|size/i);
});

test('P5 limits: worker launches with a bounded V8 heap', async (t) => {
  const runtime = fixture(t);
  assert.equal((await runtime.execute('1')).isError, undefined);
  assert.ok(runtime.worker.spawnargs.some((arg) => arg === '--max-old-space-size=256'));
});

test('P5 limits: oversized native request never reaches the provider', async (t) => {
  const calls = [];
  const runtime = fixture(t, {
    async call(method) {
      calls.push(method);
    },
  });
  const result = await runtime.execute(
    'await cua.getApp("fixture").then(app=>app.typeText("x".repeat(2*1024*1024)))',
    1000,
  );
  assert.equal(result.isError, true);
  assert.match(text(result), /IPC|output|limit/i);
  assert.deepEqual(calls, []);
  const next = await runtime.execute('nodeRepl.write("alive")');
  assert.equal(next.isError, undefined);
});

test('P5 limits: oversized image is rejected before its byte array crosses IPC', async (t) => {
  const runtime = fixture(t);
  const result = await runtime.execute(
    'await nodeRepl.emitImage(new Uint8Array(2*1024*1024+1))',
    1500,
  );
  assert.equal(result.isError, true);
  assert.match(text(result), /IPC|output|limit/i);
  assert.equal(
    result.content.some((item) => item.type === 'image'),
    false,
  );
});

test('P5 limits: repeated valid images cannot exceed the aggregate image budget', async (t) => {
  const runtime = fixture(t);
  const result = await runtime.execute(
    'let b=new Uint8Array(1536*1024);b.set([137,80,78,71,13,10,26,10]);for(let i=0;i<3;i++)await nodeRepl.emitImage(b)',
    5000,
  );
  assert.equal(result.isError, true);
  assert.match(text(result), /image output exceeds aggregate limit/i);
  assert.ok(result.content.filter((item) => item.type === 'image').length <= 2);
  assert.equal((await runtime.execute('nodeRepl.write("recovered")')).isError, undefined);
});

test('P5 limits: output overflow retains an earlier confirmed native dispatch', async (t) => {
  const calls = [];
  const runtime = fixture(t, {
    async call(method, _args, context) {
      calls.push(method);
      context.recordNativeCall({
        tool: method,
        outcome: 'completed',
        requestedDelivery: 'background',
      });
    },
  });
  const result = await runtime.execute(
    'await cua.getApp("fixture").then(app=>app.typeText("test"));nodeRepl.write("x".repeat(200000))',
    1000,
  );
  assert.deepEqual(calls, ['type_text']);
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.error.delivery, 'dispatched');
});

test('P5 limits: memory watchdog notification retires the active worker', async (t) => {
  const runtime = fixture(t);
  const executing = runtime.execute('await new Promise(()=>{})', 5000);
  while (!runtime.active || !runtime.worker) await new Promise((r) => setTimeout(r, 5));
  await runtime.onMessage(runtime.worker, { kind: 'memory_limit', execution: runtime.active.id });
  const result = await executing;
  assert.equal(result.isError, true);
  assert.match(text(result), /memory limit/i);
  const next = await runtime.execute('nodeRepl.write("recovered")');
  assert.equal(next.isError, undefined);
});

test('P5 limits: final serialized result cannot exceed the Swift IPC budget', async (t) => {
  const runtime = fixture(t);
  const running = runtime.execute('await new Promise(()=>{})', 3000);
  while (!runtime.active) await new Promise((resolve) => setTimeout(resolve, 5));
  // Model an already-accepted output burst plus a large final error.
  runtime.active.content.push({ type: 'text', text: 'x'.repeat(9 * 1024 * 1024) });
  runtime.finish(undefined, false);
  const result = await running;
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'failed');
  assert.equal(result.structuredContent.error.delivery, 'not_dispatched');
  assert.match(text(result), /result exceeds output limit/i);
  assert.ok(JSON.stringify(result).length < 1024 * 1024);
  assert.equal((await runtime.execute('nodeRepl.write("recovered")')).isError, undefined);
});

test('P5 limits: accumulated native results stay bounded without erasing earlier delivery', async (t) => {
  let count = 0;
  const runtime = fixture(t, {
    async call(method, args, context) {
      assert.equal(method, 'type_text');
      count++;
      const result = {
        effect: 'unverifiable',
        route: 'accessibility',
        summary: 'private'.repeat(200000),
      };
      context.recordNativeCall({
        tool: method,
        outcome: 'completed',
        requestedDelivery: 'background',
        result,
      });
      return result;
    },
  });
  const result = await runtime.execute(
    'var app=await cua.getApp("fixture");for(let i=0;i<8;i++)await app.typeText("x")',
  );
  assert.equal(count, 8);
  assert.equal(result.isError, true);
  assert.match(text(result), /output limit/);
  assert.equal(result.structuredContent.error.delivery, 'dispatched');
  assert.equal(result.structuredContent.nativeCalls.length, 0);
  assert.equal(result.structuredContent.nativeCallsOmitted, 8);
  assert.equal(text(await runtime.execute('nodeRepl.write(typeof app)')), 'undefined');
});
