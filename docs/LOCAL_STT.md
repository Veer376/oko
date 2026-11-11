# Local STT: Parakeet Ultra and Qwen3-ASR

## Providers and behavior

Companion supports Parakeet Ultra (Core ML), Qwen3-ASR 0.6B and 1.7B (MLX), Gemini Live, and Groq Whisper. Moonshine has been retired. Gemini Live continues to stream audio to Gemini; neither local mode uploads audio to an STT service.

Parakeet requires at least 4,800 captured frames (300 ms at 16 kHz). Companion discards shorter Parakeet clips before final inference and records `transcriptionTooShort` with the final frame count. Qwen does not inherit this minimum. Discarding a short clip ends the capture quietly.

Local live and batch transcription accept recordings past two minutes. The local channels validate PCM alignment; the controller bounds queued audio separately. The inference watchdog limits how long an inference request can run, not how long the microphone records.

Settings > Voice > Live transcription is available only for a local provider and defaults OFF. The choice is stored under localLiveTranscription in app preferences.

- OFF: record PCM and transcribe the entire utterance after the user releases the shortcut. The local model runs in a dedicated process that exits immediately afterward. No idle model memory is deliberately retained.
- ON: load the selected local model at the start of recording. While recording, attempt an updated provisional transcript on every additional two seconds of captured audio, with a maximum of one provisional inference in flight. These are cumulative-prefix inferences: newer previews can correct earlier words. Only the full recording's final transcript is submitted to the agent. Keep that provider's worker resident for 30 seconds after its last completed inference, reset the timer on reuse, then terminate it.

The previews are pseudo-streaming, not stateful incremental acoustic decoding; initial load and per-snapshot inference introduce some delay. Qwen 1.7B can lag behind speech, especially on 16 GB Macs. The native Parakeet worker uses Swift/Core ML, not Python. Qwen uses a Python/MLX worker. In both cases a single subprocess owns the loaded model, with a shared newline-delimited JSON request/reply protocol. The app's LocalASRWarmRuntime owns the child process, readiness handshake, request IDs, idle lease, generation checks, and timeouts; LocalASRLiveChannel owns audio accumulation, previews, and finalization.

Microphone capture, hotkeys, transcript display, stale-session protection, stop/reset and agent submission continue to use the existing StreamingVoiceController. Cancelling a live recording invalidates its channel, stops its worker, and suppresses stale results. Switching providers or turning live transcription off also retires an idle worker. Model preparation has a 30-second watchdog and each inference has a 120-second watchdog. WAV snapshots have unique temporary names and are deleted when requests complete or fail. There is no permanent microphone tap or background audio monitoring.

Qwen vocabulary is a comma- or newline-separated list shared by the two sizes and retained in local UserDefaults. It is limited to 40 distinct terms, each no longer than 80 characters. The examples in settings are generic placeholders and do not preload any terms.

## Installation and development

From the project root, run scripts/voice/setup-local-asr.sh. The installer provisions the two Qwen BF16 models and their Python environment, the pinned FluidAudio batch CLI, and builds the separate native CompanionParakeetWorker executable. Initial model downloads require internet, but local transcription itself does not. This is currently a development installation, not an end-user bundled model installer.

Worker source lives in [Workers/FluidAudio](../Workers/FluidAudio/Package.swift) for Parakeet and [Workers/Qwen](../Workers/Qwen/qwen_transcribe.py) for Qwen.

Tests/LocalASRProviderTests.swift uses a synthesized 16-kHz PCM WAV fixture to exercise both local modes and all three providers, the real Swift-to-worker boundary, vocabulary, provisional transcription, warm reuse of one process, cancellation, and idle retirement with an accelerated test timeout. Run the LocalASRProviderTests XCTest suite after installing the models. Synthetic acceptance does not replace real speech, microphone permission, extended session, memory, or multilingual testing.
