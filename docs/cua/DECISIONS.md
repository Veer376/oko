# Computer use: decisions

Short log for the computer-use rewrite. One line per decision plus the reason. The build order is in [PLAN.md](PLAN.md), the API in [API.md](API.md) and the permission in [PERMISSIONS.md](PERMISSIONS.md).

## Temporary override, 2026-11-20

For attended use/demos, Aryaveer authorized foreground delivery by default before slice 8. The single policy owner is `ComputerUseInput.deliveryMode`; AX-only set-value and selection stay background. Keep App consent, exact targets, Stop and uncertainty intact. The earlier background-only decisions below describe the original rollout and are superseded for this build. Scoped foreground cards, idle/user-input arbitration and activity treatment remain slice 8. See [the current exception](PLAN.md#temporary-foreground-demo-policy--2026-11-20).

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
| 2026-11-17 | **The driver ships inside Oko.** Oko starts it as `cua-driver mcp --direct`. | The direct child avoids a separate LaunchServices daemon. Signed TextEdit acceptance confirmed that macOS attributed Accessibility and Screen Recording to Oko. |
| 2026-11-17 | **Use the direct transport's implicit session.** Oko starts it with window capture scope and gives each process a new local token. | The driver already isolates the session by transport, and tools such as `list_apps` reject a public session argument. |
| 2026-11-17 | **Build the pinned driver explicitly before Xcode embeds it.** Record the source, raw executable hash and final bundled hash. | Xcode can verify and reuse an artifact without downloading or rebuilding the toolchain during app builds. |
| 2026-11-17 | **One JavaScriptCore helper per turn, with async function bodies and a `state` object.** Oko serializes native calls in invocation order. | Cells keep explicit state without code rewriting; an infinite loop cannot block Oko's Stop or deadline. |
| 2026-11-17 | **Every `cua` promise must settle before the cell ends.** An unawaited call retires the helper and fences native work. | Work from a completed cell must never act during a later cell. In-flight input remains unknown. |
| 2026-11-17 | **A click consumes Oko's last look even if refused.** PNG dimensions and native identity are checked by Oko; resize admission stays in the driver. | No stale capture survives a failed action, reset, driver generation change or helper crash. Window movement still works. |
| 2026-11-17 | **Use an opt-in Debug XCTest entry point inside the signed Oko app for scripted acceptance.** It writes an explicit private result file. | Slices 2–4 can exercise the real runtime without adding a model path or touching the active harness UI. |
| 2026-11-18 | **Ask before the first scripted look, including the invocation app.** | Sharing invocation context does not grant later capture or background input. |
| 2026-11-18 | **Application grants use the shared registry and card, keyed only by native bundle ID.** Keep them out of command profiles and command revision changes. | One authority owns consent; reading an app must not grant its files or retire a command worker. |
| 2026-11-18 | **Bind the exact grant when approval completes and check it at the native pipe write.** Revocation cancels in-flight work; regranting does not revive it. | Checks before an asynchronous actor hop alone allow stale queued input. Already-sent input remains unknown. |
| 2026-11-18 | **Remember application decline and revocation for the turn, including script resets.** | A script must not immediately reopen the same card through a later cell or route; a new user turn may ask again. |
| 2026-11-18 | **Disconnect the legacy bridge while removing its selected-apps UI.** Model registration remains slice 5. | The old bridge cannot enforce the new application grants, and preserving its route would bypass them. |
| 2026-12-22 | **The picture that goes with a voice request shows the whole display**, as it has since 21 November. A look or an action through `cua` still targets one window. | Oko points at things anywhere on the screen. The [privacy page](../product/PRIVACY.md) says what is sent. |

### Slice 4 decisions, 2026-11-18

- Ask for App permission before a closed-app launch, using revalidated native installed-bundle identity.
- Inventory exposes window selectors before consent; titles require a current app grant.
- Keep the driver pin. Pixel double/right clicks use capture-bound native click. Drag and pixel typing/keys/scrolling refuse; zoom is inspection-only.
- Handles for the same exact window share observations. Track mutation dispatch separately from preparatory reads.
- Share native process birth-time lookup between invocation capture and CUA handles. Use kernel process information when LaunchServices omits the launch date, as it does for the login-launched Finder process; keep exact process/window checks.
- Translate the fork's `select_text` range/read-back receipt at the driver boundary. Only explicit verified AX selection counts as confirmed; an ordinary successful tool response does not.

### Slice 5 decisions, 2026-11-18

- Replace the production Node bridge with one lazy native session per user turn. Codex and the harness share it through Oko permission contexts; text-only turns launch no helper.
- Keep tool names and existing aliases at `Sources/Agent/ComputerUseTools`. Provider schemas, raw values and text/image envelopes stay at that boundary; `ComputerUseBridge` owns typed session lifecycle only.
- Preserve `show` images as model image content, and include partial action receipts when a cell fails. Never replay an uncertain effect after a model continuation failure.
- Reset replaces script state/handles within the same permission owner. Stop and turn completion retire the owner; unconfirmed cleanup fences replacement. A new turn starts empty.
- Refresh native tool instructions when resuming a saved Codex thread. A one-time native-tool migration opens a fresh active chat while preserving indexed history.
- Remove the foreground flag and status row. Existing computer activity cards display each call's title.
- Keep the legacy bridge only under `Tests` until slice 6 removes the Node fixtures and runtime. There is no production fallback.

## Leaning, not final

- **Direct functions start small:** `screenshot`, `click`, `doubleClick`, `typeText`, `pressKey`. Handles from `getApp` get every function.
- **A look is one window:** the front window of the app in front (never Oko's own), or a handle's own window. Never the whole display.
- **`state` lasts for one turn**, like today's bindings. Looks and handles are per turn too.
- **Invocation screenshot through the driver, later** (slice 7). Not needed for `cua.click()`: the model looks first. Worth it only if a measurement shows the driver's look, which always reads the accessibility tree too, is fast enough.

## Open

- The pass bar for qualification (slice 6), agreed before the run.

## Parked

- **Foreground.** Design and open questions in [PERMISSIONS.md](PERMISSIONS.md#parked-foreground). Returns as slice 8.
- **Browser.** Slice 9. The driver's browser tools first; a Chrome extension for automatic connection only if Chrome's Allow prompt turns out too frequent.
- **App-level functions** such as notes and music, shared with ` ```oko ` blocks. Revisit when a real task is too slow or unreliable through the UI.
- **Overlays drawn by Oko** (cursor, rings, highlights) from capture coordinates. `--direct` turns the driver's own cursor overlay off.
