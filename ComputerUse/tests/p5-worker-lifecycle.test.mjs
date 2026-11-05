/**
 * P5.3 - real worker subprocess, synthetic provider, no installed app/driver.
 * We test cross-cell ownership separately from native dispatch certainty.
 */
import test from 'node:test';
import assert from 'node:assert/strict';
import { fork } from 'node:child_process';
import { once } from 'node:events';
import { Runtime } from '../dist/runtime/runtime.js';
import { NoDispatchError } from '../dist/native/contract.js';

const text = (result) =>
  result.content
    .filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n');

function fixture(t, provider = { async call() {} }) {
  const runtime = new Runtime(provider);
  t.after(() => runtime.close());
  return runtime;
}

test('P5.3: delayed timer from a completed cell cannot mutate a later cell', async (t) => {
  const runtime = fixture(t);
  const first = await runtime.execute(
    'setTimeout(() => { globalThis.staleTimerMutation = 1; }, 60); nodeRepl.write("complete")',
    1000,
  );
  assert.equal(first.isError, undefined);
  assert.equal(text(first), 'complete');
  await new Promise((resolve) => setTimeout(resolve, 110));
  const second = await runtime.execute('nodeRepl.write(typeof staleTimerMutation)', 500);
  assert.equal(second.isError, undefined);
  assert.equal(text(second), 'undefined');
});

test('P5.3: pending timer callback exception is a JS failure, not a silent deadline', async (t) => {
  const runtime = fixture(t);
  const failed = await runtime.execute(
    'let shouldReset=1;await new Promise(() => setTimeout(() => { throw new Error("PRIVATE_TIMER_FAILURE") }, 10))',
    300,
  );
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.outcome, 'failed');
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'js_exception',
    stage: 'execute',
  });
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.match(text(failed), /timer callback/i);
  assert.equal(text(failed).includes('PRIVATE_TIMER_FAILURE'), false);
  const next = await runtime.execute('nodeRepl.write(typeof shouldReset)', 500);
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'undefined');
});

test('P5.3: awaited timer still works; explicitly cleared timer has no effect', async (t) => {
  const runtime = fixture(t);
  const completed = await runtime.execute(
    'let clockFired=false;let handle=setTimeout(()=>{clockFired=true},15);await new Promise(resolve=>setTimeout(resolve,35));nodeRepl.write(clockFired)',
    1000,
  );
  assert.equal(completed.isError, undefined);
  assert.equal(text(completed), 'true');
  const cleared = await runtime.execute(
    'let cleared=0;let token=setTimeout(()=>{cleared++},60);clearTimeout(token);nodeRepl.write("done")',
    1000,
  );
  assert.equal(cleared.isError, undefined);
  await new Promise((resolve) => setTimeout(resolve, 100));
  assert.equal(text(await runtime.execute('nodeRepl.write(cleared)', 500)), '0');
});

test('P5.3: an unhandled timer exception during native work is unknown; no replay', async (t) => {
  let admit;
  let release;
  const entered = new Promise((resolve) => (admit = resolve));
  const native = new Promise((resolve) => (release = resolve));
  const calls = [];
  const runtime = fixture(t, {
    async call(method) {
      calls.push(method);
      admit();
      await native;
      return [];
    },
  });
  const resultPromise = runtime.execute(
    'setTimeout(() => { throw Error("PRIVATE_TIMER_WITH_NATIVE") }, 40);await cua.listApps({emit:false})',
    350,
  );
  try {
    await entered;
    const failed = await resultPromise;
    assert.equal(failed.isError, true);
    assert.deepEqual(failed.structuredContent.failureOrigin, {
      kind: 'js_exception',
      stage: 'execute',
    });
    assert.equal(failed.structuredContent.outcome, 'unknown');
    assert.equal(failed.structuredContent.error.delivery, 'unknown');
    assert.deepEqual(calls, ['list_apps']);
    const blocked = await runtime.execute('await cua.listApps({emit:false})', 500);
    assert.equal(blocked.isError, true);
    assert.deepEqual(calls, ['list_apps']);
  } finally {
    release?.();
  }
  await runtime.settle();
  assert.deepEqual(calls, ['list_apps']);
});

test('P5.3: worker fences same-turn native timers immediately on callback failure', async (t) => {
  const worker = fork(new URL('../dist/runtime/worker.js', import.meta.url), [], {
    execArgv: ['--experimental-vm-modules', '--disable-warning=ExperimentalWarning'],
    stdio: ['ignore', 'ignore', 'pipe', 'ipc'],
  });
  t.after(() => worker.kill('SIGKILL'));
  const [ready] = await once(worker, 'message', { signal: AbortSignal.timeout(1500) });
  assert.equal(ready.kind, 'ready');

  const messages = [];
  worker.on('message', (message) => messages.push(message));
  worker.send({
    kind: 'evaluate',
    execution: 1,
    code: 'setTimeout(()=>{throw Error("boom")},0);setTimeout(()=>cua.computer.type_text({app:"handle:fixture",text:"NEVER"}),0);await new Promise(()=>{})',
    timeoutMs: 1000,
    moduleDirectories: [],
  });
  await new Promise((resolve) => setTimeout(resolve, 90));
  assert.equal(messages.filter((message) => message.kind === 'timer_exception').length, 1);
  assert.equal(messages.filter((message) => message.kind === 'rpc').length, 0);
});

test('P5.3: unhandled rejection cannot hide behind an unrelated unresolved top-level await', async (t) => {
  const runtime = fixture(t);
  const failed = await runtime.execute(
    'let rejectedCellBinding=7;Promise.reject(Error("PRIVATE_UNHANDLED"));await new Promise(()=>{})',
    350,
  );
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.outcome, 'failed');
  assert.deepEqual(failed.structuredContent.failureOrigin, {
    kind: 'js_rejection',
    stage: 'settle',
  });
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(text(failed).includes('PRIVATE_UNHANDLED'), false);
  const next = await runtime.execute('nodeRepl.write(typeof rejectedCellBinding)', 500);
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'undefined');
});

test('P5.3: stale worker failure messages cannot terminate the next cell', async (t) => {
  const runtime = fixture(t);
  const first = await runtime.execute('nodeRepl.write("warm")', 500);
  assert.equal(first.isError, undefined);
  const priorId = runtime.sequence;
  const running = runtime.execute(
    'let alive=71;await new Promise(resolve=>setTimeout(resolve,65));nodeRepl.write(alive)',
    500,
  );
  await runtime.onMessage(runtime.worker, { kind: 'timer_exception', execution: priorId });
  await runtime.onMessage(runtime.worker, { kind: 'unhandled_rejection', execution: priorId });
  await runtime.onMessage(runtime.worker, { kind: 'done', execution: priorId });
  const result = await running;
  assert.equal(result.isError, undefined, text(result));
  assert.equal(text(result), '71');
});

test('P5.3: worker crash during an awaited timer resets bindings without replay', async (t) => {
  const calls = [];
  const runtime = fixture(t, {
    async call(method) {
      calls.push(method);
      return [];
    },
  });
  assert.equal((await runtime.execute('nodeRepl.write("warm")')).isError, undefined);
  const running = runtime.execute(
    'let preCrashBinding=13;await new Promise(resolve=>setTimeout(resolve,180))',
    900,
  );
  await new Promise((resolve) => setTimeout(resolve, 35));
  assert.ok(runtime.worker);
  runtime.worker.kill('SIGKILL'); // only the isolated synthetic evaluator child
  const result = await running;
  assert.equal(result.isError, true);
  assert.deepEqual(result.structuredContent.failureOrigin, {
    kind: 'worker_failure',
    stage: 'worker',
  });
  const next = await runtime.execute('nodeRepl.write(typeof preCrashBinding)', 500);
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'undefined');
  assert.deepEqual(calls, []);
});

test('P5.3: authorization loss during a running cell cannot be hidden until the deadline', async (t) => {
  const runtime = fixture(t);
  await runtime.execute('nodeRepl.write("warm")', 500);
  let authorized = true;
  const authorize = () => {
    if (!authorized) throw new Error('PRIVATE_AUTHORIZATION_DETAIL');
  };
  const running = runtime.execute(
    'let privateOldBinding=19;await new Promise(resolve=>setTimeout(resolve,75));nodeRepl.write("SHOULD_NOT_SURFACE")',
    450,
    undefined,
    authorize,
  );
  await new Promise((resolve) => setTimeout(resolve, 30));
  authorized = false;
  const failed = await running;
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.error.code, 'authorization_revoked');
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(text(failed).includes('SHOULD_NOT_SURFACE'), false);
  assert.equal(text(failed).includes('PRIVATE_AUTHORIZATION_DETAIL'), false);
  authorized = true;
  const next = await runtime.execute('nodeRepl.write(typeof privateOldBinding)', 500);
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'undefined');
});

test('P5.3: authorization loss after a completed native input retains its receipt and never retries', async (t) => {
  const calls = [];
  let recordDelivery;
  const delivered = new Promise((resolve) => (recordDelivery = resolve));
  const runtime = fixture(t, {
    async call(method, _args, context) {
      calls.push(method);
      context.recordNativeCall({
        tool: 'type_text',
        outcome: 'completed',
        requestedDelivery: 'background',
      });
      recordDelivery();
    },
  });
  assert.equal((await runtime.execute('nodeRepl.write("warm")')).isError, undefined);
  let authorized = true;
  const authorize = () => {
    if (!authorized) throw Error('PRIVATE_AUTH_AFTER_DELIVERY');
  };
  const running = runtime.execute(
    'await cua.computer.type_text({app:"handle:fixture",text:"SYNTHETIC"}); await new Promise(resolve=>setTimeout(resolve,150))',
    500,
    undefined,
    authorize,
  );
  await delivered;
  await new Promise((resolve) => setTimeout(resolve, 30));
  authorized = false;
  const failed = await running;
  assert.equal(failed.isError, true);
  assert.equal(failed.structuredContent.error.code, 'authorization_revoked');
  assert.equal(failed.structuredContent.error.delivery, 'dispatched');
  assert.equal(failed.structuredContent.nativeCalls.length, 1);
  assert.deepEqual(calls, ['type_text']);
  assert.equal(text(failed).includes('PRIVATE_AUTH_AFTER_DELIVERY'), false);
});

test('P5.3: Stop retires an awaited timer and no scheduled work survives the next kernel', async (t) => {
  const runtime = fixture(t);
  assert.equal((await runtime.execute('nodeRepl.write("warm")')).isError, undefined);
  const running = runtime.execute(
    'let oldGeneration=1;await new Promise(resolve=>setTimeout(()=>{globalThis.lateAfterStop=1;resolve()},175))',
    800,
  );
  await new Promise((resolve) => setTimeout(resolve, 25));
  const stopped = await runtime.reset('host_stop');
  assert.equal(stopped.nativePending, 0);
  const finished = await running;
  assert.equal(finished.isError, true);
  const fresh = await runtime.execute('nodeRepl.write(typeof oldGeneration)', 500);
  assert.equal(fresh.isError, undefined);
  assert.equal(text(fresh), 'undefined');
  await new Promise((resolve) => setTimeout(resolve, 220));
  assert.equal(text(await runtime.execute('nodeRepl.write(typeof lateAfterStop)')), 'undefined');
});

test('P5: a caught uncertain native failure is still a failed tool with unknown delivery', async (t) => {
  const calls = [];
  const runtime = fixture(t, {
    async call(method) {
      calls.push(method);
      throw new Error('SYNTHETIC_PROVIDER_MAY_HAVE_DISPATCHED');
    },
  });
  const result = await runtime.execute(
    'try { await cua.computer.type_text({app:"fixture",text:"synthetic"}) } catch { nodeRepl.write("caught") }',
    1000,
  );
  assert.deepEqual(calls, ['type_text']);
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'unknown');
  assert.equal(result.structuredContent.error.code, 'execution_failed');
  assert.equal(result.structuredContent.error.phase, 'dispatch');
  assert.equal(result.structuredContent.error.delivery, 'unknown');
  assert.deepEqual(result.structuredContent.failureOrigin, {
    kind: 'native_uncertain',
    stage: 'native',
  });
  assert.match(text(result), /unknown|uncertain/i);
  assert.equal(text(result).includes('SYNTHETIC_PROVIDER_MAY_HAVE_DISPATCHED'), false);
});

test('P5: a caught confirmed no-dispatch refusal can still be handled successfully by JS', async (t) => {
  const calls = [];
  const runtime = fixture(t, {
    async call(method) {
      calls.push(method);
      throw new NoDispatchError('SYNTHETIC_REFUSED_BEFORE_DISPATCH');
    },
  });
  const result = await runtime.execute(
    'try { await cua.computer.type_text({app:"fixture",text:"synthetic"}) } catch { nodeRepl.write("handled refusal") }',
    1000,
  );
  assert.deepEqual(calls, ['type_text']);
  assert.equal(result.isError, undefined);
  assert.equal(result.structuredContent.outcome, 'completed');
  assert.equal(result.structuredContent.error, undefined);
  assert.equal(result.structuredContent.failures[0].delivery, 'not_dispatched');
  assert.equal(text(result), 'handled refusal');
});

test('P5: missing mutation receipt is unknown even when provider resolves successfully', async (t) => {
  const methods = [];
  const runtime = fixture(t, {
    async call(method) {
      methods.push(method);
      // A fulfilled provider promise is not an independently reported delivery receipt.
      return undefined;
    },
  });
  const result = await runtime.execute(
    'try { await cua.computer.type_text({app:"fixture",text:"synthetic"}) } catch { nodeRepl.write("caught") }',
    1000,
  );
  assert.deepEqual(methods, ['type_text']);
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'unknown');
  assert.equal(result.structuredContent.error.delivery, 'unknown');
  assert.deepEqual(result.structuredContent.failureOrigin, {
    kind: 'native_uncertain',
    stage: 'native',
  });
  assert.match(text(result), /receipt|unknown/i);
});

test('P5: receipt-less observation is not mistaken for native input', async (t) => {
  const runtime = fixture(t, {
    async call(method) {
      assert.equal(method, 'list_apps');
      return [];
    },
  });
  const result = await runtime.execute('nodeRepl.write(await cua.listApps({emit:false}))', 1000);
  assert.equal(result.isError, undefined);
  assert.equal(result.structuredContent.outcome, 'completed');
  assert.equal(text(result), '[]');
});

test('P5: an explicit dispatched provider failure is never downgraded to no-dispatch', async (t) => {
  const { controlFailure } = await import('../dist/shared/control-error.js');
  const runtime = fixture(t, {
    async call() {
      throw controlFailure(
        'execution_failed',
        'dispatch',
        'Synthetic post-dispatch failure',
        'fresh_observation',
        'dispatched',
      );
    },
  });
  const result = await runtime.execute(
    'await cua.computer.type_text({app:"fixture",text:"synthetic"})',
  );
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'failed');
  assert.equal(result.structuredContent.error.delivery, 'dispatched');
});

test('P5: pending then callback is retired before another cell can run', async (t) => {
  const runtime = fixture(t);
  const first = await runtime.execute(
    'globalThis.releasePending=null;globalThis.pending=new Promise(r=>{releasePending=r});pending.then(()=>{globalThis.staleMutation=33});nodeRepl.write("created")',
    1000,
  );
  assert.equal(first.isError, true);
  assert.match(text(first), /unresolved async work/i);
  assert.deepEqual(first.structuredContent.failureOrigin, {
    kind: 'worker_failure',
    stage: 'worker',
  });
  const next = await runtime.execute(
    'nodeRepl.write([typeof releasePending,typeof staleMutation])',
  );
  assert.equal(next.isError, undefined);
  assert.equal(text(next), '["undefined","undefined"]');
});

test('P5: detached async-await is retired with its origin cell', async (t) => {
  const runtime = fixture(t);
  const first = await runtime.execute(
    'globalThis.resolveLater=null;globalThis.later=new Promise(r=>{resolveLater=r});async function unfinished(){await later;globalThis.lateAwaitMutation=true};unfinished();nodeRepl.write("submitted")',
    1000,
  );
  assert.equal(first.isError, true);
  assert.match(text(first), /unresolved async work/i);
  const next = await runtime.execute('nodeRepl.write(typeof lateAwaitMutation)');
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'undefined');
});

test('P5: resolved promises preserve ordinary REPL bindings', async (t) => {
  const runtime = fixture(t);
  const first = await runtime.execute(
    'let retainedPromiseValue=41;await Promise.resolve(5);nodeRepl.write("complete")',
    1000,
  );
  assert.equal(first.isError, undefined, text(first));
  const next = await runtime.execute('nodeRepl.write(retainedPromiseValue+1)');
  assert.equal(next.isError, undefined);
  assert.equal(text(next), '42');
});

test('P5: pending callbacks never dispatch native input in the next cell', async (t) => {
  const calls = [];
  const runtime = fixture(t, {
    async call(method) {
      calls.push(method);
      return [];
    },
  });
  const first = await runtime.execute(
    'globalThis.triggerOld=null;globalThis.oldTask=new Promise(r=>{triggerOld=r});oldTask.then(()=>cua.computer.type_text({app:"fixture",text:"never"}));nodeRepl.write("created")',
    1000,
  );
  assert.equal(first.isError, true);
  assert.equal(first.structuredContent.error.delivery, 'not_dispatched');
  const next = await runtime.execute('nodeRepl.write(typeof triggerOld)', 500);
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'undefined');
  assert.deepEqual(calls, []);
});

test('P5: pending callbacks do not erase an earlier confirmed native delivery', async (t) => {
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
  const first = await runtime.execute(
    'await cua.computer.type_text({app:"fixture",text:"synthetic"});globalThis.unresolved=new Promise(()=>{});nodeRepl.write("done")',
    1000,
  );
  assert.deepEqual(calls, ['type_text']);
  assert.equal(first.isError, true);
  assert.equal(first.structuredContent.outcome, 'failed');
  assert.equal(first.structuredContent.error.delivery, 'dispatched');
  const next = await runtime.execute('nodeRepl.write(typeof unresolved)');
  assert.equal(next.isError, undefined);
  assert.equal(text(next), 'undefined');
});
