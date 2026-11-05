import test from 'node:test';
import assert from 'node:assert/strict';
import { UpstreamNativeProvider } from '../dist/native/provider.js';
import { Runtime } from '../dist/runtime/runtime.js';
import { NoDispatchError } from '../dist/native/contract.js';

test('P5: launch before window-resolution failure must count as dispatched', async (t) => {
  const calls = [];
  const client = {
    hasTool: () => true,
    async call(tool) {
      calls.push(tool);
      if (tool === 'list_apps')
        return {
          structuredContent: {
            apps: [{ pid: 0, bundle_id: 'test.fixture', name: 'Fixture', running: false }],
          },
        };
      if (tool === 'launch_app') return { structuredContent: { pid: 42 } };
      if (tool === 'list_windows') return { structuredContent: { windows: [] } };
      throw new Error('unexpected synthetic operation');
    },
    async revoke() {},
    async close() {},
  };
  const provider = new UpstreamNativeProvider(
    { command: '/unused', selectedApps: ['test.fixture'] },
    client,
  );
  const runtime = new Runtime(provider);
  t.after(() => runtime.close());
  const result = await runtime.execute('await cua.getApp("Fixture")', 1000);
  assert.deepEqual(calls, ['list_apps', 'launch_app', 'list_windows']);
  assert.equal(result.isError, true);
  assert.equal(result.structuredContent.error.delivery, 'dispatched');
  assert.equal(result.structuredContent.outcome, 'failed');
  assert.equal(result.structuredContent.nativeCalls.length, 1);
  assert.equal(result.structuredContent.nativeCalls[0].tool, 'launch_app');
  assert.equal(result.structuredContent.nativeCalls[0].outcome, 'completed');
});
const context = () => ({
  operationId: 'test',
  generation: 0,
  signal: new AbortController().signal,
});
function fixture(options = {}) {
  let epoch = 0,
    windows = [
      { pid: 9, window_id: 11, title: 'A', layer: 0 },
      { pid: 9, window_id: 12, title: 'B', layer: 0 },
    ],
    apps = [{ pid: 9, bundle_id: 'fixture', name: 'Fixture', running: true }];
  const calls = [];
  let selection = true;
  const client = {
    hasTool: (name) => name === 'select_text' && selection,
    async call(tool, args) {
      calls.push({ tool, args });
      let value = {};
      if (tool === 'list_apps') value = { apps };
      else if (tool === 'list_windows') value = { windows };
      else if (tool === 'select_text')
        value = {
          pid: 9,
          window_id: 11,
          element_index: 1,
          verified: true,
          effect: 'confirmed',
          selection_type: args.selection_type ?? 'text',
          range: {
            location: args.selection_type === 'cursor_after' ? 9 : 6,
            length: args.selection_type?.startsWith('cursor_') ? 0 : 3,
          },
          match_range: { location: 6, length: 3 },
          selected_text: args.selection_type?.startsWith('cursor_') ? '' : args.text,
        };
      else if (tool === 'get_window_state')
        value = {
          pid: args.pid,
          window_id: args.window_id,
          snapshot_id: 's' + (++epoch).toString(16).padStart(8, '0'),
          capture_id: args.include_screenshot ? 'capture-' + epoch : undefined,
          tree_markdown: '- [1] AXTextField "Field"\n- [2] AXButton "Increment"',
          elements: [{ element_index: 1 }, { element_index: 2 }],
        };
      return {
        content: args.include_screenshot
          ? [{ type: 'image', mimeType: 'image/png', data: 'iVBORw0KGgo=' }]
          : [],
        structuredContent: value,
      };
    },
    async revoke() {
      calls.push({ tool: 'REVOKE' });
    },
    async close() {
      calls.push({ tool: 'CLOSE' });
    },
  };
  const provider = new UpstreamNativeProvider({ command: '/unused', ...options }, client);
  return {
    provider,
    calls,
    client,
    setSelection(v) {
      selection = v;
    },
    setWindows(v) {
      windows = v;
    },
    setApps(v) {
      apps = v;
    },
  };
}
test('persistent evaluator holds an exact app across cells and maps indices to current tokens', async () => {
  const f = fixture(),
    runtime = new Runtime(f.provider);
  try {
    assert.equal(
      (await runtime.execute('let app=await cua.getApp({pid:9,windowId:11});let data={answer:41};'))
        .isError,
      undefined,
    );
    const r = await runtime.execute('nodeRepl.write(data.answer+1);await app.click(2);');
    assert.equal(r.isError, undefined);
    assert.equal(r.content[0].text, '42');
    assert.deepEqual(f.calls.find((c) => c.tool === 'click').args, {
      element_token: 's00000001:2',
      button: 'left',
      count: 1,
      delivery_mode: 'background',
    });
    const image = await runtime.execute('await app.getAXStateAndScreenshot();');
    assert.equal(image.isError, undefined);
    assert.ok(image.content.some((c) => c.type === 'image'));
    await runtime.reset();
    await runtime.settle();
    assert.equal(
      (await runtime.execute('nodeRepl.write(typeof app+":"+typeof data)')).content[0].text,
      'undefined:undefined',
    );
  } finally {
    await runtime.close();
  }
});
test('ambiguous names refuse instead of silently selecting the first window', async () => {
  const f = fixture();
  await assert.rejects(
    f.provider.call('get_app_state', { app: 'fixture' }, context()),
    NoDispatchError,
  );
  assert.equal(f.calls.filter((c) => c.tool === 'get_window_state').length, 0);
  await f.provider.close();
});
test('a duplicate helper name resolves only the unique running window owner', async () => {
  const f = fixture();
  f.setApps([
    { pid: 9, bundle_id: 'fixture', name: 'SharedName', running: true },
    { pid: 10, bundle_id: 'fixture.cli', name: 'SharedName', running: true },
  ]);
  f.setWindows([{ pid: 9, window_id: 11, title: 'A', layer: 0 }]);
  const state = await f.provider.call('get_app_state', { app: 'SharedName' }, context());
  assert.match(state.text, /Pinned upstream window 11/);
  await f.provider.call('click', { app: state.app, element_index: 2 }, context());
  assert.equal(f.calls.find((c) => c.tool === 'click').args.element_token, 's00000001:2');
  await f.provider.close();
});
test('a duplicate name with two actual window owners remains ambiguous', async () => {
  const f = fixture();
  f.setApps([
    { pid: 9, bundle_id: 'fixture', name: 'SharedName', running: true },
    { pid: 10, bundle_id: 'fixture.other', name: 'SharedName', running: true },
  ]);
  f.setWindows([
    { pid: 9, window_id: 11, title: 'A', layer: 0 },
    { pid: 10, window_id: 12, title: 'B', layer: 0 },
  ]);
  await assert.rejects(
    f.provider.call('get_app_state', { app: 'SharedName' }, context()),
    /ambiguous/,
  );
  assert.equal(f.calls.filter((c) => c.tool === 'get_window_state').length, 0);
  await f.provider.close();
});
test('a closed window is not replaced by its sibling', async () => {
  const f = fixture();
  const state = await f.provider.call(
    'get_app_state',
    { app: { pid: 9, windowId: 11 } },
    context(),
  );
  f.setWindows([{ pid: 9, window_id: 12, title: 'B', layer: 0 }]);
  await assert.rejects(
    f.provider.call('click', { app: state.app, element_index: 2 }, context()),
    /closed/,
  );
  assert.equal(f.calls.filter((c) => c.tool === 'click').length, 0);
  await f.provider.close();
});
test('observation in a sibling wrapper invalidates its prior index map', async () => {
  const f = fixture();
  const a = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('click', { app: a.app, element_index: 2 }, context()),
    /latest snapshot/,
  );
  await f.provider.close();
});
test('unsupported paste rejects before any provider operation, without weak typing substitute', async () => {
  const f = fixture();
  for (const method of ['paste'])
    await assert.rejects(
      f.provider.call(method, { app: 'fixture', text: 'x' }, context()),
      /unsupported_capability/,
    );
  assert.equal(f.calls.length, 0);
  await f.provider.close();
});
test('coordinate action refuses even with capture when coordinate policy is deny', async () => {
  const f = fixture({ coordinatePolicy: 'deny' });
  const a = await f.provider.call(
    'get_app_state',
    { app: { pid: 9, windowId: 11 }, includeScreenshot: true },
    context(),
  );
  await assert.rejects(
    f.provider.call('click', { app: a.app, x: 10, y: 20 }, context()),
    /Coordinate input is disabled/,
  );
  assert.equal(f.calls.filter((c) => c.tool === 'click').length, 0);
  await f.provider.close();
});
test('coordinate actions require observation and configured coordinate permission', async () => {
  const f = fixture();
  const a = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('click', { app: a.app, x: 1, y: 2 }, context()),
    /fresh screenshot/,
  );
  const b = await f.provider.call(
    'get_app_state',
    { app: a.app, includeScreenshot: true },
    context(),
  );
  await f.provider.call('click', { app: b.app, x: 1, y: 2 }, context());
  assert.equal(f.calls.find((c) => c.tool === 'click').args.capture_id, 'capture-2');
  await f.provider.close();
});
test('revocation invalidates app handles and admission after a suspended observation', async () => {
  const f = fixture();
  const a = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await f.provider.revoke();
  await assert.rejects(
    f.provider.call('click', { app: a.app, element_index: 2 }, context()),
    /Stale upstream target/,
  );
  let entered, release;
  const started = new Promise((r) => (entered = r)),
    held = new Promise((r) => (release = r));
  const original = f.client.call;
  f.client.call = async (tool, args) => {
    if (tool === 'list_apps') {
      entered();
      await held;
    }
    return original(tool, args);
  };
  const read = f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await started;
  await f.provider.revoke();
  release();
  await assert.rejects(read, /retired execution/);
  assert.equal(f.calls.filter((c) => c.tool === 'click').length, 0);
  await f.provider.close();
});
test('upstream application allowlist is checked before observation or launch', async () => {
  const f = fixture(),
    p = new UpstreamNativeProvider({ command: '/unused', selectedApps: ['different'] }, f.client);
  await assert.rejects(
    p.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context()),
    /outside/,
  );
  assert.equal(
    f.calls.filter((c) => ['launch_app', 'get_window_state'].includes(c.tool)).length,
    0,
  );
  await p.close();
});
test('diff preference never installs a partial row map as the persistent token map', async () => {
  const f = fixture();
  const a = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await f.provider.call('get_app_state', { app: a.app, disableDiff: false }, context());
  assert.ok(
    f.calls.filter((c) => c.tool === 'get_window_state').every((c) => c.args.since === undefined),
  );
  await f.provider.call('click', { app: a.app, element_index: 2 }, context());
  assert.equal(f.calls.find((c) => c.tool === 'click').args.element_token, 's00000002:2');
  await f.provider.close();
});

test('persistent selection maps the latest token and preserves all matching options', async () => {
  const f = fixture(),
    runtime = new Runtime(f.provider);
  try {
    assert.equal(
      (await runtime.execute('var editor=await cua.getApp({pid:9,windowId:11});')).isError,
      undefined,
    );
    for (const kind of ['text', 'cursor_before', 'cursor_after']) {
      const result = await runtime.execute(
        `await editor.selectText(1,'cat',{prefix:'The ',suffix:' ran',selectionType:'${kind}'});`,
      );
      assert.equal(result.isError, undefined, JSON.stringify(result));
    }
    assert.deepEqual(
      f.calls.filter((c) => c.tool === 'select_text').map((c) => c.args),
      ['text', 'cursor_before', 'cursor_after'].map((selection_type) => ({
        element_token: 's00000001:1',
        text: 'cat',
        prefix: 'The ',
        suffix: ' ran',
        selection_type,
      })),
    );
  } finally {
    await runtime.close();
  }
});
test('older Drivers advertise no selection and never receive substitute input', async () => {
  const f = fixture();
  f.setSelection(false);
  const app = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  assert.equal(app.capabilities.selectText, false);
  await assert.rejects(
    f.provider.call('select_text', { app: app.app, element_index: 1, text: 'cat' }, context()),
    /unsupported_capability/,
  );
  assert.equal(
    f.calls.filter((c) =>
      ['select_text', 'click', 'press_key', 'hotkey', 'type_text', 'set_value'].includes(c.tool),
    ).length,
    0,
  );
  await f.provider.close();
});
test('selection requires an observed row and cannot reuse a sibling snapshot', async () => {
  const f = fixture();
  const app = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('select_text', { app: app.app, element_index: 88, text: 'cat' }, context()),
    NoDispatchError,
  );
  await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('select_text', { app: app.app, element_index: 1, text: 'cat' }, context()),
    NoDispatchError,
  );
  assert.equal(f.calls.filter((c) => c.tool === 'select_text').length, 0);
  await f.provider.close();
});
test('selection rejects malformed or wrong-target receipts and never retries', async () => {
  for (const patch of [
    { verified: false },
    { pid: 10 },
    { window_id: 12 },
    { element_index: 2 },
    { selected_text: 'dog' },
    { range: { location: 7, length: 3 } },
    { match_range: { location: 6, length: 4 } },
    { selection_type: 'cursor_after' },
  ]) {
    const f = fixture(),
      base = f.client.call;
    f.client.call = async (tool, args) => {
      const r = await base(tool, args);
      if (tool === 'select_text') Object.assign(r.structuredContent, patch);
      return r;
    };
    const app = await f.provider.call(
      'get_app_state',
      { app: { pid: 9, windowId: 11 } },
      context(),
    );
    await assert.rejects(
      f.provider.call('select_text', { app: app.app, element_index: 1, text: 'cat' }, context()),
      /effects may be unknown/,
    );
    assert.equal(f.calls.filter((c) => c.tool === 'select_text').length, 1);
    await f.provider.close();
  }
});
test('pre-write selection refusals differ from a failed post-write verification', async () => {
  for (const [code, effect] of [
    ['ambiguous_text_match', 'refused'],
    ['text_not_found', 'refused'],
    ['selection_not_settable', 'refused'],
    ['selection_not_applied', 'unverified'],
    ['selection_not_applied', 'refused'],
  ]) {
    const f = fixture(),
      base = f.client.call;
    f.client.call = async (tool, args) => {
      const r = await base(tool, args);
      return tool === 'select_text'
        ? { content: [], isError: true, structuredContent: { code, effect } }
        : r;
    };
    const app = await f.provider.call(
      'get_app_state',
      { app: { pid: 9, windowId: 11 } },
      context(),
    );
    await assert.rejects(
      f.provider.call('select_text', { app: app.app, element_index: 1, text: 'cat' }, context()),
      (e) =>
        e instanceof NoDispatchError === (code !== 'selection_not_applied') &&
        e.message.includes(code),
    );
    assert.equal(f.calls.filter((c) => c.tool === 'select_text').length, 1);
    await f.provider.close();
  }
});
test('retirement during target validation fences selection dispatch', async () => {
  const f = fixture();
  const app = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  let entered, release;
  const started = new Promise((r) => (entered = r)),
    held = new Promise((r) => (release = r)),
    base = f.client.call;
  f.client.call = async (tool, args) => {
    if (tool === 'list_windows') {
      entered();
      await held;
    }
    return base(tool, args);
  };
  const operation = f.provider.call(
    'select_text',
    { app: app.app, element_index: 1, text: 'cat' },
    context(),
  );
  await started;
  await f.provider.revoke();
  release();
  await assert.rejects(operation, /retired execution/);
  assert.equal(f.calls.filter((c) => c.tool === 'select_text').length, 0);
  await f.provider.close();
});

test('late selection completion after Stop is uncertain and is never replayed', async () => {
  const f = fixture();
  const app = await f.provider.call('get_app_state', { app: { pid: 9, windowId: 11 } }, context());
  let entered, release;
  const started = new Promise((r) => (entered = r)),
    held = new Promise((r) => (release = r)),
    base = f.client.call;
  f.client.call = async (tool, args) => {
    const result = await base(tool, args);
    if (tool === 'select_text') {
      entered();
      await held;
    }
    return result;
  };
  const operation = f.provider.call(
    'select_text',
    { app: app.app, element_index: 1, text: 'cat' },
    context(),
  );
  await started;
  await f.provider.revoke();
  release();
  await assert.rejects(operation, /effects may be unknown/);
  assert.equal(f.calls.filter((c) => c.tool === 'select_text').length, 1);
  await f.provider.close();
});
