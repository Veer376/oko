# Voice capture and transcription reliability

## Why this changed

The October 11 interaction diagnostics showed seven microphone interruptions, all 41–130 ms after `AVAudioEngine` startup and before the first PCM-frame marker. They also showed 22 Gemini final-transcription timeouts, all approximately five seconds after key release; short holds under two seconds accounted for 16 of those timeouts. The logs could not distinguish an audio-engine configuration notification from a converter failure or prove how much PCM Gemini received. Both are now identifiable via discrete allowlisted trace markers.

## Capture lifecycle

- `MicrophoneCapture` owns the native audio engine and its single `AudioSampleWorker` throughout one press-to-talk session. A configuration change or sample-converter failure triggers **at most two** asynchronous reconnection attempts while the **same shortcut session is still held**; the second retry has a longer settle delay.
- The old input tap and engine are stopped outside the OS notification callback. A fresh engine, hardware input format, and converter are created. The worker serializes conversion changes and retains the existing 16 kHz mono PCM; when possible it flushes the old converter's tail first.
- Worker and engine generations reject callbacks from replaced instances. Releasing, resetting, failing or starting another session cancels the recovery and prevents an old engine from restarting. Recovery rearms the first-frame watchdog; success is logged after real frames return, not merely after `start()` succeeds.
- `microphoneEngineReconfigured` vs `microphoneConverterFailed` distinguish where interruptions originate. `microphoneRecoveryStarted`, `microphoneRecoverySucceeded`, and `microphoneRecoveryExhausted` allow diagnosis without recording audio or exposing provider content.

## Transcription lifecycle

- The Groq preview remains nonterminal during recording. Preview-specific timeout and network warnings no longer claim a terminal error, empty/silent previews show no warning, and the card remains in transcription mode while capture continues. A preview warning is cleared on release before finalization starts.
- A Gemini live connection that fails while the shortcut remains held can defer to the retained WAV recording when Groq is configured, instead of stopping the microphone. Unsent live audio is discarded and the old socket is cancelled; the fallback never starts until the user releases.
- For usable recordings **shorter than two seconds**, configured Groq Whisper is tried first on release; if it fails, the existing Gemini finalization proceeds. For longer recordings Gemini remains primary; a recoverable Gemini finalization failure (timeout, empty, network, service unavailable, invalid response) gets **one** Groq final fallback attempt. An already attempted fallback is never retried for the same recording. An explicit no-recognizable-speech result takes precedence over a subsequent generic Gemini timeout. Unsupported input or unauthorized configurations do not trigger indefinite retry loops.
- Capture session identity and task cancellation gate all final/fallback results. A second key press or reset invalidates the old completion and prevents stale Codex submissions. Groq's existing request-budget actor still applies.
- `transcriptionFirstAudioSent` and `transcriptionBufferedAudioFlushed` distinguish socket writes from mere queued PCM. The fallback trace markers show whether a live failure was recovered.
- Terminal errors now use transcription-appropriate language and per-category help. Microphone permissions are suggested only for authorization failures.

## Validation and limitations

Run `./scripts/test-integration.sh all`. Deterministic tests cover converter reconfiguration/preserved PCM, recovery lifecycle, nonterminal preview timeouts, terminal final errors, short-utterance fallback, fallback failure, socket interruption, and cancellation of late responses.

**Hardware validation remains required:** On a consistently signed app with microphone authorization, switch input devices while holding the shortcut (including before first PCM, after several seconds of capture, and during a second session); release during both recovery delays; repeat with Bluetooth and output-device switches while ElevenLabs is speaking. Check that stale capture never resumes, old PCM is not duplicated, and the new diagnostics identify the actual cause. Do not conflate a simulated macOS notification with physically reconfigured hardware.

The tests cannot establish that every macOS device switch is recoverable, that a microphone always exists during recovery, or that the Gemini API will transcribe silence. The five-second Gemini finish timeout remains the bounded primary path; fallback improves coverage without proving a particular server-side root cause. Provider calls incur quota when tested live.
