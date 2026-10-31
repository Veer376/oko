# Speech synthesis provider status — 31 October 2026

The source tree currently retains **ElevenLabs** as its only TTS provider. Chatterbox Turbo, Chatterbox Nano and Kokoro Python/MLX adapters, local subprocess runtime, bundled workers, provisioning scripts, and obsolete model-specific tests have been removed. No local TTS model is selectable in this source revision.

**Phonon 31M is not integrated yet.** Its native Swift/Core ML implementation and voice choices (including Default and Zoey) are pending source review and explicit authorization. Do not treat downloaded benchmark assets as a deployed provider.

The shared speech coordinator, text formatter, segmentation policies, PCM playback, audio ducking, cancellation/diagnostics and ElevenLabs provider remain available. Microphone capture and STT (Parakeet Ultra, Qwen3-ASR, Gemini and Groq) are separate and unchanged by this cleanup.

Previously stored `speechProvider` preferences naming a retired local model now resolve to `elevenLabs` when this source revision runs; no new key or credential is created. Spoken responses require the existing ElevenLabs credentials. Voice input and text replies do not depend on TTS availability.

The installed `/Applications/Companion.app` is **not automatically rebuilt or redeployed** by deleting source and benchmarks. Build and deploy require a separate step. Historical benchmarks and older diagnosis documents are retrospective evidence, not current provider documentation.

Validation: `scripts/test-integration.sh automated` for local tests; optional `live-elevenlabs` is billed and should only run on explicit request.
