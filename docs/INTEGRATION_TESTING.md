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

From the project root, with Xcode and XcodeGen installed:

```sh
./scripts/test-integration.sh automated  # cross-component tests; hosted UI stays off screen
./scripts/test-integration.sh all        # entire XCTest suite; visible UI/service/hardware checks skip
./scripts/test-integration.sh native-ui  # seven opt-in visible control/window/lifecycle checks
swift test --package-path Packages/Island
swift test --package-path Packages/DynamicNotchKit
python3 scripts/generate-design-tokens.py --check
./scripts/test-integration.sh native-mic # explicitly opt in to a real mic capture
```

Tests do not share the signed application's build directory. The automated run disables signing and doesn't start any real agent, call external APIs, modify TCC permissions, or move the pointer. Hosted controls receive synthetic events directly in their fixture windows. Normal runs never order those windows on screen. Visible UI checks require `native-ui`, which injects `OKO_RUN_NATIVE_UI_TESTS=1` into the isolated test host and runs the three package control/lifecycle checks serially.

**Test-host permissions:** The running development app and the XCTest host may have different signing identities and microphone permissions. If the host is not already authorized, the opt-in microphone test **skips**, rather than requesting access. This is not evidence that the real app's permission is broken or working. A signed, interactive app test is still needed.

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
2. Ask for a long list. After speech begins, press **Control Option**. Playback should stop, and late text should not restart it.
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
