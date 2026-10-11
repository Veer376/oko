# Mac Voice Companion — Project Notes

## Microphone reliability (2026-10-11)

- **Observed:** Permission denials followed by successful recordings; three `microphoneInterrupted` events occurred despite authorization.
- **Unconfirmed causes:** Different signing identities (Xcode development vs ad-hoc test builds) may explain permission prompts. `AVAudioEngineConfigurationChange` currently ends capture without recovery.
- **Follow-up:** Keep signing consistent; distinguish permission failures from audio interruptions; log input-device changes and attempt safe recovery. See `Sources/Voice/MicrophoneCapture.swift` and `~/Library/Application Support/MacVoiceCompanion/Diagnostics/interactions.jsonl`.

## Deferred runtime integration tests

- **Open, after voice lifecycle work:** Verify real macOS microphone permission/reconfiguration and rapid press/release; exercise Gemini/Codex interruption, pill scrolling/focus, display-edge movement, and sleep/wake. Unit tests with fake hardware do not validate these OS-level interactions.
