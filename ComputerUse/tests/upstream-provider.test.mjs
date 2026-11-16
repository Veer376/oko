import test from 'node:test';
import assert from 'node:assert/strict';
import { UpstreamNativeProvider } from '../dist/native/provider.js';
import { Runtime } from '../dist/runtime/runtime.js';
import { NoDispatchError, NativeOperationError } from '../dist/native/contract.js';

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
async function observe(provider, { app, include_screenshot = false, ...options }, ctx) {
  const binding = await provider.call('get_app', { app }, ctx);
  const observed = await provider.call(
    'get_app_state',
    {
      app: binding.handle,
      include_accessibility_tree: true,
      include_screenshot,
      options,
    },
    ctx,
  );
  return { ...binding, ...observed };
}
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
    hasTool: (name) => name !== 'run_script' && (name !== 'select_text' || selection),
    async call(tool, args) {
      calls.push({ tool, args });
      let value = {
        effect: 'unverifiable',
        route: 'accessibility',
        delivery: { mode: 'background' },
      };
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
      (
        await runtime.execute(
          'let app=await cua.getApp({pid:9,windowId:11});await app.getAXState({emit:false});let data={answer:41};',
        )
      ).isError,
      undefined,
    );
    const r = await runtime.execute('nodeRepl.write(data.answer+1);await app.click(2);');
    assert.equal(r.isError, undefined);
    assert.equal(r.content[0].text, '42');
    assert.deepEqual(f.calls.find((c) => c.tool === 'click').args, {
      element_token: 's00000001:2',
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
test('a name bind pins the frontmost on-screen window across focus changes and refuses after close', async (t) => {
  const f = fixture();
  const other = { pid: 9, window_id: 11, title: 'A', layer: 0, is_on_screen: true, z_index: 1 };
  const chosen = { pid: 9, window_id: 12, title: 'B', layer: 0, is_on_screen: true, z_index: 2 };
  const offscreen = {
    pid: 9,
    window_id: 13,
    title: 'C',
    layer: 0,
    is_on_screen: false,
    z_index: 9,
  };
  f.setWindows([offscreen, other, chosen]);
  const runtime = new Runtime(f.provider);
  t.after(() => runtime.close());

  const first = await runtime.execute('let app = await cua.getApp("Fixture");');
  assert.equal(first.isError, undefined);
  assert.equal(first.content.length, 0);
  f.setWindows([{ ...other, z_index: 8 }, offscreen, { ...chosen, z_index: 1 }]);

  const followup = await runtime.execute('await app.getAXState(); await app.typeText("draft");');
  assert.equal(followup.isError, undefined);
  assert.equal(JSON.parse(followup.content[0].text).window_id, 12);
  assert.deepEqual(
    f.calls
      .filter(({ tool }) => tool === 'get_window_state')
      .map(({ args }) => [args.pid, args.window_id]),
    [[9, 12]],
  );
  assert.deepEqual(f.calls.find(({ tool }) => tool === 'type_text').args, {
    pid: 9,
    window_id: 12,
    text: 'draft',
    delivery_mode: 'background',
  });

  f.setWindows([other, offscreen]);
  const afterClose = await runtime.execute('await app.typeText("do not reroute");');
  assert.equal(afterClose.isError, true);
  assert.equal(afterClose.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(f.calls.filter(({ tool }) => tool === 'type_text').length, 1);
});
test('a single on-screen window needs no stacking data even if its title is empty', async (t) => {
  const f = fixture();
  t.after(() => f.provider.close());
  f.setWindows([
    { pid: 9, window_id: 11, title: 'Hidden', layer: 0, is_on_screen: false },
    { pid: 9, window_id: 12, title: '', layer: 0, is_on_screen: true },
    { pid: 9, window_id: 13, title: 'Overlay', layer: 1, is_on_screen: true, z_index: 10 },
  ]);
  const observed = await observe(f.provider, { app: 'Fixture' }, context());
  assert.equal(observed.state.window_id, 12);
});
test('inconclusive ranking returns exact candidates without reading or acting on a window', async (t) => {
  const f = fixture();
  t.after(() => f.provider.close());
  const a = { pid: 9, window_id: 11, title: 'A', layer: 0 };
  const b = { pid: 9, window_id: 12, title: 'B', layer: 0 };
  for (const windows of [
    [a, { ...b, is_on_screen: true, z_index: 4 }],
    [
      { ...a, is_on_screen: true, z_index: 4 },
      { ...b, is_on_screen: true },
    ],
    [
      { ...a, is_on_screen: true, z_index: 4 },
      { ...b, is_on_screen: true, z_index: 4 },
    ],
    [
      { ...a, is_on_screen: false, z_index: 1 },
      { ...b, is_on_screen: false, z_index: 2 },
    ],
  ]) {
    f.setWindows(windows);
    await assert.rejects(observe(f.provider, { app: 'fixture' }, context()), (error) => {
      assert.ok(
        error instanceof NoDispatchError ||
          (error instanceof NativeOperationError && error.noInput),
      );
      assert.match(error.message, /no clear frontmost window/);
      assert.match(error.message, /"pid":9,"windowId":11,"title":"A"/);
      assert.match(error.message, /"pid":9,"windowId":12,"title":"B"/);
      return true;
    });
  }
  assert.deepEqual([...new Set(f.calls.map(({ tool }) => tool))], ['list_apps', 'list_windows']);

  const exact = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  assert.equal(exact.state.window_id, 11);
});
test('a plain app name binds and pins the window when the driver reports a bidi mark', async () => {
  const f = fixture();
  f.setApps([{ pid: 9, bundle_id: 'fixture', name: '\u200eWhatsApp', running: true }]);
  f.setWindows([{ pid: 9, window_id: 11, title: '\u200eWhatsApp', layer: 0 }]);
  const state = await observe(f.provider, { app: 'WhatsApp' }, context());
  assert.equal(state.state.window_id, 11);
  assert.deepEqual(
    f.calls.map(({ tool }) => tool),
    ['list_apps', 'list_windows', 'list_apps', 'list_windows', 'get_window_state'],
  );
  assert.equal(f.calls.at(-1).args.pid, 9);
  assert.equal(f.calls.at(-1).args.window_id, 11);
});

test('literal names, bundle IDs and paths win over a display-name fallback', async () => {
  const f = fixture();
  const bundleId = 'test.fixture';
  const launchPath = '/Applications/Fixture.app';
  f.setApps([
    { pid: 9, bundle_id: bundleId, launch_path: launchPath, name: 'Fixture', running: true },
    ...['Fixture', bundleId, launchPath].map((name, index) => ({
      pid: 10 + index,
      name: '\u200e' + name,
      running: true,
    })),
  ]);
  f.setWindows([{ pid: 9, window_id: 11, title: 'Fixture', layer: 0 }]);
  for (const app of ['Fixture', bundleId, launchPath]) {
    const state = await observe(f.provider, { app }, context());
    assert.equal(state.state.window_id, 11);
  }
  assert.equal(f.calls.filter(({ tool }) => tool === 'list_windows').length, 6);
  assert.ok(
    f.calls.filter(({ tool }) => tool === 'list_windows').every(({ args }) => args.pid === 9),
  );
});

test('ambiguous bidi display names refuse before selecting a process or window', async () => {
  const f = fixture({ selectedApps: ['fixture'] });
  f.setApps([
    { pid: 9, bundle_id: 'fixture', name: '\u200eFixture', running: true },
    { pid: 10, bundle_id: 'other', name: '\u200fFixture', running: false },
  ]);
  await assert.rejects(
    observe(f.provider, { app: 'Fixture' }, context()),
    /App display name is ambiguous/,
  );
  assert.deepEqual(
    f.calls.map(({ tool }) => tool),
    ['list_apps'],
  );
});

test('a bidi display-name match still requires an allowed bundle ID', async () => {
  const f = fixture({ selectedApps: ['other'] });
  f.setApps([{ pid: 9, bundle_id: 'fixture', name: '\u200eFixture', running: false }]);
  await assert.rejects(
    observe(f.provider, { app: 'Fixture' }, context()),
    /outside the configured upstream app scope/,
  );
  assert.deepEqual(
    f.calls.map(({ tool }) => tool),
    ['list_apps'],
  );
});

test('a duplicate helper name resolves only the unique running window owner', async () => {
  const f = fixture();
  f.setApps([
    { pid: 9, bundle_id: 'fixture', name: 'SharedName', running: true },
    { pid: 10, bundle_id: 'fixture.cli', name: 'SharedName', running: true },
  ]);
  f.setWindows([{ pid: 9, window_id: 11, title: 'A', layer: 0 }]);
  const state = await observe(f.provider, { app: 'SharedName' }, context());
  assert.equal(state.state.window_id, 11);
  await f.provider.call('click', { app: state.handle, target: 2 }, context());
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
  await assert.rejects(observe(f.provider, { app: 'SharedName' }, context()), /ambiguous/);
  assert.equal(f.calls.filter((c) => c.tool === 'get_window_state').length, 0);
  await f.provider.close();
});
test('a closed window is not replaced by its sibling', async () => {
  const f = fixture();
  const state = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  f.setWindows([{ pid: 9, window_id: 12, title: 'B', layer: 0 }]);
  await assert.rejects(
    f.provider.call('click', { app: state.handle, target: 2 }, context()),
    /closed/,
  );
  assert.equal(f.calls.filter((c) => c.tool === 'click').length, 0);
  await f.provider.close();
});
test('observation in a sibling wrapper invalidates its prior index map', async () => {
  const f = fixture();
  const a = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('click', { app: a.handle, target: 2 }, context()),
    /latest snapshot/,
  );
  await f.provider.close();
});
test('removed paste cannot dispatch or substitute input', async (t) => {
  const f = fixture(),
    runtime = new Runtime(f.provider);
  t.after(() => runtime.close());
  await runtime.execute('var app=await cua.getApp({pid:9,windowId:11})');
  assert.equal((await runtime.execute('await app.paste("do not type")')).isError, true);
  assert.equal(
    f.calls.some((c) => ['paste', 'type_text', 'set_value'].includes(c.tool)),
    false,
  );
});
test('coordinate action refuses even with capture when coordinate policy is deny', async () => {
  const f = fixture({ coordinatePolicy: 'deny' });
  const a = await observe(
    f.provider,
    { app: { pid: 9, windowId: 11 }, include_screenshot: true },
    context(),
  );
  await assert.rejects(
    f.provider.call('click', { app: a.handle, target: [10, 20] }, context()),
    /Coordinate input is disabled/,
  );
  assert.equal(f.calls.filter((c) => c.tool === 'click').length, 0);
  await f.provider.close();
});
test('coordinate actions require observation and configured coordinate permission', async () => {
  const f = fixture({ coordinatePolicy: 'allow' });
  const a = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('click', { app: a.handle, target: [1, 2] }, context()),
    /fresh screenshot/,
  );
  await f.provider.call(
    'get_app_state',
    { app: a.handle, include_accessibility_tree: false, include_screenshot: true },
    context(),
  );
  await f.provider.call('click', { app: a.handle, target: [1, 2] }, context());
  assert.equal(f.calls.find((c) => c.tool === 'click').args.capture_id, 'capture-2');
  await f.provider.close();
});
test('revocation invalidates app handles and admission after a suspended observation', async () => {
  const f = fixture();
  const a = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  await f.provider.revoke();
  await assert.rejects(
    f.provider.call('click', { app: a.handle, target: 2 }, context()),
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
  const read = observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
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
  await assert.rejects(observe(p, { app: { pid: 9, windowId: 11 } }, context()), /outside/);
  assert.equal(
    f.calls.filter((c) => ['launch_app', 'get_window_state'].includes(c.tool)).length,
    0,
  );
  await p.close();
});
test('repeated AX reads request full maps and replace indexed targets', async () => {
  const f = fixture();
  const a = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  await f.provider.call(
    'get_app_state',
    { app: a.handle, include_accessibility_tree: true, include_screenshot: false },
    context(),
  );
  assert.ok(
    f.calls.filter((c) => c.tool === 'get_window_state').every((c) => c.args.since === undefined),
  );
  await f.provider.call('click', { app: a.handle, target: 2 }, context());
  assert.equal(f.calls.find((c) => c.tool === 'click').args.element_token, 's00000002:2');
  await f.provider.close();
});

test('persistent selection maps the latest token and preserves all matching options', async () => {
  const f = fixture(),
    runtime = new Runtime(f.provider);
  try {
    assert.equal(
      (
        await runtime.execute(
          'var editor=await cua.getApp({pid:9,windowId:11});await editor.getAXState({emit:false});',
        )
      ).isError,
      undefined,
    );
    for (const kind of ['text', 'cursor_before', 'cursor_after']) {
      const result = await runtime.execute(
        `await editor.selectText(1,'cat',{prefix:'The ',suffix:' ran',selection_type:'${kind}'});`,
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
  const app = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  assert.equal(app.capabilities.selectText, false);
  await assert.rejects(
    f.provider.call('select_text', { app: app.handle, target: 1, text: 'cat' }, context()),
    /Driver does not expose select_text; no input sent/,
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
  const app = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('select_text', { app: app.handle, target: 88, text: 'cat' }, context()),
    NoDispatchError,
  );
  await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
  await assert.rejects(
    f.provider.call('select_text', { app: app.handle, target: 1, text: 'cat' }, context()),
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
    const app = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
    await assert.rejects(
      f.provider.call('select_text', { app: app.handle, target: 1, text: 'cat' }, context()),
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
    const app = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
    await assert.rejects(
      f.provider.call('select_text', { app: app.handle, target: 1, text: 'cat' }, context()),
      (e) =>
        e instanceof NativeOperationError &&
        e.noInput === (code !== 'selection_not_applied') &&
        e.message.includes(code),
    );
    assert.equal(f.calls.filter((c) => c.tool === 'select_text').length, 1);
    await f.provider.close();
  }
});
test('retirement during target validation fences selection dispatch', async () => {
  const f = fixture();
  const app = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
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
    { app: app.handle, target: 1, text: 'cat' },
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
  const app = await observe(f.provider, { app: { pid: 9, windowId: 11 } }, context());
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
    { app: app.handle, target: 1, text: 'cat' },
    context(),
  );
  await started;
  await f.provider.revoke();
  release();
  await assert.rejects(operation, /effects may be unknown/);
  assert.equal(f.calls.filter((c) => c.tool === 'select_text').length, 1);
  await f.provider.close();
});

test('a bounded AX retry reaches the driver and exposes a field past the default budget', async (t) => {
  const f = fixture();
  const call = f.client.call.bind(f.client);
  f.client.call = async (tool, args) => {
    const result = await call(tool, args);
    if (tool !== 'get_window_state') return result;
    if ((args.max_elements ?? 250) >= 251) {
      result.structuredContent.tree_markdown = '- [251] AXTextArea "Note composer"';
      result.structuredContent.elements = [{ element_index: 251 }];
    } else {
      result.structuredContent.tree_markdown =
        '⚠️ PARTIAL TREE: the max_elements node budget ran out after 250 node(s) (1 discovered but not visited). Every element listed is real; elements after the cut are missing. If the element you need is absent, retry with a larger max_elements or narrow with query / max_depth.';
    }
    return result;
  };
  const runtime = new Runtime(f.provider);
  t.after(() => runtime.close());
  const initial = await runtime.execute(
    'let app = await cua.getApp({pid:9,windowId:11});await app.getAXState()',
  );
  assert.match(JSON.parse(initial.content[0].text).tree_markdown, /PARTIAL TREE/);
  const retry = await runtime.execute('await app.getAXState({max_elements:1000})');
  assert.match(
    JSON.parse(retry.content[0].text).tree_markdown,
    /\[251\] AXTextArea "Note composer"/,
  );
  const reads = f.calls.filter(({ tool }) => tool === 'get_window_state');
  assert.deepEqual(
    reads.map(({ args }) => args.max_elements),
    [undefined, 1000],
  );
  assert.ok(reads.every(({ args }) => args.pid === 9 && args.window_id === 11));
  for (const option of ['0', '1001', '2.5', '"1000"']) {
    const rejected = await runtime.execute('await app.getAXState({max_elements:' + option + '})');
    assert.equal(rejected.isError, true);
  }
  assert.equal(f.calls.filter(({ tool }) => tool === 'get_window_state').length, 2);
});

test('selector search uses the Driver matcher on the pinned window and refreshes action rows', async (t) => {
  const f = fixture();
  const original = f.client.call.bind(f.client);
  const hasTool = f.client.hasTool.bind(f.client);
  f.client.hasTool = (name) => name === 'run_script' || hasTool(name);
  const needle = 'Note"); throw Error("not executable"); //';
  let mode = 'match';
  f.client.call = async (tool, args) => {
    if (tool !== 'run_script') return original(tool, args);
    f.calls.push({ tool, args });
    assert.equal(args.timeout_ms, 8000);
    assert.equal(args.max_calls, 8);
    assert.equal(
      args.script,
      'const app = await cua.getApp({"pid":9,"windowId":11});' +
        'return {pid: app.pid, windowId: app.windowId, matches: await app.query(' +
        JSON.stringify({ role: 'text field', name: needle }) +
        ')};',
    );
    return {
      structuredContent: {
        ok: true,
        value: {
          pid: 9,
          windowId: 11,
          matches:
            mode === 'empty'
              ? []
              : [
                  {
                    window: { window_id: mode === 'wrong' ? 12 : 11 },
                    element_token: 's00000100:251',
                    role: 'text field',
                    label: 'Note',
                  },
                  { window: { window_id: 11 }, display_only: true, value: 'Note instructions' },
                ],
        },
      },
    };
  };
  const runtime = new Runtime(f.provider);
  t.after(() => runtime.close());
  assert.equal(
    (
      await runtime.execute(
        'let app = await cua.getApp({pid:9,windowId:11});let sibling = await cua.getApp({pid:9,windowId:11});',
      )
    ).isError,
    undefined,
  );
  const query = 'await app.query(' + JSON.stringify({ role: 'text field', name: needle }) + ')';
  const searched = await runtime.execute(query);
  assert.equal(searched.isError, undefined);
  const matches = JSON.parse(searched.content[0].text).matches;
  assert.equal(matches[0].element_token, 's00000100:251');
  assert.equal(matches[0].label, 'Note');
  assert.equal(matches[1].value, 'Note instructions');
  assert.equal(matches[1].display_only, true);
  assert.equal((await runtime.execute('await sibling.click(2)')).isError, true);
  assert.equal((await runtime.execute('await app.click(251)')).isError, undefined);
  assert.equal(f.calls.find(({ tool }) => tool === 'click').args.element_token, 's00000100:251');
  mode = 'wrong';
  assert.equal((await runtime.execute(query)).isError, true);
  assert.equal((await runtime.execute('await app.click(251)')).isError, true);
  mode = 'empty';
  const missed = await runtime.execute(query);
  assert.deepEqual(JSON.parse(missed.content[0].text), { matches: [], completeness: 'unknown' });
  assert.equal((await runtime.execute('await app.query({pid:123})')).isError, true);
  assert.equal((await runtime.execute('await app.query({})')).isError, true);
  assert.equal(f.calls.filter(({ tool }) => tool === 'run_script').length, 3);
  assert.equal(f.calls.filter(({ tool }) => tool === 'click').length, 1);
});

test('AX substring filter forwards the query and reports a partial miss without claiming absence', async (t) => {
  const f = fixture();
  const original = f.client.call.bind(f.client);
  f.client.call = async (tool, args) => {
    const result = await original(tool, args);
    if (tool === 'get_window_state' && args.query) {
      Object.assign(result.structuredContent, {
        elements: [],
        tree_markdown: 'No matching rows',
        truncated: true,
        elements_complete: false,
      });
    }
    return result;
  };
  const runtime = new Runtime(f.provider);
  t.after(() => runtime.close());
  await runtime.execute('let app = await cua.getApp({pid:9,windowId:11})');
  const filtered = await runtime.execute(
    'await app.getAXState({query:"Composer",max_elements:1000})',
  );
  assert.equal(filtered.isError, undefined);
  assert.equal(JSON.parse(filtered.content[0].text).elements_complete, false);
  const last = f.calls.filter(({ tool }) => tool === 'get_window_state').at(-1);
  assert.deepEqual(last.args, {
    pid: 9,
    window_id: 11,
    include_accessibility_tree: true,
    include_screenshot: false,
    tree_format: 'both',
    query: 'Composer',
    max_elements: 1000,
  });
  assert.equal((await runtime.execute('await app.click(2)')).isError, true);
  assert.equal((await runtime.execute('await app.query({name:"Composer"})')).isError, true);
  assert.equal(
    f.calls.some(({ tool }) => ['click', 'run_script'].includes(tool)),
    false,
  );
});
