# Oko computer use

Reference for Oko's native JavaScriptCore runtime. Every look is one exact app window. This demo build defaults clicks, typing, keys and scrolling to foreground delivery: the driver may activate the target and move the pointer, then attempts to restore the prior app. App grants and Stop still apply. No separate foreground approval is shown. `setValue` and `selectText` remain AX-only and do not request activation.

## Cells

A cell is an async function body. Use `return` for its JSON result, `print(value)` for text/JSON output, and `show(image)` for images. Store values and handles on `state` across cells of the turn. Await every call, including `Promise.all` groups; native calls execute in invocation order.

Call `cua_repl_js` with `code`, an optional short `title` describing the work, and optional `timeout_ms` (1–45,000). `cua_repl_js_reset` clears state and handles after cleanup; it accepts an optional `title`. Titles affect display only. The result carries the returned value, printed/image output, action receipts, any cell failure, and `stateLost`. A completed cell does not prove an action's effect.

Stop ends the turn. Reset, timeout, helper crash or a cell ending with pending calls discard state and handles; recovery reports `stateLost:true`. Driver replacement invalidates handles and observations. No mutation is replayed.

The deadline is 45 seconds, including permission waits. Limits: 512 KiB code, 64 KiB arguments per call, 16 MiB/64 output items, 32 pending promises, 256 calls per cell. JavaScriptCore exposes no filesystem, network, process or general timer API. `cua.sleep(ms)` accepts 0–60,000 ms without extending the deadline.

## Discovery and consent

```javascript
await cua.listApps();     // [{bundleID, name, isRunning, pid?}]
await cua.listWindows();  // [{pid, windowId, app, bundleID, isOnScreen?, title?}]
state.app = await cua.getApp("TextEdit"); // exact name or bundle ID
state.app = await cua.getApp({pid: 123, windowId: 456}); // from inventory
```

Discovery does not prompt. Window titles are omitted without a current App grant. Handles expose methods only; native identity, sessions and capture IDs stay in Oko. Binding does not read content or establish the default action window.

A name must resolve to one app. Oko pins its uniquely frontmost eligible window, or refuses and requests an explicit inventory selection. A closed app requires permission **before** one background launch, against revalidated native installed-bundle identity. A launch without a window is reported without retry.

Every look/input checks the native window owner's App grant. Missing access presents Not now / This chat / Always. Invocation context creates no grant. Decline/revocation blocks that app for the turn, including after reset. Stop, stale approval and replaced identity cannot grant access. Revocation cancels calls and discards late content; already-sent mutations remain uncertain.

## Observations

```javascript
show(await state.app.screenshot()); // getScreenshot() is an alias
const ax = await state.app.getAXState();
const query = await state.app.query({role: "AXButton", name: "Save"});
show(await state.app.zoom({x: 0, y: 0, width: 100, height: 100}));
```

Images: `{type:"image",mimeType,data,width,height}` with base64 data. Full screenshots are PNG, capped at a 1600-pixel long edge. Zoom requires a full screenshot and returns an inspection-only JPEG. Take a new full screenshot after zoom before coordinate input.

AX state: `{elements,tree,complete:false,truncated,degradedReason?}`. Actionable elements: `{row,token,role,name?,value?,identifier?,enabled?,selected?,actions?}`. Query accepts nonempty `role` and/or `name` strings (up to 256 bytes each) and returns `{matches,complete:false,truncated,degradedReason}`. Matching is exact and case-sensitive against fresh native rows. Missing rows never prove absence; the driver does not certify exhaustive trees. Reads walk at most 1000 nodes.

A successful screenshot, AX read or query establishes the default window for direct actions. `cua.screenshot()` selects the front window of the current external app using invocation-style selection. A handle's look stays on its pinned window. There is no full-display capture.

## Targets and actions

Targets: `{role?,name?}`, an observed numeric row, an observed token string, or `[x,y]` screenshot pixels.

Selectors read fresh and require one match; ambiguous, truncated or degraded reads refuse. Rows/tokens belong to the current window observation; another read through an alias replaces them. Input consumes previous observation authority even if refused.

Coordinates require a current single-use full screenshot from the same window and driver session. The driver checks expiry, identity and size. Window movement is allowed; content changes within the window are not detected.

| Handle method | Supported behavior |
| --- | --- |
| `h.click(target, options?)` | AX or pixels. Options: `action`, `button:"left"|"right"`, pixel `count:1|2`. |
| `h.doubleClick(target)` | AX; pixels use one capture-bound click with count 2. |
| `h.rightClick(target)` | AX; pixels use one capture-bound right-button click. |
| `h.typeText(text, target?)` | AX or current focus in the pinned window; inserts text. |
| `h.pressKey(keyOrChord, target?)` | AX or current focus. `"cmd+s"` or `["cmd","s"]` sends a chord. `hotkey` is an alias. |
| `h.scroll(target, direction, amount?)` | AX only. Direction: up/down/left/right. Amount: 1–50 line units, default 3. |
| `h.setValue(target, value)` | AX only; value is a string interpreted by the control. |
| `h.selectText(target, text)` | AX only; selects one exact occurrence using fork-specific UTF-16 selection/read-back. |
| `h.drag(from,to)` | Returns `unsupportedTarget` without dispatch under this pin. |

AX click actions: `press`, `show_menu`, `pick`, `confirm`, `cancel`, `open`, `show_alternate_ui`, `show_default_ui`. Use actions observed on the control. Click modifiers and middle-button input are not exposed.

Pixel typing, keys, scrolling, set-value and selection return `unsupportedTarget`. These routes lack capture-bound admission; Oko does not synthesize click-plus-input fallbacks. Delivery mode is fixed by Oko, not selectable in a cell. Desktop, clipboard, browser, raw-driver and file-output options are absent.

Direct methods: `cua.screenshot`/`getScreenshot`, `click`, `doubleClick`, `typeText`, `pressKey`/`hotkey`, plus discovery and sleep. Direct input requires a fresh observation and uses its window. Other methods require a handle.

## Verification

```javascript
await state.app.verify({window: {exists: true}});
await state.app.waitFor({
  element: {
    selector: {role: "AXTextArea", nameContains: "Body"},
    valueEquals: "Expected content"
  }
}, {timeoutMS: 5000, stableSamples: 2});
```

Use one condition or 1–8 conditions combined with AND. Each contains either:

- `window:{exists?,bounds?:{x,y,width,height,tolerancePX?}}`, with native screen-point bounds and optional tolerance 0–100.
- `element:{selector:{role?,nameContains?},exists?,valueEquals?,enabled?,selected?}`, with at least one assertion. `nameContains` explicitly uses native substring matching. Element `exists:false` is unsupported because absence is unprovable.

`verify` performs one sample. `waitFor` uses the driver's bounded polling: default 5000 ms/two stable samples; options allow 0–10000 ms and 1–5 samples. Zero timeout requires one sample. Cell deadlines and revocation still apply.

Results: `{status:"satisfied"|"unsatisfied"|"unknown",stable,samples,elapsedMS,predicates:[{index,status,unknownReason}]}`. Unknown is not success. Verification consumes previous target/capture authority and produces no actionable rows.

## Receipts

Actions/refusals return `{effect,dispatch,route?,delivery?:{mode},code?,hint?,deliveredCount?}`.

- Effects: `confirmed`, `partial`, `unverifiable`, `suspected_noop`, `refused`, `unknown`.
- Dispatch: `notDispatched`, `completed`, `unknown`. Transport completion is not task success.
- Missing/unusable mutation receipts retain uncertainty. Oko never repeats the mutation.
- Stop during a preparatory read is distinct from Stop after any mutation bytes reached the pipe.

Observe effects before deciding on another action. A refusal does not authorize a retry; observe the state before deciding on another action. Foreground is already the demo default for supported input.
