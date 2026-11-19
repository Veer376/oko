# Computer use: build plan

Written 2026-11-17 and updated the same day, after the harness work landed on `main`. Nothing is built yet. Decisions are in [DECISIONS.md](DECISIONS.md), the `cua` contract in [API.md](API.md) and the permission in [PERMISSIONS.md](PERMISSIONS.md).

## Goal

The agent can look at and operate one app window at a time, in the background, through the one `cua_repl_js` tool. Oko carries the driver itself. Node, the Python bootstrap and `/Applications/CuaDriverLocal.app` are gone. Foreground comes after that works, then the browser.

## Where things stand

Checked on 2026-11-17.

- **Computer use cannot run on this Mac.** The installed runtime points at `/Applications/CuaDriverLocal.app`, which no longer exists. On 2026-11-16 it had already failed `codesign --verify` ([cleanup validation](../history/computer-use/reviews/CUA_CLEANUP_VALIDATION_2026-11-16.md)).
- **The chain is long.** Swift starts `/usr/bin/python3 bootstrap.py`, which starts Node 24 from `/usr/local/bin/node`, which reaches the driver through a daemon started by LaunchServices. A user without Node cannot run it.
- **The custom harness switches computer use off** ([CodexAppServer.swift:345](../../Sources/Agent/CodexAppServer.swift)) until its [step 6](../HARNESS_PLAN.md), which takes the tools from slice 5 of this plan.
- **The tool seam already fits.** `ComputerUseBridge` hands Codex two `CodexDynamicTool` values: a name, a schema and a Swift closure. The harness can register the same values, so the rewrite changes what runs behind them, not how they are registered.
- **The panel already knows computer use.** `AgentToolPresentation` in [AgentToolActivity.swift](../../Sources/Agent/AgentToolActivity.swift) has a `.computer` kind for `cua_repl` tools, and `exec_command` already shows a title per call. Slice 5 adds `cua` titles there instead of a new activity type.
- **App scope is a list in Settings** (`selectedApps` inside the runtime's `connection.json`), not an ask on first use.

## Where to build

The harness work through step 5 is on `main` (`15edc0a`), together with the first version of these documents.

- **Its own worktree, cut from `main`.** Use a branch such as `cua/native-runtime`. The main checkout stays free for harness steps 6–8.
- **Slices 1–4 only add things**: a build step for the driver, a helper target, new Swift files in `Sources/ComputerControl/`, a permission kind. They stay out of `Sources/Agent/` and the panel files, where harness work continues. Both sides change `project.yml`; regenerate the Xcode project rather than merging `project.pbxproj` by hand.
- **Before slice 5, rebase onto `main`.** Slice 5 touches the agent and panel files, so it starts from whatever harness work has landed by then, step 6 especially.
- **One installed Oko at a time.** Installing a computer-use build replaces the harness build in `/Applications`; switch deliberately.
- **Harness step 6 waits for slice 5** for its computer-use half and registers the new tools, not the Node ones. Its ask tool does not depend on this plan.

## Slices

Each slice ends in something that runs and is tested. A slice starts when the one before it is done, with one exception: slice 2 may start against a fake driver while slice 1 waits for a go-ahead.

### 0. Branch

- Commit the latest `docs/cua/` on `main`, so both checkouts read the same plan.
- Create the worktree and branch from `main`.

**Done when** the branch exists and holds all four documents, including this plan.

### 1. Driver inside Oko

Everything else assumes Oko can run the driver itself and own the macOS permissions, so this goes first.

- Build the driver from the pinned fork with the existing `ComputerUse/scripts/prepare-sources.py` and `build-native.sh`, keeping the provenance record. Copy it into `Oko.app/Contents/Helpers/` during the app build and sign it with Oko's identity. It adds about 39 MB.
- A Swift owner for the driver process starts `cua-driver mcp --direct` as Oko's child. Environment: `DO_NOT_TRACK=1`, `CUA_DRIVER_RS_TELEMETRY_ENABLED=0`, `CUA_DRIVER_RS_UPDATE_CHECK=false`, plus `PATH` and `HOME` only, as the Node wrapper does today. Its stderr is drained and never logged. It ends with Oko.
- A new Swift MCP client for the driver, reusing the line framing, pending-request and timeout code from `ComputerUseTransport` (the old file stays until slice 6). It calls `start_session` once per driver process. If the driver dies, a call in flight is reported as unknown, and the next call starts a new driver; earlier captures are then invalid.
- Why `--direct`: in the fork's source only the `serve` command disclaims responsibility for macOS permissions. Plain `mcp` hands work to a daemon started through LaunchServices, which owns its own permissions. `--direct` keeps the driver as Oko's child. The cost is that the driver's cursor overlay is off; Oko-drawn overlays stay parked.
- Fallback if `--direct` falls short: the fork's embedded-host mode (`serve` with `--socket` and `CUA_DRIVER_EMBEDDED=1`), which keeps the overlay.

**Done when**, in the signed app: `list_apps`, `get_window_state` on a TextEdit window, one background `click` and one `type_text` into TextEdit all succeed; no permission prompt or System Settings entry names the driver; quitting Oko leaves no driver process.

**Needs Aryaveer's go-ahead** for a new signed binary in the bundle, a check of macOS permissions, and real input on the desktop. [ComputerUse/AGENTS.md](../../ComputerUse/AGENTS.md) then changes: the allowed driver becomes the binary inside Oko.app with its provenance record.

### 2. Script host and a first call end to end

- A small helper target, `OkoScriptHost`, runs model code with JavaScriptCore. It is bundled and signed with Oko and holds no permissions. JavaScriptCore has no file, network, process or timer functions, so model code can reach only what Oko gives it.
- Each cell runs as the body of an async function, and `return` gives its result. `state` keeps values between cells for the turn. The host provides `print`, `show` and `cua.sleep`. Every `cua` call goes to Oko as one line of JSON and waits for the reply.
- A Swift owner for the helper starts it, times each cell, kills it on Stop or reset, and after a crash starts a fresh one and says plainly that `state` was lost.
- A Swift owner for computer-use operations keeps the last look: process, window and capture ID. Model code never sees them.
- Only two functions: `cua.screenshot()`, which looks at the front window of the app in front (never Oko's own, picked the same way as the invocation screenshot in `NativeWindowCapture`), and `cua.click([x, y])`, which sends that look's capture ID.
- One diagnostic event per `cua` call: name, app, effect and time taken. Never screenshots, accessibility text, code or clipboard content.
- A Debug-only entry point runs one cell in the signed app and writes the result to a file, so slices 2–4 can be checked without the model.

**Done when** tests with a fake driver cover a normal reply, a timeout, Stop during a call (no input after Stop), a helper crash and an endless loop that gets killed; and in the signed app, a cell that looks at TextEdit and clicks a button works, while a click after the window was resized comes back refused by the driver, not as success.

### 3. App permission

Comes before the full API, so every function is built with the check.

- Add an application kind to `ResourcePermissionStore`, keyed by bundle ID. Oko reads the bundle ID from the process that owns the window, never from a name in model code.
- Every look and action checks it before the driver is called. A missing grant holds the call and shows the existing card: Not now, This chat, Always. After the card, Oko checks that the turn is still live before calling the driver. Not now returns a result saying nothing was done.
- Settings lists allowed apps, each with revoke. The old selected-apps list is dropped; the first use asks again.
- Decide whether the app the user invoked Oko from needs a card before a look ([PERMISSIONS.md](PERMISSIONS.md), Open).

**Done when** tests cover allow, decline, a stale or cancelled request, Stop while the card is up and revoke during a turn, as harness step 5 did; and the signed app asks once per app.

### 4. The full `cua` contract

- Everything in [API.md](API.md). Handles from `cua.getApp` get every function; `cua` itself starts with `screenshot`, `click`, `doubleClick`, `typeText` and `pressKey`.
- `getApp` launches an app in the background when it is not running; the driver's `launch_app` does not bring it to the front.
- Targets: `{role, name}`, an element token or row, or `[x, y]`.
- Results in Oko's own shape, carrying the driver's effect, route, delivery and hint. An unknown effect is never retried.
- One reference file, given to the model in the tool description. `cua.rewriteDocumentation()` and `nodeRepl.*` go away.

**Done when** each function has fake-driver tests for targets, refusals and result shape, and one scripted run in the signed app uses each function on TextEdit, Notes and Finder.

### 5. Give it to the model

- `ComputerUseBridge` keeps the tool names `cua_repl_js` and `cua_repl_js_reset` and runs on slices 1–4. There is no Node fallback: the Node path cannot run today, so it would protect nothing.
- Codex receives the tools as today. Harness step 6 registers the same values and removes the off switch in `CodexAppServer.swift`.
- The panel and notch show each call through the existing `.computer` kind in `AgentToolPresentation`, with a title per call such as "Looking at Notes" or "Clicking in Notes", the way `exec_command` shows its title.
- Stop and New chat end the cell; the next turn starts with empty `state`.
- Remove the foreground flag from the policy and its timeline row, so nothing suggests foreground exists.

**Done when** a spoken request in the signed app, such as "add milk to my latest note", completes; Stop in the middle of a cell leaves the app usable; `scripts/test-integration.sh automated` passes.

### 6. Qualify, then remove Node

- Pick a fixed set of native tasks from [the task bank](../../evaluations/agent-lab/CATALOG.md) (Notes, Finder, documents, spreadsheets; no browser). Agree the pass bar before the run.
- Delete the Node runtime: `ComputerUse/src`, its Node tests, `package*.json`, `node_modules`, the Python bootstrap and installer, the `connection.json` flow, the Swift code and tests that only serve them, and the diagnostics viewer's old API catalog. Keep the driver pin and build scripts.
- Ask before deleting `~/Library/Application Support/CompanionComputerUse/`.
- Update `ComputerUse/AGENTS.md`, `docs/ARCHITECTURE.md` and `docs/INTEGRATION_TESTING.md`. Mark the old `COMPUTER_USE_*` documents as history.

**Done when** the bar is met, Oko builds and passes its tests on a Mac without Node, and no current document points at the Node runtime.

### 7. Better first look

Measure first.

- Compare the time of the driver's `get_window_state` with Oko's invocation screenshot. If it is close, take the invocation screenshot through the driver, so the model can click straight from the first image.
- Name the other visible apps in the invocation context, as text.

### 8. Foreground

Design parked in [PERMISSIONS.md](PERMISSIONS.md#parked-foreground). Starts with a test that tells the user's own input apart from the driver's.

### 9. Browser

The driver's browser tools behind the same `cua` contract first. A Chrome extension only if Chrome's Allow prompt turns out too frequent.

## Rules while building

- Background only until slice 8. The contract has no foreground option.
- Model code never reaches the driver; every call passes through Oko's checks.
- An action whose effect is unknown is never retried.
- No screenshots, accessibility text, evaluated code or clipboard content in logs.
- Signing, macOS permission changes and real desktop input need Aryaveer's specific go-ahead ([AGENTS.md](../../AGENTS.md)).
- Slices 1–6 run `scripts/test-integration.sh automated` before they count as done.
