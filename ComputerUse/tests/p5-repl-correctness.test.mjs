/** P5.2: minimized, deterministic examples of real parser/REPL failures. */
import assert from 'node:assert/strict';
import { test } from 'node:test';
import vm from 'node:vm';
import { wrapAsync } from '../dist/runtime/repl.js';
import { Runtime } from '../dist/runtime/runtime.js';

const evaluate = async (context, source) =>
  new vm.Script(wrapAsync(source), { filename: 'p5-repl-correctness' }).runInContext(context, {
    timeout: 1_000,
  });

test('P5.2: strict directive survives hoisted function declarations', async () => {
  const context = vm.createContext({});
  assert.equal(
    await evaluate(
      context,
      '"use strict"; function receiver() { return this }; receiver() === undefined',
    ),
    true,
  );
  assert.equal(await evaluate(context, 'typeof receiver'), 'function');
});

test('P5.2: hoisted functions cannot silently disable strict-mode assignment errors', async () => {
  const context = vm.createContext({});
  await assert.rejects(evaluate(context, '"use strict"; function helper(){}; forgottenName = 8'), {
    name: 'ReferenceError',
  });
  assert.equal(await evaluate(context, 'typeof forgottenName'), 'undefined');
});

test('P5.2: preserve all leading directive prologues with ASI, comments and hoisting', async () => {
  const context = vm.createContext({});
  assert.equal(
    await evaluate(
      context,
      '// leading comment\n"use harmless"\n"use strict"\nfunction receiver(){return this}\nreceiver() === undefined',
    ),
    true,
  );
});

test('P5.2: a later string is not promoted into a directive', async () => {
  const context = vm.createContext({});
  assert.equal(
    await evaluate(
      context,
      '0; "use strict"; function receiver(){return this}; receiver()===globalThis',
    ),
    true,
  );
});

test('P5.2: hoisting still supports an earlier call before the declaration', async () => {
  assert.equal(
    await evaluate(
      vm.createContext({}),
      'let value = readValue(); function readValue(){return 19}; value',
    ),
    19,
  );
});

test('P5.2: standalone named declarations persist across REPL cells', async () => {
  const cases = [
    ['function compute() { return 13 }', 'compute()', 13],
    ['async function computeAsync() { return 17 }', 'await computeAsync()', 17],
    ['function* generate() { yield 19 }', 'generate().next().value', 19],
    ['class Standalone { read() { return 23 } }', 'new Standalone().read()', 23],
    ['// comment before declaration\nfunction afterComment(){return 29}', 'afterComment()', 29],
  ];
  for (const [declaration, nextCell, expected] of cases) {
    const context = vm.createContext({});
    await evaluate(context, declaration);
    assert.equal(await evaluate(context, nextCell), expected, declaration);
  }
});

test('P5.2: anonymous expressions remain values, not persistent declarations', async () => {
  const context = vm.createContext({});
  const fn = await evaluate(context, 'function () { return 31 }');
  assert.equal(fn(), 31);
  assert.equal(await evaluate(context, 'typeof fn'), 'undefined');
  const type = await evaluate(context, 'class { read() { return 37 } }');
  assert.equal(new type().read(), 37);
});

test('P5.2: top-level let-array destructuring is a declaration, not let[index] assignment', async () => {
  const context = vm.createContext({});
  await evaluate(context, 'let [first, second] = [41, 43]');
  assert.equal(await evaluate(context, 'first + second'), 84);
  await evaluate(context, 'let [single] = await Promise.resolve([47])');
  assert.equal(await evaluate(context, 'single'), 47);
  // Explicit member expressions must continue to work if `let` happens to be a
  // user-defined identifier in a deliberately non-strict expression.
  // Parentheses disambiguate this explicit member assignment from a lexical
  // destructuring declaration; the unparenthesized version is invalid syntax.
  assert.equal(await evaluate(context, 'let = [0]; (let[0] = 11)'), 11);
  assert.equal(await evaluate(context, 'let[0]'), 11);
});

test('P5.2: persistent binding names cannot replace evaluator APIs or mutate its prototype', async () => {
  const reserved = [
    'let __proto__ = {injected: 1}',
    'const undefined = 7',
    'let NaN = 7',
    'let Infinity = 7',
    'let cua = null',
    'function nodeRepl() {}',
    'class console {}',
    'let [cua] = [null]',
    'const {value: __proto__} = {value: {injected:1}}',
  ];
  for (const source of reserved) {
    assert.throws(() => wrapAsync(source), { name: 'SyntaxError' }, source);
  }

  const context = vm.createContext({});
  await assert.rejects(evaluate(context, 'let safe = 1; const __proto__ = {injected: 9}'), {
    name: 'SyntaxError',
  });
  assert.equal(await evaluate(context, 'typeof safe'), 'undefined');
  assert.equal(await evaluate(context, 'Object.getPrototypeOf(globalThis).injected'), undefined);
});

test('P5.2: local names inside nested functions remain normal JavaScript', async () => {
  assert.equal(
    await evaluate(
      vm.createContext({}),
      'function local() { const cua = 23; return cua }; local()',
    ),
    23,
  );
});

test('P5.2: rejecting a reserved binding leaves the original native facade usable', async (t) => {
  const methods = [];
  const runtime = new Runtime({
    async call(method) {
      methods.push(method);
      return [];
    },
  });
  t.after(() => runtime.close());

  const refusal = await runtime.execute('let cua = {listApps() {throw Error("injected")}}');
  assert.equal(refusal.isError, true);
  assert.equal(refusal.structuredContent.error.delivery, 'not_dispatched');
  // Valid JavaScript rejected specifically because its persistent binding
  // would replace a protected REPL capability: transformation-layer refusal.
  assert.equal(refusal.structuredContent.failureOrigin.kind, 'repl_transform');
  assert.equal(methods.length, 0);

  const observed = await runtime.execute('await cua.listApps({emit:false});nodeRepl.write(33)');
  assert.equal(observed.isError, undefined);
  assert.deepEqual(methods, ['list_apps']);
  assert.equal(observed.content[0]?.text, '33');
});

test('P5.2: invalid outer parentheses never silently repair executable statements', () => {
  for (const source of ['(const value = 41)', '(let value = 42)', '(while(false){})']) {
    assert.throws(() => new vm.Script(wrapAsync(source)), { name: 'SyntaxError' }, source);
  }
  // A valid parenthesized expression still retains its expression result.
  const valid = '(function namedExpression(){ return 43 })';
  assert.doesNotThrow(() => new vm.Script(wrapAsync(valid)));
});

test('P5.2: malformed parenthesized code must not dispatch a native action', async (t) => {
  let calls = 0;
  const runtime = new Runtime({
    async call() {
      calls++;
    },
  });
  t.after(() => runtime.close());
  const result = await runtime.execute(
    '(await cua.computer.type_text({app:"handle:fixture",text:"SYNTHETIC"});)',
  );
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(calls, 0);
});

test('P5.2: deterministic matrix of whitespace, comments, directives and persistence', async () => {
  const leading = ['', '\n  ', '// leading comment\n', '/* before */\n'];
  const terminators = [';\n', '\n', '; /* after directive */\n', ';\n\n'];
  let cases = 0;
  for (const [prefixIndex, prefix] of leading.entries()) {
    for (const [suffixIndex, terminator] of terminators.entries()) {
      const index = prefixIndex * terminators.length + suffixIndex;
      const context = vm.createContext({});
      const method = `strictMethod${index}`;
      const source = `${prefix}"use strict"${terminator}function ${method}(){return this}\n`;
      await evaluate(context, source);
      assert.equal(await evaluate(context, `${method}() === undefined`), true, source);

      const destructured = `let [left${index}, right${index}] = [${index}, ${index + 2}]`;
      await evaluate(context, destructured);
      assert.equal(
        await evaluate(context, `left${index} + right${index}`),
        2 * index + 2,
        destructured,
      );

      const declaration = `class Persistent${index} { read(){ return ${index} } }`;
      await evaluate(context, declaration);
      assert.equal(await evaluate(context, `new Persistent${index}().read()`), index, declaration);
      cases += 3;
    }
  }
  assert.equal(cases, 48);
});
