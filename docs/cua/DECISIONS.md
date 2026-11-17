# Computer use: decisions

Short log for the computer-use rewrite. One line per decision plus the reason. The API is in [API.md](API.md) and permissions in [PERMISSIONS.md](PERMISSIONS.md). Nothing here is built yet.

## Decided

| Date | Decision | Why |
| --- | --- | --- |
| 2026-11-17 | The model keeps **one tool**, the JavaScript REPL (`cua_repl_js`). No separate function tools. | It works today, and loops and waits inside one call suit long tasks. |
| 2026-11-17 | **Rewrite the wrapper in Swift inside Oko**, using macOS JavaScriptCore in a small helper process. Node and the Python bootstrap go away. | Most wrapper bugs come from coordinating a separate Node process and from rewriting model code. |
| 2026-11-17 | The `cua` API is **Oko's contract**. Backends sit behind it and can be swapped without changing what the model writes. | Lets the browser backend change (driver now, extension later) with no prompt change. |
| 2026-11-17 | Values kept across REPL calls go on a **`state` object**; the model chooses what to keep. Revisit if it hurts. | Removes the code-rewriting step. Easy to change later. |
| 2026-11-17 | **Standalone MCP use of the wrapper is dropped.** | Not needed; other agents can use the driver's own MCP. |
| 2026-11-17 | **Browser work waits** until the REPL rewrite works. | One finish line at a time. |
| 2026-11-17 | **No whole-screen control and no Screen permission.** Every look and action targets one window. | Whole-screen would expose apps the user never allowed; one window is enough for quick navigation. |
| 2026-11-17 | **Only two permissions: App and Foreground.** Background is the default. Foreground needs the model to ask, inside the action itself, and the user to allow. No separate permission tool. | The model can often find a background route first; asking only when it must keeps prompts rare. |
| 2026-11-17 | **Foreground choices are Once, This turn and This chat. Never Always.** The edge glow shows only while a grant is live and a turn is running. The user's own input ends the grant. | Taking the front is disruptive, so it must stay short-lived and visible. |
| 2026-11-17 | **The driver ships inside Oko.** Oko starts the bundled binary itself in the driver's `--direct` mode, so macOS permissions belong to Oko. Replaces `/Applications/CuaDriverLocal.app`. | One app, one permission setup. By default the driver relaunches itself through macOS so permissions belong to the driver app; `--direct` keeps it a child of Oko. |

## Leaning, not final

- **Direct functions act on the window of the last look.** `cua.click(t)` needs no binding because `cua.screenshot()` or `cua.getAXState()` already chose the window. Same verbs and targets as a pinned window.
- **One verb set for AX and visual.** The target decides: `{role, name}` or a token is AX, `[x, y]` is visual.
- **Direct functions start small:** `screenshot`, `click`, `doubleClick`, `typeText`, `pressKey`.
- **A look is one window:** the front window of the app in front, or a handle's own window. Never the whole display.
- **Foreground still needs the App permission.** Aryaveer proposed skipping it while foreground is on, since the user can see. Kept for now because a single click finishes before anyone can react, the model reads the app either way, and the user may not be watching.
- **Foreground covers all apps with the App permission**, not asked per app.
- **Invocation screenshot through the driver, later.** Not needed for `cua.click()` to work: the model can look first. Worth it after a speed measurement, because the driver always reads the accessibility tree with a screenshot.
- **Invocation context stays one window.** Other visible windows could be named in text (app names) so the model knows they exist and can ask for them.

## Open

- Telling the user's own input apart from the driver's foreground input, so an agent click does not end its own grant. Needs a test.
- Foreground: how long a pause counts as idle, and what the user sees while an action is held.
- Whether `--direct` mode on macOS gives the driver everything it needs. Known: it turns off the driver's own cursor overlay, which Oko would draw itself.

## Parked

- App-level functions such as notes and music, shared with ` ```oko ` blocks. Revisit when a real task is too slow or unreliable through the UI.
- Chrome extension for automatic connection. Revisit after measuring how often Chrome's Allow prompt appears.
- Overlays drawn on apps (rings, highlights) from capture coordinates.
