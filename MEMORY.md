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

## Conversation ownership (2026-10-14)

- `AppCoordinator` owns hidden/compact/expanded presentation and the eight-second idle deadline. Native compact pointer policy protects approach/hover/selection/previews and requests dismissal through that owner. `CodexAgentCoordinator` owns accepted submissions, immutable voice/composer origins, queue and timeline; views do not own runtime work.
- Opening composition captures nothing. Voice captures its original external window before presentation; an already expanded composer contributes its bound draft and explicit context separately. Scene/attachment leases transfer once, including recovery after import failure.
- Narration follows submission origin: automatic streaming for current voice invocations, manual playback for typed requests. Presentation changes do not change this policy; new holds supersede narration.
- New chats use Scratch, older chats retain folders, and message editing is absent. Total turn timing prefers server duration with a monotonic dispatch-to-terminal fallback, excluding queue and preparation. Automated evidence and separate signed acceptance are maintained in `docs/SIDE_PANEL.md`; fixture passes do not establish the reported slash freeze's cause.
