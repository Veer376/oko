# Phonon 31M — native speech synthesis

Phonon 31M runs through the pinned FluidAudio / Core ML Swift package, on-device. Companion offers **10 curated assistant voices**: Default, Zoey, Juniper, Hadley, Delia, Miles, Micah, Maeve, Hugh, and Bryony. These cover contrasting calm, warm, energetic, grounded, and expressive deliveries, with US and UK accents. The selection uses the shipped voice descriptions and distinctness criteria, not a controlled listening study. The other installed model voices and all character files remain on disk, but are hidden from the picker. Previously saved, non-shortlisted voices fall back to Default. The worker still validates voice assets against installed `.safetensors` files. ElevenLabs remains selectable for comparison. Legacy Python Kokoro, Chatterbox Turbo, and Nano providers are retired.

## Ownership and behavior

- `Sources/Voice/Phonon/PhononSpeechProvider.swift` implements the existing `SpeechStreamingProvider` / `SpeechTextSession` contracts. The existing `SpeechCoordinator`, `SpokenResponseFormatter`, sentence segmentation, `StreamingPCMPlayer`, audio ducking and cancellation stay in place.
- [CompanionPhononWorker](../Workers/FluidAudio/Sources/CompanionPhononWorker/main.swift) is a separate native Swift process, sharing the **pinned FluidAudio dependency** with the Parakeet STT worker, but not its inference instance. One loaded Core ML Phonon manager handles successive sentences of one speech turn.
- Companion sends bounded `{id,text,voice}` JSON-line requests to the child process. The child streams 24 kHz mono PCM16 in 80 ms frames, with matching IDs and terminal `done`/`error` events. Bytes are delivered incrementally through the app's existing player, without WAV files, microphone use or speech-content logging.
- The model loads on `prepare` (during automatic narration preparation) or first `send` (manual Speak). Neither `connect` nor a silent/typed request initializes the model. Stop, a new speech turn, reset, or normal playback drain terminates the worker and releases process-owned memory. No warm worker is retained across turns; cached startup avoids persistent model memory.
- A 25-second startup timeout and a 60-second **no-progress** inference timeout bound stalls. A missing model or worker reports a local speech error and leaves the text answer available. The app checks cached assets before starting a worker; it does not silently switch to ElevenLabs.

## Development setup

1. Provision the Phonon 31M English Core ML pack to `~/.cache/fluidaudio/Models/pocket-tts/phonon/phonon-31m-en` (the verified FluidAudio cache). It includes compiled Core ML models, voice catalog, and voice files. This Mac already has it.
2. Run `scripts/voice/setup-phonon.sh`. It builds `CompanionPhononWorker` using the pinned FluidAudio revision and installs it under `~/Library/Application Support/Companion/Speech/phonon/bin/`. It does not modify the running app.
3. Select **Settings → Voice → Spoken responses → Phonon 31M**, then open **Voice** to search or preview the 10 recommended voices. Retired `speechProvider` values resolve to Phonon; explicit saved ElevenLabs selection is retained.

The Phonon browser uses a **distinct, short preview sentence for each curated voice** to highlight the delivery described by its model metadata (e.g. Zoey's excitement, Hadley's steadiness, Delia's sincerity, and Miles's dynamic range). The sample text is selected by voice ID and passed through the existing native speech pipeline only when Play is pressed. Previewing does not change the saved voice; Stop and sheet dismissal cancel playback. This does not alter ElevenLabs or generate any ElevenLabs audio.

`scripts/test-integration.sh local-phonon` tests the actual installed worker via Swift, including default, Zoey and additional installed voice groups, streamed PCM and process teardown. It discards PCM instead of using speakers and does not contact a paid TTS service. `automated` covers protocol, cancellation, and coordinator behavior without real synthesis. Signed-app playback and microphone/device interactions still need separate user-level acceptance.

This development setup is per-Mac; packaging Core ML model assets for distribution is separate launch work.

## Manual playback gain

`SpeechPlaybackConfiguration.gain(for:)` in `Sources/Speech/SpeechContracts.swift` owns manual amplitude multipliers: Phonon **1.70× (+4.61 dB)**, ElevenLabs **1.00×**. This is code configuration, with no preferences or UI. Phonon exposes the same gain for every curated voice. Conversation speech, replay and previews all capture the provider's gain at speech-session start, before awaiting synthesis; later changes apply to the next session.

`SpeechPlaybackProcessing` in the existing player configures Apple's AUPeakLimiter for boosted playback. Its pre-gain applies the multiplier exactly once, with 12 ms attack and 24 ms decay; loud peaks may be limited rather than scaled linearly. Unity playback keeps the direct graph. Streaming packets share one limiter instance. Natural finish feeds silence for the unit's latency/tail (at least 36 ms); interruption discards queued output immediately. Failed gain/limiter setup surfaces the existing playback failure without an unprotected fallback. This does not change microphone, routes, ducking or system volume.

Offline rendering tests exercise the production graph: quiet-signal gain, loud peaks, split-buffer continuity, final-sample retention, cancellation and session snapshotting. Offline rendering uses rendered-buffer completion because no physical playback clock exists; native playback retains played-back completion. Signed-app listening and hardware-route acceptance remain separate. The regenerated Juniper comparison measured −2.85 dBFS sample peak at 1.70×; [recorded measurements](evidence/phonon-gain-2026-11-06/measurements.json) include source/output hashes.

## ElevenLabs account and voice settings

Settings > Voice > Spoken responses offers a searchable ElevenLabs selection dialog matching the Phonon dialog's dimensions and layout. It displays only voices available through the account's metadata API, with name search and refresh. **No ElevenLabs speech is generated and no previews are provided.** Phonon shows the 10 recommended voices with local preview playback. The ElevenLabs model remains `eleven_flash_v2_5` with the existing WebSocket streaming path.

The shared Settings > APIs page contains the ElevenLabs account and existing Codex-compatible API connections. ElevenLabs credentials are managed independently from model API connection credentials but use the same macOS Keychain mechanism. The voice list uses authenticated, paginated GET /v2/voices requests; these are metadata requests, not speech generation. Voice IDs are stored in local preferences; API-key contents are never persisted there. An existing development key is imported only once, and subsequent deletion does not silently recover it from the old configuration. Removing the key disables ElevenLabs speech without affecting Phonon. Key changes and deletions terminate any active ElevenLabs speech.

To avoid repeated macOS Keychain access prompts, ElevenLabs reads its saved credential **once per app session**, caching it only in process memory for speech creation and voice discovery. Saving or deleting the key updates Keychain and immediately updates or clears the memory copy; there is no timer-driven password read and the key is never persisted to UserDefaults or logs. A newly signed build may still require initial Keychain authorization if macOS no longer recognizes its access grant.
