# Capture while Parakeet loads; reduce startup delay

Source reviewed: checkout 12b9d68. Saved preferences read on this review: transcriptionProvider=parakeet, localLiveTranscription=1. Preferences describe configured behavior; they do not prove a particular running worker is warm. Bluetooth work is deferred at the user's request.

## Current behavior

The microphone and recognizer do not have a start-after-model dependency. StreamingVoiceController.press schedules capture.start and a separate provider.connect task. For live Parakeet, provider.connect awaits LocalASRWarmRuntime.acquire/model readiness. Microphone capture can proceed during that await.

The small AudioSampleWorker converter must exist before the input tap is installed. This converter is separate from the Parakeet inference worker. AudioSampleWorker owns captured converted samples. The controller buffers published PCM in FIFO order until the provider channel exists, with a pending limit of 288,000 bytes: approximately nine seconds of mono 16 kHz PCM16. Once connected, the sender drains the queue. Overflow fails the interaction rather than guaranteeing unlimited retention.

Audio captured after the microphone actually starts can therefore contain "hello there" while Parakeet is still loading. Speech spoken before hardware capture starts cannot be reconstructed. No pre-press/pre-start microphone ring buffer exists. A neutral release before microphone startup cancels; a release after startup stops/drains the clip and awaits the connecting provider before flushing and finalization. Current source includes final resampler tail and unsent clip bytes, so a release before recognizer readiness need not lose already captured audio.

There is a presentation dependency: StreamingVoiceController publishes listening only when it has reported frames and a connected provider (plus signal for nonlocal providers). microphoneActive can already be true while phase remains preparing; VoiceDisplay already has a "Microphone active; preparing transcription" subtitle for that condition. Thus waiting for the word Listening is stronger than waiting for capture readiness.

AudioSampleWorker appends converted samples immediately, but only publishes frames/PCM after approximately 200 ms of converted audio. This delays observable microphone activity and the first streaming packet; it does not mean those first 200 ms are discarded. The raw input callback's first timestamp and first converter-output timestamp are not separately retained.

Live Parakeet previews have a separate minimum: two seconds of queued audio before an interim inference is launched. Shorter speech can be captured successfully but show no interim transcript until release/finalization. The shared local runtime currently retires after 30 idle seconds; it starts on demand when necessary. In nonlive local mode the main inference process is launched on finalization instead.

## Proposed change, in priority order

1. **First-packet fast path.** Publish the first usable converted PCM buffer promptly, rather than waiting for the normal 200 ms batch. Use that same PCM to establish capture activity and queue transcription input. Keep normal larger batching after the first packet to avoid turning a 5 Hz UI/dispatch path into unnecessary continuous high-frequency work. Preserve exact byte offsets so the first packet, later packets and final converter tail are neither skipped nor duplicated.
2. **Truthful recording status independent of model loading.** Show Recording once usable PCM is confirmed, with secondary Transcriber loading status when the channel is absent. Derive this from the existing capture/channel owners. An engine-start return alone is not proof of audio, and changing a label alone is not a capture latency improvement.
3. **Prepare Parakeet before the press.** Reuse the existing LocalASRWarmRuntime to load the selected model while voice is enabled/model selection is settled, independently of microphone access. Define a bounded idle memory/power policy instead of repeatedly cold-loading after 30 seconds without measurement. Do not create another runtime or keep the microphone running to prewarm a model. This reduces inference readiness and backlog risk; it does not recover words spoken before capture.
4. **Profile the remaining native startup.** Stamp shortcut recognition before synchronous UI/context work, engine-open begin/end, actual format readiness, converter creation, tap installation, engine-start return, first native buffer and first converted PCM. Then reduce the measured hot-path work while preserving press-time context identity and immediate speech interruption. Existing aggregate boundaries cannot tell whether the combined engine/format/converter region is device opening, ducking initiation, conversion setup or scheduling.

A few hundred milliseconds is a reasonable engineering target for the built-in input, not a demonstrated result. Use press-to-first-usable-PCM as the primary measure, with a target around 200–300 ms and an explicit P90; separately measure model ready and first interim text. The retained built-in cohort has engineStarted at about 203 ms on average, first published chunk around 511 ms and listening around 524 ms. Its engine-to-published-chunk interval is about 308 ms. Those intervals include device delivery, conversion, the 200 ms publication threshold and scheduling; subtracting 200 ms does not establish a new hardware latency.

## Required invariant and failure flows

- Normal: every captured byte after capture start and before release enters one owned clip and reaches the matching recognizer in order, exactly once.
- Slow model: capture continues into the existing bounded queue; UI truthfully shows recording/model loading. Verify buffer pressure and terminal error rather than promising arbitrary loading duration.
- Release while model loads: stop native input immediately, retain/drain this recording, await its provider readiness, deliver the complete clip/tail and finish exactly once.
- Release before native startup: cancel neutrally and fence late engine callbacks. Do not present cancelled startup as inference failure.
- Stop/repress: discard old pending authority, reject old provider/model/audio callbacks after every suspension, and never let old readiness publish into a new interaction.

## Verification before claiming faster or lossless first words

Reuse existing fake recorder/provider boundaries. Hold provider readiness for three seconds; inject identifiable synthetic PCM before readiness, continue capture, release, then complete readiness. Compare exact bytes delivered, including a short first packet and final tail. Repeat with Stop, repress, startup cancellation, failed model loading and queue overflow. Existing Tests/GeminiLiveTests.swift::testReleaseBeforeGeminiConnectionCompletesFlushesWholeAudio already exercises the basic slow-connect/final-tail contract with a 420 ms delay; it was inspected, not rerun in this review.

For hardware performance, use a separately authorized signed built-in-input capture with first native-buffer and first converted-PCM metadata, multiple cold/warm starts and an independently timed known utterance. Current logs do not establish whether the first syllable of speech spoken immediately at key-down is preserved. A guarantee covering speech before capture would require a separately designed, explicit armed-capture/pre-roll mode, with visible microphone activity and bounded in-memory retention. That is a different product tradeoff and is not part of this proposal.

No production code, device routing, microphone policy, TCC or signing was changed. No model/hardware test was run. This report records source-supported behavior and a concrete implementation/measurement plan.

## Frontend verification addendum

The later frontend trace distinguishes the internal voice phase from the compact notch activity. The compact Listening waveform already follows microphoneActive even while the recognizer loads; it does not wait for voice.phase=listening. The current missing frontend state is a compact preparation/loading activity before the first reported audio. See 2026-11-10-microphone-frontend.md and its offline production-state probe. The earlier suggestion to make the notch independent of model readiness is already true at that projection; a first-valid-PCM readiness observation would still advance confirmation beyond the existing 200 ms batching gate.
