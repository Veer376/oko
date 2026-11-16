// Offline characterization only: installed Oko adapter and pinned native JS
// prelude run against synthetic clients. No desktop process or input is used.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import vm from 'node:vm';

const profile = JSON.parse(await readFile(join(homedir(), 'Library/Application Support/CompanionComputerUse/installed/upstream/connection.json'), 'utf8'));
const installed = relative => pathToFileURL(join(profile.runtime, relative)).href;
const { UpstreamNativeProvider } = await import(installed('dist/native/provider.js'));
const { Runtime } = await import(installed('dist/runtime/runtime.js'));
const { runtimeBuildHash } = await import(installed('dist/installation.js'));
const build = await runtimeBuildHash(join(profile.runtime, 'dist'));
assert.equal(build, '18050fdad850d90f47a69fca90803676a7beb921b0418b1cf9d649c82997c4ad');

const calls = [];
let snapshot = 0;
const receipt = { effect: 'suspected_noop', route: 'accessibility', delivery: { mode: 'background' } };
const longValue = 'x'.repeat(512) + ' unique suffix';
const client = {
  hasTool: () => true,
  async call(tool, args) {
    calls.push({ tool, args });
    if (tool === 'list_apps') return { structuredContent: { apps: [{ pid: 9, bundle_id: 'test.fixture', name: 'Fixture', running: true }] } };
    if (tool === 'list_windows') return { structuredContent: { windows: [{ pid: 9, window_id: 11, title: 'Fixture', layer: 0 }] } };
    if (tool === 'get_window_state') return {
      structuredContent: { pid: 9, window_id: 11, snapshot_id: 's' + (++snapshot).toString(16).padStart(8, '0'), capture_id: 'fixture-capture', tree_markdown: '- [1] AXTextField "Search"', elements: [{ element_index: 1, actions: ['AXPress'] }] },
      content: args.include_screenshot ? [{ type: 'image', mimeType: 'image/png', data: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j6XcAAAAASUVORK5CYII=' }] : [],
    };
    if (tool === 'run_script') return { structuredContent: { ok: true, value: { pid: 9, windowId: 11, matches: [{ window: { window_id: 11 }, element_token: 's00000009:1', role: 'AXTextField', label: longValue, value: longValue, identifier: 'id'.repeat(150), frame: { x: 1, y: 2, width: 10, height: 10 } }] } } };
    return { structuredContent: receipt };
  },
  async revoke() {},
  async close() {},
};
const runtime = new Runtime(new UpstreamNativeProvider({ command: '/unused', selectedApps: ['test.fixture'], coordinatePolicy: 'allow' }, client));
const evidence = { runtimeBuild: build, release: profile.release };
const execute = async code => {
  const result = await runtime.execute(code);
  assert.equal(result.isError, undefined, JSON.stringify(result));
  return result;
};
try {
  await execute('var app = await cua.getApp("Fixture")');
  const result = await execute('nodeRepl.write({ returnType: typeof await app.click(1) })');
  assert.equal(JSON.parse(result.content[0].text).returnType, 'undefined');
  evidence.actionReturn = { returned: 'undefined', nativeReceipt: result.structuredContent.nativeCalls[0] };

  await execute('await app.typeText("fixture", 1, { delivery_mode: "foreground" })');
  const typed = calls.filter(c => c.tool === 'type_text').at(-1).args;
  assert.equal(typed.element_token, undefined);
  assert.equal(typed.delivery_mode, 'background');
  evidence.nativeSignatureSilentlyIgnored = typed;

  await execute('await app.getScreenshot({emit:false})');
  const captured = calls.filter(c => c.tool === 'get_window_state').at(-1).args;
  assert.equal(captured.include_screenshot, true);
  assert.equal(captured.include_accessibility_tree, undefined);
  evidence.screenshotRequest = captured;

  await execute('await app.pressKey("+")');
  const key = calls.filter(c => c.tool === 'hotkey').at(-1).args;
  assert.deepEqual(key.keys, ['', '']);
  evidence.literalPlusRequest = key;

  const queried = await execute('nodeRepl.write(await app.query({role:"textfield"},{emit:false}))');
  const query = JSON.parse(queried.content[0].text);
  assert.equal(query.matches[0].label.length, 512);
  assert.equal(query.matches[0].value.length, 512);
  assert.equal(query.matches[0].id.length, 256);
  assert.equal(query.matches[0].truncated, undefined);
  assert.equal(query.matches[0].frame, undefined);
  evidence.queryProjection = { sourceValueLength: longValue.length, returnedValueLength: query.matches[0].value.length, returnedIdLength: query.matches[0].id.length, rowKeys: Object.keys(query.matches[0]), completeness: query.completeness };

  const unsupported = await runtime.execute('await app.drag([1,2],[3,4])');
  assert.equal(unsupported.isError, true);
  assert.equal(calls.some(c => c.tool === 'drag'), false);
  evidence.dragRefusedWithoutNativeInput = true;
} finally {
  await runtime.close();
}

const nativeCalls = [];
const context = vm.createContext({
  __host(op, json) {
    const args = JSON.parse(json);
    nativeCalls.push({ tool: op, args });
    let result = receipt;
    if (op === 'platform') result = 'mac';
    if (op === 'get_app') result = { pid: 9, window_id: 11, app: 'Fixture' };
    if (op === 'get_window_state') result = { snapshot_id: 's00000001' };
    return JSON.stringify({ ok: true, result });
  },
  __done() {},
  __log() {},
});
const preludePath = '/Users/aryaveer/Projects/cua/libs/cua-driver/rust/crates/cua-driver-core/src/script_tool/prelude.js';
vm.runInContext(await readFile(preludePath, 'utf8'), context);
await vm.runInContext('(async()=>{globalThis.app=await cua.getApp({pid:9,windowId:11});await app.getState();await app.doubleClick(1);await app.typeText("fixture",1,{delivery_mode:"foreground"});await app.hotkey(["cmd","+"]);await app.pressKey("+");await app.verify({window:{exists:true}});})()', context);
assert.equal(nativeCalls.some(c => c.tool === 'double_click'), true);
assert.equal(nativeCalls.find(c => c.tool === 'type_text').args.element_token, 's00000001:1');
assert.equal(nativeCalls.find(c => c.tool === 'type_text').args.delivery_mode, 'foreground');
assert.deepEqual(nativeCalls.find(c => c.tool === 'hotkey').args.keys, ['cmd', '+']);
assert.equal(nativeCalls.find(c => c.tool === 'press_key').args.key, undefined);
assert.equal(nativeCalls.some(c => c.tool === 'verify_state'), true);
evidence.nativePreludeCalls = nativeCalls.filter(c => !['platform', 'get_app', 'get_window_state'].includes(c.tool));
evidence.assertions = 'passed; characterizes current contracts, not native UI success or fixed behavior';
console.log(JSON.stringify(evidence, null, 2));
