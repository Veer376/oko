# Computer use: build plan

Written 2026-11-17, after the harness work landed on `main`. Decisions are in [DECISIONS.md](DECISIONS.md), the `cua` contract in [API.md](API.md) and the permission in [PERMISSIONS.md](PERMISSIONS.md).

## Temporary foreground demo policy — 2026-11-20

Aryaveer explicitly authorized foreground-by-default control for use and demos while slice 8 is deferred. This is intentional on `codex/cua-native-runtime`: clicks, typing, keys and scrolling request the pinned driver's foreground route. `setValue` and `selectText` remain AX-only. Reads and closed-app launch retain their existing behavior. App grants, exact-window targeting, capture freshness, Stop and unknown-effect handling remain enforced. File/network permissions are separate.

No per-action foreground approval or user-input/idle monitor is implemented by this exception. The driver attempts to restore the prior app after each action; interruption of an already-dispatched action can leave an uncertain effect or focus. This build is for attended demos, not unattended mixed user/agent input. The rollback switch is the single `ComputerUseInput.deliveryMode` owner; receipt admission follows that policy. Slice 8 must replace the temporary default with scoped foreground admission, user-input interruption handling and visible activity. The exception does not mark slice 8 complete.

Qualification: signed task-owned TextEdit click/type, independent activation/selection/value checks, prior-focus restoration and Stop before queued input. `OKO_CUA_DEMO_ACCEPTANCE=1 scripts/test-integration.sh native-cua-api` selects only this check with the existing opt-in and a new result path. Signed native results are recorded in `docs/INTEGRATION_TESTING.md`; fixture results alone do not establish native effects. Current status: main `f9bba11` is merged; automated integration and signed packaging passed. The authorized exact-document desktop run verified keyboard replacement/save, activation, focus restoration and Stop, but its Stage Manager pixel click refused with `capture_frame_mismatch`. The full foreground gate is failing, and installed Oko was preserved. The original driver pin remains selected; experimental driver fixes are separate. The next focused driver task is to preserve capture/frame authority across foreground activation and qualify a lasting click effect; do not bypass the mismatch or guess a preview transform.

## Goal

The agent can look at and operate one app window at a time through the one `cua_repl_js` tool. Delivery follows the temporary demo policy above until slice 8. Oko carries the driver itself. Node, the Python bootstrap and `/Applications/CuaDriverLocal.app` are gone. Scoped foreground consent comes in slice 8, then the browser.

## Where things stand

Updated 2026-11-19 on `codex/cua-native-runtime`.

- **Integrated with current main (`253a06b`).** The branch retains main's prompt ownership, JSON types, model selection, WebSocket transport and diagnostics. Automated integration passes; signed/live-model acceptance of this combined candidate remains pending. See the [integration record](MAIN_INTEGRATION.md).

- **Slices 1–4 passed their signed gates.** Oko owns a bundled, pinned driver and JavaScriptCore helper. The full background API checks application grants on every look/action; pinned-driver limitations remain explicit.
- **Slice 5 is implemented for both model runtimes.** `Agent/ComputerUseTools` owns schemas, the bundled API reference, aliases and model result envelopes. `ComputerUseBridge` owns one lazy native session per user turn. There is no production Node fallback.
- **The harness registers the same native tools.** This implements the computer-use half of [harness step 6](../HARNESS_PLAN.md#6-ask-tool-and-computer-use-tools); its ask tool remains separate.
- **Calls use the existing computer activity presentation**, with a bounded title. Stop, New chat and permission retirement fence native work and await cleanup. Each new turn starts with empty script state.
- **Application grants appear in Settings.** The selected-apps list is not imported. The old foreground policy and timeline row were removed; the temporary demo default above now controls delivery.
- **Slice 5 passes its automated, signed harness and spoken-request gates.** The live model edited disposable TextEdit content, Stop interrupted a confirmed sleeping cell, and a later turn recovered. Aryaveer then confirmed that a real spoken request focused the Codex composer and entered text. [Evidence](../INTEGRATION_TESTING.md#slice-5-model-tools).
- **Legacy Node files remain for slice 6 qualification/removal.** Its bridge is test-only. The old installed driver path was unavailable at the rewrite baseline ([cleanup validation](../history/computer-use/reviews/CUA_CLEANUP_VALIDATION_2026-11-16.md)).

## Where to build

The harness work through step 5 is on `main` (`15edc0a`), together with the first version of these documents.

- **Its own worktree, cut from `main`.** Work is on `codex/cua-native-runtime`. The main checkout stays free for harness steps 6–8.
- **Slices 1–4 stay isolated from model registration**: a bundled driver, helper, native operations and permission kind. Slice 3 also removes the selected-apps editor and disconnects the old bridge in `AppCoordinator`; four small agent-boundary guards exclude application grants from file/command profiles and handle revocation. Panel files stay untouched. Both sides change `project.yml`; regenerate the Xcode project rather than merging `project.pbxproj` by hand.
- **Before slice 5, check `main` and rebase if needed.** At the slice 5 boundary, both `main` and this worktree's base were `cf4d848`; no rebase was required. The separate `codex/custom-harness` checkout was preserved.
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

**Passed on 2026-11-17.** The isolated signed build passed TextEdit acceptance with Oko as the macOS permission subject and no surviving driver. The Swift MCP client retires the child on loss, timeout, cancellation or shutdown. See the [test procedure and results](../INTEGRATION_TESTING.md#slice-1-bundled-computer-use-driver).

### 2. Script host and a first call end to end

- A small helper target, `OkoScriptHost`, runs model code with JavaScriptCore. It is bundled and signed with Oko and holds no permissions. JavaScriptCore has no file, network, process or timer functions, so model code can reach only what Oko gives it.
- Each cell runs as the body of an async function, and `return` gives its result. `state` keeps values between cells for the turn. The host provides `print`, `show` and `cua.sleep`. Every `cua` call goes to Oko as one line of JSON and waits for the reply.
- A Swift owner for the helper starts it, times each cell, kills it on Stop or reset, and after a crash starts a fresh one and says plainly that `state` was lost.
- A Swift owner for computer-use operations keeps the last look: process, window and capture ID. Model code never sees them.
- Only two functions: `cua.screenshot()`, which looks at the front window of the app in front (never Oko's own, picked the same way as the invocation screenshot in `NativeWindowCapture`), and `cua.click([x, y])`, which sends that look's capture ID.
- One diagnostic event per `cua` call: name, app, effect and time taken. Never screenshots, accessibility text, code or clipboard content.
- A Debug-only entry point runs one cell in the signed app and writes the result to a file, so slices 2–4 can be checked without the model.

**Done when** tests with a fake driver cover a normal reply, a timeout, Stop during a call (no input after Stop), a helper crash and an endless loop that gets killed; and in the signed app, a cell that looks at TextEdit and clicks a button works, while a click after the window was resized comes back refused by the driver, not as success.

**Passed on 2026-11-17.** The 17 script-host fixture tests and automated integration passed. Signed TextEdit acceptance verified a background line-spacing menu click and a driver refusal after resize; the file-based Debug entry point also passed. The driver retains its `unverifiable` receipt until independently observed. A formatting-control limitation in the pinned driver's coordinate-to-AX route is recorded for a focused fork follow-up in the [test results](../INTEGRATION_TESTING.md#slice-2-javascriptcore-host).

### 3. App permission

Comes before the full API, so every function is built with the check.

- Add an application kind to `ResourcePermissionStore`, keyed by bundle ID. Oko reads the bundle ID from the process that owns the window, never from a name in model code.
- Every look and action checks it before the driver is called. A missing grant holds the call and shows the existing card: Not now, This chat, Always. After the card, Oko checks that the turn is still live before calling the driver. Not now returns a result saying nothing was done.
- Settings lists allowed apps, each with revoke. The old selected-apps list is dropped; the first use asks again.
- The invocation app also needs a card before its first scripted look; invocation context creates no grant.

**Done when** tests cover allow, decline, a stale or cancelled request, Stop while the card is up and revoke during a turn, as harness step 5 did; and the signed app asks once per app.

**Passed on 2026-11-18.** Automated integration passed: 844 Swift tests passed, 13 opt-in/environment skips, no failures; all 67 Python tests passed. The signed Oko host displayed one card for each of two native fixture apps, reused those grants for five captures and sent no input to either app. Revocation/Stop/partial-write and stale-approval checks passed against the driver fixture. [Evidence and qualification boundary](../INTEGRATION_TESTING.md#slice-3-application-consent). Model registration remains slice 5.

### 4. The full `cua` contract

**Scope amended 2026-11-18:** keep the pinned fork. Drag and pixel typing/keys/scrolling return explicit refusals. Pixel double/right clicks use capture-bound native click; zoom is inspection-only. Ask before closed-app launch; hide ungranted window titles. Model registration remains slice 5.

- Everything in [API.md](API.md). Handles from `cua.getApp` get every function; `cua` itself starts with `screenshot`, `click`, `doubleClick`, `typeText` and `pressKey`.
- `getApp` launches an app in the background when it is not running; the driver's `launch_app` does not bring it to the front.
- Targets: `{role, name}`, an element token or row, or `[x, y]`.
- Results in Oko's own shape, carrying the driver's effect, route, delivery and hint. An unknown effect is never retried.
- One reference file, given to the model in the tool description. `cua.rewriteDocumentation()` and `nodeRepl.*` go away.

**Done when** each function has fake-driver tests for targets, refusals and result shape; automated integration passes; and signed qualification exercises the method vocabulary against disposable TextEdit content plus Finder and Notes observations. Record verified effects, unverified native receipts and the explicit unsupported routes separately. Full pixel support requires a later fork change.

**Passed within the amended scope on 2026-11-18.** All 19 API fixture tests passed. Final automated integration passed: 863 Swift tests passed, 13 opt-in/environment skips, no failures; all 67 Python tests passed. Signed qualification passed with three App cards, verified TextEdit value/selection/insertion and Finder/Notes observations. Click/key/scroll effects remain unverified or unknown under the existing pin; drag and unsupported pixel targets refuse without dispatch. Signature, provenance, bundled-reference and cleanup checks passed. See the [method-by-method results and limitations](../INTEGRATION_TESTING.md#slice-4-native-api). Model registration is still slice 5.

### 5. Give it to the model

- `ComputerUseBridge` keeps the tool names `cua_repl_js` and `cua_repl_js_reset` and runs on slices 1–4. There is no Node fallback: the Node path cannot run today, so it would protect nothing.
- Codex receives the tools as today. Harness step 6 registers the same values and removes the off switch in `CodexAppServer.swift`.
- The panel and notch show each call through the existing `.computer` kind in `AgentToolPresentation`, with a title per call such as "Looking at Notes" or "Clicking in Notes", the way `exec_command` shows its title.
- Stop and New chat end the cell; the next turn starts with empty `state`.
- Remove the foreground flag from the policy and its timeline row, so nothing suggests foreground exists.

**Done when** a spoken request in the signed app, such as "add milk to my latest note", completes; Stop in the middle of a cell leaves the app usable; `scripts/test-integration.sh automated` passes.

**Passed, 2026-11-18.** Both model adapters use the native bridge, preserve text/image results and partial action receipts, and fence uncertain cleanup. Eleven model-boundary tests cover provider wiring, titles, state/reset, Stop, permissions, replacement and failed continuation. Final automated integration passed: 869 Swift tests passed, 13 skipped; all 67 Python tests passed. The signed harness test passed its disposable TextEdit edit, confirmed mid-cell Stop and recovery with one App card and 15 native calls. After an authorized launch of that build, Aryaveer's actual spoken request to focus the Codex composer and enter text succeeded by his direct observation. The trace confirms microphone/STT, seven native calls and normal turn completion; click/typing receipts remain unverifiable and the harness did not retain the verification result. This is user-confirmed manual acceptance, not an independently rerun UI oracle. See [slice 5 verification](../INTEGRATION_TESTING.md#slice-5-model-tools). Broad native-task qualification and live Codex-backend acceptance remain separate.

### 6. Qualify, then remove Node

- Pick a fixed set of native tasks from [the task bank](../../evaluations/agent-lab/CATALOG.md) (Notes, Finder, documents, spreadsheets; no browser). Agree the pass bar before the run.
- Delete the Node runtime: `ComputerUse/src`, its Node tests, `package*.json`, `node_modules`, the Python bootstrap and installer, the `connection.json` flow, the Swift code and tests that only serve them, and the diagnostics viewer's old API catalog. Keep the driver pin and build scripts.
- Ask before deleting `~/Library/Application Support/CompanionComputerUse/`.
- Update `ComputerUse/AGENTS.md`, `docs/ARCHITECTURE.md` and `docs/INTEGRATION_TESTING.md`. Mark the old `COMPUTER_USE_*` documents as history.

**Done when** the bar is met, Oko builds and passes its tests on a Mac without Node, and no current document points at the Node runtime.

**Node runtime removed on 2026-11-21:** deleted `ComputerUse/src`, Node tests, `package*.json`, `tsconfig.json`, `eslint.config.mjs`, `dist/`, `node_modules/`, legacy Node/bootstrap scripts, `Sources/ComputerControl/ComputerUseTransport.swift`, the `connection.json` bootstrap in `ComputerUseSettings.swift`, `LegacyComputerUseBridge.swift` and legacy bridge/smoke tests, and the Diagnostics Viewer's old `API explorer` / `/api/runtime-status` code. Preserved the pinned Rust driver build/embed scripts, native Python verification tests, and `PermissionWindow.swift` fixture; `~/Library/Application Support/CompanionComputerUse/` was left untouched on disk pending explicit confirmation.

### 7. Better first look

Measure first.

- Compare the time of the driver's `get_window_state` with Oko's invocation screenshot. If it is close, take the invocation screenshot through the driver, so the model can click straight from the first image.
- Name the other visible apps in the invocation context, as text.

### 8. Foreground

The full permission-backed design remains parked in [PERMISSIONS.md](PERMISSIONS.md#parked-foreground). The temporary demo default is not this slice. Start with a test that tells the user's own input apart from the driver's.

### 9. Browser

The driver's browser tools behind the same `cua` contract first. A Chrome extension only if Chrome's Allow prompt turns out too frequent. What exists, what was tried before and what stands in the way are collected in [BROWSER.md](BROWSER.md).

## Rules while building

- The temporary foreground demo policy above supersedes background-only delivery until slice 8. The model cannot override delivery mode.
- Model code never reaches the driver; every call passes through Oko's checks.
- An action whose effect is unknown is never retried.
- No screenshots, accessibility text, evaluated code or clipboard content in logs.
- Signing, macOS permission changes and real desktop input need Aryaveer's specific go-ahead ([AGENTS.md](../../AGENTS.md)).
- Slices 1–6 run `scripts/test-integration.sh automated` before they count as done.
