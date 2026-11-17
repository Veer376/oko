# Computer use: decisions

Short log for the computer-use rewrite. One line per decision plus the reason. The build order is in [PLAN.md](PLAN.md), the API in [API.md](API.md) and the permission in [PERMISSIONS.md](PERMISSIONS.md). Nothing here is built yet.

## Decided

| Date | Decision | Why |
| --- | --- | --- |
| 2026-11-17 | The model keeps **one tool**, the JavaScript REPL (`cua_repl_js`). No separate function tools. | It works today, and loops and waits inside one call suit long tasks. |
| 2026-11-17 | **Rewrite the wrapper in Swift inside Oko**, using macOS JavaScriptCore in a small helper process. Node and the Python bootstrap go away. | Most wrapper bugs come from coordinating a separate Node process and from rewriting model code. |
| 2026-11-17 | The `cua` API is **Oko's contract**. Backends sit behind it and can be swapped without changing what the model writes. | Lets the browser backend change (driver now, extension later) with no prompt change. |
| 2026-11-17 | Values kept across REPL calls go on a **`state` object**; the model chooses what to keep. Revisit if it hurts. | Removes the code-rewriting step. Easy to change later. |
| 2026-11-17 | **Direct functions** such as `cua.click([x, y])` act on the window of the last look, with no binding step. **One set of verbs** serves accessibility and visual targets; the target decides which. | Quick navigation without ceremony, and one set of names for the model. |
| 2026-11-17 | **Standalone MCP use of the wrapper is dropped.** | Not needed; other agents can use the driver's own MCP. |
| 2026-11-17 | **No whole-screen control and no Screen permission.** Every look and action targets one window. | Whole-screen would expose apps the user never allowed; one window is enough for quick navigation. |
| 2026-11-17 | **The App permission is the only computer-use permission for now**, and delivery is always background. | Foreground is parked (next row). |
| 2026-11-17 | **Foreground, including the edge glow, is parked.** When the driver refuses a background action, the model tries another background route or tells the user. The design is kept in PERMISSIONS.md. | Too many open edge cases (telling input apart, idle pauses, how long the glow shows) for something nothing depends on yet. Doable work must not wait on it. |
| 2026-11-17 | **Build order: native REPL first, then foreground, then browser**, in the slices of PLAN.md. | One finish line at a time. |
| 2026-11-17 | **The driver ships inside Oko.** Oko starts the bundled binary as `cua-driver mcp --direct`, so macOS permissions belong to Oko. Replaces `/Applications/CuaDriverLocal.app`. | One app, one permission setup. In the fork's source only `serve` disclaims responsibility; plain `mcp` hands work to a daemon started through LaunchServices, while `--direct` stays Oko's child. To be proven in slice 1. |

## Leaning, not final

- **No Node fallback.** The new runtime replaces the Node one when it reaches the model, and Node is deleted after qualification. The Node path cannot run today: `/Applications/CuaDriverLocal.app` is gone, and it had already failed its signature check on 2026-11-16.
- **Direct functions start small:** `screenshot`, `click`, `doubleClick`, `typeText`, `pressKey`. Handles from `getApp` get every function.
- **A look is one window:** the front window of the app in front (never Oko's own), or a handle's own window. Never the whole display.
- **`state` lasts for one turn**, like today's bindings. Looks and handles are per turn too.
- **Invocation screenshot through the driver, later** (slice 7). Not needed for `cua.click()`: the model looks first. Worth it only if a measurement shows the driver's look, which always reads the accessibility tree too, is fast enough.
- **Invocation context stays one window.** Other visible apps could be named in text so the model knows they exist and can ask for them.

## Open

- Whether `--direct` gives the driver everything Oko needs on macOS. Known: it turns off the driver's cursor overlay. Slice 1 answers it; the fork's embedded-host mode is the fallback.
- The pass bar for qualification (slice 6), agreed before the run.
- Whether the app the user invoked Oko from needs a card before a look (slice 3).

## Parked

- **Foreground.** Design and open questions in [PERMISSIONS.md](PERMISSIONS.md#parked-foreground). Returns as slice 8.
- **Browser.** Slice 9. The driver's browser tools first; a Chrome extension for automatic connection only if Chrome's Allow prompt turns out too frequent.
- **App-level functions** such as notes and music, shared with ` ```oko ` blocks. Revisit when a real task is too slow or unreliable through the UI.
- **Overlays drawn by Oko** (cursor, rings, highlights) from capture coordinates. `--direct` turns the driver's own cursor overlay off.
