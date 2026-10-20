# Voice capture and transcription reliability

## Why this changed

The October 11 interaction diagnostics showed seven microphone interruptions, all 41–130 ms after `AVAudioEngine` startup and before the first PCM-frame marker. They also showed 22 Gemini final-transcription timeouts, all approximately five seconds after key release; short holds under two seconds accounted for 16 of those timeouts. The logs could not distinguish an audio-engine configuration notification from a converter failure or prove how much PCM Gemini received. Both are now identifiable via discrete allowlisted trace markers.

## Capture lifecycle

- `MicrophoneCapture` owns a persistent hardware facade and a fresh native engine/serial `AudioSampleWorker` per recording. Release, cancellation and startup failure remove the tap/observer, stop/disconnect/reset native input and dispose the engine before provider finalization. Idle diagnostics report absent native formats without creating an input node.
- Capture uses the hardware/input-scope format, with downstream conversion to 16 kHz mono. Bluetooth input/output snapshots must remain stable for 250 ms within a cancellable 1.5-second readiness deadline; the wait suspends rather than blocking MainActor. These bounds do not guarantee physical profile readiness. Tap setup rechecks hardware, uses the macOS 27 throwing API, and uses an Objective-C exception boundary on older supported systems. The deployment target remains macOS 14.
- Configuration snapshots distinguish hardware and client formats. A running engine continues only when both match the installed tap. A stopped/changed engine before any captured samples permits at most two cancellable recovery attempts, retaining only that held session's engine and replacing its tap/converter. Release still disposes it immediately. An interruption after samples were captured ends the recording and requests a repeat; words during an outage cannot be recovered.
- Session, worker and configuration generations reject stale callbacks. Release/reset/failure/new press cancels recovery. Old-worker finalization clears ownership before suspension and cannot stop a new capture.
- Cancelled scheduled startup is rejected before permission work; pending permission/route startup owns a session so abort can revoke it. Green microphone activity requires real frame events. Release before startup completion or with zero samples cancels neutrally and submits no transcript. Genuine held-session no-frame watchdog, device and tap failures remain errors. Gemini/Groq retain their existing usable-duration/RMS validation; Moonshine delegates brief/quiet PCM to local recognition and treats a successful empty result neutrally.
- Allowlisted typed audio diagnostics capture transient device IDs/transport/rates, input hardware/tap formats, running state, generations, retries, frame counts, stop reason and numeric startup errors. No raw audio, persistent device identifiers or names are logged. See [the investigation and public-flow comparison](MICROPHONE_LIFECYCLE_AUDIT.md).

## Transcription lifecycle

- The Groq preview remains nonterminal during recording. Preview-specific timeout and network warnings no longer claim a terminal error, empty/silent previews show no warning, and the card remains in transcription mode while capture continues. A preview warning is cleared on release before finalization starts.
- Gemini remains the selected provider for every recording duration. There is no automatic short-recording switch or Gemini-to-Groq fallback. Connection/socket failures stop capture with the actual provider error; final failures remain Gemini failures. Groq is still explicitly selectable in the menu.
- Capture session identity and task cancellation gate final results. A second press or reset invalidates old completions. Release while connecting waits for that same connection, flushes queued PCM and the capture tail, then finalizes once. An empty final result cannot be submitted to Codex.
- `transcriptionFirstAudioSent` and `transcriptionBufferedAudioFlushed` distinguish socket writes from queued PCM. Historical fallback trace event names remain readable but are no longer emitted by Gemini.
- Terminal errors now use transcription-appropriate language and per-category help. Microphone permissions are suggested only for authorization failures.

Moonshine adds local live transcription through the same capture owner and a shared live controller. It does not change cloud silence handling or Gemini finalization. See [native STT ownership, setup, cancellation and measured memory limitations](LOCAL_STT.md).

## Validation and limitations

Run `./scripts/test-integration.sh all`. Deterministic tests cover converter reconfiguration, startup-only recovery, rapid repress/stale callbacks, recording-gap rejection, nonterminal preview timeouts, terminal final errors, short-recording Gemini finalization, short/long final failures, release during connection, socket interruption, and cancellation of late responses.

On 2026-10-12 the final capture correction passed 65 focused tests, 31 automated integration tests and an unsigned Release build. Both tap callback paths were exercised off MainActor, and the actual legacy Objective-C exception boundary was tested without microphone access. The Debug app was rebuilt with the existing Apple Development identity; strict signature verification and designated-requirement comparison matched the backup, then it was launched at its existing path under the user's prior rebuild/relaunch approval. These checks did not record from physical hardware. See [the implementation decision and acceptance groups](MICROPHONE_REFERENCE_COMPARISON.md).

**Hardware validation remains required:** On a consistently signed app with microphone authorization, switch input devices while holding the shortcut (including before first PCM, after several seconds of capture, and during a second session); release during both recovery delays; repeat with Bluetooth and output-device switches while ElevenLabs is speaking. Check that stale capture never resumes, recording gaps are reported, idle capture releases input, Bluetooth playback quality returns, and the new diagnostics identify the actual cause. Do not conflate a simulated macOS notification with physically reconfigured hardware.

**User feedback, 2026-10-12:** the updated signed app is working and no problems have been observed so far. The individual routes/cases exercised were not specified; this records the user's successful check without treating the entire hardware checklist as complete.

The tests cannot establish that every macOS device switch is recoverable, that a microphone always exists during recovery, or that the Gemini API will transcribe silence. The five-second Gemini finish timeout remains bounded; its root cause has not been established. The existing signal/clip energy checks are not speech detection, and there is no local gate preventing non-speech PCM upload. See the two pending voice tasks in [notes.md](../notes.md). Provider calls incur quota when tested live.
