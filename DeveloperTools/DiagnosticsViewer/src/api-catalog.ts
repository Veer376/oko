/** Read-only semantics for the CURRENT checked-out ComputerUse native-only source.
 * Every callable name is checked against implementation by api-catalog.test.ts.
 * Availability reflects source capabilities, not permission/driver readiness.
 */
export type ApiGroup = 'MCP tools' | 'Discovery' | 'App observations' | 'App input' | 'Output' | 'Low-level native' | 'Browser';
export type ApiStatus = 'available' | 'conditional' | 'refused' | 'absent';
export interface InstalledRuntimeStatus {
  installed: boolean;
  release: string | null;
  sourceArtifactMatch: boolean | null;
  nativeDriverFork: boolean | null;
  browserProfileEnabled: boolean | null;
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
const provider = 'ComputerUse/src/native/provider.ts';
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
    'get_status({})', 'MCP status is not a native permission probe; Companion’s model tools may expose only js/js_reset.', 'ComputerUse/src/server.ts'),

  item('cua.getState', 'Discovery', 'available', 'await cua.getState({ emit?: boolean })',
    'Observe known running applications, returning an app inventory.', 'emit defaults to true.',
    '{ apps: [...] } (and errors if inventory fails).', 'nodeRepl.write(await cua.getState({emit:false}))',
    'Does not guarantee a current browser tab or a stable process identity.'),
  item('cua.listApps', 'Discovery', 'available', 'await cua.listApps({ emit?: boolean })',
    'List applications reported by the signed native driver.', 'emit defaults to true.',
    'App records with bundle identifiers and running status.', 'const apps = await cua.listApps({emit:false}); nodeRepl.write(apps)',
    'An app may exit or change process after this observation.'),
  item('cua.listWindows', 'Discovery', 'available', 'await cua.listWindows({ emit?: boolean })',
    'Enumerate permitted native windows for exact PID/window targeting.', 'emit defaults to true.',
    'Window records with pid, windowId, title and app.', 'nodeRepl.write(await cua.listWindows({emit:false}))',
    'Window IDs can expire; not a live-Chrome-tab discovery API.'),
  item('cua.getApp', 'Discovery', 'available', 'await cua.getApp(name | { pid, windowId })',
    'Bind a specific native window and return its persistent control facade.',
    'Use an unambiguous app name or exact positive pid and windowId.',
    'Bound app methods; initial AX tree is emitted automatically.',
    'const app = await cua.getApp({pid: 123, windowId: 456})',
    'Name binding refuses ambiguous windows. Exact PID/window identity is revalidated before actions.'),
  item('cua.initialize', 'Discovery', 'available', 'await cua.initialize(options?)',
    'Alias for cua.getState.', 'Same as getState.', 'App inventory.',
    'nodeRepl.write(await cua.initialize({emit:false}))', 'Inventory is observational, not an authorization grant.'),
  item('cua.rewriteDocumentation', 'Discovery', 'available', 'await cua.rewriteDocumentation()',
    'Emit the runtime’s native capability guidance once per execution context.',
    'No arguments.', 'Written documentation once; later calls in the same run emit nothing.',
    'await cua.rewriteDocumentation()', 'May describe guarded capabilities; do not infer browser support.'),

  item('app.getAXState', 'App observations', 'available', 'await app.getAXState({ emit?: boolean, disableDiffing?: boolean })',
    'Read the bound window’s current accessibility snapshot.', 'emit default true; disableDiffing boolean.',
    'AX tree as text with snapshot indices.', 'const tree = await app.getAXState({emit:false}); nodeRepl.write(tree)',
    'The native tree has a node budget. Indices refer only to the most recent observed snapshot.'),
  item('app.getScreenshot', 'App observations', 'available', 'await app.getScreenshot({ emit?: boolean })',
    'Capture the bound window and optionally emit an image.', 'emit default true.',
    'Uint8Array of screenshot image data.', 'await nodeRepl.emitImage(await app.getScreenshot({emit:false}))',
    'Screenshot access depends on driver permissions; image output is size-bounded.'),
  item('app.getAXStateAndScreenshot', 'App observations', 'available', 'await app.getAXStateAndScreenshot({ emit?: boolean, disableDiffing?: boolean })',
    'Observe an AX tree and image from the same bound window.', 'emit default true; disableDiffing boolean.',
    '{state: string, screenshot?: Uint8Array}.', 'const view = await app.getAXStateAndScreenshot({emit:false}); nodeRepl.write(view.state)',
    'Native observation may still change before a subsequent input.'),

  item('app.click', 'App input', 'conditional', 'await app.click(index | [x, y], { mouseButton?, clickCount?, key?, durationMs? })',
    'Click an observed AX element or a grounded screenshot coordinate.',
    'Index or [x,y], optional button/count/key/duration.', 'Promise<void> after native helper receipt.',
    'await app.click(12)',
    'Modified and held clicks refuse. Coordinates require an enabled coordinate policy and fresh capture; exact effect requires readback.'),
  item('app.drag', 'App input', 'refused', 'await app.drag([fromX, fromY], [toX, toY])',
    'Facade exists, but the upstream native adapter refuses drag.', 'Two coordinate pairs.',
    'No-dispatch refusal.', '/* unavailable in native-only release */',
    'No automatic synthetic mouse-up or fallback; not a supported capability.', provider),
  item('app.paste', 'App input', 'refused', 'await app.paste(text, { format?: "text" | "md" | "html" })',
    'Facade exists but native paste is deliberately unavailable.', 'Text with optional format.',
    'No-dispatch refusal.', '/* unavailable in native-only release */',
    'Use setValue or typeText where appropriate; do not claim clipboard paste.', provider),
  item('app.pressKey', 'App input', 'available', 'await app.pressKey(key, { durationMs?: number })',
    'Send a key or supported hotkey to the exact bound window.',
    'Key string such as "Return" or "Meta_L+a"; durationMs is rejected when held.',
    'Promise<void> after helper receipt.', 'await app.pressKey("Meta_L+a")',
    'Held-key durations refuse; keyboard focus and delivered page effect must be verified.'),
  item('app.scroll', 'App input', 'conditional', 'await app.scroll(index | [x, y], direction, pages?)',
    'Scroll by positive whole pages at an observed element or coordinate.',
    'Index/[x,y]; up/down/left/right (or abbreviations); pages 1–50.',
    'Promise<void> after helper receipt.', 'await app.scroll(3, "down", 1)',
    'Fractional page scroll refuses. Coordinates depend on the configured policy.'),
  item('app.selectText', 'App input', 'conditional', 'await app.selectText(index, text, { prefix?, suffix?, selectionType? })',
    'Select text or position the caret in an AX text element.',
    'Observed index, exact text, optional disambiguation and cursor placement.',
    'Promise<void> after AX selection readback.', 'await app.selectText(7, "hello", {selectionType:"text"})',
    'Requires the forked driver to advertise select_text. Does not prove keyboard focus.'),
  item('app.setValue', 'App input', 'available', 'await app.setValue(index, value)',
    'Set the value of an observed accessible text field.', 'Snapshot element index and string value.',
    'Promise<void> after helper receipt.', 'await app.setValue(7, "hello")',
    'Read the field back afterward to prove the intended value was written.'),
  item('app.typeText', 'App input', 'available', 'await app.typeText(text)',
    'Type Unicode text into the bound window.', 'Text string.',
    'Promise<void> after helper receipt.', 'await app.typeText("hello")',
    'Requires the correct focused field; does not inherently verify insertion.'),
  item('app.performSecondaryAction', 'App input', 'conditional', 'await app.performSecondaryAction(index, action)',
    'Dispatch a mapped AX secondary action on an observed element.',
    'Element index and mapped action (AXPress, AXShowMenu, AXPick, AXConfirm, AXCancel, AXOpen, AXShowAlternateUI, AXShowDefaultUI).',
    'Promise<void> after helper receipt.', 'await app.performSecondaryAction(3, "AXShowMenu")',
    'Unmapped AX actions refuse before dispatch.'),

  item('nodeRepl.write', 'Output', 'available', 'nodeRepl.write(value)',
    'Emit a textual result from the persistent JS cell.', 'Serializable text or JSON value.',
    'Text item in tool response.', 'nodeRepl.write({ok:true})', 'Output size is bounded; avoid secrets.'),
  item('nodeRepl.emitImage', 'Output', 'available', 'await nodeRepl.emitImage(bytes | dataURL)',
    'Emit a PNG/JPEG/WebP image for the model.', 'Uint8Array or supported image data URL.',
    'Image item in tool response.', 'await nodeRepl.emitImage(await app.getScreenshot({emit:false}))',
    'Images are byte-limited; requires an active authorized execution.'),

  ...([
    ['list_apps', 'Enumerate signed-driver apps.', '{}', 'App inventory', 'available'],
    ['list_windows', 'Enumerate available native windows.', '{}', 'Window inventory', 'available'],
    ['get_app_state', 'Read exact-window native accessibility state.', '{app,disableDiff?,includeScreenshot?}', 'Snapshot and optional screenshot', 'available'],
    ['click', 'Click a target in a bound window.', '{app,element_index? | x,y?,mouse_button?,click_count?,key?,duration?}', 'Helper receipt', 'conditional'],
    ['drag', 'Request an upstream drag (currently refused).', '{app,from_x,from_y,to_x,to_y}', 'No-dispatch refusal', 'refused'],
    ['paste', 'Request native paste (currently refused).', '{app,text,format}', 'No-dispatch refusal', 'refused'],
    ['perform_secondary_action', 'Mapped AX action.', '{app,element_index,action}', 'Helper receipt', 'conditional'],
    ['press_key', 'Key or hotkey input.', '{app,key,duration?}', 'Helper receipt', 'conditional'],
    ['scroll', 'Whole-page native scroll.', '{app,element_index? | x,y?,direction,pages?}', 'Helper receipt', 'conditional'],
    ['select_text', 'Native text selection/caret.', '{app,element_index,text,prefix?,suffix?,selection_type?}', 'AX readback', 'conditional'],
    ['set_value', 'Set accessible value.', '{app,element_index,value}', 'Helper receipt', 'available'],
    ['type_text', 'Type text into bound window.', '{app,text}', 'Helper receipt', 'available'],
    ['browser_tabs', 'List, select or create tabs using official Playwright MCP.', '{action,index?,url?}', 'Browser tab result', 'conditional'],
    ['browser_snapshot', 'Read accessibility snapshot of the selected browser tab.', '{}', 'Browser AX text', 'conditional'],
    ['browser_navigate', 'Navigate the selected browser tab to HTTP(S).', '{url}', 'Navigation receipt', 'conditional'],
    ['browser_click', 'Click a Playwright element in the selected browser tab.', '{target,element?}', 'Action receipt', 'conditional'],
    ['browser_type', 'Type into a Playwright element in the selected browser tab.', '{target,text,element?}', 'Action receipt', 'conditional'],
  ] as const).map(([method, summary, args, returns, status]) => item(
    `cua.computer.${method}`, method.startsWith('browser_') ? 'Browser' : 'Low-level native', status,
    `await cua.computer.${method}(${args})`, summary,
    args, returns, `await cua.computer.${method}(${method === 'list_apps' || method === 'list_windows' ? '{}' : '{/* validated native arguments */}'})`,
    method.startsWith('browser_')
      ? 'Optional official Playwright MCP operation, not native UI input; inspect the tab and verify effects.'
      : 'Low-level interface uses strict snake_case native schemas. Prefer the bound app facade for exact targeting; all dispatch remains subject to authorization.',
    contract,
  )),
  item('cua.browser.tabs', 'Browser', 'conditional', 'await cua.browser.tabs({action:"list"|"select"|"new",index?,url?})',
    'Use the upstream Playwright MCP tab interface when enabled.', 'Action plus exact tab index or HTTP(S) URL.',
    'Tab list or action receipt.', 'nodeRepl.write(await cua.browser.tabs({action:"list"}))',
    'Playwright current tab may not be the macOS foreground tab.', facade),
  item('cua.browser.snapshot', 'Browser', 'conditional', 'await cua.browser.snapshot()',
    'Read the selected Playwright tab.', 'No arguments.', 'Accessibility snapshot.',
    'nodeRepl.write(await cua.browser.snapshot())', 'Observation is not independent proof of an earlier effect.', facade),
  item('cua.browser.navigate', 'Browser', 'conditional', 'await cua.browser.navigate(url)',
    'Navigate a selected Playwright tab.', 'HTTP(S) URL.', 'Navigation receipt.',
    'await cua.browser.navigate("https://example.com")', 'Explicit browser configuration required.', facade),
  item('cua.browser.click', 'Browser', 'conditional', 'await cua.browser.click(target,element?)',
    'Click a Playwright-observed element.', 'Target and optional element description.', 'Action receipt.',
    'await cua.browser.click("button[type=submit]")', 'Read after clicking; effects can be unknown.', facade),
  item('cua.browser.type', 'Browser', 'conditional', 'await cua.browser.type(target,text,element?)',
    'Type into a Playwright-observed element.', 'Target, text, optional element description.', 'Action receipt.',
    'await cua.browser.type("#query","example")', 'Ground target using a fresh snapshot.', facade),
  item('cua.getBrowser', 'Browser', 'absent', 'cua.getBrowser({ id: "chrome" })',
    'Legacy getBrowser is absent; optional official Playwright is accessed through cua.browser.',
    'No accepted arguments in this release.', 'Not defined (TypeError if invoked).',
    '/* Use await cua.browser.tabs({action:"list"}) after opt-in configuration. */',
    'A configured upstream browser worker is optional; no automatic foreground-tab attachment exists.', facade),
];

export const apiGroups: readonly ApiGroup[] = [
  'MCP tools', 'Discovery', 'App observations', 'App input', 'Output', 'Low-level native', 'Browser',
];
