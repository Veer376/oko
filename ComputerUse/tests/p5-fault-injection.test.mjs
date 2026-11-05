import test from 'node:test';
import assert from 'node:assert/strict';
import { Runtime } from '../dist/runtime/runtime.js';
import { NoDispatchError } from '../dist/native/contract.js';
import { controlFailure } from '../dist/shared/control-error.js';

// No randomness from the environment: a failing seed and scenario index
// reproduce the same operation order in any run or on CI.
function seededShuffle(cases, initialSeed) {
  let seed = initialSeed >>> 0;
  const next = () => {
    seed ^= seed << 13;
    seed ^= seed >>> 17;
    seed ^= seed << 5;
    return seed >>> 0;
  };
  const result = [...cases];
  for (let i = result.length - 1; i > 0; i--) {
    const j = next() % (i + 1);
    [result[i], result[j]] = [result[j], result[i]];
  }
  return result;
}

// P5_FAULT_SEED=0x1234 reruns all scenario families with one exact seed.
const seedOverride = process.env.P5_FAULT_SEED;
if (seedOverride !== undefined && !/^(?:0x[0-9a-f]+|[0-9]+)$/i.test(seedOverride))
  throw new Error('P5_FAULT_SEED must be a decimal or 0x-prefixed 32-bit integer');
const seedNumber = seedOverride === undefined ? undefined : Number(seedOverride);
if (
  seedNumber !== undefined &&
  (!Number.isSafeInteger(seedNumber) || seedNumber < 0 || seedNumber > 0xffffffff)
)
  throw new RangeError('P5_FAULT_SEED must be an unsigned 32-bit integer');
const seedsFor = (defaults) => (seedNumber === undefined ? defaults : [seedNumber]);

function deferred() {
  let resolve;
  const promise = new Promise((done) => (resolve = done));
  return { promise, resolve };
}
const output = (result) =>
  result.content
    .filter((part) => part.type === 'text')
    .map((part) => part.text)
    .join('\n');
const mutation = 'await cua.computer.type_text({app:"fixture",text:"ONE"})';

// Deliberately independent of runtime implementation and its receipt journal:
// the provider fixture owns an admitted/dispatched operation count, while the
// oracle describes the externally visible result and permitted replay count.
const CASES = Object.freeze({
  receipt: { isError: false, outcome: 'completed', delivery: undefined },
  preflight_refusal: { isError: true, outcome: 'failed', delivery: 'not_dispatched' },
  caught_refusal: { isError: false, outcome: 'completed', delivery: undefined },
  provider_unknown: { isError: true, outcome: 'unknown', delivery: 'unknown' },
  caught_unknown: { isError: true, outcome: 'unknown', delivery: 'unknown' },
  missing_receipt: { isError: true, outcome: 'unknown', delivery: 'unknown' },
  explicit_dispatched_failure: { isError: true, outcome: 'failed', delivery: 'dispatched' },
  receipt_then_refusal: { isError: true, outcome: 'failed', delivery: 'dispatched' },
});

for (const seed of seedsFor([0x5eed, 0x42ac, 0x1931, 0xc0ffee])) {
  test(`P5 seeded synchronous faults [seed=${seed.toString(16)}]`, async (t) => {
    const plan = seededShuffle(Object.keys(CASES), seed);
    for (const [index, scenario] of plan.entries()) {
      await t.test(`seed=${seed.toString(16)} index=${index} ${scenario}`, async (t) => {
        const calls = [];
        const provider = {
          async call(method, _args, context) {
            calls.push(method);
            if (method === 'list_apps') return [];
            assert.equal(method, 'type_text');
            if (scenario === 'preflight_refusal' || scenario === 'caught_refusal')
              throw new NoDispatchError('SYNTHETIC_PRE_DISPATCH_REFUSAL');
            if (scenario === 'provider_unknown' || scenario === 'caught_unknown')
              throw new Error('SYNTHETIC_AFTER_ADMISSION');
            if (scenario === 'explicit_dispatched_failure')
              throw controlFailure(
                'execution_failed',
                'dispatch',
                'SYNTHETIC_DISPATCHED',
                'fresh_observation',
                'dispatched',
              );
            if (scenario !== 'missing_receipt')
              context.recordNativeCall?.({
                tool: 'type_text',
                outcome: 'completed',
                requestedDelivery: 'background',
              });
            if (scenario === 'receipt_then_refusal')
              throw new NoDispatchError('SYNTHETIC_AFTER_RECEIPT');
          },
        };
        const runtime = new Runtime(provider);
        t.after(() => runtime.close());
        const caught = scenario === 'caught_refusal' || scenario === 'caught_unknown';
        const code = caught
          ? `try { ${mutation} } catch { nodeRepl.write("handled") }`
          : `${mutation};nodeRepl.write("finished")`;
        const result = await runtime.execute(code, 1500);
        const expected = CASES[scenario];
        assert.equal(result.isError === true, expected.isError);
        assert.equal(result.structuredContent.outcome, expected.outcome);
        assert.equal(result.structuredContent.error?.delivery, expected.delivery);
        assert.deepEqual(calls, ['type_text']);
        if (expected.delivery === 'unknown') {
          assert.equal(result.structuredContent.failureOrigin?.kind, 'native_uncertain');
          assert.match(output(result), /unknown/i);
        }
        const next = await runtime.execute('nodeRepl.write("NEXT")', 1500);
        assert.equal(next.isError, undefined, output(next));
        assert.equal(output(next), 'NEXT');
        assert.deepEqual(calls, ['type_text'], 'no native operation replayed in a later cell');
      });
    }
  });
}

const ASYNC_FAULTS = ['stop', 'reset', 'worker_crash', 'forced_worker_done', 'forced_timeout'];
for (const seed of seedsFor([0x7a31, 0x1926, 0xdead])) {
  test(`P5 seeded in-flight retirement [seed=${seed.toString(16)}]`, async (t) => {
    const plan = seededShuffle(ASYNC_FAULTS, seed);
    for (const [index, fault] of plan.entries()) {
      await t.test(`seed=${seed.toString(16)} index=${index} ${fault}`, async (t) => {
        const entered = deferred();
        const release = deferred();
        const calls = [];
        const provider = {
          async call(method, _args, context) {
            calls.push(method);
            if (method === 'list_apps') return [];
            assert.equal(method, 'type_text');
            entered.resolve();
            await release.promise;
            context.recordNativeCall?.({
              tool: method,
              outcome: 'completed',
              requestedDelivery: 'background',
            });
          },
        };
        const runtime = new Runtime(provider);
        t.after(() => runtime.close());
        const controller = new AbortController();
        const running = runtime.execute(
          `${mutation};${mutation.replace('ONE', 'TWO')}`,
          1500,
          controller.signal,
        );
        try {
          await entered.promise;
          assert.deepEqual(
            calls,
            ['type_text'],
            'first native operation admitted before injection',
          );
          if (fault === 'stop') controller.abort();
          else if (fault === 'reset') await runtime.reset();
          else if (fault === 'worker_crash') runtime.worker.kill('SIGKILL');
          else if (fault === 'forced_worker_done')
            await runtime.onMessage(runtime.worker, { kind: 'done', execution: runtime.active.id });
          else if (fault === 'forced_timeout')
            await runtime.onMessage(runtime.worker, {
              kind: 'execution_timeout',
              execution: runtime.active.id,
            });
          const failed = await running;
          assert.equal(failed.isError, true);
          assert.equal(failed.structuredContent.outcome, 'unknown');
          assert.equal(failed.structuredContent.error.delivery, 'unknown');
          assert.deepEqual(calls, ['type_text'], 'no second native action after retirement');
          // While native completion is unknown, the next cell must not dispatch.
          const blocked = await runtime.execute('await cua.listApps({emit:false})', 600);
          assert.equal(blocked.isError, true);
          assert.deepEqual(calls, ['type_text']);
        } finally {
          release.resolve();
        }
        await runtime.settle();
        // A late completion cannot mutate the prior result or trigger a retry.
        assert.deepEqual(calls, ['type_text']);
        const recovered = await runtime.execute('nodeRepl.write("RECOVERED")', 1000);
        assert.equal(recovered.isError, undefined, output(recovered));
        assert.equal(output(recovered), 'RECOVERED');
        assert.deepEqual(calls, ['type_text']);
      });
    }
  });
}

// Long-lived REPL state has its own invariant: ordinary errors preserve
// bindings, while an explicit reset or unfinished asynchronous cell clears
// them. This model tracks intended state rather than reading runtime internals.
const STATE_TRANSITIONS = [
  'define',
  'read',
  'receipt',
  'preflight_refusal',
  'caught_refusal',
  'provider_unknown',
  'caught_unknown',
  'missing_receipt',
  'explicit_dispatched_failure',
  'await_settled',
  'reset',
  'read',
  'define',
  'abandoned_promise',
  'read',
];

for (const seed of seedsFor([0xa11ce, 0x75649, 0xbad12])) {
  test(`P5 persistent state-machine model [seed=${seed.toString(16)}]`, async (t) => {
    const calls = [];
    let selectedOutcome = 'receipt';
    const provider = {
      async call(method, _args, context) {
        assert.equal(method, 'type_text');
        calls.push(selectedOutcome);
        if (selectedOutcome === 'preflight_refusal' || selectedOutcome === 'caught_refusal')
          throw new NoDispatchError('SYNTHETIC_REFUSAL');
        if (selectedOutcome === 'provider_unknown' || selectedOutcome === 'caught_unknown')
          throw new Error('SYNTHETIC_UNCERTAIN');
        if (selectedOutcome === 'explicit_dispatched_failure')
          throw controlFailure(
            'execution_failed',
            'dispatch',
            'SYNTHETIC_DISPATCHED',
            'fresh_observation',
            'dispatched',
          );
        if (selectedOutcome !== 'missing_receipt')
          context.recordNativeCall?.({
            tool: method,
            outcome: 'completed',
            requestedDelivery: 'background',
          });
      },
    };
    const runtime = new Runtime(provider);
    t.after(() => runtime.close());
    let expectedBinding;
    let assignments = 0;
    const plan = seededShuffle(STATE_TRANSITIONS, seed);
    for (const [index, transition] of plan.entries()) {
      const label = `seed=${seed.toString(16)} transition=${index} ${transition}`;
      if (transition === 'define') {
        expectedBinding = ++assignments;
        const result = await runtime.execute(`let modelValue=${expectedBinding}`, 1200);
        assert.equal(result.isError, undefined, label);
      } else if (transition === 'reset') {
        const result = await runtime.reset();
        assert.equal(result.nativePending, 0, label);
        expectedBinding = undefined;
      } else if (transition === 'abandoned_promise') {
        const result = await runtime.execute(
          'globalThis.unfinished=new Promise(()=>{});nodeRepl.write("created")',
          1200,
        );
        assert.equal(result.isError, true, label);
        assert.deepEqual(
          result.structuredContent.failureOrigin,
          { kind: 'worker_failure', stage: 'worker' },
          label,
        );
        expectedBinding = undefined;
      } else if (transition === 'await_settled') {
        const result = await runtime.execute('await Promise.resolve(9)', 1200);
        assert.equal(result.isError, undefined, label);
      } else if (transition !== 'read') {
        selectedOutcome = transition;
        const previousCalls = calls.length;
        const caught = transition.startsWith('caught_');
        const code = caught ? `try { ${mutation} } catch {}` : mutation;
        const result = await runtime.execute(code, 1200);
        const expected = CASES[transition];
        assert.ok(
          expected,
          `Model transition ${transition} must have an independent outcome oracle`,
        );
        assert.equal(result.isError === true, expected.isError, label);
        assert.equal(result.structuredContent.outcome, expected.outcome, label);
        assert.equal(result.structuredContent.error?.delivery, expected.delivery, label);
        assert.deepEqual(calls.slice(previousCalls), [transition], label);
      }
      // Independently observe the persistent realm after *every* transition.
      const observed = await runtime.execute(
        'nodeRepl.write(typeof modelValue === "undefined" ? "UNDEFINED" : modelValue)',
        1200,
      );
      assert.equal(observed.isError, undefined, label);
      assert.equal(
        output(observed),
        expectedBinding === undefined ? 'UNDEFINED' : String(expectedBinding),
        label,
      );
    }
  });
}
