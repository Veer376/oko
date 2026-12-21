# macOS integration testing

Computer-control transport/session/clipboard/geometry tests are included in `automated`. These use a controlled executor and fake pasteboard; no external application is operated. The separate [native acceptance matrix](computer-use/COMPUTER_CONTROL.md#gates-and-acceptance) requires signed Oko, explicit permission setup, disposable app content and recorded model grounding. Fixture passes do not prove native background compatibility.

Resource-permission tests are also included: conversation/Always scopes, read/write overlap, protected paths, symlink changes while consent is pending, persistence failures, stale/late consent, worker retirement and unconfirmed-cleanup fencing. Codex wire tests use a Python fixture; the installed-runtime check loads disposable configuration without a model turn. See [implementation and remaining acceptance](product/PERMISSIONS_IMPLEMENTATION.md).

Window-context stage 1 has a separate [signed-app checklist](context/SCENE_CAPTURE.md#signed-app-acceptance-checklist). `automated` includes simulated scene lifecycle/geometry/privacy tests; it does not exercise Screen Recording, real screenshots or model vision.

The notch and single resizable panel have a [current contract and flow checklist](ui/NOTCH_PANEL.md). Package reducers, hosted native input/windows, service doubles and signed hardware prove different boundaries.

## What is actually covered

1. **Voice → Codex (`VoiceToAgentIntegrationTests`)** — The production streaming controller, shared capture lifecycle, Codex coordinator and activity projection run together. Microphone data, the speech-worker channel and Codex transport are fixtures. Covers complete PCM delivery, final-text handoff, new-press cancellation, stale replies and microphone interruption.
2. **Hosted AppKit + SwiftUI (`NativePanelIntegrationTests`)** — Default checks keep fixture windows off screen while exercising menu clipping, request resolution, IME, wrapping and empty-history transitions. Seven explicit `native-ui` checks retain native attachment/copy/bottom-button behavior, panel focus/persistence/preview/error behavior, first-open greeting, notch opening fade and floating-panel teardown. Screenshot galleries and repeated window-opening loops have been removed; these tests do not capture the desktop.
3. **macOS session notifications (`WorkspaceLifecycleIntegrationTests`)** — Tests the production observer's will-sleep, did-wake, and session-deactivation wiring through an isolated `NotificationCenter`. It **does not** suspend the actual Mac.
4. **Hardware capture (`NativeMicrophoneSmokeTests`)** — Explicit opt-in only. Requires microphone authorization already granted to the **test host**, checks that the real CoreAudio input delivers frames, then stops and discards the audio. No permission prompt, audio upload, or recorded file.
5. **Panel → Codex (`SidePanelSubmissionIntegrationTests`)** — Production composer, artifact store, queue, adapter and actor client against a real deterministic stdio process. Checks preview-to-wire identity, no implicit follow-up capture, immutable file copies and queued-file cleanup without stopping the active turn. Current cases add ordinary-chat migration and fixed queue/origin bindings, multiple scene inputs, combined voice drafts, native skill inputs and stale navigation rejection. Opening must not capture. Screenshots use synthetic image bytes; no native screen acquisition or agent inference.
6. **Panel presentation (`SidePanelTests`, `SlashMenuNativeTests`)** — Geometry, native editor/IME decisions, real slash navigation, selection/copy, chronological disclosures/timing and Markdown/media fixtures. `IslandIntegrationTests` covers truthful capture/playback, event deduplication/history silence, active submission identity, source restart and Stop routing. Package tests cover hover/dwell/grace, burst preemption/expiry, bounded events, stale generations and native dependency teardown.

## Running

From the project root, with Xcode and XcodeGen installed. On the CUA branch, prepare the [pinned driver build](#slice-1-bundled-computer-use-driver) before invoking Xcode.

```sh
./scripts/test-integration.sh automated  # cross-component tests; hosted UI stays off screen
./scripts/test-integration.sh all        # entire XCTest suite; visible UI/service/hardware checks skip
./scripts/test-integration.sh native-ui  # seven opt-in visible control/window/lifecycle checks
swift test --package-path Packages/Island
swift test --package-path Packages/DynamicNotchKit
python3 scripts/generate-design-tokens.py --check
./scripts/test-integration.sh native-mic # explicitly opt in to a real mic capture; signed, speaks one sentence aloud, and skips if the room is not quiet
```

Tests do not share the signed application's build directory. The automated run disables signing and doesn't start any real agent, call external APIs, modify TCC permissions, or move the pointer. Hosted controls receive synthetic events directly in their fixture windows. Normal runs never order those windows on screen. Visible UI checks require `native-ui`, which injects `OKO_RUN_NATIVE_UI_TESTS=1` into the isolated test host and runs the three package control/lifecycle checks serially.

**Test-host permissions:** The running development app and the XCTest host may have different signing identities and microphone permissions. If the host is not already authorized, the opt-in microphone test **skips**, rather than requesting access. This is not evidence that the real app's permission is broken or working. A signed, interactive app test is still needed.

## Foreground demo qualification (2026-11-20)

The CUA branch intentionally defaults supported input to foreground while full slice 8 permission arbitration remains pending. `ComputerUseAPIAcceptanceTests.testForegroundDemoInDisposableTextEdit` uses the production JavaScriptCore/native route, a fresh TextEdit instance, a unique RTF filename and a temporary App grant. It resolves the exact AX document to its CGWindowID instead of choosing a repeated title. `-ApplePersistenceIgnoreState YES` is passed only to that disposable instance. Persisted RTF content independently verifies selection/replacement and insertion after a capture-bound click. Activation, prior-focus restoration, Stop before queued input, no late native mutation and helper cleanup are separate checks. No model call, microphone, Finder or Notes access is involved. A signature/permission skip or completed receipt alone is not acceptance.

After specific signed desktop authorization, supply `OKO_RUN_CUA_API_ACCEPTANCE=1`, `OKO_CUA_DEMO_ACCEPTANCE=1`, a new absolute `OKO_CUA_SCRIPT_RESULT` and an isolated `COMPANION_TEST_DERIVED_DATA`, then run `scripts/test-integration.sh native-cua-api`. Historic background gates below retain their original scope.

**Current result: foreground qualification failed at the pixel click.** Local main `f9bba11` is merged in `d05b529`; the authoritative driver remains `15f6e4a68cf2e18359d2070d40ee6acd32e39536`. The final signed run passed the independent keyboard replacement/save, target activation, prior-front restoration, Stop, unchanged saved text after Stop, no late mutation and helper-exit checks. Its click returned `effect:refused`, `dispatch:notDispatched`, `code:capture_frame_mismatch`; no typing followed that refusal. One desktop test failed, with no skips. Evidence: `/private/tmp/oko-cua-clipboard-foreground-20261120/final-baseline/result.json` and its `.xcresult`; log: `/private/tmp/oko-cua-foreground-final-baseline.log`. Installed Oko was preserved and was not replaced or relaunched.

Stage Manager is enabled on this Mac. The fixture's background capture was a tilted 144×222 preview; foreground activation changes its frame. The driver's click path admits and projects captured coordinates before foreground activation (`platform-macos/src/tools/click.rs`, pixel route), so it does not prove those projected coordinates still refer to the target after activation. The original pin refused a mismatched capture; an experimental pin dispatched a click whose following suffix replaced the whole selection instead of appending. The remaining work is to preserve capture/frame authority through activation and independently qualify the actual click effect. Do not remap the preview by guessing a scale or count the failed click as accepted.

Earlier diagnostic runs were confounded by fixture identity: force-terminated TextEdit instances restored many identically titled documents. The driver and independent AX/file checks could refer to different fixture files. Those early zero-length selection readings do not establish a driver selection failure. Private artifacts under `/private/tmp/oko-cua-clipboard-foreground-20261120/` retain the full diagnostic sequence. Exact-document runs (`exact-document/`, `backing-store-control/`, `baseline-exact-document/`, `final-baseline/`) separate that setup defect from the pixel failure.

Driver experiments are retained separately on `Veer376/cua` branch `codex/foreground-input-focus-guards`, through `8116fd520b11ee6a7dbbda0c48cbaa54412d367f`. They remove background suppression on foreground routes and add AppKit activation/restoration. Their macOS unit suite passed (640 passed, seven ignored), rustfmt and clippy passed with existing warnings, but they did not pass the desktop pixel gate. They are not selected by Oko's source lock. A comparison using the original pin independently passed keyboard replacement/save, so the extra driver changes were not adopted speculatively.

Automated integration on the merged candidate passed: 949 Swift tests executed (934 passed, 15 opt-in/environment skips), zero failures; all 122 Python contracts and four embedding tests passed. Log: `/private/tmp/oko-cua-clipboard-foreground-tests.log`. The same suite also passed against the experimental pin (`/private/tmp/oko-cua-foreground-driver-automated.log`); that does not supersede the failed signed desktop gate. Signed app/helper verification passed before the desktop runs. No original Claude attachment task or live-agent acceptance is claimed.

Initial preparation was recorded before desktop authorization: 944 Swift tests executed (929 passed, 15 skips), plus 126 Python checks. A verified, uninstalled app-only candidate remains at `/private/tmp/oko-cua-foreground-demo-20261120/Oko.app`. Its packaging proof is `/private/tmp/oko-cua-foreground-demo-20261120/verification.json`; it is not a foreground qualification pass.

## Slice 1 bundled computer-use driver

Prepare the native build in the CUA worktree. The first command installs the pinned Rust toolchain inside `ComputerUse/tools`; the second checks out the pinned fork and builds it with its locked dependencies.

```sh
bash ComputerUse/scripts/bootstrap-build-tools.sh
bash ComputerUse/scripts/build-native.sh
```

Xcode verifies the manifest and copies the driver to `Contents/Helpers/cua-driver`, plus its provenance and license to `Contents/Resources/CuaDriver/`. It signs the staged copy with Oko's configured identity when signing is enabled. A verified cached build can be supplied with `OKO_CUA_BUILD_DIR`; Xcode still checks it against the clean, pinned fork checkout in this worktree (`python3 ComputerUse/scripts/prepare-sources.py`).

`scripts/test-integration.sh automated` builds with signing disabled. Fixture coverage includes the MCP handshake and fork tool roster, one session per child, out-of-order replies, Stop, crash, timeout, and rejection of stale sessions. The package tests check pin and hash verification. These checks do not exercise TCC or native input.

The signed check requires specific authorization. Use a disposable TextEdit document containing exactly `Oko driver test fixture`, select all of its text, then leave it visible in the background without changing its selection. With Stage Manager, keep the document in the active set at normal size. Set `TEXTEDIT_PID` and `TEXTEDIT_WINDOW_ID` to its process and window IDs and run:

```sh
OKO_RUN_BUNDLED_DRIVER_ACCEPTANCE=1 \
OKO_CUA_NATIVE_PID="$TEXTEDIT_PID" OKO_CUA_NATIVE_WINDOW="$TEXTEDIT_WINDOW_ID" \
  scripts/test-integration.sh native-cua-driver
```

The signed test host checks Oko's existing Accessibility and Screen Recording access before running. It verifies app listing and a PNG window capture, then sends one background click and one insertion. It checks the selection, document contents and that TextEdit is still in the background. Verify the macOS permission subject and that no driver survives the host exit. A permission skip or missing independent proof of an effect leaves the signed gate incomplete. The existing agent bridge does not use the bundled driver yet.

**Signed result, 2026-11-17:** Passed on macOS 27.0.1 (26A434) with fork pin `15f6e4a`. Oko and the bundled driver both passed strict signature verification and shared the same signing team. The click collapsed the TextEdit selection, and a separate Accessibility read confirmed exactly one insertion. macOS recorded Oko's bundle ID as the subject for the driver's Accessibility and Screen Recording requests, with no new grant. Neither the signed host nor its driver remained after exit; the installed Oko process stayed running. Local evidence: `/private/tmp/oko-cua-slice1-signed.Ywze2d/acceptance.xcresult` and `acceptance-attribution.json` in the same directory.

## Slice 2 JavaScriptCore host

Xcode builds `OkoScriptHost` from `Helpers/OkoScriptHost/` and embeds the signed helper in `Oko.app/Contents/Helpers/`. `ComputerUseProcess` owns bounded pipes and child reaping for both the script host and native driver. `ComputerUseScriptSession` owns one turn, cell deadlines and Stop/reset; `ComputerUseOperations` owns native window identity and the last capture. The agent bridge is connected in slice 5.

`scripts/test-integration.sh automated` includes `ComputerUseScriptTests`, which runs the real JavaScriptCore helper against a deterministic driver fixture. It covers async results, explicit state, print/image output, serial native calls, capture consumption, background-only arguments, refusal/partial/unknown receipts, cancellation, reset, helper death, unawaited calls and killing an infinite loop. Fixture diagnostics assert that native IDs, capture capabilities and AX content do not escape into results or diagnostic metadata.

**Automated result, 2026-11-17:** The final integration command exited successfully: 846 Swift tests, 833 passed, 13 opt-in/environment skips, zero failures; all 67 Python tests passed. All 17 `ComputerUseScriptTests` passed, including output backpressure and child reaping. Log: `/private/tmp/oko-cua-slice2-final.log`.

After specific signed desktop authorization, prepare a disposable rich-text TextEdit document with its formatting controls visible and supply its exact file, process and window. Use a separate derived-data directory. This test briefly focuses only the fixture and its own test panel, including one verified click in the blank test panel when macOS ignores programmatic activation. It clicks the line-spacing button in the background, independently verifies that its menu opened, closes that menu, takes a fresh screenshot, resizes the fixture and checks that the driver refuses a click using the earlier capture. It restores the fixture size and prior focus on exit. No uncertain action is replayed.

```sh
OKO_RUN_SCRIPT_HOST_ACCEPTANCE=1 \
OKO_CUA_NATIVE_PID="$TEXTEDIT_PID" OKO_CUA_NATIVE_WINDOW="$TEXTEDIT_WINDOW_ID" \
OKO_CUA_NATIVE_FILE="$TEXTEDIT_FILE" OKO_CUA_SCRIPT_RESULT="$NEW_RESULT_FILE" \
COMPANION_TEST_DERIVED_DATA="$ISOLATED_BUILD_DIRECTORY" \
  scripts/test-integration.sh native-cua-script
```

To run one explicit cell instead, set `OKO_CUA_SCRIPT_FILE` to an absolute UTF-8 JavaScript file and `OKO_CUA_SCRIPT_RESULT` to a new absolute output path with the same opt-in flag and command. The signed Debug XCTest host calls `ComputerUseScriptDebug`, uses the normal front-window selector, writes one result with mode `0600`, shuts down both children and refuses to overwrite an existing result. `print` and `show` output belongs to this explicit result file; standard diagnostic events contain only call name, native-observed app bundle ID, effect and elapsed time. The entry point is absent from Release builds.

**Signed result, 2026-11-17:** The TextEdit acceptance passed on macOS 27.0.1 (26A434), with one test passed and none skipped. The helper ran the async screenshot/click cells; an independent Accessibility read verified the line-spacing menu opened while TextEdit stayed in the background. After resize, the driver returned `effect: refused`, `dispatch: notDispatched`, `code: capture_frame_mismatch`, and the menu remained closed. The first click retained the driver's `unverifiable` effect in the cell result; the independent test observation did not rewrite that receipt. Oko, `OkoScriptHost` and `cua-driver` passed strict signature verification with the same signing team. Both children exited and the disposable window was closed; the installed Oko process remained running. Evidence is under `/private/tmp/oko-cua-slice2-signed.kdwF4V/`, including `acceptance-7.log`, `script-acceptance-7.json` and `signatures.json`.

The separate signed `testDebugCellFromFile` also passed, executing async state/print/sleep code from an explicit file and writing the expected result to a private `0600` file. Its evidence is `debug-cell.log`, `debug-cell.json` and `debug-cell.xcresult` in the same directory; `acceptance.xcresult` holds the native test result.

**Pinned-driver limitation found during acceptance:** Coordinate clicks that resolve to an AX control do not run the native key-window preparation used by the driver's element-token path. TextEdit's Bold control briefly toggled but did not format the selected fixture text; a titlebar minimize click also had no observed effect. Those runs were not counted as successful actions. The fork's `platform-macos/src/tools/click.rs` has the coordinate AX shortcut near line 1160 and the existing `prime_key_window_for_background_press` helper near line 1510. A focused fork follow-up should share the semantic delivery preparation and test a lasting formatting change. This slice preserves the pin and returns the driver's uncertainty without retry or foreground escalation.

## Slice 3 application consent

`ResourcePermissionStore` owns application grants by native bundle ID, the existing card, persistence and per-grant invalidation. `ComputerUseAppAccess` binds the exact approval to one turn; `NativeDriverAdmission` orders Stop/revocation with the final pipe write. Application grants are excluded from command profiles. Settings lists/revokes them, and the legacy selected-apps editor and bridge connection are removed.

`ComputerUseAppPermissionTests` covers first-look admission before driver startup, exact bundle scope, approval followed by one click, decline across cells/reset, stale turn/window rejection, Stop and caller cancellation while the card is visible, deadline expiry, grant persistence, revocation before/during native calls and the revoke/regrant race before a held call resumes. `NativeDriverClientTests` also checks that a revoked/stopped admission cannot write an input frame, and cancellation after a partial write stays unknown. Existing script-host and file/network grant suites remain part of automated integration.

The signed gate uses the same card in a disposable Debug panel and two temporary native apps. It discovers each app's process/bundle/window through macOS, presses the card's actual **This chat** button after checking all three accessible choices, and takes five window captures with exactly two cards. It sends no input to the fixture apps. Native model registration is still slice 5; this is not a model-driven acceptance run.

After specific signed desktop authorization:

```sh
OKO_RUN_APP_PERMISSION_ACCEPTANCE=1 \
OKO_CUA_SCRIPT_RESULT="$NEW_RESULT_FILE" \
COMPANION_TEST_DERIVED_DATA="$ISOLATED_BUILD_DIRECTORY" \
  scripts/test-integration.sh native-cua-permission
```

The runner builds/signs Oko and verifies both embedded helpers, compiles the small `ComputerUse/tests/PermissionWindow.swift` fixture, and refuses an existing result path. The test launches fixtures without activation through LaunchServices so their native launch dates are available. Cleanup terminates only those owned apps; a fixture watchdog also exits if the host dies. Grant state is temporary and no TCC changes are requested.

**Signed result, 2026-11-18:** One test passed with no skips. Two cards yielded two chat grants and five verified captures; no input actions were sent to either fixture. Oko, `cua-driver` and `OkoScriptHost` passed strict signature verification with matching team IDs. All owned fixture/helper processes exited; installed Oko PID 84918 stayed running. Evidence: `/private/tmp/oko-cua-slice3-signed.4sLc12/acceptance5.log`, `result5.json`, `result5.json.xcresult`, `signatures-final.json` and `source-hashes-final.json`.

The initial fixture attempts were not acceptance: raw executable launch had no native launch date, and a self-AX button press from a background task triggered SwiftUI's MainActor check. LaunchServices launch and a main-actor self-AX press fixed those test-fixture defects. Production window identity checks were preserved.

**Automated result, 2026-11-18:** `scripts/test-integration.sh automated` exited successfully: 857 Swift tests, 844 passed, 13 opt-in/environment skips, no failures; all 67 Python tests passed. All nine `ComputerUseAppPermissionTests`, 13 `NativeDriverClientTests` and 17 `ComputerUseScriptTests` passed. The skipped checks require live providers, native panel windows, real speech models or the optional voice comparison fixture. Log: `/private/tmp/oko-cua-slice3-final.log`. Test bundle: `/private/tmp/oko-cua-slice1-20261117/Logs/Test/Test-Oko-2026.11.18_08-11-56-+0530.xcresult`.

## Slice 4 native API

`ComputerUseAPITests` drives the real JavaScriptCore helper through the full handle API and the small direct facade. Its 19 tests cover discovery/title privacy, opaque handles, selector/token/row/pixel targets, shared observation invalidation, JPEG zoom, verification, prelaunch consent and installed-bundle replacement, stale windows/sessions, Stop/revocation before and after dispatch, malformed observations, and partial/refused/unknown receipts without replay. Native process identity falls back to kernel birth time when LaunchServices omits a launch date; invocation capture uses the same helper.

The opt-in signed suite owns a new disposable TextEdit instance and a temporary Finder folder. It reads a Notes window, launching Notes in the background if needed. It uses the production App card with temporary grants and existing macOS permissions. It does not run a model turn.

After specific signed desktop authorization, use a new result path and isolated build directory:

```sh
OKO_RUN_CUA_API_ACCEPTANCE=1 \
OKO_CUA_SCRIPT_RESULT="$NEW_RESULT_FILE" \
COMPANION_TEST_DERIVED_DATA="$ISOLATED_BUILD_DIRECTORY" \
  scripts/test-integration.sh native-cua-api
```

The test calls the method vocabulary once per action, observes fixture effects independently, and records uncertain native receipts without retry. Cleanup terminates only its new TextEdit instance and closes only its Finder fixture window. The fixture files and private `0600` result remain beside the report; Notes may remain open.

**Signed result, 2026-11-18:** One test passed, no failures or skips, in 10.787 seconds on macOS 27.0.1 (26A434), retaining fork pin `15f6e4a`. Three App cards covered TextEdit, Finder and Notes. This qualifies the wrapper and truthful result handling; it does not establish successful native effects for every verb.

| Exercised behavior | Observed result |
| --- | --- |
| TextEdit value, selection and insertion | Separate AX reads verified all three effects. Oko returned confirmed background receipts, including the fork-specific selection read-back. |
| Screenshots, AX/query, JPEG zoom, verify/wait | Valid results; Finder and Notes reads also passed. No Notes content was written into the result file. |
| AX click and keys/hotkey | Completed with `unverifiable` effects. The line-spacing menu and select-all effects were not observed. |
| AX double/right click and scroll | Unknown receipts; scroll returned `tool_invocation_failed`. No uncertain input was replayed. |
| Drag and unsupported pixel typing/scrolling | Explicit `unsupportedTarget` / `notDispatched` refusals. Pixel double/right routing is fixture-tested; this signed run did not qualify those pixel effects. |

Oko and both helpers passed strict signature verification with team `ZR8V3P2QB6`. The bundled driver hash matched its provenance; the bundled API reference matched the source. No signed host, helper, owned TextEdit process or fixture window remained. Installed Oko PID 84918 and pre-existing TextEdit PID 3164 stayed running.

Evidence: `/private/tmp/oko-cua-slice4-signed.ov7Jf7/acceptance3.log`, `result3.json`, `result3.json.xcresult`, `signatures-final.json`, `source-hashes-final.json` and `cleanup-final.json`. Earlier attempts are retained: run 1 exposed Finder's missing LaunchServices launch date, and run 2 exposed a fixture race between CG window creation and AX text-area readiness. The process identity fallback and bounded read-only fixture wait address those failures.

**Automated result, 2026-11-18:** Final `scripts/test-integration.sh automated` exited successfully: 876 Swift tests, 863 passed, 13 opt-in/environment skips, zero failures; all 67 Python tests passed. This includes 19 API, nine App-permission, 17 script-host and 13 driver-client tests. Skips require live providers, visible native panel checks, real speech models or the optional voice comparison fixture. Log: `/private/tmp/oko-cua-slice4-final-verified.log`. Test bundle: `/private/tmp/oko-cua-slice1-20261117/Logs/Test/Test-Oko-2026.11.18_09-11-56-+0530.xcresult`. An earlier final run was interrupted and is not counted as passing evidence.

**Follow-up:** Qualify the pinned fork's background click/key/scroll effects before depending on those routes for autonomous task completion. Keep that driver work in the authoritative fork with its own pin update and signed evidence; slice 4 adds no foreground fallback.

## Slice 5 model tools

`ComputerUseModelTests` exercises both production model adapters with deterministic model/driver fixtures and the real JavaScriptCore helper. Its 11 tests cover canonical/direct/legacy Codex aliases, shared tool schemas/reference, image content, state across cells, reset, argument/timeout checks, titles, App consent/decline, Stop, New chat, worker replacement, partial receipts and failed model continuation. Unconfirmed driver cleanup fences the next turn; previously dispatched input is never replayed. The earlier Node bridge is retained only in `Tests/ComputerControl/LegacyComputerUseBridge.swift` for regression coverage until slice 6. The old Node/provider `ProgrammaticAgentE2ETests` is archived behind `LEGACY_CUA_NODE`; native provider acceptance uses the suite below.

**Automated result, 2026-11-18:** The final `scripts/test-integration.sh automated` exited successfully with 882 Swift tests: 869 passed, 13 opt-in/environment skips, zero failures; all 67 Python tests passed. This includes the signed-test readiness/sleep-observation changes. Log: `/private/tmp/oko-cua-slice5-final2.log`. Test bundle: `/private/tmp/oko-cua-slice1-20261117/Logs/Test/Test-Oko-2026.11.18_09-52-30-+0530.xcresult`.

The opt-in `ComputerUseModelAcceptanceTests` builds an isolated signed Oko, uses its existing ChatGPT account and executes three live harness turns. It replaces text in a new disposable TextEdit instance, independently checks the AX value, presses Stop only after the script host reports an active sleep, then asks the model to read the same window and verifies recovery. A temporary App-grant store shows the production card. Only the fixture's TextEdit grant is approved; native targets are restricted to that exact process/window. The test does not install Oko, change TCC or capture the microphone.

After specific authorization, and with the installed app deliberately quit so its exclusive ChatGPT session lease is available:

```bash
OKO_RUN_CUA_MODEL_ACCEPTANCE=1 \
OKO_CUA_SCRIPT_RESULT=/absolute/new-model-result.json \
COMPANION_TEST_DERIVED_DATA=/private/tmp/oko-cua-model-signed \
  scripts/test-integration.sh native-cua-model
```

**Signed result, 2026-11-18: passed.** One test passed with no failures/skips in 68.655 seconds on macOS 27.0.1 (26A434), retaining fork pin `15f6e4a`. Three live harness turns verified the TextEdit edit, Stop during a confirmed sleeping cell, and recovery with the expected document text. One App card covered the edit and later observation; 15 native calls were recorded. A separate AX read checked the fixture value. No foreground change occurred between the completed edit and recovery.

Evidence: `/private/tmp/oko-cua-slice5-signed.f6edgy/acceptance3.log`, `result3.json`, `result3.json.xcresult`, `signatures-final.json`, `source-hashes-final.json` and `cleanup-final.json`. Oko and both bundled helpers passed strict signature verification with matching teams. The driver hash matched the pinned provenance; bundled API/prompt bytes matched their sources. No owned signed host/helper/TextEdit process survived. The installed Oko was reopened as PID 5099; pre-existing TextEdit PID 3164 was preserved. The original checkout and pinned driver checkout remained clean.

Earlier attempts are retained. Run 1 masked an account failure as a permission-card timeout; run 2's explicit preflight identified the installed app's exclusive `Harness/session.lock` lease, with zero native calls/sessions/cards. The fixture now separates model readiness from card rendering and reports allowlisted account errors. After specific authorization, installed Oko PID 84918 quit gracefully, run 3 passed, and the installed app reopened. No credential copy or lock bypass was used.

**Spoken manual acceptance, 2026-11-18, 10:19–10:20 IST:** after an authorized launch of the same signed native build with the harness enabled, Aryaveer asked it to focus the Codex composer and enter text. He confirmed that it worked and reported no complaint. Interaction `1FD43380-6FE7-44E8-B3F0-23AA24DAE1B3` records microphone capture, the final transcript, seven CUA operations targeting `com.openai.codex`, and normal completion. Click and typing each returned `unverifiable`; the subsequent verification status and final answer were not captured by the harness. The outcome is accepted from the user's direct observation, with no independent replay. Agent execution took 48.667 seconds including consent waits. The [forensic review](../evaluations/interaction-reviews/1FD43380-6FE7-44E8-B3F0-23AA24DAE1B3/report.md) records the success and two diagnostic follow-ups. This satisfies the actual spoken-request gate for slice 5.

**Remaining qualification:** live Codex-backend/native-tool acceptance is unrun; the Codex boundary has fixture coverage. Codex was the target app in the spoken test, while the harness was the agent backend. Broad task qualification remains slice 6. The signed slice 4 limitations for background click/key/scroll and unsupported pixel routes still apply. The tested app is running from its isolated build directory; `/Applications/Oko.app` remains the older build.

## Step 5 harness resource consent

`HarnessPermissionTests` drives the production Responses client/parser, grant store and real Seatbelt runner with deterministic SSE responses. It checks that Allow runs the held command once; Decline returns a matching result and closes the rest of the batch; Stop/stale consent runs nothing; current grants are reused across commands; reset preserves chat access; and New Chat does not inherit it. Separate filesystem oracles verify exact-file and sibling isolation, new-file creation, read/write upgrades, protected paths, symlink changes, broad network consent and revocation before/during launch. The native permission/coordinator regressions still run.

Use fresh derived data for the focused suites and `scripts/test-integration.sh automated`. Run sandbox tests outside an enclosing Seatbelt sandbox; a nested-sandbox skip is not acceptance evidence.

For signed acceptance, use Oko's own signed-in OpenAI connection with `OKO_HARNESS=1` and disposable files outside Scratch:

1. Ask Oko to read a fixture file. Confirm the existing notch/panel card names the exact path and Read access, and that no command starts before This chat. Approve, then ask for a different command using that file; it should run without another card.
2. Ask it to edit that file. Decline the Read and edit upgrade. The file must remain unchanged and the model must receive the refusal. A later user request can ask again. Verify Always survives relaunch, while This chat does not survive New Chat or quit.
3. Stop while a card is pending; a late click must grant nothing. Then run a disposable long command with an explicit 45-second timeout, wait for actual process-start evidence, and Stop. Confirm partial output and terminal cleanup evidence, no automatic continuation, and a successful follow-up. Revoking a grant from Settings should stop the same managed command.

Ordinary diagnostic records use local IDs to distinguish `harnessConsentRequested` / `harnessConsentResolved`, `harnessCommandNotStarted`, `harnessCommandSpawned`, and terminal command events. Commands/paths are not included in these records. Fixtures do not prove signed-card focus/hover, model decisions, TCC or physical voice behavior; record those outcomes separately.

## Step 2 harness voice and Stop

The automated suite exercises the production Responses client and turn loop using recorded streams, synthetic screenshots and a speech provider fixture. It verifies cancellation, follow-up history, commentary/answer separation and the existing voice-to-speech path. These tests do not establish OpenAI latency or audible playback.

The signed app keeps Codex as its default. The Debug flag `OKO_HARNESS=1` selects Oko's independent Continue with ChatGPT flow. Sign in from onboarding or Account settings. Oko owns the registration, token refresh and revocation; the benchmark credential reader remains in the test target. The authentication suite uses generated RSA-signed tokens, synthetic HTTP responses and a real localhost callback. It does not use a live account or model.

After the browser sign-in completes, confirm the selected account and model in Account settings. The physical acceptance check is:

1. Hold **⌘ Option**, ask “What color is a clear daytime sky?”, and release. Listen for the answer and check it against the panel.
2. Ask for a long list. After speech begins, tap **⌘ Option**. Playback should stop, and late text should not restart it.
3. Ask another short question. It should receive a fresh spoken answer. Quit and reopen Oko normally to return to Codex and its previous chat.
4. Persistent connection: open the turns above in the Diagnostics Viewer → Agent Observability → recorded model requests.
   - Each completed socket request shows the socket route in its `harnessModelCall` record.
   - The first question after a quiet period may open the socket. Its `waitMS` is the part of opening that speech did not cover.
   - A follow-up within 10 minutes should show `reused: true`.
   - An `http` row names its fallback reason. For a dropped socket it also gives the network error code.
   - Wait more than 2 minutes, then ask again. The talk key should replace a dead socket while you speak, so that turn still shows `transport: socket`.

Step 2's signed OpenAI voice/Stop acceptance remains pending until that check passes. Do not treat a fixture or local-model response as evidence that this requirement is satisfied.

## Manual macOS acceptance checklist (still required)

- [ ] Run the consistently signed app. Confirm microphone authorization and a held Command+Option recording; release while startup is pending, then immediately record again.
- [ ] Switch the selected input or unplug/reconnect a headset **during** a held recording; inspect the relevant interaction through the [diagnostic CLI](diagnostics/DIAGNOSTICS.md). Current source bounds recovery before real frames and rejects gaps after recording begins; signed hardware acceptance must verify the route behavior.
- [ ] Start local transcription, interrupt a response with another press, release, and confirm only the newest Codex answer remains visible.
- [ ] Open the panel, scroll/select/copy a long reply, open/close Settings, hide/reopen and verify editor identity and reading position. Header dragging must not interfere with text selection.
- [ ] Check Copy beneath responses, on drafts in both surfaces, code blocks, tool details and the diagnostic trace. Only the rear sheet cap moves on hover/focus; successful writes show a check for 1.5 seconds. Repeat Copy before expiry, change the payload, remove/reopen the surface, and verify reset ownership. Check keyboard focus, Light/Dark, Reduce Motion and truthful failure feedback with an injected rejected write. Menu items and `/copy` retain native presentation.
- [ ] Verify the preferred physical notch, menu-bar collisions, hover approach/re-entry and click during transitions. Remove/change-scale displays; only one activity surface may remain. On notchless hardware, verify stationary active presentation and idle hiding.
- [ ] Sleep/wake or switch macOS sessions yourself and verify the shortcut re-arms; the automated suite only simulates event dispatch.
- [ ] Toggle the one panel from another app and relaunch after explicit authorization. Verify remembered position/size and Ctrl–Shift–P. Notch click opens/focuses without closing. Voice does not focus/open the panel. Check 150 ms hover dwell, 220 ms exit grace, two-second horizontal bursts, Reduce Motion/Transparency, Increase Contrast and VoiceOver.
- [ ] During streaming, inspect Working groups: identical commands remain separate, args/output appear in one expanded container, and disclosure choices survive updates. Completed/failed/interrupted states and supplied timing remain truthful.
- [ ] Workspace selection displays the actual folder and disabled Coming soon. New chat uses Scratch; old folder-bound chats remain in history and keep relative links. Work/held queues prevent navigation; missing historical folders produce explicit errors. Old index extras are ignored, all chats/files survive and no editing/version controls remain.
- [ ] Opening captures nothing. Add explicit screenshot A, type text and start voice over B: live transcription follows the typed text, then finalization sends combined text with both sources/times and displayed attachments/skills. Delay imports, fail capture, cancel/produce empty transcription and change presentation during recording; draft ownership and recovery stay truthful.
- [ ] Attach next-message skills through slash search, including same-name skills from different paths. Confirm chips clear after Send and missing/disabled skills produce errors. Verify global `~/.agents/AGENTS.md` is not silently bridged.
- [ ] With `OKO_HARNESS=1`, use an explicit skill and an implicitly matched skill; verify `exec_command` loads implicit instructions/references and still asks for missing resource access. With web search, verify searching/reading/completion states, clickable source links in panel/notch, citation-free speech, Stop and a successful next turn. Run isolated account acceptance with `python3 scripts/test-harness-commands.py --live --suite web-search --output NEW_DIRECTORY` after saving the in-memory chat and quitting Oko. Offline fixtures do not prove hosted-tool eligibility. `--suite access` checks that the live model uses an added folder without a card and turns a blocked read into a card.
- [ ] Open both links from the exact usage-limit message. Play valid local/remote embedded videos manually, close their preview and inspect invalid media states. No autoplay, upload-as-video or promise of model video analysis occurs.
- [ ] Queue composer/voice requests and verify composer replies remain silent until Speak while voice-origin replies speak automatically. New recording cancels/suppresses old narration; recording blocks automatic playback. Manual Speak replaces playback, Stop/navigation cancel it and hiding preserves it.
- [ ] Exercise `/`, letters, deletion, arrows, selection, Escape and IME with many skills under an external timeout. Capture the main-thread stack on a freeze; do not mark signed resolution from a non-reproducing fixture.
- [ ] Profile idle and streaming layout with Instruments before making performance claims; no idle signal animation or cursor-follow polling remains.

Record pass/fail, macOS version, input device and code-signing identity for real-hardware findings. Avoid copying raw microphone audio, keys or personal transcript contents into test artifacts.

## Historical slash investigation and verification

Baseline hosted-native fixture with 1,000 skills, `/fix` typing and deletion passed without a hang: measured editor exercise 2,179 ms; XCTest duration 2.332 s. Log: `/private/tmp/companion-slash-baseline/test.log`. This does not identify the cause of the reported signed-app freeze. Bounded lazy menu rows, stable identities, height deduplication and numeric layout diagnostics are implemented. Final automated integration passed 172 tests; the full Debug suite passed 331 tests with four opt-in skips, zero failures. Native slash/IME/large-catalog checks ran under the external watchdog. Logs and remaining signed acceptance are in [SIDE_PANEL.md](history/ui/SIDE_PANEL.md); those passes do not establish the reported freeze's cause or signed resolution.

## Historical compact polish acceptance (15 October 2026; superseded)

The old compact/pill controls below no longer exist. Current acceptance is in [NOTCH_PANEL.md](ui/NOTCH_PANEL.md). These unchecked items are retained as history.

- [ ] Approach the compact card from each screen edge without chasing it; hover/scroll/select text, drag selection outside, return within the 150 ms exit grace, and leave deliberately.
- [ ] Open image/video/context previews and keep them open past eight seconds. Close and leave: restart idle grace. Late deltas after dismissal must not reopen content.
- [ ] Verify the 168-point compact height, scrolling, floating glass controls, tooltips/accessibility focus, opaque Reduce Transparency fallback and stronger Increase Contrast boundaries. Expanded-panel height is unchanged.
- [ ] The pill starts hidden, survives work/queued requests/narration, expires after eight idle seconds, and does not revive on ordinary mouse movement. Expanded content survives pill expiry.
- [ ] Answer-only replies show no Worked section. Actual tools/reasoning retain it. Response controls show total turn duration, excluding queue/capture/transcription; interrupted/error state stays truthful and old unknown timings are omitted.

Automated pointer/idle policies, hosted native fixtures and monotonic timing fixtures establish source behavior only. No signed application restart, desktop capture or hardware playback is part of these checks.

## Local speech checks

After preparing the packs with [voice setup](voice/LOCAL_VOICE_PACKAGING.md), run `scripts/test-integration.sh local-stt` or `scripts/test-integration.sh local-phonon` to exercise the bundled workers without microphone or speakers. The first uses a WAV fixture; the second discards synthesized PCM. Set `OKO_TEST_VOICE_MODELS` for a prepared isolated cache. Automated tests cover capture, worker ownership, playback coordination and cancellation/verification in model setup with deterministic fixtures.

Required setup fixtures cover cursor migration, hidden-card bypasses, blocked normal entry points without draft consumption, readiness restoration, account coalescing/timeouts, late identity/browser callbacks and voice download cancellation/retry. They use injected prerequisite snapshots and synthetic workers, without account login, permission prompts, microphone capture or speaker output.
