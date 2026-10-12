# Mac Voice Companion — Project Notes

## Development credentials

- **First place to check for API keys:** `~/.config/projects/.env`, including the ElevenLabs key. Reuse existing development credentials before requesting new ones; never print, log, or commit secret values.

## Microphone reliability (2026-10-11)

- **Observed:** Permission denials followed by successful recordings; three `microphoneInterrupted` events occurred despite authorization.
- **Unconfirmed causes:** Different signing identities (Xcode development vs ad-hoc test builds) may explain permission prompts. `AVAudioEngineConfigurationChange` currently ends capture without recovery.
- **Follow-up:** Keep signing consistent; distinguish permission failures from audio interruptions; log input-device changes and attempt safe recovery. See `Sources/Voice/MicrophoneCapture.swift` and `~/Library/Application Support/MacVoiceCompanion/Diagnostics/interactions.jsonl`.

## Integration testing (2026-10-11)

- **Implemented:** Automated Gemini/Groq → Codex lifecycle tests, native panel tests, and simulated macOS session-event tests. Run via `scripts/test-integration.sh`.
- **Verified:** 112 tests executed, 0 failures, 2 intentional skips; Release build passed.
- **Still unverified:** Real microphone device changes, physical sleep/wake, cross-display pointer behavior, and consistently signed-app permission handling. See `docs/INTEGRATION_TESTING.md`.
