# M1 — Incremental microphone transcription (2026-10-10)

> **Updated**: Gemini Live is now the default provider with continuous real-time PCM streaming and interim/final transcript events. The original Groq short-clip approach below remains supported as the menu-selectable alternative. See [Gemini Live architecture and verification](M1_GEMINI_LIVE.md).

## Status and exact scope

**Native prototype implemented; builds and deterministic tests pass. Physical-microphone acceptance is NOT yet complete.** It does not send commands to Codex, use screen recording, or interact with other applications. The floating UI remains click-through and cannot become the key window.

### Swift 6 CoreAudio callback hotfix (2026-10-10)

The first user-authorized microphone run halted in Xcode at `libdispatch.dylib _dispatch_assert_queue_fail` and remained in `Preparing mic`. The original `AVAudioEngine.inputNode.installTap` block was declared inside a `@MainActor` instance method. In Swift 6, that non-`@Sendable` Objective-C callback can inherit main-actor isolation and fail its runtime executor check when CoreAudio invokes it on a realtime audio thread. This is the known failure mode discussed by Apple DTS in [Developer Forums thread 793455](https://developer.apple.com/forums/thread/793455).

The fix constructs the callback inside `nonisolated AudioTapBridge.make` and explicitly marks it `@Sendable`; the callback only copies input audio into a bounded worker queue. A dedicated regression invokes this same handler on a background dispatch queue and verifies that usable PCM reaches the converter without any dispatch trap. **34 of 34 automated tests passed** after the hotfix. Hardware recording must be retested separately; a green synthetic-callback test does not establish that microphone samples flow through the real macOS device.

**Important after an Xcode `brk #0x1` stop:** Stop the debugger session, rebuild/relaunch the latest source, then test a new press. While the process is stopped in the debugger, its 2.5-second no-frames watchdog and Reset UI cannot advance. No need to reset microphone permissions or reinstall the app as part of this fix.

M1 adds: one microphone owner, explicit permission request on PTT, native-device-format capture converted to PCM16 mono 16 kHz, periodic Groq Whisper previews, a full-utterance authoritative final transcript, provider-level errors, and a passive transcript panel under the existing pill.

This is **not a Groq WebSocket or word-by-word streaming API**. Groq's audio/transcriptions endpoint accepts a completed file. The app simulates incremental dictation by sending independently transcribed short, overlapping clips. First interim text is normally requested at about 4 seconds, and then approximately every 4 seconds, with network delay added. The full recording is independently re-transcribed on release; corrected final text replaces the stitched interim approximation.

## Run locally

1. In Terminal, run `open /Users/aryaveer/Projects/mac-voice-companion/MacVoiceCompanion.xcodeproj`.
2. Select the `MacVoiceCompanion` target/scheme and **My Mac** destination. Run with Command-R.
3. Find the **Companion** waveform icon in the menu bar.
4. Hold **Control + Shift + Space**. On the first actual recording, approve the macOS microphone consent prompt if you want to test input. If permission is denied, the pill should explain what to enable in System Settings.
5. **Hold for 6–10 seconds** and speak a sentence; interim text should appear in the rectangular transcript panel beneath the pill after the first completed preview request. Release the shortcut; the microphone must turn off immediately, followed by a final, potentially corrected transcript.
6. Reopen Companion's menu to inspect the latest transcript/error after the pill hides. The **Preview pill** menu action is visual-only and does not capture or send audio; **Reset** cancels the current session.

The microphone only starts on a real shortcut press; there is no background listening. The microphone status shown on the HUD is derived from capture state, not Groq API responses.

### Developer key

The developer build reads `GROQ_API_KEY` from its environment, or the first `GROQ_API_KEY=` entry in `~/.config/projects/.env` if an environment variable is absent. It does **not** copy that key into the Xcode project, Git, resources, crash reports or log output. Provider initialization fails before microphone opening if the key is missing. This is strictly a local development convenience, **not** a production credential architecture. Before distributing the app, switch to a per-user Keychain/onboarding flow or a properly authenticated server and apply network/privacy review.

Every preview and finalized sample uploads recorded audio to Groq. There is no local-only model in this build. The app buffers samples in process memory rather than persisting recordings to a file for retry. A cancellation discards the current session, including its buffered audio. The last transcript is kept in memory for the menu; quitting discards it.

## Module boundaries

| Component | Contract |
|---|---|
| `Sources/AppCoordinator.swift` | Global shortcut down/up, persistent physical-key-held guard, sleep/wake/session reset, menu display |
| `VoiceSessionController` | Sole state owner: session IDs, capture health, timeouts, overlap request scheduling, cancellations, finality |
| `VoiceCapturing` | A single `start(sessionID)`, `snapshot(lastSeconds)`, synchronous `halt(sessionID)`, `stop(sessionID)` and `abort(sessionID)` |
| `MicrophoneCapture` | CoreAudio/AVAudioEngine tap, input permission, conversion to 16-kHz mono, sample integrity, route-change interruption |
| `TranscriptionProvider` | Interchangeable `transcribe(AudioClip,purpose,language)` + configuration validation |
| `GroqWhisperProvider` | Native URLSession multipart WAV to Whisper Turbo, 10s preview/30s final deadlines, typed HTTP/provider errors |
| `GroqRequestBudget` | Actor shared across the app's requests: max 16 previews per rolling minute and 19 requests in total/min |
| `TranscriptAssembler` | Conservative suffix/prefix word-overlap removal for provisional clips; full final transcript replaces them |
| `PillView` / `PillPanelController` | SwiftUI state projection within mouse-transparent, non-activating NSPanel; no ownership of capture or network |

## Concrete operating invariants

1. No second microphone session may own input concurrently. Each recorder action carries the exact session ID; stale stop/abort cannot affect a replacement session.
2. Shortcut key-up **synchronously stops hardware** before any conversion, network request or await. The indicator must go off on release, not after Groq finishes.
3. Microphone permission not granted: never show the `Listening` label or start requests. Successful engine start alone does not imply speech is detected. Valid frames with signal are required for `Listening`.
4. Start delayed or cancelled (including pending macOS permission): no old completion may reopen capture. Hardware callbacks and API results are accepted only for the matching current session UUID.
5. Preview error does not stop healthy microphone capture. Rate limit, server error, malformed response or timeout are shown in the transcript panel. No infinite preview queue: only one in flight; obsolete updates are skipped.
6. Provider error on **final** transitions to failed, with hardware already off. A new shortcut press supersedes older work.
7. `AVAudioConverter` is explicitly flushed after stop to preserve its resampling tail; tested across native sample rates and many small buffers.
8. Recording has no app-enforced duration limit. Release, explicit Stop/cancellation, or a genuine capture/transcription failure ends the session; pending audio buffers remain bounded.
9. The HUD is **entirely click-through**, and text/errors are also accessible in the menu bar. No screen, agent, tool or mouse permission is requested.
10. Silence detection is conservative. A nonzero amplitude may still be background noise; **do not use provisional text as executable agent instructions** once M2 is added.

## State transitions

`idle → preparing → listening → finalizing → ready`

Possible alternative outcomes: `preparing/listening/finalizing → failed` for permission, device, capture or provider failures; `any state → idle` on explicit Reset/sleep/wake. A release before microphone readiness is an immediate explicit failure and never submits a phantom recording. A Groq preview failure remains an inline warning while microphone capture stays healthy. Successful/failed overlay dismisses after a short delay, but the status/transcript survives in the Companion menu until a new request or quit.

## Failure categories and visible behavior

| Failure | Expected user-visible result |
|---|---|
| Missing Groq key | Error immediately on key-down, before a mic request |
| Permission denied/not supplied | Microphone access denied; microphone remains off |
| No input format/device/engine start failure | Microphone unavailable/failed to start |
| Engine start but zero actual input frames | Startup timeout after 2.5 seconds, never false-Listening |
| All-zero/digital silence | Warn while active; final short/silent recording is rejected without Groq upload |
| Device route changes / Bluetooth disconnect | Interruption and synchronous hardware cleanup |
| Callback buffer backlog | Typed buffer-overload error instead of silent sample loss |
| HTTP 401/403 | Authorization failure; preview disabled for this session, recording continues |
| Cloudflare 403 Error 1010 | Network/client-fingerprint classification, not invalid API key |
| HTTP 429 | Rate-limit warning and backoff using Retry-After when supplied |
| HTTP 5xx / connection error / timeouts | Immediate warning on known error, previews backed off, mic stays active |
| Malformed or empty 200 response | Typed failure, never treated as a successful transcript |
| User releases during pending permission | Start cancelled; no late microphone ownership |
| Stale final response after another press | Ignored for UI; never replaces newest transcript |
| Lost key-up | Explicit max-duration safety bound; Reset action available |

Preview upload cadence is deliberately conservative: every four seconds with roughly a 4.8-second rolling window (about 0.8 seconds of overlap) rather than polling a file endpoint every few hundred milliseconds. The finite request budget reserves space for final transcription on a free Groq org, but **provider quotas remain authoritative**; actual organization limits, audio-hour limits, and billable-minimum durations still apply.

## Evidence and benchmarks

- Xcode Debug `test` suite passing: **33 tests** as of the final reviewed run, including a hardware-engine-start/no-PCM-frame watchdog case.
- Native Swift `URLSession` made a real request to the Groq API with an existing intentionally synthesized 3.25-second WAV: **successful**, correct expected place-name recognition, **327 ms** wall time. This was a single fixture, not a speech-quality study or p95 latency sample.
- SwiftUI `PillView` rendered offscreen to `evaluations/evidence/ui-previews/pill-m1-preview.png`, then visually inspected. This is a UI preview, not proof of live AppKit focus/click-through behavior.
- Sample conversion uncovered a real ~60ms missing resampler tail, resolved with explicit end-of-stream flushing. Passing synthetic 44.1/48/96-kHz and small-buffer tests verify that fix.
- Tests use a fake recorder, scripted Groq HTTP transport, and session-tagged callbacks for out-of-order completions. **No real microphone recording, permission grant, signed app live test, Bluetooth transition test, or real-language transcript quality experiment has yet been claimed.**

The Release configuration also builds successfully with code signing disabled. The running M0 application on the desktop was deliberately not terminated or replaced; launch the new M1 target through Xcode when ready to test. The updated recorder publishes one UI event per audio-health sample instead of triggering multiple SwiftUI root-view replacements for each property.

## Hands-on acceptance checklist (not yet passed)

- [ ] First mic permission grant after opening the app, including correct denial and recovery.
- [ ] Actual 2-second, 8-second and 30-second English speech recordings. First syllable must not be truncated.
- [ ] 8–15 second Hinglish sentence and proper names/acronyms; benchmark recognition errors.
- [ ] First provisional text timing versus final transcript, including corrections and chunk overlap.
- [ ] 20–50 deliberate PTT cycles, including very rapid press/release and re-press before first HTTP result.
- [ ] Verify mic system indicator goes off immediately at key-up, including while final network request is pending.
- [ ] Test muted microphone, input volume near zero and a quiet room (avoid Whisper hallucinations).
- [ ] Test headphone disconnect, default audio device change, USB input, Bluetooth, built-in mic and app sleep/wake.
- [ ] Test phone tether/offline network, Groq 429, 500 and 10-second hung request using controlled fixtures.
- [ ] Keep focus in Finder/Chrome/VS Code and click beneath all parts of the overlay, including in fullscreen/multiple monitor setups.
- [ ] Check accessibility: Reduce Motion, high DPI, voice guidance, dark/light mode, full transcript in menu.
- [ ] Decide final provider credentials/privacy/onboarding design before shipping.

## Explicitly deferred

True WebSocket STT, on-device Apple `SpeechAnalyzer`, Codex agent response streaming, text edit/confirm, VAD segmentation, enhanced global input supervision, fallback providers, persistent audio history, crash recovery telemetry, signed/notarized distribution, and auto-updates. These are separate milestones and should be justified by device evidence rather than added speculatively.

Provider references: https://console.groq.com/docs/speech-to-text , https://console.groq.com/docs/rate-limits . Native audio references: https://developer.apple.com/documentation/avfaudio/avaudioengine , https://developer.apple.com/documentation/avfaudio/avaudioconverter .
