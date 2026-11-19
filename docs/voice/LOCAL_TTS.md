# Local speech synthesis: Phonon 31M

Oko uses Phonon 31M English with one voice selected by the build. Voice-origin responses narrate automatically; typed responses are silent until Speak is chosen. [Local voice packaging](LOCAL_VOICE_PACKAGING.md) describes the bundled worker and first setup.

`SpeechCoordinator` owns response formatting, sentence segmentation and the speech turn. [PhononSpeechProvider](../../Sources/Voice/Speech/PhononSpeechProvider.swift) loads the local model in its child process on preparation or first use. Each JSON line sends a request ID and text. The worker streams 24 kHz mono PCM16 and returns the matching terminal event. Cancellation, reset and completed playback retire the worker. A startup or synthesis failure leaves the text answer available.

Playback uses Phonon's existing **1.70× (+4.61 dB)** gain. The PCM player shares one limiter across streaming packets, drains the limiter on normal completion, and stops queued output on interruption. No gain or voice preference is persisted.

Use `scripts/test-integration.sh local-phonon` with prepared model packs to test the bundled worker and coordinator without output to speakers. Offline fixture tests cover PCM frame validation, cancellation, formatting and limiter behavior. Signed-app playback and device-route acceptance are separate.
