# Voice capture and transcription reliability

## Historical context (October 2026)

The October 11 interaction diagnostics showed seven microphone interruptions, all 41–130 ms after `AVAudioEngine` startup and before the first PCM-frame marker. They also showed 22 Gemini final-transcription timeouts, all approximately five seconds after key release; short holds under two seconds accounted for 16 of those timeouts. The logs could not distinguish an audio-engine configuration notification from a converter failure or prove how much PCM Gemini received. Both are now identifiable via discrete allowlisted trace markers.

## Capture lifecycle

- `MicrophoneCapture` owns a persistent hardware facade and a fresh native engine/serial `AudioSampleWorker` per recording. Release, cancellation and startup failure remove the tap/observer, stop/disconnect/reset native input and dispose the engine before provider finalization. Idle diagnostics report absent native formats without creating an input node.
- Capture uses the hardware/input-scope format, with downstream conversion to 16 kHz mono. Bluetooth input/output snapshots must remain stable for 250 ms within a cancellable 1.5-second readiness deadline; the wait suspends rather than blocking MainActor. These bounds do not guarantee physical profile readiness. Tap setup rechecks hardware, uses the macOS 27 throwing API, and uses an Objective-C exception boundary on older supported systems. Oko targets macOS 15.
- Configuration snapshots distinguish hardware and client formats. A running engine continues only when both match the installed tap. A stopped/changed engine before any captured samples permits at most two cancellable recovery attempts, retaining only that held session's engine and replacing its tap/converter. Release still disposes it immediately. An interruption after samples were captured ends the recording and requests a repeat; words during an outage cannot be recovered.
- Session, worker and configuration generations reject stale callbacks. Release/reset/failure/new press cancels recovery. Old-worker finalization clears ownership before suspension and cannot stop a new capture.
- Cancelled scheduled startup is rejected before permission work; pending permission/route startup owns a session so abort can revoke it. Green microphone activity requires real frame events. Release before startup completion or with zero samples cancels neutrally and submits no transcript. Genuine held-session no-frame watchdog, device and tap failures remain errors.
- Allowlisted typed audio diagnostics capture transient device IDs/transport/rates, input hardware/tap formats, running state, generations, retries, frame counts, stop reason and numeric startup errors. No raw audio, persistent device identifiers or names are logged. See [the investigation and public-flow comparison](../history/voice/MICROPHONE_LIFECYCLE_AUDIT.md).

## Transcription lifecycle

Parakeet is the sole recognition engine. The release path halts input, drains converted PCM including the resampler tail, waits for the recording's worker, and finalizes once. Stale or empty results do not reach Codex. See [local STT](LOCAL_STT.md) for model and worker ownership.

## Validation and limitations

`scripts/test-integration.sh automated` covers converter reconfiguration, capture recovery and release, stale callbacks, full PCM delivery, worker errors and cancellation. `local-stt` uses a WAV fixture with the bundled worker.

On 2026-10-12 the final capture correction passed 65 focused tests, 31 automated integration tests and an unsigned Release build. Both tap callback paths were exercised off MainActor, and the actual legacy Objective-C exception boundary was tested without microphone access. The Debug app was rebuilt with the existing Apple Development identity; strict signature verification and designated-requirement comparison matched the backup, then it was launched at its existing path under the user's prior rebuild/relaunch approval. These checks did not record from physical hardware. See [the implementation decision and acceptance groups](../history/voice/MICROPHONE_REFERENCE_COMPARISON.md).

**Hardware validation remains required:** On a consistently signed app with microphone authorization, switch input devices while holding the shortcut (including before first PCM, after several seconds of capture, and during a second session); release during both recovery delays; repeat with Bluetooth and output-device switches while Phonon is speaking. Check that stale capture never resumes, recording gaps are reported, idle capture releases input, Bluetooth playback quality returns, and the new diagnostics identify the actual cause. Do not conflate a simulated macOS notification with physically reconfigured hardware.

**User feedback, 2026-10-12:** the updated signed app is working and no problems have been observed so far. The individual routes/cases exercised were not specified; this records the user's successful check without treating the entire hardware checklist as complete.

The tests cannot establish that every physical device switch is recoverable or that an input route remains available during recovery. Energy checks do not identify speech.
