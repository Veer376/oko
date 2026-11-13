# Microphone frontend: shortcut acknowledgment and listening cue

Source: checkout 12b9d68. Scope: shortcut/capture state through CompanionActivityProjection, island reducer and compact-notch views. Bluetooth investigation remains deferred. This is a diagnosis/proposed correction, not a production change or signed-app visual-latency measurement.

## Verdict

The sequence “press → immediately expand notch with loading → later show listening” is **not fully implemented** in the current source. The controller publishes preparing promptly, but the compact island has no live activity for that phase. At rest, it has no startup glyph to reveal. The physical-notch backing/hover target remains compact, which is different from expanded visible shoulders.

The compact listening cue is already independent of recognition readiness: it follows microphoneActive, including when the voice controller is still preparing its transcription provider. Earlier explanations conflated the internal voice listening phase with the compact notch's listening activity; this report corrects that distinction.

## Actual source path

1. ModifierHotkeyMonitor dispatches onPress as soon as it recognizes the exact chord. The 250 ms hold/tap threshold does not gate provisional start.
2. AppCoordinator.beginRecording claims the gesture, stops current speech, binds/freeze-captures invocation context, schedules agent preparation, selects the voice focus/identity and calls voice.press. Thus the first operation is not purely a UI expansion with all processing deferred until later.
3. StreamingVoiceController.press publishes VoiceDisplay.preparing before scheduling microphone start and recognizer connection. They run independently; there is no wait for an opening animation or model readiness before scheduling capture.
4. CompanionActivityProjection maps voice.preparing to island phase.preparing, with title Preparing voice, microphoneActive=false and an empty detail. IslandViewState.liveActivity has no case for preparing. CompactWingContent therefore has no new activity/cue and CompactWingAnimationState requests collapsed shoulders. The expanded reader likewise has no explicit startup ProgressView; voice draft content is the current transcript text.
5. AudioSampleWorker appends converted samples to its owned clip before the publication threshold. After it has accumulated approximately 200 ms since its last published event, it builds a PCM chunk and sends MicrophoneEvent.frames to the main actor. StreamingVoiceController then sets microphoneActive=true. Recognition channel readiness only gates its later phase=listening assignment.
6. CompanionActivityProjection forwards microphoneActive directly. IslandViewState.liveActivity checks microphoneActive before phase, and produces the Listening waveform even for a preparing voice phase. Hence the notch need not wait for Parakeet to finish loading. The same rule also shows capture before speech signal is detected; silence is not treated as an absent microphone.
7. The listening glyph bypasses the nonaudio 70 ms replacement dwell/340 ms glyph transition. The shoulder shape has a separate 480 ms smooth animation. Initial window mounting can use a 65 ms staged reveal. These animation durations are source configuration, not measured extra capture latency; the microphone does not wait for them. No first-painted-frame timestamp is logged.
8. Release/finalization removes microphoneActive and the live listening cue. The current design intentionally has no compact Transcribing cue. Stop/late callback fencing remains owned by the capture lifecycle and existing reducer generation/revision rules.

Ongoing prior activity, attention notices or an already-open hover reader can affect what remains visible during transitions. A spinner from another activity is not evidence that the compact voice-preparing state has a loading projection. No personal screen/app content was inspected to assign an observed spinner to one of these cases.

## Why the 200 ms threshold exists

It is the current batch/dispatch cadence: about five PCM/UI health publications per second rather than a main-actor publication, WAV-to-PCM packet allocation and provider send opportunity for every input buffer. Actual audio conversion and retention happen before this threshold. It is not a hardware permission/start requirement, a Parakeet model readiness requirement, or a measured minimum for safe capture.

Because capture readiness is currently learned through those same batched events, the UI is confirmed late. That coupling can be removed without reducing every steady-state batch or redesigning the whole recorder.

## Smallest justified correction

- **Immediate truthful acknowledgment:** give preparing a compact live activity using the existing loading glyph and the source-provided title (with a neutral Preparing fallback for context handoff). Keep this strictly a preparation cue. Preserve microphoneActive as the higher-priority listening condition. This extends the existing projection rather than adding another mutable capture flag.
- **Earlier confirmed readiness:** emit a once-per-session/generation first-valid-converted-PCM readiness observation before the regular 200 ms batch, and let the current capture owner publish microphoneActive from it. Emit it even for valid silent PCM. Do not use engine.start return, a fixed timer or a nonzero RMS threshold to claim capture is ready.
- **Preserve regular batching:** keep subsequent level/elapsed/stream chunk batching unless a separately measured streaming-latency issue justifies changing it. Ensure the readiness observation does not itself duplicate audio, lose the sub-batch clip on release or publish old input into a new session.
- **Run work concurrently:** publish preparation and schedule capture/recognizer immediately; do not wait for notch expansion to finish. A fast initial glyph is acknowledgment, while the waveform is the speak-ready confirmation. Keep that confirmation legible during the opening shape animation, without the nonaudio glyph dwell.

This corrects the frontend contract and can reduce the readiness cue's software batching delay. It does not recover speech spoken before actual capture or prove a particular first-paint target. Native startup and visible cue latency need separate timing evidence before claiming a faster press-to-speaking value.

## Verification performed

- `swift test --package-path Packages/MVCIsland --filter IslandReducerTests`: **28 passed, zero failures**. These are deterministic core tests, not microphone or signed desktop tests. Output retained in frontend-core-tests.log.
- Compiled the actual four production MVCIslandCore source files with frontend-state-probe.swift and ran the offline state matrix. No AppKit window, microphone, provider or personal app was opened.
- The probe confirms: preparing+inactive → no live glyph; preparing+microphoneActive → Listening; listening+active → Listening; transcribing/idle+inactive → no live glyph; connecting/preparingSpeech → working/loading glyph. Results retained in frontend-state-probe.json.
- Read the view selection and motion source to connect this state matrix to compact wing content. No rendered screenshot, live shortcut timing or signed-running-binary/source correspondence was established. The diagnostic status exposes an image UUID but no deployed commit; it cannot prove the running app matches this checkout.

## Regression checks for an eventual implementation

Verify preparation is visible with a held microphone/provider fixture; first valid silent PCM selects listening while provider loading continues; Stop/release/repress rejects old readiness and leaves no stale spinner; short clips below 200 ms survive final draining; PCM bytes are delivered once including converter tail. Verify native readiness cue visibility with a separately authorized signed input run, timestamping shortcut recognition, first native input buffer, first converted PCM and first rendered cue. No hardware run was performed here.

## Source anchors

- Sources/ModifierShortcut.swift: pressed/onPress and hold/tap discrimination.
- Sources/AppCoordinator.swift:724: beginRecording and synchronous work before voice.press.
- Sources/Presentation/CompanionIslandModel.swift:19: voice phase projection; microphoneActive forwarding in the snapshot initializer.
- Sources/Voice/STT/Core/StreamingVoiceController.swift:79: separate capture/connect scheduling; :228: activity publication before recognition-phase readiness.
- Sources/Voice/MicrophoneCapture.swift:217: 200 ms batch gate after converted samples have been retained.
- Packages/MVCIsland/Sources/MVCIslandCore/IslandState.swift:213: actual compact activity priority and missing preparing case.
- Packages/MVCIsland/Sources/MVCIslandUI/Notch/CompactWingAnimationState.swift:27: absent content collapses; :47: staged reveal; :69: shape motion.
- Packages/MVCIsland/Sources/MVCIslandUI/Interaction/IslandLiveActivityView.swift:22: immediate listening-glyph branch and nonaudio-only dwell.
