# macOS integration testing

Computer-control transport/session/clipboard/geometry tests are included in `automated`. These use a controlled executor and fake pasteboard; no external application is operated. The separate [native acceptance matrix](COMPUTER_CONTROL.md#gates-and-acceptance) requires signed Companion, explicit permission setup, disposable app content and recorded model grounding. Fixture passes do not prove native background compatibility.

Window-context stage 1 has a separate [signed-app checklist](SCENE_CAPTURE.md#signed-app-acceptance-checklist). `automated` includes simulated scene lifecycle/geometry/privacy tests; it does not exercise Screen Recording, real screenshots or model vision.

The Paper & Ink panel has its own [contract and signed acceptance checklist](SIDE_PANEL.md#verification-and-native-acceptance). Composer/file fixtures and real hosted panel tests prove different boundaries from global-shortcut focus, IME, screen fidelity and live-model acceptance.

## What is actually covered

1. **Voice → Codex (`VoiceToAgentIntegrationTests`)** — Real Groq/Gemini session controllers, shared capture lifecycle, Codex coordinator, and pill content selection run together. Only microphone data, transcription services, and Codex transport are deterministic test doubles. Covers successful handoff, full Gemini audio delivery, new-press cancellation, stale replies, and microphone interruption.
2. **Real NSPanel + SwiftUI (`NativePanelIntegrationTests`)** — Mounts actual compact/content windows. Verifies click-through vs scroll focus, a real scroll view with overflow, streaming updates without rebuilding windows, resizing, and on-screen placement. Does not inject mouse events or interfere with the user's pointer.
3. **macOS session notifications (`WorkspaceLifecycleIntegrationTests`)** — Tests the production observer's will-sleep, did-wake, and session-deactivation wiring through an isolated `NotificationCenter`. It **does not** suspend the actual Mac.
4. **Hardware capture (`NativeMicrophoneSmokeTests`)** — Explicit opt-in only. Requires microphone authorization already granted to the **test host**, checks that the real CoreAudio input delivers frames, then stops and discards the audio. No permission prompt, audio upload, or recorded file.
5. **Panel → Codex (`SidePanelSubmissionIntegrationTests`)** — Production composer, artifact store, queue, adapter and actor client against a real deterministic stdio process. Checks preview-to-wire identity, no implicit follow-up capture, immutable file copies and queued-file cleanup without stopping the active turn. Current cases add ordinary-chat migration and fixed queue/origin bindings, multiple scene inputs, combined voice drafts, native skill inputs and stale navigation rejection. Opening must not capture. Screenshots use synthetic image bytes; no native screen acquisition or agent inference.
6. **Panel presentation (`SidePanelTests`)** — Shared hidden/compact/expanded state, stable/exclusive windows and drafts, display geometry, focus/keyboard/IME decision helpers, chronological group/disclosure/timing helpers and Markdown fixtures including exact usage-limit bare URLs. Media tests distinguish native manual-play policy from real playback/network acceptance. A generated bitmap uses only hosted fixture content, not the user's desktop. Programmatic key capability does not prove the signed app's global-shortcut keyboard behavior.

## Running

From the project root, with Xcode and XcodeGen installed:

```sh
./scripts/test-integration.sh automated  # fast cross-component and native panel tests
./scripts/test-integration.sh all        # entire XCTest suite; hardware smoke is skipped
./scripts/test-integration.sh native-mic # explicitly opt in to a real mic capture
```

Tests do not share the signed application's build directory. The automated run disables signing and doesn't start any real agent, call external APIs, modify TCC permissions, or move the pointer. Tests use a single runner (`-parallel-testing-enabled NO`) to avoid competing floating windows.

**Test-host permissions:** The running development app and the XCTest host may have different signing identities and microphone permissions. If the host is not already authorized, the opt-in microphone test **skips**, rather than requesting access. This is not evidence that the real app's permission is broken or working. A signed, interactive app test is still needed.

## Manual macOS acceptance checklist (still required)

- [ ] Run the consistently signed app. Confirm microphone authorization and a held Command+Option recording; release while startup is pending, then immediately record again.
- [ ] Switch the selected input or unplug/reconnect a headset **during** a held recording; inspect the relevant interaction through the [diagnostic CLI](DIAGNOSTICS.md). Current source bounds recovery before real frames and rejects gaps after recording begins; signed hardware acceptance must verify the route behavior.
- [ ] Start Gemini transcription, interrupt a response with another press, release, and confirm only the newest Codex answer remains visible.
- [ ] Expand a long reply, scroll/select text, interact with another app, collapse, and verify its keyboard focus is unchanged.
- [ ] Move the cursor across display boundaries and Dock/menu edges. Confirm the compact pill remains visible, click-through, and does not flicker.
- [ ] Sleep/wake or switch macOS sessions yourself and verify the shortcut re-arms; the automated suite only simulates event dispatch.
- [ ] Toggle compact/expanded content repeatedly from another app, Expand/Collapse/Close and relaunch. Verify remembered location, one content surface, reachable fixed compact card, independently timed pill and cursor tracking after dismissal. Explicit expansion focuses the composer; automatic voice presentation preserves external focus. Check IME, drafts, icon accessibility and scroll-follow.
- [ ] During streaming, inspect Working groups: identical commands remain separate, args/output appear in one expanded container, and disclosure choices survive updates. Completed/failed/interrupted states and supplied timing remain truthful.
- [ ] Workspace selection displays the actual folder and disabled Coming soon. New chat uses Scratch; old folder-bound chats remain in history and keep relative links. Work/held queues prevent navigation; missing historical folders produce explicit errors. Old index extras are ignored, all chats/files survive and no editing/version controls remain.
- [ ] Opening captures nothing. Add explicit screenshot A, type text and start voice over B: live transcription follows the typed text, then finalization sends combined text with both sources/times and displayed attachments/skills. Delay imports, fail capture, cancel/produce empty transcription and change presentation during recording; draft ownership and recovery stay truthful.
- [ ] Attach next-message skills through slash search, including same-name skills from different paths. Confirm chips clear after Send and missing/disabled skills produce errors. Verify global `~/.agents/AGENTS.md` is not silently bridged.
- [ ] Open both links from the exact usage-limit message. Play valid local/remote embedded videos manually, close their preview and inspect invalid media states. No autoplay, upload-as-video or promise of model video analysis occurs.
- [ ] Queue composer/voice requests and verify composer replies remain silent until Speak while voice-origin replies speak automatically. New recording cancels/suppresses old narration; recording blocks automatic playback. Manual Speak replaces playback, Stop/navigation cancel it and hiding preserves it.
- [ ] Exercise `/`, letters, deletion, arrows, selection, Escape and IME with many skills under an external timeout. Capture the main-thread stack on a freeze; do not mark signed resolution from a non-reproducing fixture.
- [ ] Profile idle cursor-follow CPU and streaming text layout with Instruments before changing refresh behavior.

Record pass/fail, macOS version, input device and code-signing identity for real-hardware findings. Avoid copying raw microphone audio, keys or personal transcript contents into test artifacts.

## Current slash investigation and verification

Baseline hosted-native fixture with 1,000 skills, `/fix` typing and deletion passed without a hang: measured editor exercise 2,179 ms; XCTest duration 2.332 s. Log: `/private/tmp/companion-slash-baseline/test.log`. This does not identify the cause of the reported signed-app freeze. Bounded lazy menu rows, stable identities, height deduplication and numeric layout diagnostics are implemented. Final automated integration passed 172 tests; the full Debug suite passed 331 tests with four opt-in skips, zero failures. Native slash/IME/large-catalog checks ran under the external watchdog. Logs and remaining signed acceptance are in [SIDE_PANEL.md](SIDE_PANEL.md); those passes do not establish the reported freeze's cause or signed resolution.

## Compact polish acceptance (15 October 2026)

- [ ] Approach the compact card from each screen edge without chasing it; hover/scroll/select text, drag selection outside, return within the 150 ms exit grace, and leave deliberately.
- [ ] Open image/video/context previews and keep them open past eight seconds. Close and leave: restart idle grace. Late deltas after dismissal must not reopen content.
- [ ] Verify the 168-point compact height, scrolling, floating glass controls, tooltips/accessibility focus, opaque Reduce Transparency fallback and stronger Increase Contrast boundaries. Expanded-panel height is unchanged.
- [ ] The pill starts hidden, survives work/queued requests/narration, expires after eight idle seconds, and does not revive on ordinary mouse movement. Expanded content survives pill expiry.
- [ ] Answer-only replies show no Worked section. Actual tools/reasoning retain it. Response controls show total turn duration, excluding queue/capture/transcription; interrupted/error state stays truthful and old unknown timings are omitted.

Automated pointer/idle policies, hosted native fixtures and monotonic timing fixtures establish source behavior only. No signed application restart, desktop capture or hardware playback is part of these checks.

## Cached local provider checks

After explicit `python3 scripts/voice/setup.py all`, run `scripts/test-integration.sh local-providers` to exercise the installed Kokoro/Nano runtimes. It discards generated PCM and opens no microphone or speaker. Coverage includes every installed Kokoro preset, switching between models, idle retirement and first-packet cancellation. `scripts/test-integration.sh local-speech` separately checks the existing Turbo setup. These are opt-in model tests, not signed-app listening/hardware acceptance; do not infer naturalness from them.

## Cached local STT checks

After explicit Moonshine setup, `COMPANION_MOONSHINE_WAV=/absolute/path/to/canonical-16khz-mono-pcm16.wav scripts/test-integration.sh local-stt` opts into file-only native streaming. Optional `COMPANION_MOONSHINE_MODEL` selects an installed fixture directory. No microphone, speaker, model download or agent is used. Automated mode separately includes Moonshine lifecycle/controller tests and the Gemini/Groq/capture regressions. Read [LOCAL_STT.md](LOCAL_STT.md) for the known in-process native memory-retention limit and signed acceptance gaps.
