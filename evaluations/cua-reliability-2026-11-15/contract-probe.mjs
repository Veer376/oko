// Offline probe. Uses the installed adapter with a synthetic client only.
// Does not start CuaDriver, observe an application, or send desktop input.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const profile = JSON.parse(await readFile(join(homedir(), 'Library/Application Support/CompanionComputerUse/installed/upstream/connection.json'), 'utf8'));
const installed = relative => pathToFileURL(join(profile.runtime, relative)).href;
const { UpstreamNativeProvider } = await import(installed('dist/native/provider.js'));
const { Runtime } = await import(installed('dist/runtime/runtime.js'));
const { runtimeBuildHash } = await import(installed('dist/installation.js'));
const observedBuild = await runtimeBuildHash(join(profile.runtime, 'dist'));
assert.equal(observedBuild, '18050fdad850d90f47a69fca90803676a7beb921b0418b1cf9d649c82997c4ad', 'Probe requires the incident runtime');

const calls = [];
let snapshot = 0;
const client = {
  hasTool: () => true,
  async call(tool, args) {
    calls.push({ tool, args });
    if (tool === 'list_apps') return { structuredContent: { apps: [{ pid: 9, bundle_id: 'test.fixture', name: 'Fixture', running: true }] } };
    if (tool === 'list_windows') return { structuredContent: { windows: [{ pid: 9, window_id: 11, title: 'Fixture', layer: 0 }] } };
    if (tool === 'get_window_state') return { structuredContent: {
      pid: 9, window_id: 11,
      snapshot_id: 's' + (++snapshot).toString(16).padStart(8, '0'),
      tree_markdown: '- [0] AXWindow "Fixture" [actions=[raise]]\n  - [1] AXTextField "Search"\n  - [2] AXButton "Result" [actions=[press]]',
      elements: [{ element_index: 0, actions: ['AXRaise'] }, { element_index: 1 }, { element_index: 2, actions: ['AXPress'] }],
    } };
    if (tool === 'click' && args.element_token.endsWith(':0')) return { isError: true, structuredContent: { effect: 'refused', error: { code: 'unsupported_action', hint: 'Fixture exposes raise only' } } };
    return { structuredContent: { effect: 'suspected_noop', route: 'accessibility', delivery: { mode: 'background' }, escalation: { kind: 'use_visual_target' } } };
  },
  async revoke() {},
  async close() {},
};
const runtime = new Runtime(new UpstreamNativeProvider({ command: '/unused', selectedApps: ['test.fixture'] }, client));
try {
  await runtime.execute('var app = await cua.getApp("Fixture")');
  const click = await runtime.execute('await app.click(2,{clickCount:2})');
  assert.equal(click.isError, undefined);
  const clickPayload = calls.filter(x => x.tool === 'click').at(-1).args;
  assert.equal(clickPayload.count, 2);
  assert.ok(clickPayload.element_token);
  const receipt = click.structuredContent.nativeCalls[0];
  assert.equal(receipt.actualDelivery, 'unknown');
  assert.equal(receipt.effect, 'not_independently_verified');
  assert.equal(receipt.route, undefined);

  const shortAction = await runtime.execute('await app.performSecondaryAction(2,"press")');
  assert.equal(shortAction.isError, true);
  const windowAction = await runtime.execute('await app.performSecondaryAction(0,"AXPress")');
  assert.equal(calls.filter(x => x.tool === 'click').at(-1).args.action, 'press');
  assert.equal(windowAction.structuredContent.error.delivery, 'unknown');
  const text = await runtime.execute('await app.typeText("fixture search")');
  assert.equal(text.isError, undefined);
  const textPayload = calls.filter(x => x.tool === 'type_text').at(-1).args;
  assert.equal(textPayload.element_token, undefined);
  assert.equal(textPayload.window_id, 11);
  await runtime.reset();
  await runtime.settle();
  const afterReset = await runtime.execute('nodeRepl.write(typeof app)');
  assert.equal(afterReset.content[0].text, 'undefined');
  console.log(JSON.stringify({
    runtimeBuild: observedBuild, release: profile.release,
    assertions: 'passed; these assertions characterize existing defects, not fixes',
    numericDoubleClickPayload: clickPayload,
    receiptAfterStructuredDriverResult: receipt,
    displayedShortActionRejected: shortAction.isError,
    unsupportedWindowActionReachedClient: true,
    nestedRefusalClassifiedAs: windowAction.structuredContent.error.delivery,
    typeTextPayload: textPayload,
    bindingAfterReset: afterReset.content[0].text,
  }, null, 2));
} finally {
  await runtime.close();
}
