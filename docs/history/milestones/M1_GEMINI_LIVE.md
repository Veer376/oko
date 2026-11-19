# M1 Gemini Live transcription — architecture and verification

> Historical implementation. The current app uses [local voice only](../../voice/LOCAL_VOICE_PACKAGING.md).

**Status (2026-10-10): Implemented as the default provider. Synthetic, authenticated Gemini WebSocket test succeeded. Real macOS microphone / shortcut integration still requires user acceptance testing.**

## Decision

Gemini model: **`gemini-3.5-transcribe-live`**, the dedicated speech-to-text Live API model. Unlike a normal Gemini Live agent, this accepts `responseModalities: ["TEXT"]` and sends `serverContent.interimInputTranscription` hypotheses followed by `serverContent.inputTranscription` finalized speech segments. We use **VERBATIM** to preserve spoken words and language switching for the later agent; SMART can be evaluated separately, not silently applied to executable commands.

Official sources:
- [Gemini Live transcription guide](https://ai.google.dev/gemini-api/docs/live-api/live-transcribe)
- [Gemini 3.5 Transcribe model and session limits](https://ai.google.dev/gemini-api/docs/models/gemini-3.5-transcribe)
- [Raw Live API WebSocket contract](https://ai.google.dev/gemini-api/docs/live-api/get-started-websocket)
- [Live API best practices](https://ai.google.dev/gemini-api/docs/live-api/best-practices)

## Component boundaries

| Component | Purpose |
|---|---|
| `VoiceInteractionHandling` | Provider-neutral start/release/cancel/preview/limit contract consumed by `AppCoordinator` |
| `StreamingVoiceController` | Main-actor PTT session owner; asynchronously starts capture and socket; serializes outgoing PCM, enforces session identity and bounded buffers |
| `LiveTranscriptionProvider` | Creates a session-specific live channel, delivers typed interim/final/error events |
| `LiveTranscriptionChannel` | `sendPCM`, `finish` and `cancel`; hides network transport and model |
| `GeminiLiveChannel` | Actor-owned WebSocket: setup handshake, activity-start/end, receive loop, finalize deadline and cancellation |
| `GeminiWire` | Explicit raw protocol serializer/parser, isolated for tests |
| `GeminiSocket` | Testable transport boundary; `SystemGeminiSocket` uses `URLSessionWebSocketTask` |
| `LiveTranscriptAccumulator` | Interim **replaces** current hypothesis, finalized segments **append** with basic duplicate suppression |
| `VoiceSessionController` + `GroqWhisperProvider` | Existing Groq chunked/file transcription path remains available, selected in the menu |

The shared `MicrophoneCapture` remains the sole AVAudioEngine owner. Its CoreAudio callback stays explicitly `@Sendable` and off-main, avoiding the actor-isolation crash fixed previously.

## Runtime sequence

1. On shortcut down, create a UUID and begin microphone startup and WebSocket setup concurrently. Both have explicit session guards.
2. The microphone converts its native format to **16-kHz mono PCM16** and publishes approximately 200-ms immutable audio excerpts. The first converted frames are proof of capture readiness.
3. A bounded (9-second maximum) PCM FIFO buffers audio while the socket connects or sends. One sender task drains chunks **in order** into `realtimeInput.audio` with MIME `audio/pcm;rate=16000`. If the queue cannot keep up, fail safely instead of silently dropping speech.
4. WebSocket `setup` uses the exact model code, `TEXT` response, `inputAudioTranscription`, and **manual activity detection disabled for automatic VAD**. Once `setupComplete` arrives, send `activityStart`.
5. Interims update the text below the pill without committing it; finalized segments are accumulated. No interim is treated as agent-authorized text.
6. Shortcut release synchronously stops hardware **before** awaiting converter flush, queued audio sending, or Gemini finalization. The final resampler tail and callbacks not yet delivered to the UI are taken from the stopped full recording, avoiding truncated last syllables.
7. `activityEnd` tells the server to finalize speech. A completed final segment and/or `turnComplete` resolves the session. A 5-second bounded wait prevents a permanent “Transcribing…” state. Stale results from previous UUIDs are ignored.
8. The UI keeps the final/error in the menu after dismissing the passive, click-through overlay. Reset and provider switching stop the old recorder and cancel network work.

## Default and fallback

- Fresh installs use **Gemini Live** as the default, persisted under `transcriptionProvider`. The menu allows switching to **Groq Whisper (chunked)** without rebuilding.
- Existing explicit menu selection remains respected; selecting either provider resets an active session safely.
- This is **not** automatic fallback. If Gemini fails, the failure is shown immediately; the user may select Groq. Automatically uploading a transcript to another external provider without consent would be inappropriate.
- User's local `GEMINI_API_KEY` or `GOOGLE_API_KEY` is read from the environment or `~/.config/projects/.env` (also accepting spaces around `=`). The API key is never added to Git or app resources. It is sent only through the TLS WebSocket URL, as documented by Google. **This developer-only authentication is unsuitable for distribution**; use server-issued scoped ephemeral tokens for public client builds.
- Audio is processed in memory and streamed to Gemini only during user-invoked recording. No persistent raw-audio files or hidden background listening.

## Verification evidence

- The existing Groq, microphone capture, audio conversion, shortcut, UI placement and session-race tests remain included in the Xcode suite.
- The Gemini tests verify setup JSON, PCM base64 wire format, manual VAD, interim/final parsing and assembly, scripted WebSocket handshake → audio → end, session finalization, connection failures, immediate capture stop, delayed socket establishment on release, and stale results.
- Real **synthetic audio only**: the direct Swift WebSocket client connected to Gemini using the existing development key, handshake **872 ms**, delivered several interim segments and a final segment with the expected geographic term. A 3.25-second synthetic WAV streamed in real-time reached final transcript in **5,068 ms total**. One sample cannot establish p95 or microphone capture latency.
- **44/44 Xcode Debug tests passed** after the final credential parsing, UI copy and protocol changes. Neither an authenticated synthetic fixture nor mocked lifecycle tests substitute for user recording with real hardware.

## Remaining hands-on acceptance

- First real microphone permission flow, built-in mic capture, first/last phoneme and multiple successive requests.
- Verify focus/click-through and live transcript updates across Finder, browsers, fullscreen Spaces, secondary displays.
- 2-, 10-, 30-second utterances, Hindi/Hinglish code-switching, technical names, and network drop mid-utterance.
- Bluetooth/USB sample-rate transitions, sleep/wake and first-frame watchdog recovery.
- Confirm the default provider label shows Gemini and Groq remains manually selectable.
- Inspect finalization on pauses and repeated segments under real speech, especially late `turnComplete`.

**Product gate:** Gemini connectivity and transcription work on a synthetic fixture; native voice-input usability remains unverified until the human test.

## Run it in Xcode

1. Stop any earlier running `MacVoiceCompanion` instance in Xcode.
2. Open `/Users/aryaveer/Projects/mac-voice-companion/MacVoiceCompanion.xcodeproj`.
3. Select `MacVoiceCompanion` / My Mac and press Command-R.
4. Open the menu bar item; under **Transcription engine** choose **Gemini Live · default**. On a first run, this is selected automatically. Previously saved explicit Groq selections are preserved.
5. Hold **Control+Shift+Space** and speak for at least five seconds. Interim text should appear while speaking; on release, the microphone must stop immediately and the stream should finalize within a bounded wait.
6. Test several brief taps and rapid re-presses. A failed Gemini connection should show a readable error instead of a perpetual preparing state.
7. If desired, select Groq from the same menu to compare accuracy/latency; the switching action safely cancels prior work.
