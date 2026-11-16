/** Read-only semantics for the CURRENT checked-out ComputerUse native-only source.
 * Every callable name is checked against implementation by api-catalog.test.ts.
 * Availability reflects source capabilities, not permission/driver readiness.
 */
export type ApiGroup = 'MCP tools' | 'Discovery' | 'App observations' | 'App input' | 'Output';
export type ApiStatus = 'available' | 'conditional' | 'refused' | 'absent';
export interface InstalledRuntimeStatus {
  installed: boolean;
  release: string | null;
  sourceArtifactMatch: boolean | null;
  nativeDriverFork: boolean | null;
  note: string;
}
export interface ApiEntry {
  id: string;
  name: string;
  signature: string;
  group: ApiGroup;
  status: ApiStatus;
  summary: string;
  args: string;
  returns: string;
  example: string;
  caveat: string;
  source: string;
}

const facade = 'ComputerUse/src/runtime/facade.ts';
const contract = 'ComputerUse/src/native/contract.ts';
const item = (
  id: string, group: ApiGroup, status: ApiStatus, signature: string, summary: string,
  args: string, returns: string, example: string, caveat: string, source = facade,
): ApiEntry => ({ id, name: id.split('.').at(-1)!, signature, group, status, summary, args, returns, example, caveat, source });

export const apiCatalog: readonly ApiEntry[] = [
  item('mcp.js', 'MCP tools', 'available', 'js({ code: string, title?: string, timeout_ms?: number })',
    'Execute one persistent JavaScript cell in the currently authorized Computer Use run.',
    'code: bounded UTF-8 JavaScript; optional title (1–80 characters) and timeout_ms (bounded by runtime).',
    'Text/image content and structured computerUse outcome/error metadata.',
    'js({ code: "nodeRepl.write(await cua.listApps({emit:false}))" })',
    'Calls require a live authorized run. Completion of a tool is not independent proof of an on-screen effect.', contract),
  item('mcp.js_reset', 'MCP tools', 'available', 'js_reset({})',
    'Retire the persistent JavaScript context and its outstanding work.',
    'No arguments.', 'Retirement outcome; uncertain previously dispatched effects are not replayed.',
    'js_reset({})', 'Stop/reset cannot reverse an effect already delivered to the desktop.', contract),
  item('mcp.get_status', 'MCP tools', 'available', 'get_status({})',
    'Read the server capability, release and policy summary over MCP.',
    'No arguments.', 'Backend release, transport, capabilities and selected application scope.',
    'get_status({})', 'MCP status is not a native permission probe; Oko’s model tools may expose only js/js_reset.', 'ComputerUse/src/server.ts'),

  item('mcp.release_control', 'MCP tools', 'available', 'release_control({})',
    'Finish standalone control and retire its evaluator.', 'No arguments.', 'Release status.',
    'release_control({})', 'Oko manages accepted-turn retirement for its own sessions.', 'ComputerUse/src/mcp-tools.ts'),
  item('cua.listApps', 'Discovery', 'available', 'await cua.listApps({ emit?: boolean })',
    'List applications reported by the signed native driver.', 'emit defaults to true.',
    'App records with bundle identifiers and running status.', 'const apps = await cua.listApps({emit:false}); nodeRepl.write(apps)',
    'An app may exit or change process after this observation.'),
  item('cua.listWindows', 'Discovery', 'available', 'await cua.listWindows({ emit?: boolean })',
    'Enumerate permitted native windows for exact PID/window targeting.', 'emit defaults to true.',
    'Window records with pid, windowId, title and app.', 'nodeRepl.write(await cua.listWindows({emit:false}))',
    'Window IDs can expire; revalidate before actions.'),
  item('cua.getApp', 'Discovery', 'available', 'await cua.getApp(name | { pid, windowId })',
    'Bind a specific native window and return its persistent control facade.',
    'Use an unambiguous app name or exact positive pid and windowId.',
    'Bound methods, pid, windowId, title and effective capabilities. No observation or output.',
    'const app = await cua.getApp({pid: 123, windowId: 456})',
    'Name binding refuses ambiguous windows. Exact PID/window identity is revalidated before actions.'),
  item('cua.rewriteDocumentation', 'Discovery', 'available', 'await cua.rewriteDocumentation()',
    'Emit the runtime’s native capability guidance once per cell.',
    'No arguments.', 'Written documentation once; later calls in the same cell emit nothing.',
    'await cua.rewriteDocumentation()', 'Read the native capability and permission caveats before acting.'),

  item('app.getAXState', 'App observations', 'available', 'await app.getAXState(options?)',
    'Read only the bound window’s accessibility state.', 'Native observation options and emit (default true).',
    'Structured state with elements, text and completeness metadata.', 'const state = await app.getAXState({emit:false})',
    'A missing row in a partial observation does not establish absence.'),
  item('app.query', 'App observations', 'conditional', 'await app.query({role?,name?,text?,id?,within?}, {emit?})',
    'Search the pinned window.', 'Provide at least one selector; id and within require native proof.',
    'Up to 50 native matches, completeness unknown.', 'await app.query({name:"Save"})',
    'Display-only rows are evidence, not input targets. A query replaces the row map.'),
  item('app.getScreenshot', 'App observations', 'available', 'await app.getScreenshot(options?)',
    'Capture only the bound window image.', 'Native image options and emit (default true).',
    'Uint8Array; fails when unavailable.', 'await app.getScreenshot()',
    'Coordinates require an authorized current capture.'),
  item('app.getAXStateAndScreenshot', 'App observations', 'available', 'await app.getAXStateAndScreenshot(options?)',
    'Read structured state and image together.', 'Native observation options and emit (default true).',
    '{state, screenshot?: Uint8Array}.', 'await app.getAXStateAndScreenshot()',
    'Inspect native degradation metadata when the image is unavailable.'),

  item('app.click', 'App input', 'conditional', 'await app.click(target, options?)',
    'Activate an observed element or click captured coordinates.', 'Index, native token or [x,y]; native button, modifier, action and pixel count.',
    'Native action result.', 'await app.click(12,{action:"press"})', 'Activation alone does not prove keyboard focus.'),
  item('app.doubleClick', 'App input', 'conditional', 'await app.doubleClick(target)',
    'Double-click an observed target.', 'Element target or screenshot coordinates.',
    'Native action result.', 'await app.doubleClick(12)', 'The pixel route requires a valid capture ID.'),
  item('app.pressKey', 'App input', 'conditional', 'await app.pressKey(key, target?, options?)',
    'Send a single native key.', 'Key, optional target and native options such as modifiers.',
    'Native action result.', 'await app.pressKey("return",12)', 'No target means current focus.'),
  item('app.hotkey', 'App input', 'conditional', 'await app.hotkey(keys, target?, options?)',
    'Send one chord.', 'Native key array, optional target and options.',
    'Native action result.', 'await app.hotkey(["cmd","+"])', 'The array preserves a literal plus key.'),
  item('app.scroll', 'App input', 'conditional', 'await app.scroll(target, direction, amount?, options?)',
    'Scroll the observed target.', 'Amount defaults to 3 and by defaults to line.',
    'Native action result.', 'await app.scroll(3,"down",1,{by:"page"})', 'Page units are native wheel or key units, not measured viewport heights.'),
  item('app.selectText', 'App input', 'conditional', 'await app.selectText(target, text, options?)',
    'Select text or position the caret.', 'Observed index/token, exact text and optional prefix, suffix, selection_type.',
    'Native verified selection and UTF-16 ranges.', 'await app.selectText(7,"hello",{selection_type:"text"})',
    'Selection does not prove keyboard focus.'),
  item('app.setValue', 'App input', 'conditional', 'await app.setValue(target, value)',
    'Replace the accessible control value.', 'Observed index or token and native value.',
    'Native action result.', 'await app.setValue(7,"hello")', 'Verify the resulting control and value.'),
  item('app.typeText', 'App input', 'conditional', 'await app.typeText(text, target?, options?)',
    'Insert Unicode text using native typing.', 'Text, optional target and native options.',
    'Native action result or error, including partial delivery.', 'await app.typeText("hello",7)',
    'Native targeted typing can fall back to current focus; verify the intended field.'),

  item('nodeRepl.write', 'Output', 'available', 'nodeRepl.write(value)',
    'Emit a textual result from the persistent JS cell.', 'Serializable text or JSON value.',
    'Text item in tool response.', 'nodeRepl.write({ok:true})', 'Output size is bounded; avoid secrets.'),
  item('nodeRepl.emitImage', 'Output', 'available', 'await nodeRepl.emitImage(bytes | dataURL)',
    'Emit a PNG/JPEG/WebP image for the model.', 'Uint8Array or supported image data URL.',
    'Image item in tool response.', 'await nodeRepl.emitImage(await app.getScreenshot({emit:false}))',
    'Images are byte-limited; requires an active authorized execution.'),


];

export const apiGroups: readonly ApiGroup[] = [
  'MCP tools', 'Discovery', 'App observations', 'App input', 'Output',
];
