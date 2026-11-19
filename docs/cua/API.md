# Computer use: API draft

Draft of the `cua` contract the model sees inside the REPL, and how each function maps to the pinned driver (`cua-driver` 0.38.0). Decisions behind it are in [DECISIONS.md](DECISIONS.md). Names marked *new* do not exist in today's wrapper.

## Shape

A **handle** is one exact window. Every verb exists on a handle.

- `cua.getApp(name | {pid, windowId})` returns an explicit handle. Use it for background work in a named app.
- `cua` itself is the handle for **the window of the last look** (`cua.screenshot()` or `cua.getAXState()`). Use it for quick navigation. With no prior look in the turn, a direct action is refused.

A look always returns **one window, never the whole display**. A direct look takes the front window of the app the user has in front, chosen the same way as Oko's invocation screenshot ([SCENE_CAPTURE.md](../context/SCENE_CAPTURE.md)). A handle's look takes that handle's window, even when it is behind other windows.

A **target** is `{role, name}` (found fresh), an element token or row number from the last read, or `[x, y]` pixels from the last screenshot.

## Functions

| Function | Driver tool | Notes |
| --- | --- | --- |
| `cua.listApps()` | `list_apps` | |
| `cua.listWindows()` | `list_windows` | |
| `cua.getApp(sel)` | `list_apps`, `list_windows`, `launch_app` | Oko picks and pins the window. |
| `cua.sleep(ms)` *new* | none | Runs in the script host. |
| `h.screenshot()` | `get_window_state` | `getScreenshot` stays as an alias. |
| `h.getAXState()` | `get_window_state` | |
| `h.query(sel)` | `get_window_state` with a query | |
| `h.zoom(rect)` *new* | `zoom` | |
| `h.click(t, opts)` | `click` | `[x, y]` sends the screenshot's capture ID. |
| `h.doubleClick(t)` | `double_click` | |
| `h.rightClick(t)` *new* | `right_click` | |
| `h.typeText(text, t?)` | `type_text` | |
| `h.pressKey(key, t?)` | `press_key`, `hotkey` | `"cmd+s"` routes to `hotkey`; `hotkey()` stays as an alias. |
| `h.scroll(t, dir, n?)` | `scroll` | |
| `h.drag(from, to)` *new* | `drag` | |
| `h.setValue(t, v)` | `set_value` | |
| `h.selectText(t, text)` | `select_text` | Fork-specific; must be preserved. |
| `h.waitFor(cond)` *new* | `verify_state`, polled | |
| `h.verify(cond)` *new* | `verify_state` | |
| `print(v)`, `show(img)` | none | Replace `nodeRepl.write` and `emitImage`. |

`h` is `cua` or a handle from `getApp`. The first direct set is `screenshot`, `click`, `doubleClick`, `typeText`, `pressKey`. `cua.rewriteDocumentation()` and `nodeRepl.*` are removed; the reference lives in the tool description.

## Results

Every action returns the driver's result unchanged in meaning: `effect` (`confirmed`, `partial`, `unverifiable`, `suspected_noop`, `refused`), `route`, `delivery.mode`, and a `hint`. Oko adds nothing and never retries an action whose effect is unknown.

## Who holds what

Model code never talks to the driver. Each `cua` call is a request to Oko, and Oko calls the driver. Oko keeps the process ID, window ID and the screenshot's capture ID for every handle; the model only receives the image or the tree.

## Checks Oko runs before every action

Permissions are defined in [PERMISSIONS.md](PERMISSIONS.md).

1. The turn is still live (Stop fences new input).
2. The app that owns the target window has the App permission; if not, Oko asks.
3. Coordinates carry the capture ID of the screenshot they came from. On macOS the driver refuses the click unless it is the same window, at the same size, in the same driver session, and the capture has not expired. Coordinates are window-local, so a moved window is fine. A change of content inside the window (scrolled, new message) is not detected; the model looks again after each action.
4. Delivery is always background; the contract has no foreground option for now. When the driver can act only in the foreground it refuses, nothing happens on screen, and the refusal goes back to the model.
5. Oko never sends an action twice and never escalates on its own. A refusal or an unconfirmed result goes back to the model, which looks and decides.

## Driver tools not exposed

| Tool | Reason |
| --- | --- |
| `run_script`, `run_steps` | Oko's REPL replaces them. |
| `get_desktop_state`, desktop-scope `click` | Whole screen and real pointer. Not in scope. |
| `invoke_menu`, `clipboard_read`, `clipboard_write` | Useful; add when a task needs them. |
| `bring_to_front`, `set_window_frame`, `kill_app` | Change the user's desktop; no current need. |
| `browser_*`, `get_browser_state`, `page` | Browser phase. |
| recording, cursor theme, config, update, extension tools | Driver administration, not agent work. |
