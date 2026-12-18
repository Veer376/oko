# Local transcription: Parakeet Ultra

Oko has one recognition path: Parakeet Ultra via a bundled Swift/Core ML worker. [Local voice packaging](LOCAL_VOICE_PACKAGING.md) describes installation and the model manifest. No speech audio is sent to a remote transcription service.

- `StreamingVoiceController` and `VoiceCaptureLifecycle` own capture and session state. Capture stops on release before awaiting final recognition. Clips shorter than 4,800 frames (300 ms at 16 kHz) end quietly.
- `ParakeetTranscriber` validates and buffers all incoming 16 kHz PCM while held without running intermediate chunked preview passes, then transcribes the complete recording once on release.
- Hands-free listening ([live mode](LIVE_MODE.md)) also asks the channel for the text of all audio so far at each pause (`transcriptSoFar()`); `finish()` reuses that text when no audio has arrived since.
- `ParakeetWorkerRuntime` owns the child process and one recording lease at a time. It passes a uniquely named, short-lived WAV for the complete clip and removes it when the request ends. The worker has no microphone access. A successful session can reuse the warm worker for 30 seconds. Stop invalidates its lease, and an older reply or cleanup cannot affect a later recording.
- Missing, failed and timed-out local models report transcription errors. An empty result is neutral and does not start a turn.

The `local-stt` test mode uses a known WAV without a microphone. It covers one-shot final transcription (no pre-release snapshots), warm reuse and retirement, cancellation and speech after a long recording. See [integration testing](../INTEGRATION_TESTING.md) for the signed microphone and shortcut acceptance.
