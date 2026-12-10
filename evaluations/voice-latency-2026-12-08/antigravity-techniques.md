## Ranked Summary (Best Expected Time Saved for Oko per Unit of Risk)

Current Oko baseline re-checked against repo (post-20 Nov [REQUEST_PLAN.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/REQUEST_PLAN.md) & 28 Nov [LOCAL_STT.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/voice/LOCAL_STT.md), `gpt-6-luna` `low` over persistent SIWC WebSocket from India; [comparison/REPORT.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/benchmark/results/2026-11-20-harness-updated/comparison/REPORT.md) [Oko-measured]): **~1.9–2.1 s** release→first audio on no-tool screen turns (~1.60–1.72 s to first word + ~250–423 ms sentence wait + 82 ms Phonon) and **~7.9–8.2 s** median on tool turns (18 Nov pre-refactor baseline was 9.1 s). Because India RTT (~250 ms) + OpenAI `pre_inference_ms` (~280 ms) create a **~530 ms fixed server floor** on SIWC ([REPORT.md](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/harness-latency-2026-11-18/REPORT.md)), breaking `<1.0 s` requires shifting work into the **2.1 s median PTT hold**, cutting local buffering, adding a local Apple Silicon first responder, or moving off the US-bound OpenAI SIWC route.

| Rank | Option / Technique | Stage(s) Cut | Expected Stop Speaking → First Audio | SIWC? |
|---:|---|---|---|---|
| 1 | **Key-down `generate: false` warm-up + `previous_response_id` continuation** | Upload, history re-send, image prefill, multi-call tool loops | **~1.1–1.4 s** (no-tool) / **~5.5–6.5 s** (tools) *(my estimate)* | Yes (WS) |
| 2 | **First-utterance headline/clause TTS chunking (`Phonon`) + canvas `say()` de-stall** | Phrase buffer (423→~140 ms) + 3.3–5.0 s canvas stalls | **~1.4–1.8 s** solo; **~0.85–1.15 s** w/ #1 *(my estimate)* | Yes |
| 3 | **Prompt/image shrink (`1280 q60` / AX-first) + inline canvas skill** | Encode/upload, prefill, 11–13 s `canvas/SKILL.md` reads | **~1.5–1.9 s** no-tool; avoids 11–13 s skill spikes *(my estimate)* | Yes |
| 4 | **Streaming on-device ASR during hold (`Parakeet EOU 120M` / Apple `SpeechTranscriber`)** | Key-release→transcript (92–135→25–40 ms) + unlocks #8 | **~1.8–2.0 s** solo; enables **<0.9 s** w/ #8 *(my estimate)* | Yes |
| 5 | **Google `Gemini 4 Live` (`MINIMAL` / async thinking) via India edge POP** | India RTT (250→~40 ms), pre-inference, STT, TTS, tool waits | **~0.55–0.95 s** (`MINIMAL` or async updates) *(my estimate)* | No (API key) |
| 6 | **Dual-model local Apple Silicon first responder (`MLX` / `FastVLM` / `ConvFill`)** | Entire network + server + cloud TTFT floor for opener/local QA | **~0.35–0.65 s** (local reply / grounded handoff) *(my estimate)* | Hybrid (Yes for Reasoner) |
| 7 | **Fast paid cloud cascade (`Gemini 3.8 Flash`/`Lite`, OpenAI `ultrafast`, Groq/Cerebras)** | Cloud TTFT / decode; India RTT if Mumbai/Singapore POP | **~0.75–1.15 s** (Gemini/Groq); **~0.95–1.35 s** (`ultrafast`) *(my estimate)* | No (API key) |
| 8 | **Mid-hold speculative execution + `Heartbeat Thinking` (`LTS-VoiceAgent`)** | Overlaps cloud TTFT & read-only tools with 2.1 s hold | **~0.25–0.85 s** on long >1.8 s hits; **~4.5–5.5 s** tools *(my estimate)* | Yes (WS lanes) |
| 9 | **OpenAI Realtime API manual PTT (`gpt-realtime-2.1` / `-mini`)** | STT, JSON request build, sentence wait, Phonon TTS | **~0.65–1.15 s** from India *(my estimate)* | No (API key) |
| 10 | **Desktop context prefetch & semantic cache (`VoiceAgentRAG` style)** | Shell/AX/OCR inspection round-trips | **~1.5–1.9 s** on tool-avoided cache hits *(my estimate)* | Yes |
| 11 | **Earcon / visual pulse + truthful tool-progress cues (Fillers/Backchannels)** | Perceived wait only (not substantive response) | **~50–150 ms** cue; **~1.9–8.2 s** real answer *(Oko/studies)* | Yes |
| 12 | **Open-weight full-duplex audio models (`Moshi`, `PersonaPlex`, `LFM3-Audio-2B`)** | STT + LLM + TTS text cascade | **~0.20–0.45 s** pure chat; **fails** screen/CUA/canvas | No |
| 13 | **Standalone End-of-Turn predictors (`LiveKit v1.1`, `Smart Turn v3.2`, `Flux`)** | VAD silence wait (already 0 ms in PTT) | **0 ms** saved in PTT *(only indirect if repurposed for #8)* | N/A |

**Stacking takeaway:** Combining **#1 + #2 + #3 + #4** stays 100% free on **Sign in with ChatGPT** and reaches **~0.80–1.05 s** on no-tool turns; adding **#6** (local Apple Silicon first responder) or switching to **#5** (`Gemini 4 Live`) reaches **<0.95 s** even when tools or multi-step reasoning are required.

---

## 1. Key-Down `generate: false` Warm-Up + `previous_response_id` Continuation on Persistent WebSocket

- **What it is:** Already designed (and deferred) in Oko’s [SPEED.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/SPEED.md). While the user holds the talk key (`2.1 s` median, range `0.66–16 s`), Oko captures the screenshot (`~240 ms` after press) and immediately sends `response.create` with `generate: false` carrying `developer` instructions, conversation history, and the new screenshot over the already-open persistent Responses WebSocket (`ModelSocket`). On key release, Oko sends only the new user transcript (and later tool outputs) referencing `previous_response_id` on the connection-local in-memory cache (`store: false`). If `generate: false` proves unsupported on SIWC, fallback `prompt_cache_options.prewarm: true` (for GPT-5.6+) pre-populates KV cache without generating output.
- **Stage cut:** Post-release request build (`40–150 ms`), JPEG upload (`~150–300 ms`), prompt/image prefill (`~300–500 ms` on turn 1), and full-context re-transmission/re-prefill on every turn and tool-loop hop.
- **Expected stop-speaking → first audio:** **~1.1–1.4 s** (no-tool screen turn) and **~5.5–6.5 s** (3-call tool turn) *(my estimate: `~100 ms` STT + `~530 ms` fixed India RTT & pre-inference + `~200–400 ms` text-only decode + `~200–350 ms` TTS/phrase)*. Cuts ~450–700 ms on single turns and ~1–2 s across tool loops.
- **Evidence:**
  - OpenAI WebSocket Mode docs (`https://developers.openai.com/api/docs/guides/websocket-mode`, checked 8 Dec 2026; **vendor-claimed**): up to **~40% faster end-to-end execution** on 20+ tool-call chains; explicitly documents `generate: false` state prep + `previous_response_id` with `store: false`.
  - OpenAI Prompt Caching docs (`https://developers.openai.com/api/docs/guides/prompt-caching`, checked 8 Dec 2026; **vendor-claimed**): `prompt_cache_options.prewarm: true` prepares KV prefix state on GPT-5.6+ before user query arrives.
  - Oko benchmarks ([comparison/REPORT.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/benchmark/results/2026-11-20-harness-updated/comparison/REPORT.md), 20 Nov 2026; **Oko-measured**): `1.47 s` median call time on open socket vs `0.53 s` to `response.created`, and `~0.2–0.56 s/MB` upload penalty (`~315 KB` per 1280px q80 screenshot).
- **Cost:** **No API-dollar cost** on SIWC; consumes marginal extra ChatGPT weekly allowance only when a user presses and cancels PTT before speaking (or on unused `prewarm` cache-write rate: `1.25×` standard input on API billing, `$0.125/1M` on `gpt-6-luna`). **Zero hallucination or wrong-start risk** because no model output is generated or spoken speculatively.
- **Vision & tool support:** Full support for Oko’s screenshots, `exec_command`, `web_search`, `cua_repl_js`, `view_image`, and `oko` canvas; cleanly eliminates re-sending prior context during tool loops.
- **Terms-of-service status:** Compliant under OpenAI Sign in with ChatGPT Terms (`https://openai.com/policies/sign-in-with-chatgpt-terms/`, effective 4 Nov 2026) and SIWC docs (`https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations`, checked 8 Dec 2026), which explicitly state WebSocket continuation can reference responses from the same authenticated connection.
- **Works on Sign in with ChatGPT route?** **Yes for `previous_response_id` over WebSocket** (explicitly documented in `preview-limitations.md`); **`generate: false` and `prompt_cache_options.prewarm` require a 5-minute socket probe** because SIWC rejects unsupported fields by closing the socket (as seen with `service_tier: "fast"`).
- **Integration effort in Swift:** **Low (2–4 days).** `ModelSocket.swift` and `OkoAgentRuntime.swift` already separate socket prep at key-down and track full `HarnessHistory` locally; changes are isolated to [ModelSocket.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelSocket.swift) and [OkoAgentRuntime.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/OkoAgentRuntime.swift), with clean full-history fallback on `previous_response_not_found`.
- **Risks & failure modes:** (1) SIWC gateway may reject `generate: false` or `prewarm`; (2) User turn changes window target mid-hold (Oko pins scene at PTT-down per [SCENE_CAPTURE.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/context/SCENE_CAPTURE.md), so stable); (3) Short `<1 s` holds will still be waiting on the `generate: false` RTT when key releases, requiring `ModelSocket` to await the in-flight warm-up rather than falling back to HTTP (`busy`), as noted in [SPEED.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/SPEED.md).

---

## 2. First-Utterance Headline/Clause TTS Chunking (`Phonon 31M`) + Canvas `say()` De-Stalling

- **What it is:** Two targeted fixes in Oko’s Swift narration layer:
  1. In [PhononSpeechProvider.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/PhononSpeechProvider.swift#L66) and [BoundedSpeechPhrasePlanner.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/BoundedSpeechPhrasePlanner.swift#L48-L60), Oko forces `sentencesOnly: true` for Phonon 31M, buffering until `.!?` + whitespace. Worse, [prompts.md](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/prompts.md#L34) instructs the model to start with a `1–5 word` headline followed by a blank line—if the model omits a period on line 1, `BoundedSpeechPhrasePlanner` stalls across the newline! Allowing **first-phrase-only** flush on `\n` (after ≥12 scalars) or clause boundary (`,;:` after ≥30–40 scalars, staying ≤50 tokens per `phonon-31m-en` host contract), then switching back to `.sentences` for subsequent phrases, mimics Unmute/DSM and Cartesia/ElevenLabs sub-sentence chunking without choppy prosody throughout the turn.
  2. Resolve [open_issues.md](file:///Users/aryaveer/Projects/mac-voice-companion/open_issues.md#L9): `say()`-before-`add()` + splitting opening scenes into 3 sequential 300-char `add()` chunks causes **3.3–5.0 s dead-air voice stalls** on canvas answers. Overlapping or decoupling `add()` DOM updates from Phonon’s audio queue removes multi-second mid-answer freezes.
- **Stage cut:** Wait for first speakable phrase (`423 ms` measured 18 Nov → `~100–180 ms`) and `3.3–5.0 s` inter-beat canvas stalls.
- **Expected stop-speaking → first audio:** **~1.4–1.8 s** solo (cuts ~250–320 ms on every turn; **~0.85–1.15 s** when stacked with #1) *(my estimate)*.
- **Evidence:**
  - `FluidInference/pocket-tts-coreml` (`phonon/phonon-31m-en`, released 20 Oct 2026; `https://huggingface.co/FluidInference/pocket-tts-coreml/raw/main/phonon/phonon-31m-en/README.md`; **vendor/author-measured**): on M5 Pro, `generate` on ANE + fp32 Mimi on CPU runs at **3.25 ms per 80 ms frame (24.6× real time)**; requires chunking at `≤ 50 tokens` with a 25 ms raised-cosine fade-in at each chunk start (`-72 dBFS` vs `-40 dBFS` click).
  - Kyutai Delayed Streams Modeling / Unmute (`arXiv:2509.08753`, 10 Sep 2025, `https://arxiv.org/abs/2509.08753`, & `https://github.com/kyutai-labs/unmute`; **paper-measured**): sub-sentence streaming TTS brings full pipeline below **1 s** (350 ms TTS latency at 32-stream batch on L40S).
  - Oko’s own [open_issues.md](file:///Users/aryaveer/Projects/mac-voice-companion/open_issues.md#L9) (observed 25 Nov 2026; **Oko-measured**): `say()`/`add()` chunking causes `3.3–5.0 s` dead-air voice stalls.
- **Cost:** **$0**. Quality risk: Phonon resets FlowLM + Mimi state per synthesis request, so splitting *every* phrase at 3 words sounds disjointed; restricting clause/newline flush to **utterance #1** (or using `PocketTtsSmallManager.makeSession()`'s stateful `enqueue()`) avoids noticeable prosody breaks.
- **Vision & tool support:** Fully preserves screenshots, tools, and `oko` canvas lighting sync (beat timers stay anchored to PCM frame counters in [StreamingPCMPlayer.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/StreamingPCMPlayer.swift)).
- **Terms-of-service status:** Apache-2.0 (`gradium/phonon-31m-en`); completely local.
- **Works on Sign in with ChatGPT route?** **Yes.**
- **Integration effort in Swift:** **Very low (1–2 days)** in [BoundedSpeechPhrasePlanner.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/BoundedSpeechPhrasePlanner.swift), [PhononSpeechProvider.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/PhononSpeechProvider.swift), and [StagePacer.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Stage/StagePacer.swift).
- **Risks & failure modes:** Over-eager splitting on decimals/URLs/abbreviations (already guarded by `SpeechTextSegmenter` / `BoundedSpeechPhrasePlanner`), or cold-start click if 25 ms fade-in isn't applied per chunk, or `say()`/canvas visual beat falling behind audio if `html()` skeleton takes >400 tokens to stream.

---

## 3. Prompt & Image Shrinking + Inlining Canvas Rules + Two-Tier Visual Detail

- **What it is:** Oko currently sends a **16,641-byte** (~4,000+ token) [prompts.md](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/prompts.md) on every conversation, plus `~315 KB` (`1280×800` JPEG q80) screenshot, and—crucially—forces the model to invoke `exec_command` to read `Resources/Skills/canvas/SKILL.md` on complex drawings (**costing 11–13 s** in [canvas-v2.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-alive/canvas-v2.md#L40)!). Three concrete cuts:
  1. Switch screenshot JPEG quality from `0.80` to `0.60` in [HarnessScreenshot.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessScreenshot.swift#L14) (`232 KB`, `-26%` upload, already passed `32/32` vs `30/32` in Oko’s 28 Nov `evals/screenshot-quality` test per [REQUEST_PLAN.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/REQUEST_PLAN.md#L139)).
  2. Use `detail: "low"` (or AX tree + window text only) on non-visual/short turns and provide `view_image` / high-res only when fine UI reading is required, or split `canvas/SKILL.md` critical rules into the cached `developer` prefix (or preload it locally when visual/explain intent is likely) so the model never wastes an `exec_command` round-trip reading a static bundled skill file.
  3. Default simple/no-tool queries to `effort: "none"` on `gpt-6-luna` (instead of `low`).
- **Stage cut:** Upload serialization (`~60–90 ms`), prefill (`~50–150 ms`), reasoning token latency (`~150–250 ms`), and `11–13 s` skill-read tool turns.
- **Expected stop-speaking → first audio:** **~1.5–1.9 s** on ordinary turns *(my estimate)*; saves **11–13 s** on canvas/drawing turns that previously triggered an `exec_command` skill read.
- **Evidence:**
  - Oko’s [REQUEST_PLAN.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/REQUEST_PLAN.md#L115-L139) (28 Nov 2026; **Oko-measured**): upload + pre-inference grew `374–559 ms/MB` and `3–10 ms` per 1,000 fresh tokens; `1280 q60` saved ~26% payload with zero accuracy loss (`32/32` vs `30/32`).
  - Oko’s [speed_probe.py / REPORT.md](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/harness-latency-2026-11-18/REPORT.md#L78) (18 Nov 2026; **Oko-measured**): `gpt-6-luna` with `effort: none` hit `1,151 ms` median (`948 ms` min) on bare `"Hi!"` vs `1,301–1,378 ms` for `gpt-6-sol`.
  - Oko’s [canvas-v2.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-alive/canvas-v2.md#L40) (2 Dec 2026; **Oko-measured**): reading `canvas/SKILL.md` via `exec_command` added `11–13 s` in tasks 06 and 20.
- **Cost:** Lower token usage (saves ChatGPT plan quota / API cost). Quality risk: `effort: none` and `detail: "low"` can degrade dense UI reading or multi-step `oko` DSL syntax compliance (`canvas-v2.md` noted `gpt-6-luna` already drops blocks on some formats), so keep `1280 q60` and reserve `detail: "low"`/`effort: "none"` for non-spatial queries.
- **Vision & tool support:** Full support; preserves `view_image` fallback.
- **Terms-of-service status:** Clean.
- **Works on Sign in with ChatGPT route?** **Yes.**
- **Integration effort in Swift:** **Low (1–2 days)** in [HarnessScreenshot.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessScreenshot.swift), [HarnessTurnInput.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessTurnInput.swift), and [AgentPrompts.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/AgentPrompts.swift).
- **Risks & failure modes:** Breaking prompt cache prefix if instructions change per turn (avoid by keeping canvas guidance inside the stable `developer` message), or small-text errors if `detail: "low"` is applied without `view_image` recovery.

---

## 4. Streaming On-Device ASR During PTT Hold (`Parakeet EOU 120M` / Apple `SpeechTranscriber`)

- **What it is:** In commit `4db70127` (28 Nov 2026), Oko removed Parakeet’s 2-second live preview pass because re-running a full batch `Parakeet Ultra` model over cumulative WAV files every 2 seconds wasted compute and delayed release transcription. However, `FluidAudio` (already a dependency in [Package.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Workers/Speech/Package.swift)) ships **cache-aware stateful streaming Core ML ASR** (`Parakeet Realtime EOU 120M`, `160 ms` or `320 ms` chunks; or `Nemotron Streaming 0.6B`), and macOS 26+ ships Apple’s `SpeechTranscriber(.progressiveTranscription)` (measured in [evaluations/stt-apple-vs-parakeet-2026-11-18/REPORT.md](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/stt-apple-vs-parakeet-2026-11-18/REPORT.md)). Streaming audio into a stateful encoder *while* the user holds the key means most tokens are decoded before key-up, dropping release→final from `92–135 ms` to `~25–40 ms` and feeding live text prefixes to speculative options (#6, #8).
- **Stage cut:** Key-release→transcript (`92–135 ms` → `~25–40 ms`); prerequisite enabler for mid-hold warm-up/speculation.
- **Expected stop-speaking → first audio:** **~1.8–2.0 s** standalone *(my estimate)*; **<0.9 s** when paired with #1 + #2 + #8 *(my estimate)*.
- **Evidence:**
  - `FluidInference/parakeet-realtime-eou-120m-coreml` (`https://huggingface.co/FluidInference/parakeet-realtime-eou-120m-coreml`, checked 8 Dec 2026; **vendor-measured** on Apple M2, LibriSpeech `test-clean`): `320 ms` chunk variant achieves **12.48× RTFx** and **4.87% WER** (`160 ms` variant: `4.78× RTFx`, `8.29% WER`) with loopback `MLState` caching.
  - Oko’s [stt-apple-vs-parakeet-2026-11-18/REPORT.md](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/stt-apple-vs-parakeet-2026-11-18/REPORT.md) (18 Nov 2026; **Oko-measured** on M5 16 GB): Apple `SpeechTranscriber` `.fastResults` hit **74–78 ms** release→final (`1,226 ms` first partial, `9.2–9.6%` synthetic WER) vs `Parakeet Ultra` **92 ms** p50 / `101 ms` p90 (`5.4%` synthetic WER).
- **Cost:** **$0** API cost; ~120M–600M model RAM + modest ANE/CPU load during PTT hold. **Accuracy risk:** `Parakeet EOU 120M` (`4.87%` test-clean) and Apple `SpeechTranscriber` (`9.2–9.6%` synthetic) have noticeably higher WER than `Parakeet Ultra` (`2.13%` test-clean, `5.4%` synthetic), especially on Indian-English accents and app names (`Oko`, `Codex`, `SwiftUI`). **Mitigation:** Run `Parakeet EOU 120M` during hold for speculative/routing previews, or run `Parakeet Ultra` once on release only for ambiguous/noisy turns.
- **Vision & tool support:** Orthogonal; cleaner transcripts directly improve tool argument accuracy.
- **Terms-of-service status:** NVIDIA Open Model License (`Parakeet EOU 120M`) / Apple system framework; local.
- **Works on Sign in with ChatGPT route?** **Yes.**
- **Integration effort in Swift:** **Low–moderate (2–4 days).** `StreamingEouAsrManager` already exists in `FluidAudio`, and `StreamingVoiceController.swift` already supports live `LiveTranscriptEvent.snapshot` events.
- **Risks & failure modes:** Higher WER causing wrong tool parameters (`"code X"` instead of `"Codex"`) if `Parakeet Ultra` is replaced outright without vocabulary biasing/hybrid verification.

---

## 5. Google `Gemini 4 Live` (`gemini-4-live`) Native Audio+Image+Tools via India Edge POP

- **What it is:** Replace (or add an opt-in "Fast Voice" mode alongside) the US-bound OpenAI text cascade with Google’s unified native multimodal WebSocket model **`gemini-4-live`** (`https://ai.google.dev/gemini-api/docs/live-api`, `https://ai.google.dev/gemini-api/docs/live-api/thinking`, checked 8 Dec 2026). Crucially for Oko:
  - Streams raw 16 kHz PCM audio *during* PTT hold + JPEG screenshot (`≤1 FPS`) + function calling over a single stateful WSS session, eliminating Parakeet + JSON build + sentence wait + Phonon hops.
  - Hits Google Cloud edge POPs inside India (**Mumbai, Delhi, Chennai**), slashing network RTT from `~250 ms` to `~30–60 ms` *(my estimate)*.
  - Supports `thinking_level: "MINIMAL"` for instant sub-second replies OR **`LOW`/`MEDIUM`/`HIGH` background reasoning**: the model speaks natural intermediate updates (`interaction_status: "IN_PROGRESS"`) while executing async multi-step tools in the background, then delivers the final grounded response (`"IDLE"`).
- **Stage cut:** Eliminates STT release wait (`~100 ms`), request build (`~40–150 ms`), ~200 ms of India RTT, OpenAI SIWC `pre_inference_ms` (`~280 ms`), phrase buffer (`423 ms`), and TTS (`82 ms`).
- **Expected stop-speaking → first audio:** **~0.55–0.95 s** (`MINIMAL` or async background reasoning onset) *(my estimate based on third-party Coval Gemini Live V2V benchmarks of `813–1,025 ms` clean-audio latency minus VAD silence timeout via manual PTT stream + Google India edge RTT)*.
- **Evidence:**
  - Google Gemini Live API docs & Thinking guide (`https://ai.google.dev/gemini-api/docs/live-api/capabilities`, `https://ai.google.dev/gemini-api/docs/live-api/thinking`, checked 8 Dec 2026; **vendor-documented**): documents `gemini-4-live` 16 kHz PCM in / 24 kHz PCM out, image/video frames, function calling, and `MINIMAL` vs `LOW`/`MEDIUM`/`HIGH` asynchronous background reasoning with `interaction_status`.
  - Third-party Coval S2S voice benchmark (`https://www.coval.ai`, cited via 2026 search results; **third-party measured**): Gemini Live (`3.8 Live` generation) measured at **813–1,025 ms** audio start (`~1,128 ms` overall V2V) in clean/moderate audio, faster than OpenAI Realtime (`~1,456 ms` V2V), though with slightly lower noisy-audio instruction adherence.
- **Cost:** Paid API (`https://ai.google.dev/gemini-api/docs/pricing`, checked 8 Dec 2026; **vendor-published**). Free Tier exists in Google AI Studio **but content is used to improve Google products** (bad for desktop screenshots!). **Paid Tier** (no training): **$0.75 / 1M text input**, **$3.00 / 1M audio input (~$0.005/min)**, **$1.00 / 1M image input (~$0.002/min)**, **$4.50 / 1M text output**, **$12.00 / 1M audio output (~$0.018/min)** — roughly **~$0.02–$0.03/min** active voice+screen (~10× cheaper than OpenAI Realtime!).
- **Vision & tool support:** Native image/screen frames + function calling + Google Search grounding. **Gap:** Does not natively run Oko’s custom `oko` canvas/mark language out-of-the-box without prompt/function-tool adaptation (using structured `oko` tool calls or `output_modalities` + text transcript sync alongside native audio).
- **Terms-of-service status:** Commercial-ready on Paid Tier (Google Gemini API Terms); Free Tier unsuited for private screen captures due to data training.
- **Works on Sign in with ChatGPT route?** **No.** Requires Google Gemini API key or ephemeral token server (or Oko Pro paid subscription).
- **Integration effort in Swift:** **Moderate–high (1–2 weeks).** Oko already has multi-provider plumbing ([ModelProviderRegistry.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Providers/ModelProviderRegistry.swift) and [CLIProxyProvider.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Providers/CLIProxyProvider.swift)), but Live API uses BidiGenerateContent WSS frames, 16 kHz mic streaming during hold, 24 kHz direct PCM playback (replacing Phonon), and `oko` action adaptation.
- **Risks & failure modes:** (1) Dropping free ChatGPT billing requires either user-provided Gemini API keys or Oko monetization; (2) Noisy-environment / accented-English instruction adherence vs GPT-6; (3) Oko’s `oko` canvas syntax and `cua_repl_js` reliability are tuned on GPT-6 and must be re-evaluated on `gemini-4-live` (plus cross-provider thread switching strips encrypted reasoning per [HarnessHistory.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/HarnessHistory.swift)).

---

## 6. Dual-Model Local Apple Silicon First Responder (`MLX` / `FastVLM` / `Apple FoundationModels`, `ConvFill` / `Talker-Reasoner`)

- **What it is:** Split Oko into a **System 1 local Talker** on Apple Silicon (`mlx-swift-lm` running `Qwen3-1.7B`/`4B` or `FastVLM-0.5B`/`1.5B`, or macOS 26+ `FoundationModels` ~3B) and a **System 2 cloud Reasoner** (`gpt-6-luna`/`sol`). Grounded in:
  - **Talker-Reasoner** (Google DeepMind, `arXiv:2410.08328`, 10 Oct 2024): System 1 speaks immediately from memory/context while System 2 plans and calls tools asynchronously.
  - **ConvFill** (*Thinking While Speaking*, Srinivas et al., `arXiv:2511.07397`, 10 Nov 2025 / v3 1 Jul 2026): Fine-tuned 135M–1.7B Talkers running **INT8 via MLX on an Apple M2 (16 GB)** generate immediate contextually grounded speech (`<sil>` infill) while weaving in streamed Reasoner thoughts in real time.
  - **FastVLM** (Apple CVPR 2025, `arXiv:2412.13303`, 17 Dec 2024): `FastViTHD` hybrid encoder on Core ML Neural Engine + MLX LLM decoder cuts visual tokens so high-res images encode in tens of ms.
  On key-release, the local model (~20–200 ms TTFT) either **answers directly** (simple factual/text-edit/local-OCR queries with no web/shell needed) OR **starts cloud Reasoner in parallel and speaks a 1-sentence grounded status/opener** (*"Checking that TypeScript error in your terminal..."*)—never guessing factual answers.
- **Stage cut:** Entire ~530 ms network + pre-inference + cloud TTFT wait for the first audible utterance (and eliminates cloud completely on local-solvable turns).
- **Expected stop-speaking → first audio:** **~0.35–0.65 s** for local answers and grounded handoffs *(my estimate: `~92 ms` STT + `~25–150 ms` local TTFT + `~150 ms` first clause + `~82 ms` Phonon)*. Substantive frontier/tool results follow at `1.6–7.5 s`.
- **Evidence:**
  - `ConvFill` (`https://arxiv.org/abs/2511.07397`, 10 Nov 2025 / 1 Jul 2026; **paper-measured** on Apple M2 16 GB via MLX): Talker mean time-to-first-response was **542 ± 636 ms** (Direct, `7.38×` faster than Reasoner `2,947 ms`), **976 ± 1,177 ms** (RAG, `9.20×` vs `4,852 ms`), and **478 ± 300 ms** (MCP tool tasks, `19.12×` vs `7,242 ms`); closed accuracy gap to within **0%–6.3%** of Reasoners (`GPT-5.5`, `Claude Opus 4.7`, `Gemini 3.1 Pro`) and in `n=18` live voice study scored on par with frontier models overall while beating them significantly on perceived responsiveness.
  - Apple MLX M5 blog (`https://machinelearning.apple.com/research/exploring-llms-mlx-m5`, 19 Nov 2025; **vendor-measured** M5 vs M4 24 GB, 4,096-token prompt): M5 Neural Accelerators deliver **3.57× faster TTFT on `Qwen3-1.7B-bf16`** and **3.97× faster TTFT on `Qwen3-8B-4bit`** (generation speed ~200–350 tok/s on Qwen3-1.7B 4-bit M4/M5 per community MLX benchmarks).
  - `FastVLM` (`https://arxiv.org/abs/2412.13303`, 17 Dec 2024; **paper-measured** on M1 Max 32 GB, Core ML ANE + MLX FP16): `FastVLM-0.5B` (`Qwen2`, 1024×1024, 256 tokens) = **116.3 ms** vision encoder + **50.5 ms** LLM prefill (**166.8 ms TTFT** vs `14,123.8 ms` on `LLaVA-OneVision-0.5B`, **85× faster**).
  - `Apple Foundation Models` (~3B on-device, 2-bit QAT, macOS 26/27; **vendor-claimed**): ~**0.6 ms/prompt token** prefill and **~30 tok/s** decode on Apple Silicon.
  - *Crucial counter-evidence:* `Fast Models, Slow Evidence` (`https://arxiv.org/abs/2610.02267`, 1 Oct 2026; **paper-measured** across 7,283 cases): System-1 classifiers/routers failed zero-shot model routing (neither open-weight nor hosted beat chance), open-weight `Laya` flipped **30%** of answers when option order reversed, and net latency savings collapsed from **23.9% to 4.3%** once pre-screen latency was accounted for.
- **Cost:** **$0 API cost**; costs **~0.6–2.0 GB unified memory** + GPU/ANE contention with Parakeet/Phonon (especially on 16 GB Macs). **Truthfulness risk is the main danger:** if the Talker attempts to answer *or* predict the outcome before the Reasoner returns, it hallucinates or contradicts the final answer.
- **Vision & tool support:** `FastVLM` / `Qwen-VL` handle local screen OCR/quick visual reads, while `gpt-6-luna`/`sol` retains full tools/`cua`/`oko` canvas.
- **Terms-of-service status:** Open-weights (Apache-2.0 for Qwen3/FastVLM) or Apple OS framework (`FoundationModels`).
- **Works on Sign in with ChatGPT route?** **Yes**—the cloud Reasoner stays on SIWC while the local Talker runs free on the Mac.
- **Integration effort in Swift:** **Moderate–high (1–2 weeks)** via `ml-explore/mlx-swift-lm` (`https://github.com/ml-explore/mlx-swift-lm`, macOS 14+) or native `FoundationModels` (macOS 26+). Requires careful audio-transition design so the handoff sentence flows naturally into the cloud Reasoner’s answer (and does not collide with `oko` canvas "nothing spoken before the canvas" rules!).
- **Risks & failure modes:** (1) On 16 GB M-series Macs, running Parakeet Ultra + Phonon 31M + an MLX 1.7B–4B + browser/Xcode can cause memory pressure/swapping; (2) Router misclassification sending a tool question to a local model (mitigate: local model *only* answers narrow safe intents or produces a non-committal, truthful action acknowledgment while cloud runs); (3) Awkward tonal switch or pause between Talker sentence 1 and Reasoner sentence 2 if cloud takes >2–3 s.

---

## 7. Fast Paid Cloud Cascade (`Gemini 3.8 Flash` / `3.5 Flash-Lite`, `gpt-6.2-sol` `ultrafast`, or Groq / Cerebras)

- **What it is:** Keep Oko’s clean Parakeet → LLM → Phonon architecture (preserving full `oko` canvas & local tool control), but route to a **much faster paid LLM endpoint** than SIWC `gpt-6-luna`:
  - **Google `Gemini 3.8 Flash` / `Gemini 3.5 Flash-Lite`** (native vision + tools, Mumbai/Delhi edge POPs; note Oko already has [CLIProxyProvider.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Providers/CLIProxyProvider.swift) pointing to Gemini).
  - **OpenAI API key with `service_tier: "ultrafast"`** on `gpt-6.2-sol` / `gpt-6.2-astra` (or `fast` / `priority` tier, bypassed/ignored on SIWC).
  - **Groq LPU / Cerebras WSE-3** via Singapore/regional transit for ultra-fast text decode (`300–2,000+ tok/s`) on open-weight models.
- **Stage cut:** Cloud TTFT, decode speed (reduces 423 ms first-sentence generation wait to ~80–150 ms), and for Gemini in India, ~200 ms of network RTT.
- **Expected stop-speaking → first audio:** **~0.75–1.15 s** (Gemini Flash India or Groq/Cerebras Singapore + #2 chunking) and **~0.95–1.35 s** (`gpt-6.2-sol` `ultrafast` from India, or **~0.65–0.95 s** combined with #1 + #2) *(my estimate)*.
- **Evidence:**
  - OpenAI Pricing (`https://developers.openai.com/api/docs/pricing`, checked 8 Dec 2026) & Priority docs (`https://developers.openai.com/api/docs/guides/websocket-mode`): `fast` (renamed from `priority` on 30 Jul 2026) claims up to **2.5× faster** speeds; `ultrafast` is fastest tier on `gpt-6.2-sol`/`astra`. Oko’s [REPORT.md](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/harness-latency-2026-11-18/REPORT.md#L80-L92) verified SIWC ignores `priority`/`ultrafast` (`default` returned) and rejects `fast`.
  - Google Gemini Pricing (`https://ai.google.dev/gemini-api/docs/pricing`, checked 8 Dec 2026) & India POP routing (`https://developers.google.com` / third-party benchmarks): `Gemini Flash` variants hit ~**250–450 ms TTFT** from India POPs at **150–200 tok/s** *(third-party reported)*; Groq LPU hits **80–150 ms** ideal / **150–300 ms** via Singapore at **300–750 tok/s** *(third-party reported)*; Cerebras hits **2,000+ tok/s** *(vendor/third-party reported)*.
- **Cost:**
  - `gpt-6.2-sol` `ultrafast`: **$6.00 / 1M input, $30.00 / 1M output, $0.30 / 1M cached** through 28 Feb 2027 (3× standard; **6× standard** starting 1 Mar 2027: $12/$60!).
  - `gemini-3.5-flash-lite`: **$0.30 / 1M input, $2.50 / 1M output**; `gemini-3.8-flash`: **$0.75 / 1M input, $3.75 / 1M output** (rising to $1.50/$7.50 on 1 Jan 2027).
- **Vision & tool support:** `Gemini 3.8 Flash` & `gpt-6.2-sol` have full vision + function calling; Groq/Cerebras models lag GPT-6/Gemini on dense screenshot understanding and `oko` DSL reliability.
- **Terms-of-service status:** Standard commercial API terms.
- **Works on Sign in with ChatGPT route?** **No.** Requires API-key billing.
- **Integration effort in Swift:** **Very low (1–3 days)**—`ModelAuthorization` + `ModelProviderRegistry` already abstract endpoints/headers, and OpenAI `Responses` vs Google API key is straightforward.
- **Risks & failure modes:** Subscription/unit economics (`gpt-6.2-sol` `ultrafast` at $30–$60/1M output is expensive for a free consumer app); India→US RTT (~250 ms) still caps OpenAI API-key turns unless paired with #1 + #2.

---

## 8. Mid-Hold Speculative Generation & `Heartbeat Thinking` (`LTS-VoiceAgent`, `PredGen`, LiveKit `preemptive_generation`, Pipecat `EagerUserTurnStopStrategy`)

- **What it is:** Pair streaming ASR (#4) with speculative cloud calls *while the user is still holding the PTT key* (`2.1 s` median hold). Production and 2025–2026 research offer four variants:
  - **LiveKit `preemptive_generation` (`livekit/agents`) / Pipecat `EagerUserTurnStopStrategy` (`pipecat-ai/pipecat`):** Trigger LLM on an interim transcript or eager end-of-turn signal; if final transcript mismatches (`NormalizedMatch`) or user keeps talking, cancel via `UserTurnResponseCancelFrame`.
  - **`PredGen` (`arXiv:2506.15556`, 18 Jun 2025 / rev 8 Oct 2025):** Generates candidate first sentences during user speech and verifies at turn end (`PredGen-Greedy` lossless, `Top-3`, `Reflection`, or `CLLM`).
  - **`LTS-VoiceAgent` (`arXiv:2601.19952`, 26 Jan 2026):** Uses a **Dynamic Semantic Trigger** + Dual-Role Orchestrator (background Thinker + foreground Speaker) to avoid firing blindly on incomplete speech.
  - **`Heartbeat Thinking` (Zhang et al., `arXiv:2610.26233`, 19 Oct 2026):** Periodic "Thinker" invocations (`500 ms` heartbeat) read partial ASR + shared tool-result cache **without aborting already-dispatched tools** when new words arrive; at key release, the Responder reuses completed tool outputs!
- **Stage cut:** Overlaps cloud TTFT (`0.9–1.5 s`) and multi-second tool calls (`web_search`, read-only `exec_command`, `view_image`) with the user's speaking time.
- **Expected stop-speaking → first audio:** **~0.25–0.85 s** when mid-hold speculation matches on holds ≥1.8 s *(my estimate)*; **~4.5–5.5 s** on speculative read-only tool turns (~36% cut from 7.5 s) *(my estimate)*. Zero gain on short `<1.0 s` commands!
- **Evidence:**
  - `PredGen` (`https://arxiv.org/abs/2506.15556`; **paper-measured** on `Qwen2.5-7B`, text-simulated ASR stream, Lmsys/MT-Bench/GSM8K/MMLU-Pro): **1.6×–1.9× speedup** lossless (`PredGen-Greedy`: MT-Bench audio latency `1,233 ms → 764 ms`; Lmsys `726 ms → 374 ms`), up to `2.8×` (`263 ms`) with `Top-3` relaxation.
  - `LTS-VoiceAgent` (`https://arxiv.org/abs/2601.19952`; **paper-measured** on `Qwen3-8B`, single A100, vLLM, VERA/Spoken-MQA/BigBenchAudio): cuts serial TTFS from `1,764–4,782 ms` down to **`332–415 ms`** while dropping forward passes (**NFE**) from `PredGen`'s **`59.4–176.8` (with 97.9–99.0% interruption/discard rate!)** down to **`1.96–2.37` NFE (5.5–9.8% interruption rate)**.
  - `Heartbeat Thinking` (`https://arxiv.org/abs/2610.26233`; **paper-measured** on `Qwen3.6-35B-A3B` Thinker + `DeepSeek-V4-Flash` Responder, `FDBench v3` / `SpeechFCEval` / `AudioCRAG`): increased speculative tool coverage from `34.67%` (windowed SHANKS) to **`50.67%`**, and cut mean final-response latency on `FDBench v3` from `6.90 s` to **`4.39 s` (-36.4%, and -45.7% vs Pipecat)** — though **4.0% of FDBench runs used erroneous/outdated speculative results** and accuracy dropped slightly on SpeechFCEval/AudioCRAG!
- **Cost & Risk:**
  - **Quota/Token burn:** Even with semantic triggers, wrong starts waste tokens (`28.4%` extra compute in `Endpoint Anticipation`; `1.96–2.37×` calls in `LTS`; `59–177×` if un-gated like naive `PredGen`!). Hits user’s ChatGPT weekly allowance hard.
  - **Truthfulness & Safety Hazard:** Never speculatively execute mutating `exec_command` or `cua_repl_js` UI clicks/typing before PTT release! Even read-only speculation must re-verify final transcript (`NormalizedMatch` or Responder check), else Oko answers a half-heard question (e.g., user says *"Delete the file... actually no, just rename it"*).
- **Vision & tool support:** Works via OpenAI Responses WebSocket multiplexing (up to `16` concurrent responses / `32` named `stream_id` lanes!) with strict **read-only tool allowlist** during hold.
- **Terms-of-service status:** Clean under SIWC if strictly one user's session; watch automated burst/rate limits.
- **Works on Sign in with ChatGPT route?** **Yes**, over the existing WSS socket (`stream_id` lanes + `previous_response_id`).
- **Integration effort in Swift:** **High (1.5–2 weeks).** Requires streaming ASR (#4), a local semantic trigger (e.g., pause ≥300 ms or complete clause on live transcript), multiplexed `stream_id` tracking in [ModelSocket.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelSocket.swift), read-only tool gating, and strict discard/adopt verification at key-up.
- **Risks & failure modes:** Wasting user ChatGPT weekly quota; false-positive early tool calls (`4%` stale-result error rate in Heartbeat Thinking); useless on crisp 0.7–1.2 s voice commands (`"what's this error?"`).

---

## 9. OpenAI Realtime API in Manual Push-to-Talk Mode (`gpt-realtime-2.1` / `gpt-realtime-2.1-mini`)

- **What it is:** Use OpenAI’s native speech-to-speech WebSocket/WebRTC Realtime API (`https://developers.openai.com/api/docs/guides/realtime-conversations`, checked 8 Dec 2026) with `turn_detection: null` (manual PTT mode). During key-hold, Oko streams 24 kHz PCM via `input_audio_buffer.append` and sends the screenshot as `input_image` once captured; on key-release, Oko sends only `input_audio_buffer.commit` + `response.create` and plays streamed 24 kHz output audio directly.
- **Stage cut:** Eliminates Parakeet (`~92–135 ms`), JSON body build (`~40–150 ms`), sentence wait (`423 ms`), and Phonon (`82 ms`).
- **Expected stop-speaking → first audio:** **~0.65–1.15 s** from India *(my estimate: Coval measures OpenAI Realtime at `~1,456 ms` V2V in US VAD mode; manual PTT removes VAD silence hang time `~300–500 ms` + audio is pre-streamed during hold, leaving ~250 ms India RTT + ~400–800 ms Realtime generation)*.
- **Evidence:**
  - OpenAI Realtime Docs & Pricing (`https://developers.openai.com/api/docs/guides/realtime-conversations`, `https://developers.openai.com/api/docs/pricing`, checked 8 Dec 2026; **vendor-documented**): confirms `gpt-realtime-2.1` and `-mini` support **audio + `input_image` + `function_call`** and `input_audio_buffer.commit` manual mode; `60 min` max session.
  - Third-party Coval S2S benchmark (`https://www.coval.ai`, 2026; **third-party measured**): `~1,456 ms` V2V average (`~92–93%` instruction compliance even in noise).
- **Cost:** **Expensive API-key billing** (`https://developers.openai.com/api/docs/pricing`, checked 8 Dec 2026):
  - `gpt-realtime-2.1`: **$32.00 / 1M audio input** (`$0.40` cached), **$64.00 / 1M audio output**, **$5.00 / 1M image input** (`$0.50` cached), **$4/$24** text (`~$0.18–$0.25/min`).
  - `gpt-realtime-2.1-mini`: **$10.00 / 1M audio input** (`$0.30` cached), **$20.00 / 1M audio output**, **$0.80 / 1M image input** (`$0.08` cached).
- **Vision & tool support:** Supports screenshots (`input_image`) and function calling, **but** reasoning/coding depth and `oko` canvas/CUA compliance are noticeably weaker than `gpt-6-sol`/`luna` and session history balloons in audio tokens.
- **Terms-of-service status:** Commercial API terms.
- **Works on Sign in with ChatGPT route?** **No.** Requires OpenAI API key billing (note explicitly confirmed in prompt and SIWC `preview-limitations.md`, which states audio input is unsupported on SIWC).
- **Integration effort in Swift:** **Moderate (1 week).** Native Swift `URLSessionWebSocketTask` or WebRTC SDK, plus mapping `oko` canvas/actions cleanly into function calls or parallel text channel.
- **Risks & failure modes:** High per-user cost if Oko stays free; weaker deep tool/computer-use reasoning than GPT-6; India→US RTT still makes `>1.0 s` p90 likely.

---

## 10. Desktop Context Prefetch & Semantic Memoization (`VoiceAgentRAG` Pattern)

- **What it is:** Adapt **VoiceAgentRAG** (`arXiv:2603.02206`, 2 Mar 2026) from cloud vector DBs to Oko’s desktop context:
  - As [SceneTargetTracker](file:///Users/aryaveer/Projects/mac-voice-companion/docs/context/SCENE_CAPTURE.md) detects window switches (or immediately at key-down), prefetch lightweight **Accessibility (AX) UI tree, selected text, active file path / terminal tail, or on-device Vision OCR**, and cache immutable/slow-changing workspace docs locally in an in-memory semantic index so the model answers immediately *without* firing a `1–3 s` `exec_command` inspection round-trip!
- **Stage cut:** Eliminates 1–2 `exec_command` / inspection model round-trips (`~2–5 s`) on queries about the active app/workspace/docs.
- **Expected stop-speaking → first audio:** **~1.5–1.9 s** on turns where prefetched context avoids a shell call (down from `7.45 s`!) *(my estimate)*; zero change on turns without tools.
- **Evidence:**
  - `VoiceAgentRAG` (`https://arxiv.org/abs/2603.02206`, 2 Mar 2026; **paper-measured** over 200 queries across 10 conversations against live Qdrant Cloud): slow background thinker prefetches likely follow-ups into local FAISS cache, slashing retrieval latency **316× (`110.4 ms → 0.35 ms`)** with **75% overall / 79% warm-turn cache hit rate** (`86%` by turns 5–9).
  - Also related: KV-cache splicing papers (`CacheBlend` `https://arxiv.org/abs/2405.16444` 26 May 2024: `2.2–3.3×` TTFT drop for non-prefix RAG; `Leyline` `https://arxiv.org/abs/2606.01065` Jun 2026: `+11.2 pp` cache hit / `-241 ms`; `ContiguousKV` `https://arxiv.org/abs/2601.13631` 20 Jan 2026: `3.85×` re-prefill speedup)—note these three require **controlling the serving GPU engine**, so they don't apply directly to hosted OpenAI/Google APIs unless self-hosting!
- **Cost:** Minimal local CPU/RAM; slightly larger user-message context (`~200–500` tokens) if AX/OCR text is injected, so keep injection compact and only after the cached `developer` prefix. **Staleness risk:** Never serve a cached *answer* for dynamic desktop tasks (e.g., "did my build pass?")—cache only immutable docs/workspace structure or timestamp-verified AX snapshots.
- **Vision & tool support:** Directly accelerates screen & tool turns by turning 2-call `exec_command` turns into 1-call answers.
- **Terms-of-service status:** Clean (all local macOS AX/Vision APIs).
- **Works on Sign in with ChatGPT route?** **Yes.**
- **Integration effort in Swift:** **Low–moderate (3–5 days)** extending `WindowContext` / `SceneTargetTracker` + local AX/OCR cache.
- **Risks & failure modes:** Stale cached state causing wrong answers on fast-changing windows; injecting bloated AX dumps increases prefill latency instead of cutting it.

---

## 11. Immediate Earcons + Honest Tool-Progress Micro-Narration (Fillers & Backchannels)

- **What it is:** Oko already plays shortcut sounds (`ShortcutSoundPlayer`) and animates notch eyes on key-up, and narrates assistant `commentary` items before tool calls (`AgentNarrationAccumulator`). Extending this means either: (a) a crisp non-verbal thinking earcon at `~50–150 ms` post-release, or (b) **strictly truthful, tool-bound progress cues** (*"Searching the web..."*, *"Checking that window..."*) triggered only when `tool-started` fires on a slow turn (`>2 s`), while **explicitly avoiding generic canned fillers** (*"Um"*, *"Let me think"*).
- **Stage cut:** Cuts **0 ms** of true model latency; masks *perceived* dead air during slow `4–10 s` tool calls.
- **Expected stop-speaking → first audio:** **50–150 ms** for earcon/status cue, **~1.9–8.2 s** unchanged for first meaningful semantic audio *(Oko-measured / user-study grounded)*.
- **Evidence:**
  - Maslych et al. (`https://arxiv.org/abs/2507.22352`, 30 Jul 2025; **paper-measured**, `n=54` within-subjects VR study across `1.5 s`, `4.0 s`, `6.5 s` delays): delays `>4.0 s` sharply degrade QoE and future-use intent; **natural conversational fillers significantly improved perceived response time at 4.0 s (`p<0.01`) and 6.5 s (`p<0.0001`), whereas artificial wait indicators (chimes/mechanical ticks) failed to improve any perception dimension**; neither significantly moved competence/engagement on their own.
  - Negative HCI/voice UX literature (CHI/Interspeech/SIGDIAL 2024–2026 syntheses): repetitive template fillers irritate users in utilitarian/task-oriented workflows, feeding generated fillers back into LLM context induces repetitive verbal loops, and mimicking human hesitation when the system actually fails triggers **perceived deception** and loss of trust.
- **Cost:** **$0**; high UX annoyance/trust cost if fake fillers fire on fast turns or precede errors.
- **Vision & tool support:** Only useful when tied deterministically to real tool events (`exec_command`, `web_search`, `cua_repl_js`).
- **Terms-of-service status:** Clean.
- **Works on Sign in with ChatGPT route?** **Yes.**
- **Integration effort in Swift:** **Trivial (<1 day)** (`SpeechCoordinator` / `AgentNarrationAccumulator`).
- **Risks & failure modes:** Fails the founder’s `<1 s` goal for *meaningful* responses; repetitive phrasing annoys daily users.

---

## 12. Open-Weight Full-Duplex Speech Models (`Moshi`, `PersonaPlex`, `DiffuPlex`, `MoshiRAG`, `LFM3-Audio-2B`)

- **What it is:** Native speech-to-speech full-duplex models operating on continuous `80 ms` Mimi/audio frames without text cascades: **Moshi** (`arXiv:2410.00037`, 17 Sep 2024), NVIDIA **PersonaPlex** (`arXiv:2602.06053`, 14 Jan 2026), **MoshiRAG** (`arXiv:2604.12928`, 14 Apr 2026), **DiffuPlex** (`arXiv:2610.12214` / `2610.17780`, Oct 2026), RL alignment (`arXiv:2606.11167`, 9 Jun 2026), spurious-onset mitigation (`arXiv:2609.13445`, 11 Sep 2026), and on-device **Liquid `LFM3-Audio-2B`** (`FluidAudio`, Core ML/Core AI).
- **Stage cut:** Replaces STT + LLM + TTS with one `80 ms`-frame speech-to-speech loop.
- **Expected stop-speaking → first audio:** **~200 ms** for pure voice chat on server GPUs *(paper-measured)*; **fails / N/A** for Oko’s screenshot, shell, CUA, and canvas tasks.
- **Evidence:**
  - `Moshi` (`https://arxiv.org/abs/2410.00037`, 17 Sep 2024; **paper-measured**): `160 ms` theoretical / **200 ms practical** latency on H100 via Mimi + Inner Monologue.
  - `Spurious Onsets` (`https://arxiv.org/abs/2609.13445`, 11 Sep 2026; **paper-measured**): Moshi/PersonaPlex spontaneously blurted speech during silence in **30% / 27.5%** of 5-min silent runs until counterfactual gating (`<61 ms`) was added.
  - `Diffuplex` (`https://arxiv.org/abs/2610.17780`, 13 Oct 2026; **paper-measured**): discrete diffusion reaches `1,872 tok/s` (`13.0` tokens/pass), decoupling reasoning from frame rate.
  - `LFM3-Audio-2B` (`https://raw.githubusercontent.com/FluidInference/FluidAudio/main/Documentation/ASR/LFM3Audio.md`, checked 8 Dec 2026; **vendor/FluidAudio-documented**): `~2.5–2.9 GB` Core ML download, `0.96 s` live ASR chunks, ~`0.8×` real-time on edge—designed for ASR/TTS, not screen/agent reasoning.
- **Cost:** Requires self-hosting H100/L40S GPUs (**~$1.50–$3.50/hr** cloud GPU rental) or `~2.5–8 GB` local RAM; lower factual/coding intelligence than GPT-6 (`MoshiRAG` needed external retrieval just to match non-duplex factuality).
- **Vision & tool support:** **Poor / absent** in Moshi, PersonaPlex, and LFM3-Audio-2B (no native Mac screenshot vision, `cua_repl_js`, or structured `oko` canvas output).
- **Terms-of-service status:** Open weights (Apache-2.0/MIT/NVIDIA Open License); self-hosted.
- **Works on Sign in with ChatGPT route?** **No.**
- **Integration effort in Swift:** **High (2–4+ weeks)**—requires either server infrastructure or stripping out Oko's screen/tool architecture.
- **Risks & failure modes:** Solves full-duplex telephony banter while breaking every core capability Oko actually exists for (Mac screen understanding, shell/CUA tools, visual canvas).

---

## 13. Standalone End-of-Turn Prediction (`LiveKit Turn Detector v1.1`, `Pipecat Smart Turn v3.2`, `TEN`, `Deepgram Flux`)

- **What it is:** Audio/multimodal models that examine mid-turn pauses to distinguish a thinking hesitation from end-of-turn (`LiveKit Turn Detector v1.1`, `Pipecat Smart Turn v3.2`, `TEN Turn Detection`, `Deepgram Flux`, `VAP`).
- **Stage cut:** VAD endpointing silence timer (`500–800 ms` in hands-free voice agents). **Cuts 0 ms in Push-to-Talk**, because key-release is an explicit, deterministic end-of-turn signal! (Only indirectly relevant if adapted as `Endpoint Anticipation` `arXiv:2606.13450`—11 Jun 2026, which anticipates turn end up to `2.56 s` early and cut Unmute latency by `505 ms` [`1,195 → 690 ms`] at `28.4%` extra compute—to fire Option #1/#8 *before* key release, or if Oko adds hands-free live mode later as noted in [DECISIONS.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/DECISIONS.md#L12).)
- **Expected stop-speaking → first audio:** **0 ms saved** in PTT *(no change over baseline)*.
- **Evidence:**
  - LiveKit `eot-bench` (`https://github.com/livekit/eot-bench`, checked 8 Dec 2026; **vendor/open-benchmark measured** across 14 languages): `LiveKit Turn Detector v1.1` = **13.4% false cutoffs @ 300 ms budget** (`810 ms` latency at 5% false-cutoff budget); `Deepgram Flux` = `22.3% @ 300 ms` (`1,409 ms @ 5%`); `LiveKit v1.1-mini` = `25.6% @ 300 ms`.
  - `Smart Turn v3.2` (`https://github.com/pipecat-ai/smart-turn`, checked 8 Dec 2026; **vendor-claimed** & `eot-bench` **third-party measured**): `8 MB` CPU INT8 model runs in **10–12 ms** local CPU (`~65 ms` Pipecat Cloud 1x), **46.9% false cutoffs @ 300 ms** on `eot-bench`.
- **Cost:** `$0` (`Smart Turn` BSD-2-Clause, `LiveKit` open weights), `~12–160 ms` CPU inference if run continuously.
- **Vision & tool support / ToS / SIWC / Swift:** N/A for PTT; easy Core ML/ONNX port (`<2 days`) only if Oko ever ships hands-free mode.
- **Risks & failure modes:** Wasted engineering effort optimizing a problem PTT already solves perfectly at `0 ms`.

---

## What Human Conversation Research & User Studies Say

- **Why `<1 s` feels conversational (and `<500 ms` feels human):** Stivers et al. (*PNAS*, 2009, 10 languages) proved humans universally minimize overlap and silence with a **~200 ms median inter-turn gap**. Levinson & Torreira (*Frontiers in Psychology*, 2015) showed that producing even a single word takes **≥600 ms** (`600–1,500 ms` for a clause)—meaning humans achieve `200 ms` turns *only* by **overlapping comprehension with predictive planning before the speaker stops**.
- **Where an assistant starts feeling "broken":** Maslych et al. (`arXiv:2507.22352`, 30 Jul 2025, `n=54`) found latency **>4.0 s** significantly degrades perceived speed, user experience, and willingness to reuse (`p < 0.0001`). That explains why Oko’s `7.5–9.1 s` tool turns feel painful daily.
- **Subtle nuance—faster isn't always perceived as "smarter" for hard advice:** Tan et al. (**CHI 2026**, `arXiv:2604.06183`, 9 Feb 2026, `n=240`, comparing `2 s`, `9 s`, `20 s` TTFT across Creation vs Advice tasks) found that users rated **`2 s` responses *less* thoughtful and *less* useful (`p < .05–.01`) than `9 s` responses** because moderate delays signal deliberate reasoning—though `20 s` bred frustration. For Oko, **quick Q&A/UI actions need `<1 s`**, whereas deep multi-step analysis only needs an immediate grounded acknowledgement (`<500 ms`–`1 s`) followed by visible progress (`~3–8 s`), not instant superficial answers.
- **Fillers & backchannels:** Natural, context-aware infill (`ConvFill`, `n=18` on Apple M2, `arXiv:2511.07397`) wins preference and responsiveness over waiting silently (`478–542 ms` TTFR), and natural fillers help at `4–6.5 s` delays (`arXiv:2507.22352`). Conversely, **artificial chimes/ticks fail**, and **generic/repetitive fillers ("Um...", "Let me check...") annoy task-focused users and erode trust** if the answer later fails.

---

## Popular Voice-AI Techniques That Are Overrated or Do Not Apply to Push-to-Talk

1. **Standalone End-of-Turn Detectors (`Smart Turn v3.2`, `LiveKit Turn Detector`, `Deepgram Flux`, `TEN Turn Detection`):** The #1 time sink in open-source voice stacks (`500–1,400 ms` saved in hands-free telephony), but **0 ms saved in PTT**—Oko’s key-up *is* an exact `0 ms`, `0%` false-cutoff oracle.
2. **Acoustic Barge-In / Echo Cancellation / Turn-Interruption Pipelines:** Crucial for full-duplex speakerphone calls; redundant in PTT because pressing the talk key already kills `Phonon` playback synchronously ([AppCoordinator.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/AppCoordinator.swift#L1257)).
3. **Prompt Caching (`prompt_cache_key`) Alone as a Latency Fix:** Essential for cost (`5×` cheaper / `83%` cached in Oko’s 20 Nov benchmark), but Oko’s own [REQUEST_PLAN.md](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/REQUEST_PLAN.md#L42) confirmed **cache hits barely moved first-word latency** compared to shrinking/pruning screenshots (`~530 ms` network+pre-inference + new image prefill still dominate).
4. **Drop-in Full-Duplex S2S Audio Models (`Moshi`, `PersonaPlex`):** Great `~200 ms` voice banter, wrong product—they discard Oko’s high-res screen context, shell/CUA tools, and `oko` canvas rendering while requiring heavy GPU hosting.
5. **Un-gated Speculative Word-by-Word LLM Generation (`PredGen` without Semantic Triggers):** `LTS-VoiceAgent` (`arXiv:2601.19952`) measured naive `PredGen` firing **59–177 forward passes per turn with a 98–99% rollback/discard rate**, which would burn through ChatGPT plan limits immediately and fails when crucial nouns/constraints land in the last second of speech.
6. **Blindly Front-Loading Tiny System-1 Routers:** `Fast Models, Slow Evidence` (`arXiv:2610.02267`, Oct 2026) proved small routers fail zero-shot model routing, flip `30%` of choices on prompt order, and yield only `4.3%` real latency savings after accounting for router pre-screen overhead unless tightly scoped.
7. **Generic Verbal Fillers & Mechanical Earcons:** Earcons do not improve perceived latency (`arXiv:2507.22352`), and fake conversational fillers do not satisfy `<1 s` *meaningful* response expectations.

---

## Practical Path to Sub-1-Second on Oko

1. **Immediate free SIWC wins (Options #1 + #2 + #3 + #4):** Ship `generate: false` / `previous_response_id` on [ModelSocket.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Agent/Transport/ModelSocket.swift), first-phrase `\n`/clause flushing in [BoundedSpeechPhrasePlanner.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/BoundedSpeechPhrasePlanner.swift), canvas `say()`/`add()` decoupling, `1280 q60` screenshots + inlined canvas cheat-sheet, and `Parakeet EOU 120M` streaming during hold. **Expected result on free SIWC:** ~**0.80–1.05 s** on no-tool screen turns and elimination of `11–13 s` skill-read & `3.3–5.0 s` canvas stalls.
2. **Breaking `<1.0 s` on *all* turns (including India + tools):** Pair that with **Option #5 (`Gemini 4 Live` paid tier via India edge POP)** for native audio+screen+async background thinking (**~0.55–0.95 s**), **or** keep SIWC free and add **Option #6 + #8** (local Apple Silicon `MLX` first responder for instant direct answers/truthful handoffs + read-only `Heartbeat Thinking` during `>1.5 s` holds).
