/**
 * P5.0: deterministic source-contract corpus for the real REPL transformer and
 * its supervised evaluator. No installed driver, GUI, or desktop input.
 *
 * Each source case uses a fresh VM realm. The subprocess test uses a mock
 * provider and asserts native delivery independently of JS tool status.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { wrapAsync } from '../dist/runtime/repl.js';
import { Runtime } from '../dist/runtime/runtime.js';

const evaluate = async (context, code) => {
  const compiled = new vm.Script(wrapAsync(code), { filename: 'p5-repl-contract' });
  return compiled.runInContext(context, { timeout: 1_000 });
};

test('P5 corpus: real transform handles expressions, persistence and nested scope', async (t) => {
  const corpus = [
    ['literal expression', '4 + 5', 9],
    ['top-level await expression', 'await Promise.resolve(13)', 13],
    ['parenthesized object literal', '({ value: 17 }).value', 17],
    ['statement and last expression', 'let count = 6; count * 3', 18],
    ['persistent const binding', 'const answer = 7; answer + 4', 11],
    ['object destructuring', 'const { a, b: renamed } = {a: 5, b: 8}; a + renamed', 13],
    ['array destructuring', 'let [first, second] = [2, 9]; first + second', 11],
    ['persistent function declaration', 'function twice(x) { return x * 2 }; twice(9)', 18],
    [
      'persistent class declaration',
      'class Value { read() { return 14 } }; new Value().read()',
      14,
    ],
    ['block local is not persisted', '{ let hidden = 4 }; typeof hidden', 'undefined'],
  ];

  for (const [name, source, expected] of corpus) {
    await t.test(name, async () => {
      const context = vm.createContext({});
      assert.equal(await evaluate(context, source), expected);
      // Generated source is re-parsed by V8, and the same program is repeatable.
      assert.equal(await evaluate(vm.createContext({}), source), expected);
    });
  }
});

test('P5 corpus: redeclaration and ordinary throws preserve initialized bindings', async () => {
  const context = vm.createContext({});
  assert.equal(await evaluate(context, 'let retained = 10; retained'), 10);
  assert.equal(await evaluate(context, 'const retained = 12; retained'), 12);
  await assert.rejects(evaluate(context, 'let saved = 25; throw new Error("expected")'), {
    message: 'expected',
  });
  assert.equal(await evaluate(context, 'retained + saved'), 37);
});

test('P5 corpus: invalid or reserved declarations fail before any evaluation', () => {
  assert.throws(() => wrapAsync('const ='), SyntaxError);
  assert.throws(() => wrapAsync('let globalThis = 7'), SyntaxError);
});

test('P5 supervisor: parse failure has no native side effect and next cell recovers', async (t) => {
  let nativeCalls = 0;
  const runtime = new Runtime({
    async call() {
      nativeCalls++;
      return [];
    },
  });
  t.after(() => runtime.close());

  const failed = await runtime.execute('const =');
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.outcome, 'failed');
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(nativeCalls, 0);

  const recovered = await runtime.execute('nodeRepl.write(42)');
  assert.equal(recovered.isError, undefined);
  assert.deepEqual(recovered.content, [{ type: 'text', text: '42' }]);
  assert.equal(nativeCalls, 0);
});

test('P5 supervisor: a read-only observation does not imply delivered desktop input', async (t) => {
  const methods = [];
  const runtime = new Runtime({
    async call(method) {
      methods.push(method);
      return method === 'list_apps' ? [{ id: 'synthetic' }] : undefined;
    },
  });
  t.after(() => runtime.close());

  const failed = await runtime.execute(
    'await cua.listApps({emit:false}); throw new Error("deliberate test failure")',
  );
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.outcome, 'failed');
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.deepEqual(methods, ['list_apps']); // no implicit replay
});

test('P5 supervisor: later JS failure preserves a recorded native input receipt', async (t) => {
  const methods = [];
  const runtime = new Runtime({
    async call(method, _args, context) {
      methods.push(method);
      if (method === 'type_text') {
        // Test doubles must model the native receipt contract: returning from
        // provider.call alone does not attest that input was dispatched.
        context.recordNativeCall({
          tool: 'type_text',
          outcome: 'completed',
          requestedDelivery: 'background',
        });
      }
    },
  });
  t.after(() => runtime.close());

  const failed = await runtime.execute(
    'await cua.computer.type_text({app:"handle:fixture",text:"synthetic"}); throw new Error("deliberate failure")',
  );
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.outcome, 'failed');
  assert.equal(failed.structuredContent.error.delivery, 'dispatched');
  assert.equal(failed.structuredContent.nativeCalls.length, 1);
  assert.deepEqual(methods, ['type_text']); // one synthetic input, no replay
});
