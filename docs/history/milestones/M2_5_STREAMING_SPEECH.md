# M2.5 — Real-time spoken responses (ElevenLabs)

> Historical implementation. The current app uses [local voice only](../../voice/LOCAL_VOICE_PACKAGING.md).

October 26 latency update: local warm retention is now 60 seconds. The initial punctuation-free phrase can start at 160 stable scalars; subsequent forced phrases retain 240-scalar lookahead. New correlated first-phrase, preparation, inference-dispatch and first-packet markers separate the stages. See [controlled timing evidence](../../../evaluations/evidence/tts-startup-2026-10-26/README.md); signed audible latency remains unverified.

October 27 Kokoro update: complete sentences replace arbitrary clause/length cuts for Kokoro only. The frontend validates the true 510-phoneme context and refuses oversized sentences without emitting their first half. Sentences are forwarded intact through the shared runtime; Turbo/Nano and ElevenLabs keep their existing segmentation. This accepts additional startup text waiting. See [sentence comparison and limits](../../../evaluations/evidence/kokoro-sentences-2026-10-27/README.md).

## Current behavior

October 15 update: the menu now selects experimental local Chatterbox 4-bit or ElevenLabs; new preferences default local. See [local speech](../../voice/LOCAL_TTS.md) for short-phrase native streaming, worker ownership, 30-second warm idle and setup. The ElevenLabs transport below remains available unchanged. Active narrated Codex requests now preload local weights before answer text; idle expiry remains bounded while waiting. Natural playback completion now has a separate session release callback, allowing local warm reuse while explicit cancellation always retires synthesis.
October 20 update: Chatterbox now uses bounded sentence/clause planning with explicit continuation boundaries; ElevenLabs retains adaptive partial flushing. Both share the same speech lifecycle and player. See [local speech](../../voice/LOCAL_TTS.md) for the provider layout and verification limits.

October 20 provider integration: Kokoro BF16 and Nano CPU are selectable alongside Turbo and ElevenLabs; the default and existing preferences remain unchanged. All local adapters share one worker owner and the bounded sentence/clause policy. Kokoro/Nano return completed phrases progressively; Turbo retains native audio streaming. Local worker load/progress deadlines replace the remote first-audio watchdog for local providers. The PCM player and ElevenLabs transport are unchanged. See [local speech](../../voice/LOCAL_TTS.md) for voice controls, explicit setup and remaining acceptance.


The existing push-to-talk, transcription and read-only Codex loop is unchanged. Codex text deltas drive a new speech coordinator directly, independently of the existing 75 ms UI batching. Speech can begin while Codex is still generating text.

The speech coordinator owns one turn ID, adaptive phrase segmentation, queue serialization, watchdogs and cancellation. The ElevenLabs provider converts phrases into PCM over one TTS WebSocket; a native AVAudioEngine/AVAudioPlayerNode outputs 24 kHz signed mono PCM. A future Gemini speech provider can implement the same ordered-phrase interface without adopting ElevenLabs' socket protocol.

The pill animates as Speaking only once audio is actually scheduled to play, and stops after its last playback callback or interruption. The displayed answer remains available when TTS fails.

## Local configuration

Set ELEVENLABS_API_KEY in your shell environment or the existing untracked development credentials file at ~/.config/projects/.env. Optionally set ELEVENLABS_VOICE_ID to a voice ID you can access. The default public example voice is JBFqnCBsd6RMkjVDRZzb (George); model eleven_flash_v2_5; format pcm_24000.

The app menu contains **Speak Codex responses (ElevenLabs)**, enabled by default and persisted in UserDefaults. Turning it off stops current speech and prevents new provider requests. Missing credentials cause a nonfatal warning in the menu, not a Codex or microphone error. Developer environment keys are NOT suitable for distributing this app; use user-specific authentication or short-lived backend-issued tokens before shipping publicly. Real TTS requests consume ElevenLabs usage credits.

## Spoken text projection

All providers now share a streaming Markdown-to-speech formatter before phrase splitting. Code blocks produce a conversation cue, short identifiers stay intact, links use labels, simple tables retain header/value associations, and decorative emoji/formatting syntax are omitted. Panel/history retain the original answer. The formatter waits for stable tokens and syntax; cancellation discards its state. [Implemented transformations, streaming limits and verification](../../voice/SPEECH_TEXT_FORMATTING.md).

## Streaming and cancellation contracts

- Ordinary phrases arrive directly from raw Codex deltas, not comparisons with rendered UI text. After steering, exact user-item echo establishes a new narration boundary; item-scoped deltas and authoritative completed items exclude earlier output and commentary. Both routes then pass through the shared spoken-text formatter. Sentence and word boundaries trigger early output; a 350 ms pause can flush a long partial phrase. The first phrase forces generation; remaining phrases preserve socket continuity, and an empty text message finalizes once.
- Each turn has an identity. Late errors/text/audio from older generations never affect a newer recording or response.
- Command + Option on the first detected press stops locally queued and playing audio synchronously and cancels synthesis, while Codex and its tools continue. It also mutes delayed narration from the current voice invocation without discarding pending input. A new hold enables narration for its own invocation. Final transcripts use existing active-turn steering or start normally if the turn has ended. Silence/obsolete transcripts send nothing. Explicit Stop still cancels agent work. A quick tap starts no recording; holding for the existing 120 ms threshold starts microphone capture. The 25 ms modifier polling can miss taps entirely between samples. Stop answer, Reset and New conversation also stop audio. Control + Space only toggles the conversation panel.
- The speech text budget is 6,000 input characters per turn. The WebSocket decoder enforces strict frame size bounds; PCM playback applies asynchronous backpressure when synthesis outruns sound output. The connection requests ElevenLabs' 180-second maximum idle allowance for slow initial Codex reasoning, and a first-audio timeout (12 s) plus a 75-second **inactivity** watchdog after final text (reset as audio arrives) prevent indefinite stalls without prematurely ending long responses.
- CoreAudio completion callbacks dispatch onto MainActor instead of stopping the player on the callback thread. Output-device changes currently stop TTS safely with a speech-only warning; mid-stream device recovery is not promised.

## Validation commands

From the project root, run the full suite (hardware tests skip by default):

    ./scripts/test-integration.sh all

For an explicitly opt-in speaker-output smoke test, run the commands below. It emits a short 440 Hz tone, makes no provider call and does not record the microphone:

    ./scripts/test-integration.sh native-speech

For a separate opt-in live ElevenLabs network test (one short billed synthesis, with audio discarded rather than played), run:

    ./scripts/test-integration.sh live-elevenlabs

For a separately authorized end-to-end live **speaker** check (one short billed response, no microphone capture), run:

    ./scripts/test-integration.sh live-elevenlabs-audio

The deterministic suite covers phrase ordering, no duplicate final text, provider frame decoding, PCM decoding, late callbacks, cancellation, empty response and provider failure. Passing them does not validate a real paid provider connection, output device behavior or physical latency.

### Manual signed-app acceptance (not completed by the automated suite)

1. With a configured ElevenLabs key, request a long answer; audio should start before Codex finishes. Listen for duplicated phrases, unnatural pauses, and missing final words.
2. Press Command + Option during connection, buffering, speaking and after Codex has finished. Verify audio stops immediately and no old audio resumes after the next recording.
3. Disable speech while playing. Confirm audio stops but response text remains readable. Test again without credentials to verify text-only fallback.
4. Repeat on Bluetooth/headphones, with output device switching, slow network, very long answers and sleep/wake. Errors must remain speech-specific.
5. Measure durations for first Codex token, first buffered phrase, first PCM packet, first playback and key-down to audible stop; record median and p95. Do not infer performance from mocked tests.

References: [ElevenLabs TTS WebSocket](https://elevenlabs.io/docs/api-reference/text-to-speech/v-1-text-to-speech-voice-id-stream-input), [realtime streaming guide](https://elevenlabs.io/docs/eleven-api/guides/how-to/websockets/realtime-tts), [Apple AVAudioPlayerNode](https://developer.apple.com/documentation/avfaudio/avaudioplayernode).
