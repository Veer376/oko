# Microphone lifecycle investigation — October 11, 2026

Scope: native capture startup, release/repress, configuration notifications and truthful readiness. Speech detection/Gemini final-timeout work remains task 1 in `notes.md`.

## Evidence and confidence

The screenshot interaction `C6B9F49C-C78E-4C2A-9713-954665D32469` began at 22:21:41.589 IST. Permission was granted, the engine started at +205 ms, and configuration notifications arrived at +277, +1,188 and +2,410 ms. Recovery exhausted before first delivered PCM. There was no Codex submission. The preceding release was about 2,970 seconds earlier: rapid repress cannot explain this particular incident.

A read-only unified-log query for 22:21:39–22:21:46 identifies the app as PID 74720. Core Audio records that client's Bluetooth format requests cycling `0→1`, `1→0`, `0→1`, `1→0`, `0→1`, then `1→0`. It also records HFP microphone-mode negotiation, output reconfiguration and output sample-rate transitions between 16 kHz and 44.1 kHz. AVAudioEngine logs its configuration notifications/stops at the matching times. Device addresses and raw unified logs are deliberately not copied into this document.

| Finding | Severity / confidence | Consequence and correction |
| --- | --- | --- |
| Every configuration notification previously triggered teardown, without checking current running state/input format. | P1, confirmed in code; startup-specific frequency requires native validation. | A late startup notification can stop an engine that is already running correctly. Continue only when the engine is running and tap format still matches; retain the no-frames watchdog. |
| Recovery disposed and recreated the engine/I/O unit. | P1, strongly supported interaction with Bluetooth negotiation; initial engine-reuse mitigation incomplete. | Format requests are withdrawn/reissued around each attempt. Avoid repeated I/O initialization during startup, while explicitly reconciling route formats and releasing native Bluetooth configuration at idle. A retained object alone does not establish either property; see the Bluetooth follow-up. |
| Green activity was enabled after `engine.start()`, before any samples. | P2, confirmed. | Start success could look like working capture. Frame events now establish microphone activity for both providers. |
| Recovery retained PCM across a stopped engine/converter. | P1, confirmed reachable loss of words; not observed in the screenshot. | Audio during the outage cannot be recovered. Any already captured samples now make a true interruption terminal; request a repeat rather than join separated audio. |
| A short, nonempty Gemini recording with usable energy was labelled “no signal.” | P2, confirmed. | Fast release could suggest mute even when some audio was captured. It now reports a too-short recording separately. |

Later rapid interactions also alternate: successful first-frame times around 682–884 ms followed by holds released around one second without a first-frame marker. Several short clips were labelled `microphoneNoSignal`; a 500 ms hold produced `microphoneNoSamples`. This is consistent with capture startup/route latency. It does not prove the user muted the microphone, or prove an old asynchronous teardown touched the next session.

The passive device inventory at investigation time was a MacBookPro17,1 on macOS 27.0 (26A5416b), with Bluetooth defaults reporting 16 kHz input and 44.1 kHz output. This is a current snapshot, not a reconstruction of every interaction. The user reports successful recording through macOS; that supports investigating this app's lifecycle rather than declaring the OS or microphone broken.

[Apple explains Bluetooth listening versus microphone modes](https://support.apple.com/en-us/102217). [AVAudioEngine's configuration-change contract](https://developer.apple.com/documentation/avfaudio/avaudioengineconfigurationchangenotification) covers input **or output** rate/channel changes and warns against deallocating inside the notification handler. Neither document says frequent app failures are acceptable or establishes our exact first trigger.

## Full push-to-talk flow comparison

References: [original public Clicky dictation manager](https://github.com/farzaa/clicky/blob/main/leanring-buddy/BuddyDictationManager.swift), [OpenClicky manager](https://github.com/jasonkneen/openclicky/blob/e9eb06a29ff5cd82033d032238f51a936168b05a/cursor-buddy/BuddyDictationManager.swift), and [OpenClicky shortcut caller](https://github.com/jasonkneen/openclicky/blob/e9eb06a29ff5cd82033d032238f51a936168b05a/cursor-buddy/CompanionManager.swift). Current commercial HeyClicky code is private; the public code comparison is not a reliability benchmark.

| Stage | Original Clicky / OpenClicky | Companion |
| --- | --- | --- |
| Key press | Reject another start while dictation is preparing, recording or finalizing. | Stop response playback immediately, create a session and cancel old voice work. |
| Permission | Check/request necessary authorization; invalidate superseded start requests. | Check/request microphone authorization; cancellation is rechecked before hardware side effects. Releasing capture does not revoke authorization. |
| Provider and capture startup | Original connects provider before starting the engine. Fork can capture/buffer before provider readiness. | Capture and Gemini connection start concurrently; queued 16 kHz mono PCM waits for the same connection. |
| Engine ownership | One engine persists in the dictation manager. | Previously recreated on every press/recovery; now one engine persists per recorder. A fresh sample worker isolates each press. |
| Input buffers | Input tap forwards buffers to provider (fork copies pre-provider buffers). | Tap copies to a serial converter/sample worker; bounded buffering, generation guards and first-frame watchdog. |
| Key release | Stop engine/remove tap, request final transcript, then bound finalization with current-session recognized text. | Synchronously stop/remove tap before awaits; drain the old worker, flush PCM/tail, finalize the same Gemini connection. |
| New press while finalizing | In-progress guard ignores a new dictation start. | New press intentionally cancels finalization and starts a new session. Session identity is rechecked after awaits; old callbacks cannot affect the new engine. |
| Playback interruption | Fork's ordinary dictation caller stops its response in `onWillStartRecording`; very quick cancelled startup need not interrupt playback. | Playback is stopped at key-down to satisfy immediate interruption. We retain this existing behavior. |
| Final result | Submit nonempty current text, cancel provider, reset session state. | Submit once only for current session; reject empty final, preserve typed provider failures. No automatic Groq routing. |
| Configuration changes | No equivalent recovery routine found in inspected dictation managers. | Log engine/route state; avoid unnecessary teardown of a running unchanged engine; bounded startup-only restarts; abort an interrupted recording containing samples. |

The important differences are engine lifetime and admission of an immediate new recording. Copying the public in-progress guard would make some rapid presses do nothing. Our correction preserves rapid cancellation/new-session behavior, with explicit teardown ownership and tests instead.

## What is implemented

- `NativeMicrophoneAudioEngine` retains AVAudioEngine. `MicrophoneCapture` owns the tap, worker, session, configuration-handler generation and recovery task. `stop()` releases prepared engine resources and removes the tap; retaining the engine does not intentionally keep recording between holds.
- Permission waits check cancellation before starting. Release stops hardware synchronously. Final worker draining clears ownership **before** suspension and never accesses the next session's hardware afterward. Old `stop`, `halt`, `abort`, tap events and configuration handlers are rejected by identity/generation.
- A running engine with unchanged input format continues through a notification. A stopped engine/changed format before samples may restart at most twice. Captured samples, including a sub-batch not yet published to UI, make a real interruption terminal.
- Green microphone activity requires frames. “Interrupted” no longer asserts that a physical microphone disconnected. Too-short energetic captures are distinguished from no signal.
- Typed diagnostics include engine running state, hardware/tap formats, transient default device IDs/transport/rates/alive state, engine/worker generations, retry count, captured frame count, stop reason and numeric start-error code. Snapshots are taken at lifecycle boundaries, not on every realtime callback. No device names, UIDs, addresses, transcript, raw audio or keys are recorded.
- Copy Interaction Timeline includes this metadata; JSONL records remain readable with the optional `audio` field absent. Stale configuration callbacks are logged to their original interaction, never the new one.

## Code flow checks and native acceptance still required

Deterministic tests exercise the actual capture owner and converter with a fake hardware boundary: rapid repress with old stop/tap/config callbacks, running unchanged notifications, stopped startup recovery, changed-rate conversion, mid-recording and sub-batch gaps, cancellation during recovery, bounded exhaustion and denied permission. Controller tests verify activity only after frames and truthful short-clip errors. Trace tests verify round trips, old-schema compatibility and metadata-only fields. These do not open a physical microphone.

Native acceptance must use the normal consistently signed app, with explicit authorization. Required cases: built-in input/output; Bluetooth input/output; built-in input with Bluetooth output; repeated normal holds and rapid release/repress; input/output route switches; release during recovery; starting after response playback. Observe actual first-frame times and configuration snapshots. Also verify that idle capture releases the microphone and Bluetooth playback returns to normal quality: retaining an engine object must not keep hardware active or pin a poor-quality route.

The initial Bluetooth trigger and effectiveness of engine reuse remain unverified on the signed app. No claim of hardware reliability is justified yet. If the running-unchanged branch receives no samples, the existing first-frame watchdog still fails; do not hide that by indefinitely retrying. Task 1 remains separately pending.

## Deployment and verified checks

On 2026-10-11, focused capture/controller/trace checks passed, including the final 14-test capture/conversion run. The automated integration suite was rerun after the last source changes: 31 tests, zero failures. The Debug build succeeded with the existing Apple Development identity; its designated signing requirement matched the prior app and strict signature verification passed. After explicit user approval, the app was replaced at its existing location and relaunched; process presence was verified. The old Xcode debugger session had to be terminated because it retained the previous process. The previous bundle is backed up at `/private/tmp/companion-before-microphone-fix.app`.

No physical microphone acceptance test was performed during this deployment. Route stability, first-frame latency, idle microphone release and Bluetooth playback quality still require user testing with the new diagnostics.

## Follow-up: rapid-press signed-app crash

The user's manual test on 2026-10-11 produced successful capture at 23:49:04, then progressively shorter holds. First-frame notifications for several intermediate holds arrived around 253–279 ms. Holds of 191, 139, 84 and 81 ms ended with `microphoneNoSamples` and the red error path. These failures alone do not establish a disconnected or defective microphone.

At 23:49:26, interaction `A3E10FC2-3D4C-4478-9846-EBC511010EDA` stopped logging after `microphoneEngineStarting`. Its snapshot showed 44,100 Hz on the hardware input side and 16,000 Hz on the input node's tap/output side. Unified logs explicitly recorded `Format mismatch` with those rates, then an AVFAudio exception from `InstallTapOnNode` through `NativeMicrophoneAudioEngine.installTap`. The app process 85657 exited; its report `MacVoiceCompanion-2026-10-11-234930.ips` records SIGSEGV at 23:49:26.7849 in SwiftUI rendering. The native format exception preceding termination is confirmed; its causal connection to the final rendering fault remains an inference.

This is a P1 native startup defect missed by the engine-reuse change. `inputFormat` reads `inputNode.outputFormat(forBus:)`; the retained node can expose a cached format differing from current hardware during route transitions. The tap installation occurs before the Swift `do/catch` for `engine.start()`, and its Objective-C exception is not an ordinary Swift thrown error. Existing fake-engine tests represented a single consistent format and did not exercise this disagreement.

The correction must reconcile current hardware and client/tap formats and avoid installing an invalid tap while a route is unsettled, with regression coverage for independent hardware/client formats and signed Bluetooth acceptance. Brief release before any audio also needs neutral cancellation rather than repeated terminal microphone errors. No production edits or relaunch were performed in this diagnostic follow-up.

The subsequent reconnect failure and movie-audio restoration issue are investigated in [BLUETOOTH_AUDIO_RESEARCH.md](../research/BLUETOOTH_AUDIO_RESEARCH.md), including primary documentation, the reversed 48 kHz/16 kHz mismatch, persistent Bluetooth format-request evidence, and the correction/acceptance plan.
