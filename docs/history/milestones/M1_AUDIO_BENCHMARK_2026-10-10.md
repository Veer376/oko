# M1 audio input benchmark — 2026-10-10

> **Historical provider comparison.** M1 now implements Groq short-clip incremental previews and final full-utterance transcription, superseding the no-live-preview recommendation at the end. See [M1 implementation](M1_IMPLEMENTATION.md). The original measured values remain unchanged.

**Purpose:** Compare completed-audio input to a Codex agent, Groq Whisper batch transcription, and Gemini audio transcription before building M1.

**Status:** Test-only. No microphone recording, M1 code, permissions, credential modifications, app launch or configuration changes. Synthetic voice is an intentionally non-sensitive test fixture.

## Common audio fixture

- Synthesized on this Mac with the built-in Samantha voice at 165 wpm.
- Spoken text: **“The blue hummingbird carries seven silver keys to Jaipur.”**
- Exactly the same WAV was supplied to all audio routes: 16,000 Hz, mono, PCM 16-bit, 3.25125 seconds, 104,118 bytes.
- Capture time is excluded; each reported timing starts with the provider request. Text-only Codex control repeats the known sentence, so it benchmarks agent text latency, *not* recognition accuracy.
- A transcription instruction (output only spoken words) was sent to multimodal models. Groq Whisper is a dedicated ASR endpoint using model `whisper-large-v3-turbo` with `language=en`.
- Measurements made from this Mac/network, with warmed repeated requests and Python `time.perf_counter()`. Very small sample size: not a production SLA.

## Measured results

| Route | Per-run observed wall latency | Audio actually recognized? | Output / observation |
|---|---:|---|---|
| **Groq Whisper V3 Turbo**, HTTP via `curl` | **265, 255, 247, 249 ms** | **Yes, 4/4** | Correct full sentence, including “Jaipur” (one leading space in JSON result) |
| **Gemini 2.5 Flash** `generateContent` with inline WAV, thinking budget 0 | **3,298, 3,196, 2,732 ms** | **Partially, 3/3** | “The blue hummingbird carries seven silver keys to Jyp.” Every time |
| **Codex App Server GPT-6 Luna**, `localAudio`, read-only tools | **18,520 ms** (first) | **No** | Agent attempted a local transcription tool and reported approval unavailable |
| **Codex App Server GPT-6 Luna**, strict no-tool direct-audio prompt | **3,273 ms** | **No** | `AUDIO_UNAVAILABLE`; first model text after 3,133 ms |
| **Codex App Server GPT-6 Astra**, strict no-tool direct-audio prompt | **6,619 ms** | **No** | `AUDIO_UNAVAILABLE`; first model text after 6,510 ms |
| **Codex GPT-6 Luna**, TEXT-ONLY control | **3,184 ms** | No audio supplied | Correct target sentence; first model text after 3,070 ms |

The Codex timings above exclude spawning/initializing the process and creating an ephemeral thread. Approximate cold start + thread setup was 2,865 ms on the first audio test, with subsequent launches often 237–608 ms. The `localAudio` payload was accepted at the JSON-RPC layer, but **two tested Codex model configurations were unable to perceive its speech**. This does not imply no other future Codex model could handle audio.

## Initial Groq 403 investigation

Python's `urllib.request` attempts returned HTTP 403 with Cloudflare error 1010 in ~54–84 ms, independently of which configured key was used. A plain `curl` GET reached the Groq endpoint normally (401 without authentication), and authenticated `curl` multipart WAV POSTs then produced 200 responses and correct transcripts. Thus 403 was a **client/network-fingerprint issue**, not evidence of an invalid Groq key or slow ASR. Production Swift `URLSession` must be validated separately; do not assume a Python or curl client matches native macOS TLS/network behavior.

## Direct Codex audio conclusion

The installed `codex-cli 0.157.0` generated v2 `turn/start` schemas including `localAudio` and `audio` user-input variants. That proves transport/schema acceptance only. Codex's current app-server flow maps file-backed audio to a data URL for model submission; **the actual selected model still requires compatible input modality**. The tests above show no working native transcription on GPT-6 Luna or GPT-6 Astra with the currently authenticated account/setup.

## End-to-end implications

- For the tested short utterance, **Groq batch transcription is faster and more accurate** than Gemini 2.5 Flash ASR. Median request timings: Groq ~252 ms, Gemini ~3,196 ms.
- Groq → Codex adds a separate agent text turn, estimated from these independent tests as **~0.25 s + ~3.18 s = ~3.43 s** on a warm process (excluding recording, file serialization, UI and additional network variability). This is an estimate, *not* an observed combined end-to-end run.
- Gemini → Codex would be about **~3.20 + ~3.18 = ~6.38 s** by the same rough additive method; useful fallback but not preferred for this narrow task.
- Neither Gemini nor Groq comparison tested live WebSocket STT. Groq Whisper endpoint is finalized-file transcription, not progressive streaming.
- No confidence can be placed in accuracy of Hindi/Hinglish, difficult names, noise, first syllables, audio devices, or 10–30 second requests from this single, clean synthetic example. Those need separate testing before shipping.
- Direct audio may be supported by other multimodal models or upstream APIs. Do not infer current Codex audio capability merely from its `UserInput` schema.

## Recommendation for next implementation (when authorized)

**Use Groq Whisper Turbo full-utterance STT as the measured M1 default, behind a pluggable `TranscriptionProvider`**, then hand finalized text to Codex via the existing working text interface. Keep Gemini as a secondary adapter option only if needed and revisit actual streaming STT later if end-to-end tests find after-release latency unacceptable. Do **not** add live dictation, parallel provider fan-out or speculative Codex-native audio to first M1 build.

**Next tests before a product claim:** actual native microphone + signed app permission flow, 2s/10s/30s speech clips, network offline/429/500, silent/zero-filled audio, rapid PTT overlaps, startup sample loss, Swift `URLSession` against Groq, and first-response latency through a warm persistent Codex App Server session. See [M1 voice failure research](M1_VOICE_RESEARCH.md).

## Primary sources

- Groq transcription interface/models: https://console.groq.com/docs/speech-to-text
- Groq error and rate limits: https://console.groq.com/docs/rate-limits
- Gemini audio understanding: https://ai.google.dev/gemini-api/docs/audio
- Codex App Server audio input schema: https://github.com/openai/codex/tree/main/codex-rs/app-server-protocol
