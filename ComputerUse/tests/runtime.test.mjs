import test from 'node:test';
import assert from 'node:assert/strict';
import { Runtime } from '../dist/runtime/runtime.js';
import { toolSchemas, NoDispatchError } from '../dist/native/contract.js';
const png = [137, 80, 78, 71, 13, 10, 26, 10];
const text = (result) =>
  result.content
    .filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n');
function fixture(t, override) {
  const calls = [];
  const provider = {
    async call(method, args, context) {
      calls.push({ method, args, context });
      // This fixture simulates successful native delivery for input methods.
      // Tests for missing receipts use a separate deliberately receipt-less provider.
      let reported = false;
      const receiptContext = {
        ...context,
        recordNativeCall(record) {
          reported = true;
          context.recordNativeCall?.(record);
        },
      };
      const result =
        method === 'get_app'
          ? { handle: 'handle:fixture', pid: 9, windowId: 11, title: 'Fixture', capabilities: {} }
          : override
            ? await override(method, args, receiptContext)
            : method === 'list_apps'
              ? [{ id: 'fixture' }]
              : method === 'get_app_state'
                ? {
                    state: {
                      pid: 9,
                      window_id: 11,
                      elements: [{ element_index: 1 }],
                      tree_markdown: '[1] AXTextField',
                    },
                    screenshotBytes: png,
                  }
                : undefined;
      if (!reported && !['list_apps', 'list_windows', 'get_app', 'get_app_state'].includes(method))
        context.recordNativeCall?.({
          tool: method,
          outcome: 'completed',
          requestedDelivery: 'background',
          actualDelivery: 'background',
          effect: 'unverifiable',
        });
      return result;
    },
  };
  const runtime = new Runtime(provider);
  t.after(() => runtime.close());
  return { runtime, calls };
}
test('persistent redeclarable bindings, explicit output, errors preserve initialized state', async (t) => {
  const { runtime } = fixture(t);
  assert.equal((await runtime.execute('let a=4; const b=5')).content.length, 0);
  assert.equal(text(await runtime.execute('let a=7;nodeRepl.write(a+b)')), '12');
  assert.equal(
    (await runtime.execute('let c=9;throw new Error("ordinary");let never=1')).isError,
    true,
  );
  assert.equal(
    text(await runtime.execute('nodeRepl.write(c);nodeRepl.write(typeof never)')),
    '9\nundefined',
  );
  assert.equal((await runtime.execute('a+b')).content.length, 0);
});
test('monotonic clock survives wall-clock changes and stays in the evaluator realm', async (t) => {
  const { runtime } = fixture(t);
  const result = await runtime.execute(
    'let monotonicStart=performance.now();Date.now=()=>-123;await new Promise(resolve=>setTimeout(resolve,15));nodeRepl.write({elapsed:performance.now()-monotonicStart,wall:Date.now(),realm:performance.now instanceof Function,frozen:Object.isFrozen(performance)});try{performance.now.constructor("return process")()}catch{nodeRepl.write("blocked")}',
  );
  assert.equal(result.isError, undefined, text(result));
  const lines = text(result).split('\n');
  const sample = JSON.parse(lines[0]);
  assert.ok(sample.elapsed >= 0);
  assert.equal(sample.wall, -123);
  assert.equal(sample.realm, true);
  assert.equal(sample.frozen, true);
  assert.equal(lines[1], 'blocked');
  assert.equal(
    text(await runtime.execute('nodeRepl.write(performance.now()>=monotonicStart)')),
    'true',
  );
  await runtime.reset();
  assert.equal(
    text(
      await runtime.execute(
        'nodeRepl.write(Number.isFinite(performance.now()));nodeRepl.write(typeof monotonicStart)',
      ),
    ),
    'true\nundefined',
  );
});
test('native facade returns structured state, separates images and suppresses emission', async (t) => {
  const { runtime, calls } = fixture(t);
  const result = await runtime.execute(
    'let app=await cua.getApp("fixture");await app.getAXStateAndScreenshot();await app.getScreenshot({emit:false});nodeRepl.write(await cua.listApps({emit:false}));await app.setValue(1,"hello");await app.typeText("world")',
  );
  assert.equal(result.isError, undefined, text(result));
  assert.equal(result.content.filter((item) => item.type === 'image').length, 1);
  assert.equal(JSON.parse(result.content[0].text).window_id, 11);
  assert.deepEqual(
    calls.map((c) => c.method),
    ['get_app', 'get_app_state', 'get_app_state', 'list_apps', 'set_value', 'type_text'],
  );
  assert.equal(calls[1].args.include_accessibility_tree, true);
  assert.equal(calls[2].args.include_accessibility_tree, false);
  assert.equal(calls[4].args.app, 'handle:fixture');
  assert.equal(
    text(
      await runtime.execute(
        'nodeRepl.write(typeof cua.browser);nodeRepl.write(typeof cua.computer)',
      ),
    ),
    'undefined\nundefined',
  );
});
test('app actions forward targets and native options without compatibility translations', async (t) => {
  const { runtime, calls } = fixture(t);
  const result = await runtime.execute(
    'let app=await cua.getApp("fixture");await app.click([2,3],{button:"right"});await app.doubleClick(1);await app.pressKey("+",1,{modifiers:["shift"]});await app.hotkey(["cmd","a"],1);await app.scroll(1,"down",2,{by:"page"});await app.selectText(1,"x",{prefix:"a",suffix:"b",selection_type:"cursor_after"});await app.click(1,{action:"press"});await app.typeText("x",1,{delay_ms:20});await app.getAXState({emit:false});',
  );
  assert.equal(result.isError, undefined, text(result));
  assert.deepEqual(calls[1].args, {
    app: 'handle:fixture',
    target: [2, 3],
    options: { button: 'right' },
  });
  assert.equal(calls[2].method, 'double_click');
  assert.deepEqual(calls[3].args, {
    app: 'handle:fixture',
    target: 1,
    key: '+',
    options: { modifiers: ['shift'] },
  });
  assert.deepEqual(calls[4].args.keys, ['cmd', 'a']);
  assert.equal(calls[5].args.options.by, 'page');
  assert.equal(calls[6].args.options.selection_type, 'cursor_after');
  assert.equal(calls[7].args.options.action, 'press');
  assert.equal(calls[8].args.target, 1);
});
test('wall timeout hard-resets worker and subsequent state is fresh', async (t) => {
  const { runtime } = fixture(t);
  await runtime.execute('let old=1');
  const result = await runtime.execute('while(true){}', 50);
  assert.equal(result.isError, true);
  assert.match(text(result), /timed out; kernel reset/);
  assert.equal(text(await runtime.execute('nodeRepl.write(typeof old)')), 'undefined');
});
test('worker deadline resets before the parent deadline and fences pending native effects', async (t) => {
  let release, started;
  const entered = new Promise((resolve) => (started = resolve));
  const { runtime, calls } = fixture(t, async () => {
    started();
    await new Promise((resolve) => (release = resolve));
    return [];
  });
  const running = runtime.execute('let workerDeadlineBinding=1;await cua.listApps()', 10000);
  await entered;
  // Force the worker-first ordering without racing two real timers.
  await runtime.onMessage(runtime.worker, {
    kind: 'execution_timeout',
    execution: runtime.active.id,
  });
  const result = await running;
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'unknown');
  assert.equal(result.structuredContent.nativePending, 1);
  assert.equal(calls[0].context.signal.aborted, true);
  assert.match(text(result), /timed out; kernel reset/);
  assert.equal(
    text(await runtime.execute('nodeRepl.write(typeof workerDeadlineBinding)')),
    'undefined',
  );
  assert.equal((await runtime.execute('await cua.listApps()')).isError, true);
  assert.equal(calls.length, 1);
  release();
  await new Promise((resolve) => setTimeout(resolve, 20));
});
test('user errors resembling a VM timeout preserve bindings', async (t) => {
  const { runtime } = fixture(t);
  const result = await runtime.execute(
    'let ordinaryTimeoutBinding=7;throw Object.assign(new Error("Script execution timed out after 50ms"),{code:"ERR_SCRIPT_EXECUTION_TIMEOUT"})',
  );
  assert.equal(result.isError, true);
  assert.equal(text(await runtime.execute('nodeRepl.write(ordinaryTimeoutBinding)')), '7');
});
test('reset while native action is pending marks unknown, fences later actions, never replays', async (t) => {
  let release, started;
  const entered = new Promise((resolve) => (started = resolve));
  const { runtime, calls } = fixture(t, async (method) => {
    if (method === 'type_text') {
      started();
      await new Promise((resolve) => (release = resolve));
    }
    return [];
  });
  const running = runtime.execute(
    'await cua.getApp("fixture").then(app=>app.typeText("one"));await cua.getApp("fixture").then(app=>app.typeText("two"))',
  );
  await entered;
  assert.equal((await runtime.reset()).nativePending, 1);
  const result = await running;
  assert.equal(result.structuredContent.outcome, 'unknown');
  const blocked = await runtime.execute('await cua.listApps()');
  assert.match(text(blocked), /unresolved/);
  assert.equal(calls.length, 2);
  release();
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal((await runtime.execute('await cua.listApps()')).isError, undefined);
  assert.equal(calls.length, 3);
});
test('late timers from previous cells cannot use capabilities during later execution', async (t) => {
  const { runtime, calls } = fixture(t);
  await runtime.execute('setTimeout(()=>{try{cua.listApps({emit:false})}catch{}},50)');
  const result = await runtime.execute(
    'await new Promise(resolve=>setTimeout(resolve,100));nodeRepl.write("later")',
  );
  assert.equal(calls.length, 0);
  // Rejections from an expired execution cannot terminate or fail the new cell.
  assert.equal(result.isError, undefined, text(result));
  assert.equal(text(result), 'later');
});
test('unawaited native work drains before cell completion', async (t) => {
  let release, started;
  const entered = new Promise((resolve) => (started = resolve));
  const { runtime } = fixture(t, async () => {
    started();
    await new Promise((resolve) => (release = resolve));
    return [];
  });
  let complete = false;
  const running = runtime
    .execute('cua.listApps({emit:false});nodeRepl.write("sent")')
    .then((result) => {
      complete = true;
      return result;
    });
  await entered;
  await new Promise((resolve) => setTimeout(resolve, 10));
  assert.equal(complete, false);
  release();
  assert.equal((await running).isError, undefined);
});
test('unawaited native refusal is a failed cell, not a successful completion', async (t) => {
  const { runtime } = fixture(t, async () => {
    throw new NoDispatchError('refused before dispatch');
  });
  const result = await runtime.execute('cua.listApps({emit:false});nodeRepl.write("started")');
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'failed');
  assert.match(text(result), /refused before dispatch/);
});
test('app observations retain the exact binding for later indexed input', async (t) => {
  const { runtime, calls } = fixture(t);
  const result = await runtime.execute(
    'let app=await cua.getApp("fixture");await app.getAXState();await app.setValue(1,"B")',
  );
  assert.equal(result.isError, undefined, text(result));
  assert.equal(calls[1].args.app, 'handle:fixture');
  assert.equal(calls[2].args.app, 'handle:fixture');
});
test('host import and timer failures never expose Node constructors', async (t) => {
  const { runtime } = fixture(t);
  for (const source of [
    'await import("node:process")',
    'await import("missing-package")',
    'await import("file:///etc/passwd")',
    'setTimeout(()=>{},Symbol())',
  ]) {
    const result = await runtime.execute(
      `try{${source}}catch(error){try{nodeRepl.write(error.constructor.constructor("return typeof process")())}catch(blocked){nodeRepl.write("blocked")}}`,
    );
    assert.equal(result.isError, undefined, text(result));
    assert.equal(text(result), 'blocked', source);
  }
  const result = await runtime.execute(
    'try{await nodeRepl.emitImage(new Uint8Array([1,2,3]))}catch(error){try{nodeRepl.write(error.constructor.constructor("return typeof process")())}catch(blocked){nodeRepl.write("blocked")}}',
  );
  assert.equal(result.isError, undefined, text(result));
  assert.equal(text(result), 'blocked');
});
test('tool schemas reject additional and malformed parameters', () => {
  assert.equal(toolSchemas.js.safeParse({ code: '1', extra: true }).success, false);
  assert.equal(toolSchemas.js.safeParse({ code: '1', timeout_ms: 0 }).success, false);
  assert.equal(toolSchemas.js.safeParse({ code: '1', title: '' }).success, false);
  assert.equal(toolSchemas.js_reset.safeParse({ x: 1 }).success, false);
});
test('provider exception marks unknown without replay; later calls remain usable after settlement', async (t) => {
  let fail = true;
  const { runtime, calls } = fixture(t, async () => {
    if (fail) {
      fail = false;
      throw new Error('transport lost after send');
    }
    return [];
  });
  const result = await runtime.execute('await cua.listApps()');
  assert.equal(result.structuredContent.outcome, 'unknown');
  assert.equal(calls.length, 1);
  assert.equal((await runtime.execute('await cua.listApps()')).isError, undefined);
  assert.equal(calls.length, 2);
});
test('disconnect fences pending native operation and future dispatch', async (t) => {
  let release, started;
  const entered = new Promise((resolve) => (started = resolve));
  const { runtime, calls } = fixture(t, async () => {
    started();
    await new Promise((resolve) => (release = resolve));
    return [];
  });
  const running = runtime.execute('await cua.listApps();await cua.listApps()');
  await entered;
  await runtime.close();
  assert.equal((await running).structuredContent.outcome, 'unknown');
  await assert.rejects(runtime.execute('await cua.listApps()'), /closed/);
  release();
  assert.equal(calls.length, 1);
});
test('overlapping cells reject as busy and documentation replay deduplicates per cell', async (t) => {
  const { runtime, calls } = fixture(t);
  const running = runtime.execute('await new Promise(resolve=>setTimeout(resolve,60))');
  await assert.rejects(runtime.execute('nodeRepl.write("overlap")'), /busy/);
  await running;
  const result = await runtime.execute(
    'let marker = 42; await cua.rewriteDocumentation(); await cua.rewriteDocumentation(); nodeRepl.write(undefined)',
  );
  assert.equal(result.content.length, 2);
  assert.equal(result.content[1].text, 'undefined');
  assert.match(result.content[0].text, /cua\.getApp/);
  assert.match(result.content[0].text, /## Binding and observations[\s\S]*## Actions/);
  assert.match(result.content[0].text, /type Target = number \| string \| \[number, number\]/);
  assert.doesNotMatch(
    result.content[0].text,
    /## Optional browser controls|cua\.browser|getBrowser\(/,
  );
  const replay = await runtime.execute('await cua.rewriteDocumentation(); nodeRepl.write(marker)');
  assert.deepEqual(replay.content, [result.content[0], { type: 'text', text: '42' }]);
  assert.deepEqual(calls, []);
});

test('unawaited facade validation failure reports failure and preserves kernel bindings', async (t) => {
  const { runtime, calls } = fixture(t);
  const result = await runtime.execute(
    'let retainedAfterRefusal=7;cua.listApps({bogus:true});nodeRepl.write("end")',
  );
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'failed');
  assert.match(text(result), /Unsupported option/);
  assert.equal(calls.length, 0);
  await new Promise((resolve) => setTimeout(resolve, 40));
  assert.equal(text(await runtime.execute('nodeRepl.write(retainedAfterRefusal)')), '7');
});

test('caught facade and native refusals keep ordinary JavaScript success semantics', async (t) => {
  const { runtime, calls } = fixture(t, async () => {
    await new Promise((resolve) => setTimeout(resolve, 5));
    throw new NoDispatchError('caught native refusal');
  });
  const result = await runtime.execute(
    'let caughtCount=0;try{await cua.getApp("")}catch{caughtCount++}try{await cua.listApps({emit:false})}catch{caughtCount++}await cua.listApps({emit:false}).catch(()=>caughtCount++);nodeRepl.write(caughtCount)',
  );
  assert.equal(result.isError, undefined, text(result));
  assert.equal(result.structuredContent.outcome, 'completed');
  assert.equal(text(result), '3');
  assert.equal(calls.length, 2);
  assert.equal(text(await runtime.execute('nodeRepl.write(caughtCount)')), '3');
});

test('delayed unawaited bound API refusal fails its cell without resetting bindings', async (t) => {
  const { runtime } = fixture(t, async (method) => {
    await new Promise((resolve) => setTimeout(resolve, 10));
    throw new NoDispatchError('delayed refusal');
  });
  const result = await runtime.execute(
    'let survivesDelayedRejection=19;let delayedApp=await cua.getApp("fixture");delayedApp.typeText("x");nodeRepl.write("submitted")',
  );
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'failed');
  assert.match(text(result), /delayed refusal/);
  await new Promise((resolve) => setTimeout(resolve, 30));
  assert.equal(text(await runtime.execute('nodeRepl.write(survivesDelayedRejection)')), '19');
});

test('unhandled derivative promise fails the cell while a synchronously caught derivative succeeds', async (t) => {
  const { runtime } = fixture(t);
  const failed = await runtime.execute(
    'let derivativeBinding=11;cua.listApps({emit:false}).then(()=>{throw new Error("derivative rejected")})',
  );
  assert.equal(failed.isError, true);
  assert.match(text(failed), /derivative rejected/);
  const caught = await runtime.execute(
    'await cua.listApps({emit:false}).then(()=>{throw new Error("caught derivative")}).catch(()=>nodeRepl.write(derivativeBinding))',
  );
  assert.equal(caught.isError, undefined, text(caught));
  assert.equal(text(caught), '11');
});

test('unawaited API continuations drain newly started native tasks before completion', async (t) => {
  const { runtime, calls } = fixture(t, async (method) => {
    await new Promise((resolve) => setTimeout(resolve, 35));
    return undefined;
  });
  const result = await runtime.execute(
    'cua.getApp("fixture").then(app=>app.typeText("late").then(()=>app.typeText("later")));nodeRepl.write("end")',
  );
  assert.equal(result.isError, undefined, text(result));
  assert.equal(result.structuredContent.outcome, 'completed');
  assert.equal(result.structuredContent.nativePending, 0);
  assert.deepEqual(
    calls.map((call) => call.method),
    ['get_app', 'type_text', 'type_text'],
  );
  const next = await runtime.execute('nodeRepl.write("next cell")', 500);
  assert.equal(next.isError, undefined, text(next));
  assert.equal(text(next), 'next cell');
});

test('unexpected worker completion with pending native work resets and reports unknown', async (t) => {
  let release, started;
  const entered = new Promise((resolve) => (started = resolve));
  let first = true;
  const { runtime, calls } = fixture(t, async () => {
    if (first) {
      first = false;
      started();
      await new Promise((resolve) => (release = resolve));
    }
    return [];
  });
  const running = runtime.execute('let mustReset=1;await cua.listApps()');
  await entered;
  // Fault injection at the worker protocol boundary, while the provider is pending.
  await runtime.onMessage(runtime.worker, { kind: 'done', execution: runtime.active.id });
  const result = await running;
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.outcome, 'unknown');
  assert.equal(result.structuredContent.nativePending, 1);
  assert.match(text(result), /native work remained pending/);
  assert.equal(text(await runtime.execute('nodeRepl.write(typeof mustReset)')), 'undefined');
  assert.equal((await runtime.execute('await cua.listApps()')).isError, true);
  assert.equal(calls.length, 1);
  release();
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal((await runtime.execute('await cua.listApps()')).isError, undefined);
  assert.equal(calls.length, 2);
});
test('reset exposes pending native cleanup and blocks input until the provider confirms retirement', async (t) => {
  let release;
  let revocations = 0;
  const calls = [];
  const provider = {
    async call(method) {
      calls.push(method);
      return [];
    },
    revoke() {
      ++revocations;
      return new Promise((resolve) => (release = resolve));
    },
  };
  const runtime = new Runtime(provider);
  t.after(() => runtime.close());
  const reset = await runtime.reset();
  assert.equal(reset.nativeCleanup, 'pending');
  const blocked = await runtime.execute('await cua.listApps()');
  assert.equal(blocked.isError, true);
  assert.match(text(blocked), /cleanup pending/);
  assert.equal(calls.length, 0);
  assert.equal(revocations, 1);
  release();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal((await runtime.execute('await cua.listApps()')).isError, undefined);
  assert.deepEqual(calls, ['list_apps']);
  // The fixture's shutdown retirement is immediately confirmable.
  provider.revoke = async () => {};
});
test('failed native cleanup stays fenced until reset retries retirement successfully', async (t) => {
  let attempt = 0;
  const calls = [];
  const provider = {
    async call(method) {
      calls.push(method);
      return [];
    },
    async revoke() {
      if (++attempt === 1) throw new Error('cleanup unconfirmed');
    },
  };
  const runtime = new Runtime(provider);
  t.after(() => runtime.close());
  await runtime.reset();
  await new Promise((resolve) => setImmediate(resolve));
  const blocked = await runtime.execute('await cua.listApps()');
  assert.match(text(blocked), /cleanup failed/);
  assert.equal(calls.length, 0);
  await runtime.reset();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal((await runtime.execute('await cua.listApps()')).isError, undefined);
  assert.deepEqual(calls, ['list_apps']);
});

test('pre-dispatch policy refusals remain certain; earlier delivered steps are not erased', async (t) => {
  const { controlFailure } = await import('../dist/shared/control-error.js');
  let delivered = false;
  const { runtime } = fixture(t, async (method, args, context) => {
    if (method === 'set_value' && !delivered) {
      delivered = true;
      context.recordNativeCall({
        tool: 'set_value',
        outcome: 'completed',
        requestedDelivery: 'background',
      });
      return;
    }
    throw controlFailure(
      'policy_idle_expired',
      'authorization',
      'Policy expired; changing app name cannot renew it.',
      'reconnect',
    );
  });
  const refused = await runtime.execute('await cua.listApps({emit:false})');
  assert.equal(refused.structuredContent.error.code, 'policy_idle_expired');
  assert.equal(refused.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(refused.structuredContent.outcome, 'failed');
  const partial = await runtime.execute(
    'let app=await cua.getApp("fixture");await app.setValue(1,"fixture");await cua.listApps({emit:false})',
  );
  assert.equal(partial.structuredContent.error.code, 'policy_idle_expired');
  assert.equal(partial.structuredContent.error.delivery, 'dispatched');
});
