import test from 'node:test';
import assert from 'node:assert/strict';
import { Runtime } from '../dist/runtime/runtime.js';
import { UpstreamNativeProvider } from '../dist/native/provider.js';
import { sanitizeDiagnosticEvent } from '../dist/diagnostics/journal.js';
const png =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j6XcAAAAASUVORK5CYII=';
const text = (r) =>
  r.content
    .filter((p) => p.type === 'text')
    .map((p) => p.text)
    .join('\n');
function fixture(t) {
  const calls = [];
  let epoch = 0;
  const settings = {
    response: {
      structuredContent: {
        effect: 'suspected_noop',
        route: 'accessibility',
        delivery: { mode: 'background' },
        hint: 'Inspect',
        escalation: { target: 'pixel', reason: 'suspected_noop' },
      },
    },
    failRead: false,
    preserve: true,
    long: 'x'.repeat(512) + 'identity suffix',
  };
  const client = {
    hasTool: () => true,
    async revoke() {},
    async close() {},
    async call(tool, args) {
      calls.push({ tool, args });
      if (tool === 'list_apps')
        return {
          structuredContent: {
            apps: [{ pid: 9, bundle_id: 'fixture', name: 'Fixture', running: true }],
          },
        };
      if (tool === 'list_windows' && settings.failWindowValidation)
        throw Error('inventory unavailable');
      if (tool === 'list_windows')
        return {
          structuredContent: { windows: [{ pid: 9, window_id: 11, title: 'A', layer: 0 }] },
        };
      if (tool === 'get_window_state') {
        if (settings.failRead) throw Error('read failed');
        if (settings.observation) return settings.observation;
        const tree = args.include_accessibility_tree;
        if (tree || !epoch || !settings.preserve) epoch++;
        const sid = 's' + String(epoch).padStart(8, '0');
        return {
          structuredContent: {
            pid: 9,
            window_id: 11,
            snapshot_id: sid,
            ...(args.include_screenshot ? { capture_id: 'capture-' + epoch } : {}),
            ...(!tree && settings.preserve ? { screenshot_refreshed_snapshot: true } : {}),
            elements: tree
              ? [
                  {
                    element_index: 1,
                    element_token: sid + ':1',
                    label: 'Search',
                    value: settings.long,
                    actions: ['AXPress'],
                  },
                ]
              : [],
            elements_complete: false,
            tree_markdown: tree ? '- [1] AXTextField Search' : '',
          },
          content: args.include_screenshot
            ? [{ type: 'image', mimeType: 'image/png', data: png }]
            : [],
        };
      }
      if (tool === 'run_script')
        return {
          structuredContent: {
            ok: true,
            value: {
              pid: 9,
              windowId: 11,
              matches: [
                {
                  window: { window_id: 11 },
                  element_token: 's00000099:1',
                  identifier: 'i'.repeat(300),
                  label: settings.long,
                  value: settings.long,
                  ancestor_labels: ['Workspace'],
                  frame: { x: 1, y: 2, w: 3, h: 4 },
                },
              ],
            },
          },
        };
      if (args.clickCount !== undefined)
        return {
          isError: true,
          structuredContent: {
            status: 'refused',
            refusal: { code: 'invalid_arguments', message: 'Unknown native argument' },
          },
        };
      return settings.response;
    },
  };
  const runtime = new Runtime(
    new UpstreamNativeProvider({ command: '/unused', coordinatePolicy: 'allow' }, client),
  );
  t.after(() => runtime.close());
  const run = async (code) => {
    const r = await runtime.execute(code);
    assert.equal(r.isError, undefined, text(r));
    return r;
  };
  return { runtime, calls, settings, run, bind: () => run('var app=await cua.getApp("Fixture")') };
}
test('binding is metadata-only and screenshot reads preserve only proven rows', async (t) => {
  const f = fixture(t);
  assert.equal((await f.bind()).content.length, 0);
  assert.equal(
    f.calls.some((c) => c.tool === 'get_window_state'),
    false,
  );
  const metadata = JSON.parse(text(await f.run('nodeRepl.write(app.capabilities)')));
  assert.equal(metadata.delivery, 'background_only');
  assert.equal(metadata.doubleClick, true);
  const ax = JSON.parse(text(await f.run('nodeRepl.write(await app.getAXState({emit:false}))')));
  assert.equal(ax.elements[0].value, f.settings.long);
  await f.run(
    'await app.getScreenshot({emit:false});await app.click(1);await app.getAXStateAndScreenshot({emit:false})',
  );
  assert.deepEqual(
    f.calls
      .filter((c) => c.tool === 'get_window_state')
      .map((c) => [c.args.include_accessibility_tree, c.args.include_screenshot]),
    [
      [true, false],
      [false, true],
      [true, true],
    ],
  );
  f.settings.preserve = false;
  await f.run('await app.getScreenshot({emit:false})');
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
});
test('target intent, double-click, literal plus and scroll units survive', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXStateAndScreenshot({emit:false})');
  await f.run(
    'await app.typeText("q","s00000001:1",{delay_ms:5});await app.pressKey("+",1);await app.hotkey(["cmd","+"],1);await app.click(1,{action:"press"});await app.doubleClick(1);await app.doubleClick([4,5]);await app.scroll(1,"down");await app.scroll(1,"up",2,{by:"page"})',
  );
  const type = f.calls.find((c) => c.tool === 'type_text').args;
  assert.equal(type.element_token, 's00000001:1');
  assert.equal(type.delay_ms, 5);
  assert.equal(f.calls.find((c) => c.tool === 'press_key').args.key, '+');
  assert.deepEqual(f.calls.find((c) => c.tool === 'hotkey').args.keys, ['cmd', '+']);
  assert.equal(f.calls.find((c) => c.tool === 'double_click').args.element_token, 's00000001:1');
  assert.equal(
    f.calls.find((c) => c.tool === 'click' && c.args.count === 2).args.capture_id,
    'capture-1',
  );
  const scroll = f.calls.filter((c) => c.tool === 'scroll');
  assert.equal(scroll[0].args.by, undefined);
  assert.equal(scroll[0].args.amount, undefined);
  assert.equal(scroll[1].args.by, 'page');
  assert.equal(scroll[1].args.amount, 2);
});
test('query keeps native fields and rejects stale/sibling tokens', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXState({emit:false})');
  const q = JSON.parse(
    text(await f.run('nodeRepl.write(await app.query({name:"Search"},{emit:false}))')),
  );
  assert.equal(q.matches[0].value, f.settings.long);
  assert.equal(q.matches[0].identifier.length, 300);
  assert.deepEqual(q.matches[0].ancestor_labels, ['Workspace']);
  assert.ok(q.matches[0].frame);
  await f.run('await app.click("s00000099:1")');
  assert.equal((await f.runtime.execute('await app.click("s00000001:1")')).isError, true);
  await f.run('var sibling=await cua.getApp("Fixture");await sibling.getAXState({emit:false})');
  assert.equal((await f.runtime.execute('await app.click("s00000099:1")')).isError, true);
});
test('native partial results and refusals survive returned values, errors and receipts without journal leaks', async (t) => {
  const f = fixture(t);
  await f.bind();
  f.settings.response = {
    structuredContent: {
      effect: 'partial',
      route: 'synthetic_events',
      delivery: { mode: 'background', delivered_count: 2 },
      summary: 'PRIVATE_EVIDENCE',
    },
  };
  const r = await f.run('nodeRepl.write(await app.typeText("hello"))');
  assert.deepEqual(JSON.parse(text(r)), f.settings.response.structuredContent);
  const receipt = r.structuredContent.nativeCalls[0];
  assert.equal(receipt.deliveredCount, 2);
  assert.equal(receipt.result.summary, 'PRIVATE_EVIDENCE');
  assert.equal(
    JSON.stringify(sanitizeDiagnosticEvent({ event: 'native_receipt', ...receipt })).includes(
      'PRIVATE_EVIDENCE',
    ),
    false,
  );
  f.settings.response = {
    isError: true,
    structuredContent: {
      effect: 'refused',
      route: 'accessibility',
      error: { code: 'target_focus_unconfirmed', hint: 'Observe focus' },
    },
  };
  const caught = await f.run(
    'try{await app.pressKey("return")}catch(e){nodeRepl.write({code:e.code,hint:e.hint,result:e.nativeResult})}',
  );
  assert.equal(JSON.parse(text(caught)).code, 'target_focus_unconfirmed');
  assert.equal(caught.structuredContent.nativeCalls[0].outcome, 'refused');
  const failed = await f.runtime.execute('await app.pressKey("return")');
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.deepEqual(
    failed.structuredContent.nativeCalls[0].result,
    f.settings.response.structuredContent,
  );
});
test('scope and foreground overrides refuse; obsolete names reach native validation', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXState({emit:false})');
  for (const options of [
    { pid: 42 },
    { scope: 'desktop' },
    { session: 'other' },
    { element_token: 's99999999:1' },
    { delivery_mode: 'foreground' },
    { dispatch: 'foreground' },
    { coordinate_frame: 'desktop' },
    { debug_image_out: '/tmp/no' },
  ]) {
    const n = f.calls.filter((c) => c.tool === 'click').length;
    assert.equal(
      (await f.runtime.execute('await app.click(1,' + JSON.stringify(options) + ')')).isError,
      true,
    );
    assert.equal(f.calls.filter((c) => c.tool === 'click').length, n);
  }
  const bad = await f.runtime.execute('await app.click(1,{clickCount:2})');
  assert.equal(bad.isError, true);
  assert.equal(bad.structuredContent.error.delivery, 'not_dispatched');
  assert.equal(bad.structuredContent.nativeCalls[0].result.refusal.code, 'invalid_arguments');
  const removed = JSON.parse(
    text(
      await f.run(
        'nodeRepl.write([typeof app.paste,typeof app.drag,typeof app.performSecondaryAction,typeof cua.getState,typeof cua.initialize,typeof cua.computer])',
      ),
    ),
  );
  assert.deepEqual(removed, Array(6).fill('undefined'));
});
test('oversized and failed observations clear targets without truncating data', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXState({emit:false})');
  f.settings.long = 'x'.repeat(140000);
  const large = await f.runtime.execute('await app.getAXState({emit:false})');
  assert.equal(large.isError, true);
  assert.match(text(large), /narrower/);
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
  f.settings.long = 'short';
  await f.run('await app.getAXState({emit:false})');
  f.settings.failRead = true;
  assert.equal((await f.runtime.execute('await app.getAXState({emit:false})')).isError, true);
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
});

test('invalid explicit text and key targets cannot disappear in JSON or become focused input', async (t) => {
  const f = fixture(t);
  await f.bind();
  for (const target of [
    'null',
    '{}',
    'Symbol("invalid")',
    '()=>{}',
    '{toJSON(){return undefined}}',
    '[1]',
    '[0,NaN]',
    '1',
    '"s00000002:1"',
  ]) {
    for (const prefix of [
      'app.typeText("private",',
      'app.pressKey("return",',
      'app.hotkey(["cmd","a"],',
    ]) {
      assert.equal((await f.runtime.execute('await ' + prefix + target + ')')).isError, true);
    }
  }
  assert.deepEqual(
    f.calls.filter((c) => ['type_text', 'press_key', 'hotkey'].includes(c.tool)),
    [],
  );
  await f.run('await app.typeText("focus")');
  assert.deepEqual(f.calls.at(-1).args, {
    pid: 9,
    window_id: 11,
    text: 'focus',
    delivery_mode: 'background',
  });
});
test('unaddressable and degraded observations remain readable but confer no authority', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXStateAndScreenshot({emit:false})');
  const state = {
    pid: 9,
    window_id: 11,
    elements: [{ label: 'visible', display_only: true }],
    elements_complete: false,
    degraded_reason: 'px_capture_unavailable',
  };
  f.settings.observation = { structuredContent: state, content: [] };
  const both = await f.run('nodeRepl.write(await app.getAXStateAndScreenshot({emit:false}))');
  assert.deepEqual(JSON.parse(text(both)), { state });
  for (const target of ['1', '[1,2]'])
    assert.equal((await f.runtime.execute('await app.click(' + target + ')')).isError, true);
  const noImage = await f.runtime.execute('await app.getScreenshot({emit:false})');
  assert.match(text(noImage), /Screenshot unavailable/);
  assert.deepEqual(noImage.structuredContent.nativeCalls[0].result, state);
  f.settings.observation = {
    structuredContent: {
      ...state,
      snapshot_id: 's00000009',
      elements: [{ element_index: 1, element_token: 's00000003:1' }],
    },
  };
  assert.equal((await f.runtime.execute('await app.getAXState()')).isError, true);
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
});
test('exact query values with identical first 512 characters remain distinguishable', async (t) => {
  const f = fixture(t);
  await f.bind();
  const query =
    'var exact=(await app.query({name:"Search"},{emit:false})).matches[0];nodeRepl.write([exact.identifier,exact.value])';
  const before = JSON.parse(text(await f.run(query)));
  f.settings.long = 'x'.repeat(512) + 'another conversation';
  const after = JSON.parse(text(await f.run(query)));
  assert.equal(before[0], after[0]);
  assert.equal(before[1].slice(0, 512), after[1].slice(0, 512));
  assert.notEqual(before[1], after[1]);
  f.settings.long = 'x'.repeat(140000);
  assert.match(text(await f.runtime.execute(query)), /narrower/);
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
});
test('native focus refusal, incomplete typing, and lost acknowledgement have distinct receipts', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXState({emit:false})');
  const refusal = {
    code: 'target_focus_unconfirmed',
    effect: 'refused',
    dispatched: false,
    message: 'no key sent',
  };
  f.settings.response = { isError: true, structuredContent: refusal };
  const refused = await f.runtime.execute('await app.pressKey("return",1)');
  assert.equal(refused.structuredContent.error.delivery, 'not_dispatched');
  assert.deepEqual(refused.structuredContent.nativeCalls[0].result, refusal);
  const partial = {
    code: 'type_text_incomplete',
    effect: 'partial',
    requested_chars: 4,
    delivered_chars: 2,
    retry_from_character: 2,
    retryable: true,
  };
  f.settings.response = {
    isError: true,
    structuredContent: partial,
    content: [{ type: 'text', text: 'PRIVATE part of the field changed' }],
  };
  const incomplete = await f.runtime.execute('await app.typeText("abcd",1)');
  assert.equal(incomplete.structuredContent.error.delivery, 'dispatched');
  const [item] = incomplete.structuredContent.nativeCalls;
  assert.equal(item.deliveredCount, 2);
  assert.deepEqual(item.result, partial);
  assert.match(item.message, /PRIVATE/);
  assert.equal(
    JSON.stringify(sanitizeDiagnosticEvent({ event: 'native_receipt', ...item })).includes(
      'PRIVATE',
    ),
    false,
  );
  const unknown = { code: 'action_outcome_mismatch', execution_state: 'unknown' };
  f.settings.response = { isError: true, structuredContent: unknown };
  const lost = await f.runtime.execute('await app.typeText("abcd",1)');
  assert.equal(lost.structuredContent.error.delivery, 'unknown');
  assert.equal(lost.structuredContent.nativeCalls[0].outcome, 'unknown');
  assert.equal(f.calls.filter((c) => c.tool === 'type_text').length, 2);
});
test('driver read errors and native no-op evidence survive the public tool result', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXState({emit:false})');
  const noop = await f.run('nodeRepl.write(await app.click(1))');
  assert.deepEqual(JSON.parse(text(noop)), f.settings.response.structuredContent);
  assert.deepEqual(noop.structuredContent.nativeCalls[0].result, JSON.parse(text(noop)));
  const error = {
    code: 'window_owner_pid_mismatch',
    hint: 'Rebind the exact window',
    owner_pid: 20,
  };
  f.settings.observation = { isError: true, structuredContent: error };
  const failed = await f.runtime.execute('await app.getAXState()');
  assert.equal(failed.structuredContent.error.delivery, 'not_dispatched');
  assert.deepEqual(failed.structuredContent.nativeCalls[0].result, error);
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
});

test('a foreground option in an unsupported position never dispatches a double-click', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXState({emit:false})');
  const result = await f.runtime.execute('await app.doubleClick(1,{delivery_mode:"foreground"})');
  assert.equal(result.structuredContent.error.delivery, 'not_dispatched');
  assert.match(text(result), /extra argument/);
  assert.equal(
    f.calls.some((c) => c.tool === 'double_click'),
    false,
  );
});

test('failed window validation during refresh clears both the owner and sibling row maps', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run('await app.getAXState({emit:false}); var sibling=await cua.getApp("Fixture")');
  f.settings.failWindowValidation = true;
  assert.equal(
    (await f.runtime.execute('await sibling.getScreenshot({emit:false})')).isError,
    true,
  );
  f.settings.failWindowValidation = false;
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
  assert.equal((await f.runtime.execute('await sibling.click(1)')).isError, true);
  assert.equal(
    f.calls.some((c) => c.tool === 'click'),
    false,
  );
});
test('observation options retain metadata while preventing incremental maps and display-only authority', async (t) => {
  const f = fixture(t);
  await f.bind();
  await f.run(
    'await app.getAXState({emit:false,full_output:true,verbose:true,max_depth:8,timeout_ms:1000})',
  );
  const read = f.calls.filter((c) => c.tool === 'get_window_state').at(-1).args;
  assert.equal(read.full_output, true);
  assert.equal(read.max_elements, 1000);
  assert.equal(read.max_depth, 8);
  assert.equal(read.timeout_ms, 1000);
  assert.equal(read.tree_format, 'both');
  assert.equal(read.since, undefined);
  await f.run('await app.getAXState({emit:false,display_only:true})');
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
  await f.run('await app.getAXState({emit:false})');
  const n = f.calls.filter((c) => c.tool === 'get_window_state').length;
  assert.equal((await f.runtime.execute('await app.getAXState({since:"latest"})')).isError, true);
  assert.equal(f.calls.filter((c) => c.tool === 'get_window_state').length, n);
  assert.equal((await f.runtime.execute('await app.click(1)')).isError, true);
});
