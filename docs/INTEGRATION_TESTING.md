# macOS integration testing

Window-context stage 1 has a separate [signed-app checklist](SCENE_CAPTURE.md#signed-app-acceptance-checklist). `automated` includes simulated scene lifecycle/geometry/privacy tests; it does not exercise Screen Recording, real screenshots or model vision.

## What is actually covered

1. **Voice → Codex (`VoiceToAgentIntegrationTests`)** — Real Groq/Gemini session controllers, shared capture lifecycle, Codex coordinator, and pill content selection run together. Only microphone data, transcription services, and Codex transport are deterministic test doubles. Covers successful handoff, full Gemini audio delivery, new-press cancellation, stale replies, and microphone interruption.
2. **Real NSPanel + SwiftUI (`NativePanelIntegrationTests`)** — Mounts actual compact/content windows. Verifies click-through vs scroll focus, a real scroll view with overflow, streaming updates without rebuilding windows, resizing, and on-screen placement. Does not inject mouse events or interfere with the user's pointer.
3. **macOS session notifications (`WorkspaceLifecycleIntegrationTests`)** — Tests the production observer's will-sleep, did-wake, and session-deactivation wiring through an isolated `NotificationCenter`. It **does not** suspend the actual Mac.
4. **Hardware capture (`NativeMicrophoneSmokeTests`)** — Explicit opt-in only. Requires microphone authorization already granted to the **test host**, checks that the real CoreAudio input delivers frames, then stops and discards the audio. No permission prompt, audio upload, or recorded file.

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
- [ ] Profile idle cursor-follow CPU and streaming text layout with Instruments before changing refresh behavior.

Record pass/fail, macOS version, input device and code-signing identity for real-hardware findings. Avoid copying raw microphone audio, keys or personal transcript contents into test artifacts.
