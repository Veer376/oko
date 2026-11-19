# Persistent REPL with upstream CuaDriver

2 November 2026. This native adapter uses the signed local driver from the pinned Veer376/cua fork. The official CuaDriver.app is not a supported fallback. The installed bootstrap validates the fork driver identity and select_text capability before launch.

## Ownership and launch

The existing MCP `js` / dynamic `cua_repl_js` uses the supervised persistent worker. Variables, functions and app wrappers survive successful cells in the owning control session. Reset, Stop, execution timeout, release and process replacement clear bindings. In Oko, normal accepted-turn retirement resets the evaluator and its native generation; only the idle MCP transport survives for reuse. The next user turn requires a fresh app binding and observation.

**P5.2 declaration boundary (November 5, 2026):** Direct program-level `let`/`const`/`var`, named functions/classes and destructuring declarations persist between cells. Explicit anonymous/parenthesized function and class _expressions_ return values without creating bindings. Hoisted function declarations must not move ahead of directive prologues (`"use strict"`). Declaring a persistent binding named `globalThis`, `__cuaInternalLogs`, `__proto__`, `undefined`, `NaN`, `Infinity`, `cua`, `nodeRepl`, or `console` is refused before evaluation; use a different name. Malformed source wrapped in an invalid extra pair of parentheses is **not** silently repaired or executed. Only **direct** program-level declarations are persisted: a `var` introduced solely inside a `for` header or nested block remains scoped to that asynchronous cell and is not retained for the next call. Put a persistent variable at the top level before the loop if its result is needed later. This explicit subset is not full ECMAScript cross-cell lexical-environment emulation.

**P5.3 async boundary (November 5, 2026):** `setTimeout`/`clearTimeout` operate only in the active execution. Pending timers are discarded when that cell completes; timer callbacks are **not** a supported background-job mechanism across cells or turns. A synchronous exception inside a running timer, or an unhandled rejection while the top-level cell is still suspended, immediately retires the JS kernel with a bounded `js_exception` / `js_rejection` classification rather than waiting for a misleading deadline. The native call may have been dispatched earlier; that receipt and `unknown` delivery are never erased or retried automatically. Previously handled/caught JS errors still use the ordinary cell completion path. Host authorization loss is reported as an authorization issue and also retires the affected kernel. Tests use synthetic providers and a standalone forked worker; this is **not** independent signed macOS desktop acceptance.

`UpstreamNativeProvider` maps the native facade to public CuaDriver operations. `UpstreamClient` owns one stdio proxy and named Driver session. The signed Driver owns permissions and effects; the inherited host channel owns turn authority. Shared daemons are never stopped by the adapter.

After `npm run build`, launch `node dist/server.js` with:

```sh
export COMPANION_CUA_NATIVE_PROVIDER=upstream
export COMPANION_CUA_UPSTREAM_EXECUTABLE=/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local
export COMPANION_CUA_HOME=/absolute/private/runtime-directory
# Optional already-running dedicated daemon:
# export COMPANION_CUA_UPSTREAM_SOCKET=/absolute/private/driver.sock
# Optional bundle-ID scope; old helper grants do not transfer:
# export COMPANION_CUA_SELECTED_APPS='["dev.macvoicecompanion.computeruse.fixture"]'
```

Old installed-helper bootstrap/profile/release environments are rejected in this mode. The proxy requests no browser-profile grant and disables telemetry/update checks. These are direct source-launch settings. `scripts/install-upstream-runtime.py --root /absolute/private/installed/upstream --node /absolute/path/to/node --driver /Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local` freezes a built runtime and writes its separate private profile/launcher. It preserves prior upstream profiles for rollback and does not start or grant the Driver.

## Interface and compatibility

```js
var windows = await cua.listWindows({ emit: false });
// Select an actual inventory result first.
var app = await cua.getApp({ pid: selected.pid, windowId: selected.windowId });
var state = await app.getAXState();
// A later cell reuses app and ordinary JavaScript variables.
await app.click(indexFromThatState);
await app.getAXStateAndScreenshot();
```

App selectors match names, bundle IDs, and paths literally first. If there is no literal match, Companion accepts a unique display name after ignoring Unicode direction controls (for example, `WhatsApp` for a name prefixed with U+200E). Bundle IDs and paths are compared literally, and app scope still applies. Duplicate literal names from helper processes resolve only when exactly one matching running process owns windows. Companion launches the app when needed and binds to its sole eligible window or a clearly frontmost on-screen window. Ambiguous targets require explicit selection. Bindings stay pinned; they do not follow a later frontmost window or replace a closed window with a sibling. Current snapshot tokens ground numeric actions; observing the same window through another wrapper invalidates its old index map. Coordinate clicks require a captured frame and pass its capture ID.

Binding performs no capture. Choose one explicit getter: `getAXState()` returns structured state, `getScreenshot()` returns image bytes, and `getAXStateAndScreenshot()` returns `{ state, screenshot? }`. State retains native fields, partialness and display-only rows; `query()` retains complete native matches. Oversized observations fail explicitly. Full (non-diff) maps keep numeric rows meaningful. Screenshot-only reads retain rows only with native proof of the same snapshot.

The bound input methods are `click`, `doubleClick`, `typeText`, `pressKey`, `hotkey`, `scroll`, `setValue` and `selectText`. Native option names and action results pass through; the bundled reference gives signatures. Typed/key input can address an observed element, a supported coordinate, or current focus. Native targeted typing can still fall back to focus; verify the intended field. Coordinates require a current capture and policy; pixel double-click uses capture-bound `click(count:2)`. Use `hotkey(["cmd","a"])` for a chord and `{by:"page"}` for page scrolling. Foreground requests are refused. There is no raw driver interface, paste or drag.

Agent-facing receipts keep the driver result and any native error. Ordinary diagnostics only keep bounded metadata. A completed native call need not have changed the UI; partial delivery and lost acknowledgements must not trigger automatic replay.

## Stop and recovery

Revocation immediately fences future dispatch and obsolete output. Pending responses remain tracked. Retirement requires response drain and exact `end_session` returning `active:false`. Timeout, crash or missing proof keeps admission fenced; reset retries that same cleanup owner without replaying input.

**Ordinary upstream MCP is serial.** An admitted native action may finish after the initial Stop request before `end_session` arrives. Stop acknowledgement waits for it. No preemption or reversal of effects is claimed. The restricted opt-in typed carrier is not a drop-in replacement for this full operation set.

## Verification

- Transport/provider tests exercise real stdio fixtures, serial Stop, late replies, cleanup retries/deadlines, crash, wrong server, exact windows, stale maps, app scope and unsupported-operation refusal.
- `scripts/upstream-native-acceptance.mjs --run` passed 11 checks against the _previously installed_ signed local fork driver (0.38.0) and an independent AppKit oracle: persistence; five exact clicks; sibling isolation; pinned background window while its sibling stays key; Unicode editing/typing, **fork `select_text` exact-range readback**; shortcut/arrow input; full-window screenshot; unsupported paste; native Stop/drain; fresh-run and process recovery without replay. The freshly built/signed candidate passed a scoped ten-check subset, but the full trial **failed** its sibling key-window transition. See `../../docs/history/computer-use/COMPUTER_USE_P0_P1_CHECKPOINT_2026-11-02.md`; do not count that candidate as accepted.
- The opt-in Swift `ComputerUseUpstreamRuntimeSmokeTests` passes through production Bridge/Transport with native AX/images, persistence, host Stop, recovery and obsolete-owner rejection. It does not prove the visible GUI Stop button or replace the installed app.
- The prior P0/P1 checkpoint reported **142 Node tests and 17 Python tests**. The opt-in Swift native smoke passed one executable scenario with two separate opt-in cases skipped against both installed and candidate signed drivers. This is a test-host result, **not** full signed Companion GUI acceptance. See the dated P0/P1 checkpoint for the failed candidate trial, outstanding ownership/focus gates, and explicit evidence paths.

Live runner requires explicit authorization and `COMPANION_UPSTREAM_ACCEPTANCE_CONFIG` pointing to private JSON with `socket`, `fixtureOracle`, `fixturePid`, `fixtureWindow`. Private evidence is under `research/evidence/upstream-repl/`. Failed trials remain: wrong harness host fields, then an incorrect one-UTF-16-unit arrow expectation over a Devanagari grapheme. The final arrow case ends in ASCII. Neither is counted as a Driver defect or pass. Review also caught partial diff maps, corrected by full observations and a regression test.

Still unverified: full native parity, rich paste, multi-display, immediate native preemption, browser replacement, conversation-long persistence and signed GUI Stop/model-driven workflow acceptance.
