// Bundled with the facade so reference and implementation ship together.
export const nativeDocumentation = `## Computer Use

Control authorized macOS app windows through Companion. The JavaScript tool provides \`cua\` and \`nodeRepl\`; it supports top-level \`await\` and preserves bindings across cells within the same live session. Use the bound app methods below for native UI.

Start with \`await cua.rewriteDocumentation()\`. The call emits this reference once per cell. It returns no document value and does not capture UI. Run it in a new cell when you need the reference again, including after context compaction. No import or reset is needed.

## API

\`\`\`typescript
type Vec2 = [x: number, y: number];
type ObservationOptions = { emit?: boolean };
type StateOptions = ObservationOptions & { disableDiffing?: boolean; max_elements?: number; query?: string };

type AppInfo = {
  id?: string;
  displayName?: string;
  isRunning?: boolean;
  pid?: number | null;
};
type WindowInfo = {
  pid: number;
  windowId: number;
  title?: string;
  app?: string;
};
type State = { apps: AppInfo[]; errors?: string[] };
type AppSelector = string | { pid: number; windowId: number };
type StateAndScreenshot = { state: string; screenshot?: Uint8Array };

type MouseButton = "left" | "right" | "middle" | "l" | "r" | "m";
type Direction = "up" | "down" | "left" | "right" | "u" | "d" | "l" | "r";
type SelectionType = "text" | "cursor_before" | "cursor_after";
type SelectTextOptions = {
  prefix?: string;
  suffix?: string;
  selectionType?: SelectionType;
};
type ClickOptions = {
  mouseButton?: MouseButton;
  clickCount?: number;
  key?: string;        // Recognized; current provider refuses.
  durationMs?: number; // Recognized; current provider refuses.
};
type PressKeyOptions = { durationMs?: number }; // Same restriction.
type PasteOptions = { format?: "text" | "md" | "html" };

interface App {
  getAXState(options?: StateOptions): Promise<string>;
  query(selector: { role?: string; name?: string; text?: string }, options?: ObservationOptions): Promise<{
    matches: { elementIndex?: number; role?: string; label?: string; value?: string; enabled?: boolean; selected?: boolean }[];
    completeness: "unknown";
  }>;
  getScreenshot(options?: ObservationOptions): Promise<Uint8Array>;
  getAXStateAndScreenshot(options?: StateOptions): Promise<StateAndScreenshot>;
  click(target: number | Vec2, options?: ClickOptions): Promise<void>;
  pressKey(key: string, options?: PressKeyOptions): Promise<void>;
  scroll(target: number | Vec2, direction: Direction, pages?: number): Promise<void>;
  selectText(elementIndex: number, text: string, options?: SelectTextOptions): Promise<void>;
  setValue(elementIndex: number, value: string): Promise<void>;
  typeText(text: string): Promise<void>;
  performSecondaryAction(elementIndex: number, action: string): Promise<void>;
  drag(from: Vec2, to: Vec2): Promise<void>; // Current provider refuses.
  paste(text: string, options?: PasteOptions): Promise<void>; // Current provider refuses.
}

declare const cua: {
  getState(options?: ObservationOptions): Promise<State>;
  initialize(options?: ObservationOptions): Promise<State>; // Alias for getState.
  listApps(options?: ObservationOptions): Promise<AppInfo[]>;
  listWindows(options?: ObservationOptions): Promise<WindowInfo[]>;
  getApp(selector: AppSelector): Promise<App>;
  rewriteDocumentation(): Promise<void>;
};
\`\`\`

These are the supported calling conventions for the native facade. Use bound app methods rather than the low-level compatibility methods under \`cua.computer\`.

## Native apps

\`\`\`javascript
let app = await cua.getApp("Example App");
\`\`\`

A string is an app name, bundle ID, or app path. It can launch an authorized closed app. Companion binds the only eligible window, or the clear frontmost on-screen window if several exist. The binding stays on that exact window even if focus or stacking order changes. If the choice is unclear, use the candidates in the error or inspect \`cua.listWindows()\` to select an exact target. If the process started but you cannot verify an eligible window, report that the window is unavailable. For an identified window, pass its exact positive integer IDs:

\`\`\`javascript
// Replace both numbers with the observed PID and window ID.
let window = await cua.getApp({ pid: 1234, windowId: 5678 });
\`\`\`

Binding returns an app object and emits its initial AX text. It takes no observation options. \`cua.getState()\` is app inventory, not the active window state. Check \`errors\` before interpreting an empty inventory. App rows use \`displayName\`; window rows use \`app\` for the app label and \`title\` for the window title. If a label is missing, verify identity using observed IDs and state.

## Workflow

- **Observe.** Read AX first. \`getAXState()\` returns text, not an element array. A combined read returns AX text in \`state\` and an optional image in \`screenshot\`. A screenshot-only read throws if no image is available. The native provider asks for a full row map even without \`disableDiffing: true\`; the underlying AX tree can still be partial. AX reads accept an optional integer \`max_elements\` from 1 to 1000; omitting it uses the Driver default. If the node budget was reached and the target is missing, try \`app.getAXState({ max_elements: 1000 })\`. A larger read can still be partial. Use a fresh screenshot or report the observation gap if needed. The AX read also accepts a nonempty substring filter, \`query\` (up to 256 characters), and reports traversal completeness. The Driver can raise its walk budget to 2,000 for filtered reads even when the requested limit is lower. Depth and timeout options are not exposed.
- **Search by selector.** Use \`app.query({ role, name, text })\` to reuse the Driver’s selector search on this pinned window. Supply at least one selector; each is at most 256 characters. Results are bounded to 50 matches; \`completeness: "unknown"\` means a miss does not prove absence. Use the returned \`elementIndex\` immediately for a unique, actionable match; display-only matches have no index. A search replaces previous row and screenshot targets for that window, even when no matches are returned. A fresh observation is needed for other indices or coordinates.
- **Act.** Use a numeric index only for the relevant row from the latest AX observation of that binding. Index \`0\` has no special focus meaning. A screenshot-only read refreshes the snapshot without showing its AX rows; read AX again before using indices. Another binding's observation of the same window can invalidate your prior snapshot. Use screenshot coordinates only when the current visual grounding policy permits them, and only from a fresh capture of the bound window. For both AX and image grounding, use the combined read.
- **Verify.** After input, observe the requested effect before choosing a next action. A call completing, a focus change, or a value write alone may not prove the intended UI outcome. You can place a deterministic action and its verification read in one cell, for example after observing that index 42 is the intended control:

\`\`\`javascript
await app.click(42);
await app.getAXState();
\`\`\`

## Output

Discovery and observation methods emit by default. Read their output directly. Use \`{ emit: false }\` where accepted to return data for processing without printing it twice:

\`\`\`javascript
const windows = await cua.listWindows({ emit: false });
// Use the app label observed in inventory.
nodeRepl.write(windows.filter(w => w.app === "Example App"));
\`\`\`

\`nodeRepl.write(value)\` renders strings or JSON-serializable values. Use \`await nodeRepl.emitImage(bytes)\` for supported PNG, JPEG, or WebP bytes; do not print image bytes as text. Bound action methods resolve without a JavaScript result. Delivery information is reported at the tool level.

## Notes

- **Clicks and scrolling.** A click defaults to left and one click. Scroll takes an integer page count from 1 to 50, default 1. Fractional pages, pixel distances, modified clicks, and held input are unavailable on the current native provider.
- **Keyboard and fields.** Pass a chord as one string, such as \`app.pressKey("super+f")\`. \`typeText(text)\` sends input to the bound window's current focus; it does not select a field. Use \`setValue(index, value)\` only for an observed control that supports writing its AX value, and verify the app reacted as intended. There is no automatic foreground fallback. Paste and drag refuse explicitly; respect the refusal.
- **Selection.** \`selectText\` requires a Driver that exposes text selection. Use \`prefix\` and \`suffix\` to distinguish repeated matches. The default selects the text; the other modes place the caret. Verified selection does not prove keyboard focus and does not edit text.
- **Secondary actions.** Use only an action the element exposes and the provider maps. The accepted names are \`AXPress\`, \`AXShowMenu\`, \`AXPick\`, \`AXConfirm\`, \`AXCancel\`, \`AXOpen\`, \`AXShowAlternateUI\`, and \`AXShowDefaultUI\`. For example, a displayed \`show_menu\` maps to \`AXShowMenu\`.
- **Recovery.** Read the reported error, delivery, cleanup, and recovery when available. Standalone MCP exposes these under \`structuredContent.error\`, with separate \`nativeCalls\` receipts. If delivery is \`unknown\` or the action may have been dispatched, observe the same target. Continue only if you can tell what remains; otherwise report the uncertainty. A timeout, Stop, reset, or lost acknowledgement does not undo earlier input. If the native context reset, rebind and observe before using indices again. A failed string bind can still have launched the app. Honor permission failures through the host's approval flow.
- **Browser boundary.** Native Chrome access is window access. Browser tab and DOM control use a separate contract when enabled and authorized.

## Optional browser controls

BWhen Playwright MCP is enabled, existing Chrome tabs can be controlled using the official Playwright Extension without a second browser profile. Start with cua.browser.tabs({action:"list"}); manual-approval mode asks the user to select a tab through the extension's "Allow & select" dialog. Do not approve the dialog on the user's behalf. Only selected/authorized tabs are available to the extension client. Then use cua.browser.tabs({action:"select",index}) to target an approved tab, cua.browser.snapshot() to observe, cua.browser.click(target,element?) and cua.browser.type(target,text,element?) for input, and cua.browser.navigate(url) for navigation. cua.browser.tabs({action:"new",url}) creates a new tab; do not use it for existing-tab requests. A saved token can bypass the connection dialog only after the user explicitly disables manual approval. Never assume the selected tab is the macOS foreground tab. Do not retry denied approval or fall back to another tab. Re-observe after actions; an MCP receipt is not proof of the page effect. Audio is unavailable.`;
