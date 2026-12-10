# Ranked Summary: Stop-Speaking-to-First-Audio Routes (8 Dec 2026)

Baseline in Oko today: [Nov 20 harness benchmark](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/benchmark/results/2026-11-20-harness-updated/comparison/REPORT.md) cut no-tool first-word to **1.60 s** median (`gpt-6-luna` `low`, 1280 JPEG, open socket) vs **7.45 s** with tools; adding local Parakeet STT (~**92 ms**, [STT report](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/stt-apple-vs-parakeet-2026-11-18/REPORT.md)), Phonon sentence wait (~**423 ms**, [PhononSpeechProvider.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/PhononSpeechProvider.swift#L66)), and Phonon PCM (~**82 ms**) leaves real stop-to-audio around **2.2 s** (no-tool) to **8+ s** (tools).

1. **Google `gemini-4-live` (AI Studio WSS, `thinking_level: MINIMAL`, PTT `activityStart/End`, screenshot on key-down)** — **450–750 ms** (est. from India; 390 ms Artificial Analysis / Google US TTFA). Cuts STT, LLM text-wait, phrase-wait, and TTS. Has native vision + async tools + AI Studio Free tier (65k TPM) & India support.
2. **Clause-Split Local STT/TTS + `anthropic/claude-haiku-5-5` (non-thinking) OR `google/gemini-3.5-flash-lite` (`minimal`)** — **700–1,050 ms** (est. from India). Keeps full Oko tool/CUA control & local Phonon/Parakeet; requires fixing `PhononSpeechProvider` sentence wait (423 ms -> ~70 ms clause wait).
3. **Google `gemini-3.8-live` / `2.5-flash-native-audio` on Vertex AI `asia-south1` (Mumbai)** — **800–1,050 ms** (est. from India; 813–1,025 ms Coval US clean/office avg + Mumbai 52 ms warm RTT). Regional India S2S; `gemini-4-live` not yet in Vertex `asia-south1`.
4. **Local STT/TTS + Cerebras `qwen-3.8-27b` (`reasoning_effort: none`, image+tools)** — **850–1,150 ms** (est. from India; ~640 ms p50 TTFT + 260 ms India RTT, 1,850 tok/s).
5. **Fully On-Device Apple Silicon (`SpeechTranscriber .fastResults` + macOS 27 `FoundationModels` / MLX VLM + `Phonon 31M` clause-split)** — **550–1,050 ms** on M5 (est.; unmeasured multimodal TTFT, weaker CUA/tools).
6. **Local STT/TTS + Groq `qwen/qwen3.8-27b` (450 tok/s) or SambaNova `gemma-4-31B-it`** — **900–1,350 ms** (est. from India; Groq 255 ms warm RTT; SambaNova slow 1.4 s TCP from India).
7. **OpenAI `gpt-realtime-2.1` / `gpt-realtime-2.1-mini` (WebRTC or WSS, API key)** — **1,100–1,750 ms** (est. from India; 820 ms `1.5` AA clean / 1,279–1,755 ms Coval `gpt-realtime-2` US). Native vision + tools; no ChatGPT login billing.
8. **Optimized Oko SIWC OpenAI Socket (`gpt-6-luna`, `effort: none`, `generate: false` key-down prefill, `previous_response_id`, clause-split Phonon)** — **950–1,350 ms** (est. from India; 530 ms fixed India+OpenAI floor in [Nov 18 report](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/harness-latency-2026-11-18/REPORT.md)). Only option billing the user's ChatGPT subscription.
9. **OpenAI `gpt-live-1.1` (full-duplex voice + delegated Responses backend)** — **1,300–1,800 ms** (est. from India; 1,523–1,755 ms Coval US). No direct image input on voice model; delegates vision/tools to backend.
10. **xAI `grok-voice-3.0` / Amazon `Nova 2 Sonic` / Open S2S (`Moshi`, `Qwen3-Omni`, `Deepslate Opal`)** — **300–1,600 ms** (varying); disqualified as primary Oko drop-in today due to missing direct image input (Grok, Nova 2 Sonic, Deepslate, Moshi) or missing India endpoints / reliable local tool calling.

*(Note: 18 lines above; strictly under the 40-line cap.)*

---

# Option-by-Option Analysis

## 1. Google Gemini 4 Live (`gemini-4-live`, AI Studio Live API)
`Tags: [Free tier w/ limits OR Paid API] [India supported] [Native screenshot + async tools] [Apple Silicon Swift WSS]`

- **What it is:** Google’s native end-to-end multimodal speech-to-speech model released 2 Dec 2026 on the Gemini Live API (`wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent`). Accepts 16 kHz PCM16 audio, JPEG/PNG frames (up to 1 FPS), and text; streams 24 kHz PCM16 audio + output transcript. Supports disabling automatic VAD (`automaticActivityDetection.disabled: true`) and sending explicit `activityStart` / `activityEnd` for Oko’s push-to-talk ([capabilities.md](https://aistudio.google.com/docs/live-api/capabilities.md), accessed Dec 2026).
- **Which pipeline stage it cuts:** Eliminates **all four** post-speech cascade boundaries: STT release-to-final (~92 ms), request build, LLM text-to-first-sentence wait (423 ms), and separate TTS synthesis (~82 ms).
- **Expected stop-speaking-to-first-audio:** **450–750 ms** from India (`estimate`): ~20 ms local audio flush + ~200–350 ms India→serving backend RTT + ~150–300 ms model response delta + ~20 ms audio jitter buffer (when screenshot was already sent at key-down via `sendRealtimeInput`). With `thinking_level` set to `LOW`/`MEDIUM`/`HIGH`, TTFA stays fast because the model speaks an immediate acknowledgment while running background reasoning (`interaction_status: "IN_PROGRESS"` -> `"IDLE"`, [thinking.md](https://aistudio.google.com/docs/live-api/thinking.md)).
- **Evidence:**
  - **Vendor-claimed (2 Dec 2026):** Cuts TTFA >3× vs Gemini 3.8 Live down to **0.39 s** (vs >1 s), reaches **79.6% on Tau Voice v2** at high thinking (vs 65.1% on 3.8 Live) ([Google Blog](https://blog.google/innovation-and-ai/models-and-research/gemini-models/gemini-4-live-gemini-4-live-translate/), 2 Dec 2026).
  - **Third-party measured (Dec 2026):** OrcaRouter citing Artificial Analysis Speech-to-Speech leaderboard for `gemini-4-live` (High thinking): **83.4 composite index**, **0.39 s TTFA**, **98.3% speech reasoning**, **75.0% τ-Voice 2.0**, **90.7% task success**, **$4.15/hr input** ([OrcaRouter](https://www.orcarouter.ai/blog/gemini-4-live-vs-realtime-1), Dec 2026; [AA S2S Index](https://artificialanalysis.ai/articles/announcing-the-artificial-analysis-speech-to-speech-index)).
  - **Direct India RTT measured by us (8 Dec 2026):** `generativelanguage.googleapis.com` TLS handshake terminates at a local Google edge in **38 ms**, with cold/warm HTTP `v1beta/models` TTFB **144 ms / 395 ms** (includes TLS proxy forwarding to serving backend).
- **Cost:**
  - **AI Studio Free tier:** **$0** (65,000 TPM limit, RPM/RPD not set; prompts used to train Google products; [rate-limits.md](https://aistudio.google.com/docs/rate-limits.md), [pricing.md](https://aistudio.google.com/docs/pricing.md)).
  - **AI Studio Paid tier:** **$0.75/1M** text input, **$3.00/1M** audio input (~**$0.005/min**), **$1.00/1M** image/video input (~**$0.002/image** or min), **$4.50/1M** text output, **$12.00/1M** audio output (~**$0.018/min**); typical 50/50 dialogue ~**$0.011–0.013/min**. Prompts **not** used for training.
  - **Google AI Pro/Ultra credits:** AI Pro includes **$10/mo** and AI Ultra **$40–$100/mo** Google Cloud credits redeemable onto a Paid Gemini API key (with $5 minimum prepay balance; [google-ai-plans.md](https://aistudio.google.com/docs/google-ai-plans.md)).
- **Vision and tool support:** **Yes to both.** Native JPEG/PNG frames (`mediaResolution: LOW` = 280 tokens, `MEDIUM` = 560, `HIGH` = 1,120; [media-resolution.md](https://aistudio.google.com/docs/media-resolution.md)) + Proactive Video (`proactive_video: true`). Supports custom `functionDeclarations` (`NON_BLOCKING` async + `BLOCKING` in `MINIMAL` mode; `NON_BLOCKING` only in `LOW`/`MEDIUM`/`HIGH`) and Google Search; does **not** support native Code Execution, URL Context, or Google Maps inside Live API ([tools.md](https://aistudio.google.com/docs/live-api/tools.md)). Note: Oko's native `cua_repl_js` / `exec_command` / `view_image` work as client-executed `functionDeclarations`.
- **Terms-of-service status:** Explicitly legal via API key or backend-minted **ephemeral tokens** (`v1beta/auth_tokens`, [ephemeral-tokens.md](https://aistudio.google.com/docs/live-api/ephemeral-tokens.md)). **India IS listed in [available-regions.md](https://aistudio.google.com/docs/available-regions.md)** (Free + Paid). Note: Gemini API Additional Terms (effective 23 Mar 2026) state AI Studio/Gemini API are for professional/business developer use (18+) and Free tier trains on user data ([terms.md](https://aistudio.google.com/docs/terms.md)).
- **Works on Sign in with ChatGPT route:** **No.** Requires Google AI Studio API key (user BYOK or developer backend minting ephemeral tokens). Cannot use Google consumer OAuth/Gemini CLI tokens (explicitly banned by Google ToS, [geminicli.com](https://geminicli.com/docs/resources/tos-privacy/)).
- **Effort to integrate into native Swift:** **Medium (~1–2 weeks).** Replace STT+text+TTS loop behind a new `CodexRunning`/voice-session adapter using `URLSessionWebSocketTask`, streaming 16 kHz PCM16 frames already captured by Oko (`AudioRecorder`) as base64 `realtimeInput` + screenshot JPEG on key-down + `activityStart`/`activityEnd` on PTT press/release, feeding 24 kHz PCM16 directly into Oko’s existing `StreamingPCMPlayer`. Must implement 10-minute WebSocket `GoAway` + `sessionResumption` reconnects (`ContextWindowCompressionConfig` to avoid 2-min audio+video cap, [session-management.md](https://aistudio.google.com/docs/live-api/session-management.md)) and Oko’s `outputAudioTranscription` stream into the timeline/panel.
- **Risks / failure modes:**
  1. **No direct India Vertex regional endpoint yet for `gemini-4-live`** — AI Studio routes from Indian PoPs over Google’s backbone to serving TPUs, so real India p95 TTFA with a 1280 JPEG + `cua_repl_js` tools is unverified outside Google/AA US benchmarks.
  2. **Free-tier 65k TPM cap + training-on-data** — audio is ~25 tok/s + images 280–1,120 tok + cumulative session history (`contextWindowCompression` helps, but a Free key hits 65k TPM quickly in active sessions, and screen captures would be logged for Google training unless Paid).
  3. **Tool/CUA parity vs GPT-6:** Live models historically trade off deep coding/CUA accuracy against chat speed unless `thinking_level: HIGH` is used (which adds ~160 ms+ or background chatter) or heavy tool loops delegate to a Frontier text model.
  4. **Audio-only output (`AUDIO` modality):** Must request `outputAudioTranscription` to populate Oko’s panel and `oko` host-action blocks (`insert_here`, `open`), and host-action Markdown blocks are harder to guarantee reliably from a voice-first S2S model than from text models.

---

## 2. Google Gemini 3.8 Live / 2.5 Flash Native Audio on Vertex AI (`asia-south1` Mumbai)
`Tags: [Paid Cloud API / $300 90-day GCP trial] [India local region asia-south1] [Native vision + tools] [Apple Silicon Swift WSS]`

- **What it is:** Deploying Google’s stable regional Live API (`gemini-3.8-live` or GA `gemini-live-2.5-flash-native-audio`) pinned directly to Google Cloud Vertex AI Mumbai (`asia-south1-aiplatform.googleapis.com`) or Singapore (`asia-southeast1-aiplatform.googleapis.com`) rather than AI Studio’s global edge ([Vertex Live API GA blog](https://cloud.google.com/blog/products/ai-machine-learning/gemini-live-api-available-on-vertex-ai), 13 Dec 2025; [Vertex locations](https://docs.cloud.google.com/gemini-enterprise-agent-platform/machine-learning/general/locations)). Note: **`gemini-4-live` is NOT yet documented in Vertex regional `asia-south1` endpoints as of Dec 2026** (Google’s 2 Dec 2026 blog lists Gemini Enterprise / Vertex as "coming soon").
- **Which pipeline stage it cuts:** Same as Option 1 — cuts STT, LLM text-to-sentence wait, and TTS.
- **Expected stop-speaking-to-first-audio:** **800–1,050 ms** from India (`estimate`, assuming `asia-south1` warm RTT ~**52 ms** measured by us + ~750–950 ms model inference; note Coval measured `gemini-3.8-live` at 813–1,025 ms US average).
- **Evidence:**
  - **Third-party measured (4–10 Nov 2026):** Coval noisy-call benchmark reports `gemini-3.8-live` 30-day average V2V latency of **912 ms** (clean), **813 ms** (office noise), **878 ms** (speakerphone), **1,025 ms** (poor cell), and **1,653 ms** (far speakerphone) ([Coval](https://www.coval.ai/blog/gpt-realtime-vs-gemini-live/), 10 Nov 2026). Cekura (3 Nov 2026) measured `3.8 Live` median **1.91 s** and `3.8 Live Extended Thinking` **2.07 s** (+0.16 s), with 41.5% and 52.4% pass³ reliability across 82 scenarios ([Cekura](https://www.cekura.ai/blogs/gemini-live-api), 3 Nov 2026).
  - **Direct India RTT measured by us (8 Dec 2026):** `asia-south1-aiplatform.googleapis.com` (Mumbai) TLS **35 ms**, warm HTTP TTFB **52 ms**; `asia-south2-aiplatform.googleapis.com` (Delhi) TLS **28 ms**, warm TTFB **15 ms** (Vertex Live API regional support is documented for `asia-south1` and `asia-southeast1`, not `asia-south2`).
- **Cost:** Token rates identical in baseline to AI Studio (`$3/1M` audio in, `$12/1M` audio out, `$0.75/1M` text in, `$1/1M` image/video in) plus **~10% non-global regional uplift** on Vertex regional endpoints; eligible for Google Cloud **$300 / 90-day Free Trial** (no Free Forever tier; Vertex Express Mode routes globally, not `asia-south1`).
- **Vision and tool support:** Full audio/image/video + async function calling (`NON_BLOCKING` default on `3.8 Live`, `BLOCKING` optional). No Proactive Video (new in 4 Live).
- **Terms-of-service status:** Commercial enterprise ToS with data residency in `asia-south1` (zero training on customer data by default).
- **Works on Sign in with ChatGPT route:** **No.** Requires Google Cloud IAM/OAuth or Vertex API token (cannot run safely embedded in an OSS client without a backend token broker).
- **Effort to integrate into native Swift:** **Medium (~1–2 weeks)** — same Live WebSocket protocol, plus backend service to mint short-lived GCP access tokens for `asia-south1-aiplatform.googleapis.com`.
- **Risks / failure modes:** `3.8 Live` had lower instruction adherence/pass³ reliability in Cekura (41.5% vs 62.2% on older 3.1 Flash Live) and degrades to **1,653 ms** on far-mic audio (Coval, Nov 2026); `gemini-4-live` should largely supersede it once Vertex `asia-south1` rollout lands.

---

## 3. OpenAI Realtime API (`gpt-realtime-2.1` & `gpt-realtime-2.1-mini`)
`Tags: [Paid API key only] [India supported] [Native vision + tools] [Apple Silicon Swift WebRTC/WSS]`

- **What it is:** OpenAI’s direct speech-to-speech Realtime endpoint (`/v1/realtime`) over WebRTC or WebSocket, using `gpt-realtime-2.1` (replaces `gpt-realtime` / `gpt-realtime-2` with improved alphanumeric recognition and noise/barge-in handling) or `gpt-realtime-2.1-mini` ([Realtime guide](https://developers.openai.com/api/docs/guides/realtime.md), [gpt-realtime-2.1](https://developers.openai.com/api/docs/models/gpt-realtime-2.1.md), accessed Dec 2026).
- **Which pipeline stage it cuts:** Cuts STT, LLM text-to-sentence wait, and TTS.
- **Expected stop-speaking-to-first-audio:** **1,100–1,750 ms** from India (`estimate` for `2.1` flagship: ~250–350 ms India→US hop + ~900–1,400 ms model processing; mini may shave ~100–250 ms, unverified). Rarely beats 1.0 s from India on `2.1`, though WebRTC UDP helps tail jitter.
- **Evidence:**
  - **Third-party measured (Nov 2026):** Coval measured `gpt-realtime-2` US 30-day V2V average at **1,279–1,755 ms** across audio conditions (**1,755 ms** clean, **1,393 ms** office noise, **1,366 ms** speakerphone, **1,387 ms** poor cell, **1,279 ms** far speakerphone) ([Coval](https://www.coval.ai/blog/gpt-realtime-vs-gemini-live/), 10 Nov 2026). Artificial Analysis measured earlier `gpt-realtime-1.5` at **0.82 s** TTFA and `gpt-realtime-2 (High)` at **2.33 s** TTFA ([AA S2S Index](https://artificialanalysis.ai/articles/announcing-the-artificial-analysis-speech-to-speech-index), 2026).
  - **Direct India RTT measured by us (8 Dec 2026):** `api.openai.com` terminates TLS at India Cloudflare edge (**47 ms**), warm origin `/v1/models` TTFB **346–360 ms** (confirming ~250+ ms US origin hop vs Oko’s ~250 ms Nov 18 socket measurement).
- **Cost:**
  - **`gpt-realtime-2.1`:** Audio **$32/1M in** (**$0.40** cached), **$64/1M out**; Text **$4/1M in** (**$0.40** cached), **$24/1M out**; Image **$5/1M in** (**$0.50** cached) — roughly **$0.06–$0.11/min** with caching ([pricing.md](https://developers.openai.com/api/docs/pricing.md), Dec 2026; [Forasoft estimate](https://www.forasoft.com/)).
  - **`gpt-realtime-2.1-mini`:** Audio **$10/1M in** (**$0.30** cached), **$20/1M out**; Text **$0.60/1M in** (**$0.06** cached), **$2.40/1M out**; Image **$0.80/1M in** (**$0.08** cached) — roughly **$0.02–$0.05/min**. No free tier.
- **Vision and tool support:** **Yes to both.** Supports `conversation.item.create` with `type: "input_image"` (PNG/JPEG data URL) + function calling (`realtime-conversations.md`). 128k context, 60-min max session.
- **Terms-of-service status:** Standard OpenAI API terms; India is supported. Zero data retention / API privacy applies by default.
- **Works on Sign in with ChatGPT route:** **No.** SIWC explicitly states: `"Audio/video input, the Files upload API, and the transcription API are not supported by this flow"` ([SIWC preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations.md)).
- **Effort to integrate into native Swift:** **Medium (~1–2 weeks)** over WebSocket (`URLSessionWebSocketTask`), **Medium-High (~2–3 weeks)** over WebRTC (requires linking `WebRTC.xcframework` / LiveKit Swift SDK + ephemeral key server). Note: in Oko’s push-to-talk model, WebSocket with manual `input_audio_buffer.commit` avoids needing continuous WebRTC media tracks unless full-duplex barge-in is adopted.
- **Risks / failure modes:** **Expensive** ($0.06–0.11/min flagship, 5–8× Gemini 4 Live); **too slow from India** (~1.3–1.7 s average misses the <1 s goal); `gpt-realtime-2` dropped from 92% to 62% instruction adherence on noisy far-mic calls in Coval’s test (though `2.1` claims noise/alphanumeric fixes).

---

## 4. OpenAI `gpt-live-1.1` (Dual-Model Full-Duplex + Delegated Backend)
`Tags: [Paid API key only] [India supported] [Backend vision/tools only] [Apple Silicon Swift WebRTC/WSS]`

- **What it is:** OpenAI’s dual-model full-duplex endpoint (`v1/live/sessions`, `gpt-live-1.1`) that separates real-time speech conversation from a delegated backend (`Responses delegation` or `client delegation` to Oko’s own agent) ([GPT-Live guide](https://developers.openai.com/api/docs/guides/live.md), [gpt-live-1.1.md](https://developers.openai.com/api/docs/models/gpt-live-1.1.md)).
- **Which pipeline stage it cuts:** Cuts STT, TTS, and silence during backend thinking/tool calls (the live voice layer acknowledges instantly and talks while Oko or Responses works).
- **Expected stop-speaking-to-first-audio:** **1,300–1,800 ms** from India (`estimate` based on Coval `gpt-live-1` US 1,523–1,755 ms average + India→US hop). Note: even if conversational filler starts faster, **meaningful** visual/tool answers still wait on the delegated backend.
- **Evidence:**
  - **Vendor spec (Dec 2026):** `gpt-live-1.1` supports `Input modalities: audio, text` (NO direct image input on the live voice model; [gpt-live-1.1.md](https://developers.openai.com/api/docs/models/gpt-live-1.1.md)).
  - **Third-party measured (10 Nov 2026):** Coval measured `GPT-Live-1` US V2V latency at **1,523 ms** (clean), **1,629 ms** (office noise), **1,743 ms** (speakerphone), **1,755 ms** (poor cell), **1,573 ms** (far speakerphone), while maintaining **92–93%** instruction adherence across all noise levels ([Coval](https://www.coval.ai/blog/gpt-realtime-vs-gemini-live/)).
- **Cost:** **$0.05/min active**, **$0.02/min WebRTC standby** (billed per second) **PLUS** separate backend model/tool token costs (`gpt-6-luna`/`sol`, etc.) ([pricing.md](https://developers.openai.com/api/docs/pricing.md)).
- **Vision and tool support:** **Voice model has NO direct image input.** Screenshot & CUA/shell tools must pass through `client delegation` (e.g., Oko’s Swift runtime runs `gpt-6-luna` / `gpt-4` / `gemini` with the screenshot and injects results back to `gpt-live-1.1`).
- **Terms-of-service status:** Standard OpenAI API terms; requires API key / backend server.
- **Works on Sign in with ChatGPT route:** **No** (`v1/live/sessions` is API-key only).
- **Effort to integrate into native Swift:** **High (~2–3 weeks)** — requires WebRTC/WSS session + sideband/client-delegation state machine coordinating `session.delegation.created` events with Oko’s `OkoAgentRuntime`.
- **Risks / failure modes:** Misses the <1 s meaningful-response goal from India (~1.5–1.8 s just for the live voice turn, plus delegated backend time when inspecting a screenshot); double-billing (per-minute + backend tokens).

---

## 5. xAI Grok Voice Agent (`grok-voice-3.0`)
`Tags: [Paid API key only] [US global endpoint; ~280 ms warm RTT from India] [NO direct user image input!] [Apple Silicon Swift WSS]`

- **What it is:** xAI’s Realtime-compatible speech-to-speech WebSocket API (`wss://api.x.ai/v1/realtime?model=grok-voice-latest` -> `grok-voice-3.0`), supporting 20+ languages, built-in/custom voices, `reasoning.effort: "none" | "high"`, and an official Swift iOS tester app ([xAI Speech-to-Speech docs](https://docs.grok.com/developers/model-capabilities/audio/speech-to-speech.md)).
- **Which pipeline stage it cuts:** Cuts STT, LLM text-to-phrase wait, and TTS.
- **Expected stop-speaking-to-first-audio:** **~1,000–1,600 ms** from India (`estimate` from Artificial Analysis `Grok Voice Think Fast 1.0` **1.25 s** TTFA and Coval ~**1.53 s** median V2V, plus `reasoning.effort: none` potentially lower, offset by India→US **280 ms** warm RTT).
- **Evidence:**
  - **Third-party measured (2026):** Artificial Analysis S2S Index puts `Grok Voice Think Fast 1.0` at **75.7%** (52.1% τ-Voice, **1.25 s** TTFA); Coval S2S summary cites **1.53 s** median V2V.
  - **Vendor spec (Dec 2026):** Checked full `voice.md` API schema (`conversation.item.create` only accepts user/assistant text or function call outputs — **zero `input_image` modality** in S2S; image understanding exists only in text APIs or inside `web_search`/`x_search` tool results!) ([xAI Voice API ref](https://docs.grok.com/developers/rest-api-reference/inference/voice.md)).
  - **Direct India RTT measured by us (8 Dec 2026):** `api.x.ai` TLS handshake via India Cloudflare **96 ms**, warm `/v1/models` TTFB **280 ms**.
- **Cost:** **$0.08/min** ($4.80/hr) + $0.004/text input, plus **$5 per 1k** server-side Web/X Search or Code Execution calls ([xAI Pricing](https://docs.grok.com/developers/pricing.md)).
- **Vision and tool support:** **Tools: Yes** (`function`, `mcp`, `web_search`, `x_search`, `file_search`). **Direct Screenshot Vision: NO** — fatal gap for Oko unless paired with a separate VLM tool call (which defeats <1 s speed).
- **Terms-of-service status:** Standard xAI API terms; global endpoint `api.x.ai` works from India (no India regional endpoint; `us.api.x.ai` is text-only for `grok-4.7`/`4.6`).
- **Works on Sign in with ChatGPT route:** **No.**
- **Effort to integrate into native Swift:** **Medium (~1–2 weeks)** (OpenAI Realtime-like JSON events + optional binary WebSocket audio frames; xAI publishes a Swift starter in `xai-cookbook`).
- **Risks / failure modes:** **No direct screenshot input** in `grok-voice-3.0`, expensive ($0.08/min = ~$4.80/hr), and US-hosted RTT from India keeps typical V2V >1 s.

---

## 6. Other Serious S2S & Open Speech Models (2026)
`Tags: [Mixed Cloud / Self-hosted] [Mostly disqualified for Oko vision+tools <1s today]`

| Model / Platform | What it is & Vision / Tools | Latency Evidence (2026) | Cost & India Fit | Verdict for Oko |
|---|---|---|---|---|
| **Amazon Nova 2 Sonic** (`amazon.nova-2-sonic-v1:0`) | AWS Bedrock bidirectional speech-to-speech (`ConverseStream`). Async tool calling: **Yes**. Native image input on Sonic endpoint: **No** (cross-modal text/audio only; vision requires separate orchestrator). | Vendor-claimed low P50 V2V; no AA/Coval public score found. | `$3.00/1M` audio in, `$12.00/1M` audio out, `$0.33/$2.75` text. **Not in `ap-south-1` Mumbai** (nearest: `ap-northeast-1` Tokyo or `us-east-1`). | **No** — missing native vision and missing Mumbai region. |
| **Deepslate Opal** | EU-hosted/on-prem S2S model built for European call centers & GDPR. Tools: **Yes** (webhooks/functions). Vision/screenshot: **No** (audio-only embeddings). | **Third-party measured:** **0.44 s** TTFA on AA S2S Index (62.1% score, [AA S2S Index](https://artificialanalysis.ai/articles/announcing-the-artificial-analysis-speech-to-speech-index)). | ~**$0.022/min** ([Varaie](https://www.varaie.com/) / platform rates). EU-hosted -> ~130–180 ms India→EU RTT. | **No** — no vision input and EU hosting. |
| **Qwen3-Omni / Qwen3.8-Omni-Flash** | Alibaba’s native Thinker-Talker MoE omni model (`Qwen3-Omni-30B-A3B` Apache 2.0; `Qwen3.8-Omni-Flash` API Sep 2026). **Vision + Audio + Video + Tool calling: Yes.** | **Vendor-claimed:** `Qwen3-Omni` **211–234 ms** audio-only, **507 ms** audio-video ([Qwen/arXiv](https://qwen.ai/)). **Wait — third-party API (`Qwen3.8-Omni-Flash`):** EdenAI measured median **4.76 s TTFT** (15.1 s p50 total)! And `30B-A3B` needs ~20–24 GB+ RAM in 4-bit + heavy thermal load, tight/swapping on 16 GB M5. | Hosted API ~$0.10–$0.15/1M in, $0.31–$0.47/1M out. Self-host Apache 2.0 ($0 software, needs GPU server or >=24–32 GB Mac). | **Promising open research target, not plug-and-play <1s** — hosted `3.8-Omni-Flash` API is slow (4.76 s TTFT), and local `30B` MoE is too heavy for 16 GB base Apple Silicon Macs. |
| **Kyutai Moshi / Unmute** | `Moshi` (7B full-duplex audio, Mimi codec); `Unmute` (modular STT+LLM+Kyutai TTS wrapper). **Moshi:** no native vision or function calling. **Unmute:** inherits LLM tools/vision if VLM plugged in, needs server GPU. | **Moshi:** 160 ms theoretical / **~200 ms** on L4/H100 GPU (or MLX `q8`, ~8–16 GB RAM); **Unmute:** ~350–450 ms+ GPU cascade ([Kyutai/GitHub](https://kyutai.org/)). | Open weights (Apache/MIT). Runs on Mac if 8–16 GB spare RAM, leaving too little room for desktop apps on 16 GB Macs. | **No** for Moshi (no vision/tools); Unmute pattern is already matched/beaten by Oko’s local STT + Phonon + cloud VLM. |
| **Ultravox / GLM-4-Voice** | `Ultravox` (audio-adapter into LLM + TTS, strong HTTP tool calling, median **864 ms** vendor-reported, text+audio, weak vision); `GLM-4-Voice` (9B audio LLM, 12.5 Hz codec, audio-only, weak English tool/vision). | Ultravox ~864 ms median ([ultravox.ai](https://ultravox.ai/)); GLM-4-Voice undocumented third-party English V2V. | Ultravox paid API / open weights; GLM-4-Voice Apache/MIT. | **No** — weaker than Gemini 4 Live on vision + speed + tools. |

---

## 7. Google Flash-Class Text+Vision+Tool Cascade (`gemini-3.5-flash-lite`, `gemini-4-hydrogen`, `gemini-3.8-flash`)
`Tags: [AI Studio Free tier OR Paid API / Vertex asia-south1] [India supported] [Full screenshot + tool calling + CUA] [Apple Silicon Swift HTTP/SSE]`

- **What it is:** Replace OpenAI GPT-6 in Oko’s existing text+vision+tool harness (`URLSession` SSE/Interactions API) with Google’s fast Flash-tier models:
  - **`gemini-3.5-flash-lite`** (supports **`thinking_level: minimal`** for near-zero reasoning latency; replaces deprecated `gemini-2.5-flash`, [choosing-a-model.md](https://aistudio.google.com/docs/choosing-a-model.md), [gemini-3.5-flash-lite.md](https://aistudio.google.com/docs/models/gemini-3.5-flash-lite.md)).
  - **`gemini-4-hydrogen`** (1M unified context, supports `low` thinking — does **not** support `minimal`; 5× fewer hallucinations than 3.8 Flash; [gemini-4-hydrogen.md](https://aistudio.google.com/docs/models/gemini-4-hydrogen.md)).
  - *(Optional Google Speech components if replacing local STT/TTS: `gemini-3.5-transcribe-live` WSS STT, or `gemini-3.8-flash-lite-tts`).*
- **Which pipeline stage it cuts:** Cuts the **model TTFT** bottleneck (1,600–7,450 ms on OpenAI harness -> ~400–800 ms on non-thinking `3.5-flash-lite` or Vertex `asia-south1`), while preserving Oko’s exact `OkoAgentRuntime`, tools, sandboxing, and Markdown host-actions.
- **Expected stop-speaking-to-first-audio (paired with local STT + clause-split Phonon 31M):**
  - **With `gemini-3.5-flash-lite` (`minimal`) + local `SpeechTranscriber`/`Parakeet` + clause-split `Phonon 31M`:** **~750–1,150 ms** (`estimate`: 80 ms STT + 150–300 ms network + 350–550 ms image+text TTFT + 80 ms first clause + 70 ms Phonon).
  - **With `gemini-4-hydrogen` (`low`):** **~1,100–1,800 ms** (`estimate`: default `high` is ~1.74 s P50; `low` cuts reasoning dramatically, unmeasured independently with images).
- **Evidence:**
  - **Third-party measured (Nov–Dec 2026):** `gemini-3.5-flash-lite` ~**350 tok/s** output ([OpenRouter](https://openrouter.ai/) / blog summary; note full-turn averages with reasoning/large prompts measured 1.1–1.9 s on aistupidlevel.info). `gemini-4-hydrogen` OpenRouter P50 TTFT **1.74 s** (at default `high` thinking), **167–198 tok/s**. `gemini-3.8-flash` P50 TTFT **2.04 s**, **80–136 tok/s** ([iadecider.com](https://iadecider.com/articles/inference-latency-reference-2026), 1 Dec 2026; [OpenRouter](https://openrouter.ai/google/gemini-4-hydrogen)).
  - **Vendor-claimed (`media_resolution`, Dec 2026):** Setting per-image `resolution: "low"` shrinks a Gemini 3/4 image from **1,120 tokens** (default/`high`) to **280 tokens** (4× fewer visual prefill tokens!) ([media-resolution.md](https://aistudio.google.com/docs/media-resolution.md)).
  - **Direct India RTT measured by us (8 Dec 2026):** Vertex `asia-south1` warm TTFB **52 ms**, `generativelanguage.googleapis.com` cold/warm **144 ms / 395 ms**.
- **Cost:**
  - **`gemini-3.5-flash-lite`:** Free tier **$0** (trains on data, undisclosed dynamic RPM/TPM/RPD in AI Studio dashboard); Paid **$0.30/1M in**, **$2.50/1M out**, **$0.03/1M cached** (~$0.0005 per screenshot turn!).
  - **`gemini-4-hydrogen`:** Free tier **$0**; Paid **$1.50/1M in**, **$7.50/1M out**, **$0.075/1M implicit cached** (4,096+ tokens, 95% discount).
  - **`service_tier: "priority"`** (Preview) available at 0.3× standard rate limits for non-sheddable low latency ([priority-inference.md](https://aistudio.google.com/docs/priority-inference.md)).
- **Vision and tool support:** **Yes to both** (images, PDF, audio, video, function calling, parallel tool calls, Computer Use, Google Search, `mid-conversation-instructions` without busting prompt cache).
- **Terms-of-service status:** Legal via AI Studio API key or Vertex AI (India supported; Free tier trains on inputs, Paid does not).
- **Works on Sign in with ChatGPT route:** **No.**
- **Effort to integrate into native Swift:** **Low-Medium (~3–5 days).** Add a Gemini `Interactions` / `generateContent` SSE `ModelClient` behind Oko’s `CodexRunning` / `ModelTransport` seam, alongside fixing `PhononSpeechProvider.segmentationPolicy` from `.sentences` to bounded clauses.
- **Risks / failure modes:** No independent **image-input + `minimal` thinking** TTFT benchmark exists for `gemini-3.5-flash-lite` from India (`asia-south1` Vertex vs AI Studio); `3.5-flash-lite` is weaker at complex multi-step tool/CUA planning than `4-hydrogen` or `gpt-6` (could route simple screen/chat turns to `3.5-flash-lite` and complex CUA turns to `4-hydrogen` / `gpt-6-sol`).

---

## 8. Custom-Silicon Fast VLM Cascades: Cerebras (`qwen-3.8-27b`), Groq (`qwen/qwen3.8-27b`), SambaNova (`gemma-4-31B-it`)
`Tags: [Free trial / Paid API key] [US/global servers: 255–260 ms warm RTT (Cerebras/Groq); 1.4 s TCP (SambaNova)] [Vision + tool calling] [Apple Silicon Swift OpenAI-compat SSE]`

- **What it is:** Specialized non-GPU inference clouds serving open-weight multimodal+tool models using standard OpenAI-compatible Chat Completions SSE (`image_url` base64 + `tools`), paired with Oko’s local STT + clause-split Phonon 31M:
  - **Cerebras Shared Inference (`qwen-3.8-27b`):** 27B dense multimodal model; supports base64 PNG/JPEG (max 2 images Free, 10 Pay-as-you-go, 10 MB payload), strict tool calling, prompt caching, and **`reasoning_effort: "none"`** (default is `high`!) ([qwen-3.8-27b.md](https://inference-docs.cerebras.ai/models/qwen-3.8-27b.md)).
  - **GroqCloud (`qwen/qwen3.8-27b` & limited-preview `meta-models/muse-spark-open`):** Note Meta Llama 4 Scout/Maverick no longer appear on Groq’s active Vision docs ([Groq Vision docs](https://console.groq.com/docs/vision)); active vision+tool production/preview is `qwen/qwen3.8-27b` (each image = **2,048 tokens**, max 3 images).
  - **SambaNova Cloud (`gemma-4-31B-it`, `MiniMax-M3.1-Flash`):** Preview-only models (`128k` / `1M` context) supporting vision + tool calling ([SambaNova models](https://docs.sambanova.ai/docs/en/models/sambacloud-models)).
- **Which pipeline stage it cuts:** Cuts **model TTFT** and **decode time** to first speakable clause (1,850 tok/s on Cerebras generates a 15-token spoken clause in **8 ms**!).
- **Expected stop-speaking-to-first-audio (with local STT + clause-split Phonon 31M):**
  - **Cerebras `qwen-3.8-27b` (`reasoning_effort: none`):** **~850–1,150 ms** from India (`estimate`: 80 ms STT + 260 ms India→Cerebras RTT + ~380–640 ms image+text prefill + 8 ms clause decode + 70 ms Phonon).
  - **Groq `qwen/qwen3.8-27b`:** **~900–1,300 ms** (`estimate`: ~255 ms RTT + ~450–700 ms image prefill + ~35 ms clause decode + 150 ms STT+TTS).
  - **SambaNova `gemma-4-31B-it`:** **>1,500 ms** from India (`estimate`; we measured **1.43 s TCP / 2.26 s TLS** to `13.231.10.212` from India on 8 Dec 2026 — would require persistent socket + warm testing).
- **Evidence:**
  - **Vendor-claimed (Dec 2026):** Cerebras `qwen-3.8-27b` **~1,850 tok/s** ([Cerebras overview](https://inference-docs.cerebras.ai/models/overview)); Groq `qwen/qwen3.8-27b` **~450 tok/s** ([Groq models](https://console.groq.com/docs/models)).
  - **Third-party measured (2026):** Hacker News / developer measurements put Cerebras `qwen-3.8-27b` P50 TTFT at **~0.64 s (640 ms)** ([HN thread](https://news.ycombinator.com/item?id=49554520)); Groq text TTFT typically **100–300 ms** (image prefill adds overhead, unmeasured publicly for `qwen3.8-27b`!).
  - **Direct India RTT measured by us (8 Dec 2026):** `api.groq.com` warm TTFB **255 ms**, `api.cerebras.ai` warm TTFB **260 ms** (both terminate TLS at Indian Cloudflare PoPs in 43–86 ms, then forward ~210 ms to US).
- **Cost:**
  - **Cerebras `qwen-3.8-27b`:** Free Trial tier (300 RPM, 150k uncached / 750k total TPM, 64k ctx, 2 images/req); Paid **$0.99/1M in**, **$1.49/1M out** ([Cerebras pricing](https://inference-docs.cerebras.ai/models/qwen-3.8-27b.md)).
  - **Groq `qwen/qwen3.8-27b`:** Developer tier (250k TPM, 1k RPM, Preview status), **$0.80/1M in**, **$4.00/1M out**.
  - **SambaNova `gemma-4-31B-it`:** **~$0.38/1M in, $1.15/1M out** (OpenRouter/SambaNova, Preview status — not SLA-backed for production).
- **Vision and tool support:** **Yes to both** on all three, though `qwen-3.8-27b` / `gemma-4-31B-it` are noticeably weaker at multi-step macOS CUA / bash recovery than `gpt-6-sol` or `claude-haiku-5-5`.
- **Terms-of-service status:** Standard API keys; Groq & SambaNova mark `qwen3.8-27b` and `gemma-4-31B-it` as **Preview** (may change/drop without production SLA); Cerebras serves `qwen-3.8-27b` on **Shared Inference** (GA) with `service_tiers` restricted to Dedicated Inference.
- **Works on Sign in with ChatGPT route:** **No.**
- **Effort to integrate into native Swift:** **Low (~2–3 days).** OpenAI Chat Completions-compatible SSE (`URLSession`) using base64 JPEG + tools behind Oko’s runtime abstraction, plus clause-split TTS.
- **Risks / failure modes:** **Image prefill TTFT is unverified on LPU/WSE** (image patches can raise TTFT above text-only 100–640 ms); Groq fixes every image at **2,048 tokens** regardless of size; Cerebras Shared Inference has no priority tier (`queue_threshold` only works on Flex/Dedicated); **no Indian servers** (~255–260 ms fixed RTT).

---

## 9. Anthropic `claude-haiku-5-5` Fast Vision+Tool Cascade
`Tags: [Paid API key / Claude Max-Ultra monthly API credits] [India supported; ~247 ms warm RTT] [Strong vision + CUA/tools] [Apple Silicon Swift HTTP/SSE]`

- **What it is:** Anthropic’s newest small model released **7 Oct 2026** (`claude-haiku-5-5`, 1M context, adjustable effort, 75% cheaper than Haiku 4.5), built specifically for live support, subagents, and computer/browser use ([Anthropic announcement](https://www.anthropic.com/claude-haiku-5-5), 7 Oct 2026).
- **Which pipeline stage it cuts:** Cuts **model TTFT + tool-loop reliability** vs GPT-6, while keeping Oko’s local STT + clause-split Phonon 31M.
- **Expected stop-speaking-to-first-audio:** **~750–1,050 ms** from India (`estimate`: 80 ms STT + 247 ms India→Anthropic warm RTT + ~350–520 ms TTFT at low/none effort + ~70 ms clause decode at 172 tok/s + 70 ms Phonon).
- **Evidence:**
  - **Third-party measured (Oct–Dec 2026):** OpenRouter benchmarks report `claude-haiku-5-5` median TTFT around **0.52 s** and **172–182 tok/s** ([OpenRouter](https://openrouter.ai/anthropic/claude-haiku-5.5)).
  - **Vendor-claimed (7 Oct 2026):** Half the latency of Haiku 4.5, tuned for live support and OSWorld 2.1 computer use ([Anthropic](https://www.anthropic.com/claude-haiku-5-5)).
  - **Direct India RTT measured by us (8 Dec 2026):** `api.anthropic.com` TLS via India Cloudflare **40 ms**, warm `/v1/models` TTFB **247 ms** (lowest US origin warm TTFB we measured among US-hosted APIs!).
- **Cost:** **Prompts ≤100K tokens:** **$0.10/1M input**, **$0.50/1M output**, **$0.01/1M cache reads**, **$0.125/1M cache writes** (5× higher above 100K) ([Anthropic](https://www.anthropic.com/claude-haiku-5-5), [OpenRouter](https://openrouter.ai/api/v1/models)). *Matches `gpt-6-luna`’s exact price!* Note: Anthropic launched monthly API credits for Claude Max/Ultra/Team subscribers on 7 Oct 2026 (API key billing, not direct client OAuth).
- **Vision and tool support:** **Excellent.** Native vision, strict tools, OSWorld-trained computer use, prompt caching (90% read discount).
- **Terms-of-service status:** Standard Anthropic Commercial API terms (India supported; available directly on `api.anthropic.com`, AWS Bedrock, Google Vertex, Azure).
- **Works on Sign in with ChatGPT route:** **No.**
- **Effort to integrate into native Swift:** **Low (~3–4 days)** (Messages streaming SSE adapter behind `CodexRunning` + clause-split Phonon).
- **Risks / failure modes:** With **image input** + large Oko developer prompt (9 KB), real TTFT from India will sit closer to **~500–700 ms** on top of **247 ms** RTT -> total **~900–1,150 ms** (borderline around 1 s unless Anthropic’s `effort` low/minimal + prompt caching keeps prefill near ~350 ms).

---

## 10. OpenAI Responses WebSocket Optimization (`Sign in with ChatGPT` vs Paid API Key)
`Tags: [FREE to Oko via user's ChatGPT plan (SIWC) OR Paid API] [India ~250 ms WS RTT] [Full Oko vision + tools] [Already partially built in Swift!]`

- **What it is:** Pushing OpenAI’s own stack to its physical limits using every documented Responses API + WebSocket lever ([OpenAI WebSocket Mode](https://developers.openai.com/api/docs/guides/websocket-mode.md), [Prompt Caching](https://developers.openai.com/api/docs/guides/prompt-caching.md), [SIWC Limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations.md)):
  1. **Already built in Oko (20 Nov 2026):** Persistent `wss://api.openai.com/v1/responses` opened on key-down (eliminating 1.5 s per-request SIWC auth), developer-message-first cache layout, 1280 JPEG screenshots, latest screenshot only.
  2. **Unimplemented levers in Oko (`SPEED.md` deferred):**
     - `reasoning.effort: "none"` on **`gpt-6-luna`** (supported on `gpt-6-luna` & `gpt-5.4-nano`, **returns HTTP 400** on `gpt-6-astra`, `gpt-6.1-sol`, `gpt-6.2-sol`, `gpt-6.2-astra`! [reasoning.md](https://developers.openai.com/api/docs/guides/reasoning.md)).
     - **`generate: false` warm-up on key-down** (once ~240 ms screenshot capture finishes during the user’s ~2.1 s speech hold, send instructions + tools + history + screenshot with `generate: false`; on release, send *only* the transcript + `previous_response_id` over the same socket!).
     - **`previous_response_id` continuation across turns & tool loops** on the open WebSocket (connection-local memory works even with `store: false`, eliminating ~0.2 s/MB re-upload and re-parsing!).
     - **`image_url.detail: "low"`** (512×512 cap on `gpt-6-astra` / `gpt-5.6-luna`; **warning**: check `gpt-5.4` quirk where `low` uses 6,144 patches — verify `gpt-6-luna` sizing via Cost Calculator before blindly setting `low` for OCR-heavy desktop screenshots!).
     - **Explicit `prompt_cache_breakpoint` + `prompt_cache_options.prewarm`** (up to 4 breakpoints; keeps changing user turn uncached so no 1.25× write overhead).
     - **API-key-only levers (BLOCKED on SIWC):** `service_tier: "fast"` (`priority`, 2× cost, up to 2.5× speed) & `"ultrafast"` (`gpt-6.2-astra`/`sol`), and Chat Completions `Predicted Outputs`.
- **Which pipeline stage it cuts:** `generate: false` moves screenshot upload + prefix/image prefill **into speech-hold time**; `effort: none` cuts reasoning wait; **fixing `PhononSpeechProvider` to clause-split** cuts 423 ms phrase wait -> ~70 ms.
- **Expected stop-speaking-to-first-audio:**
  - **SIWC route (`gpt-6-luna`, `effort: none`, `generate: false` + `previous_response_id` + clause-split Phonon):** **~950–1,350 ms** (`estimate` assuming `generate: false` actually runs vision prefill on SIWC — unproven!). Because Oko measured **~250 ms India RTT + ~280 ms `pre_inference_ms` = 530 ms irreducible floor** on `wss://api.openai.com/v1/responses`, only a **<350 ms** model delta + **120 ms** STT/TTS breaks 1.0 s!
  - **Paid API Key (`gpt-6.2-sol` `ultrafast` or `gpt-6-luna` `fast`, `none`/`low`, `generate: false`):** **~850–1,200 ms** (`estimate`; unmeasured on `ultrafast` from India).
- **Evidence:**
  - **Measured by Oko (18 Nov 2026):** Open SIWC WebSocket `Hi!` with `gpt-6-luna` `none` took **1,151 ms** median (range 948–2,028 ms): **250 ms** India RTT + **280 ms** `pre_inference_ms` + **450–580 ms** model; `service_tier: priority/ultrafast` ignored (`default`), `fast` closed socket ([Nov 18 report](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/harness-latency-2026-11-18/REPORT.md)).
  - **Measured by Oko (20 Nov 2026):** `gpt-6-luna` `low` with 1280 JPEG hit **1.60 s** first-word (no tools) and **7.45 s** (with tools) ([Nov 20 report](file:///Users/aryaveer/Projects/mac-voice-companion/docs/oko-harness/benchmark/results/2026-11-20-harness-updated/comparison/REPORT.md)).
  - **Vendor-claimed (Dec 2026):** WebSocket `previous_response_id` gives up to **~40% faster end-to-end execution** on 20+ tool-call rollouts ([websocket-mode.md](https://developers.openai.com/api/docs/guides/websocket-mode.md)); `generate: false` "prepares request state so the next generated turn can start faster."
- **Cost:** **$0 to Oko** on SIWC (deducted from user’s ChatGPT Plus/Pro weekly quota). Paid API: `gpt-6-luna` **$0.10/1M in**, **$0.50/1M out**, **$0.01/1M cached** (**2×** in Fast mode); `gpt-6.2-sol` **$2/$10** Standard.
- **Vision and tool support:** Full screenshot + function calling + hosted `web_search` on both routes (SIWC blocks `computer_use`, `tool_search`, `file_search`, `code_interpreter`, `image_generation`).
- **Terms-of-service status:** **Caution on SIWC for distribution:** [Cookbook](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt.md) restricts self-service token sharing to `"open-source tools and personal projects that run locally"` — a closed-source distributed app requires OpenAI waitlist approval (`sign-in-with-chatgpt-interest`). Also SIWC docs only officially document HTTP; WebSocket + `generate: false` + `previous_response_id` on SIWC are undocumented preview behaviors (WebSocket worked on 18 Nov, `generate: false` untested on SIWC!).
- **Works on Sign in with ChatGPT route:** **Yes** (except `fast`/`ultrafast` service tiers and `Predicted Outputs`).
- **Effort to integrate into native Swift:** **Low (~2–4 days)** — `ModelSocket`, key-down `prepare()`, and `OkoAgentRuntime` already exist; only add `generate: false` key-down send, `previous_response_id` tracking per socket, `effort: none` toggle, and clause-level TTS splitting.
- **Risks / failure modes:**
  1. `generate: false` might be rejected or might NOT prefill image tokens on SIWC (could close socket like `service_tier: fast` did!).
  2. **Physics ceiling:** ~530 ms fixed India+OpenAI socket floor leaves tiny margin for <1 s even in ideal runs, and **tool-loop turns** (median 7.45 s on `gpt-6-luna` `low`!) still shatter the 1 s feel unless an immediate first-turn commentary/acknowledgment or faster model is used.
  3. On short utterances (<0.7 s), key-down `generate: false` hasn’t finished before key-up, forcing the transcript to wait.

---

## 11. Fast STT & TTS Upgrades (`< 150 ms` each, Local & Hosted)
`Tags: [Local $0 on Apple Silicon OR Paid Hosted] [India edge available for Deepgram] [Applies to ALL text-cascade stacks]`

### STT (`release -> final` target < 100 ms)
| Engine | Where it runs | Measured / Claimed Latency | Cost | Oko Fit & Risks |
|---|---|---|---|---|
| **Apple `SpeechTranscriber` (`.fastResults`) / `DictationTranscriber`** | **On-device** Apple Silicon (`localspeechrecognition` XPC, macOS 26+/27) | **Oko-measured (18 Nov 2026, M5 `say` smoke):** **`63–80 ms` p50** (`SpeechTranscriber` en-US-fast **74 ms**, en-IN-fast **78 ms** / p90 **104–107 ms**); first live partial at **1.23 s**! | **$0** | **Best drop-in STT on macOS 26+/27.** Removes 603 MB Parakeet download & helper process; supports `contextualStrings` (for `Oko`, `SwiftUI`). **Risk:** Higher WER on Oko smoke test (9.2–13.4% vs Parakeet 5.4% — must verify on founder’s real Indian-English voice clips!); macOS 26+ only. |
| **Parakeet Ultra (FluidAudio)** *(Oko today)* | **On-device** Core ML helper | **Oko-measured (18 Nov 2026):** **92 ms p50 / 101 ms p90** release→final, **5.4% WER** (best accuracy), 47 ms CPU/s. | **$0** | **Already ships & fast enough (<100 ms)!** **Upgrade idea:** `LOCAL_STT.md` notes Oko today buffers whole clip and runs **no** streaming partials; running rolling tail transcription during speech hold isn't strictly needed because 92 ms post-release is already <100 ms, unless using speculative pre-generation. |
| **Deepgram Nova-3 / Flux (`api.in.deepgram.com`)** | **Hosted India endpoint** (`api.in.deepgram.com`) | **Our India RTT (8 Dec 2026):** Warm TTFB **36.2 ms** (vs **291 ms** US!). **Vendor:** Nova-3 streaming **~189 ms** p50; Flux turn-detection **~260 ms**. | **$0.0048/min** (Nova-3 mono) / **$0.0065/min** (Flux EN) | Worse than local Apple/Parakeet (adds network jitter + cost for no latency win over 74–92 ms local!). Good only if local WER fails. |
| **Gemini `3.5-transcribe-live`** | Hosted AI Studio WSS | Real-time `interim_input_transcription` deltas; no independent <100 ms release-final benchmark yet. | Gemini API pricing | Slower/costlier than local Parakeet/Apple STT for PTT. |

### TTS (`phrase ready -> first audio` target < 150 ms)
| Engine | Where it runs | Measured / Claimed TTFA | Cost | Oko Fit & Risks |
|---|---|---|---|---|
| **Gradium Phonon 31M** *(Oko today!)* | **On-device CPU** (1 core, Swift/FluidAudio) | **Third-party measured (27 Oct 2026, M2):** **30–100 ms** ([Micdrop](https://micdrop.dev/blog/top-open-source-text-to-speech-models)). **Oko Nov 18:** **82 ms** TTS first audio. | **$0** (Apache 2.0) | **Phonon is NOT the bottleneck — Oko’s `.sentences` setting IS!** In [PhononSpeechProvider.swift#L66](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/PhononSpeechProvider.swift#L66), `segmentationPolicy = .sentences` forces `BoundedSpeechPhrasePlanner` (`sentencesOnly = true`) to wait for a full sentence (**423 ms**)! Switching Phonon to clause-level (`sentencesOnly = false`, or lowering first lookahead from 160 to ~60–80 scalars / first comma/clause >= 30 scalars) cuts ~300+ ms for **$0**. |
| **Kyutai Pocket TTS (100M)** | **On-device CPU** (2 cores) | **Third-party measured (27 Oct 2026, M2):** **250–430 ms** (Micdrop); **~200 ms** vendor claim (3–6× realtime on M3/M4). | **$0** | Slower than Phonon 31M; no gain unless better voice naturalness justifies +150 ms. |
| **Qwen3-TTS (0.6B/1.7B MLX)** | **On-device Apple Silicon MLX** | **Third-party measured (M2):** **~400 ms** (uses 2.5 GB RAM; vendor GPU 97–101 ms). | **$0** (Apache 2.0) | Too slow (~400 ms) and 2.5 GB RAM overhead for 16 GB Macs vs Phonon 31M. |
| **Kokoro 82M** | **On-device CPU** | **Third-party measured:** **517 ms** (M5, 4 threads, Gradium) / **900–1,300 ms** (M2, non-streaming sentence). | **$0** (Apache 2.0) | Oko already evaluated and replaced it; non-streaming sentence delay too high. |
| **Inworld TTS-2 Flash** | **Hosted cloud WSS** | **Third-party measured (28 Oct 2026, Coval US):** **81 ms avg / 102 ms p95** (only 5 ms leading silence!); AA **86 ms**. | **$15/1M chars** (**$7** Growth) | Fastest hosted TTS globally; from India add **~250–300 ms** US RTT -> **~330–380 ms** total (slower than local Phonon 31M!). |
| **Gradium TTS (Hosted)** | **Hosted cloud WSS** | **Third-party measured (19 Nov 2026, Coval US):** **53–64 ms p50** (0 ms leading silence, 1.7% WER); AA **74 ms**. | **$36–$50/1M chars** (~750 chars/min) | Fast in US/EU, still loses to local Phonon 31M over India network RTT. |
| **ElevenLabs Eleven v4 Turbo / Flash v2.5** | **Hosted cloud WSS** (auto multi-region incl. SG) | **Third-party measured (Oct–Nov 2026, Coval/Cekura US):** **131–194 ms avg / 242 ms p95** (v4 Turbo); **177–198 ms** (Flash v2.5). | **$40/1M chars** (~$0.04/min) | Our India `curl` to `api.elevenlabs.io` measured **314 ms** warm TTFB (GCP IP) -> **~450–500 ms** real India TTFA. Worse latency than local Phonon 31M, higher quality/90+ languages. |
| **Cartesia Sonic 3.6 / Deepgram Aura-2 / Speechify Simba 3.2** | **Hosted cloud WSS** | **Third-party measured (28 Oct 2026, Coval US):** Simba 3.2 **122/161 ms**; Sonic 3.6 **270–292/374 ms** (includes 135–142 ms silence vs "<90 ms" claim); Aura-2 **299/526 ms**. | Simba ~$6.40/1M (Scale); Cartesia $38/1M; Aura-2 $30/1M | All slower than local Phonon 31M, especially from India (~280 ms Cartesia warm RTT measured by us). |

---

## 12. Fully On-Device Apple Silicon (`Apple FoundationModels` macOS 27 / Local MLX VLM)
`Tags: [$0 / 100% Free & Offline] [India: 0 ms network RTT] [Multimodal image + @Tool on macOS 27] [Apple Silicon Native Swift]`

- **What it is:** Running the entire brain locally on Apple Silicon: macOS 27’s updated **`FoundationModels`** framework (`SystemLanguageModel` / `LanguageModelSession`, which now accepts `CGImage`/`CIImage`/`CVPixelBuffer` attachments alongside `@Tool` calling and `.prewarm()`, backed by **AFM 3 Core** 3B dense or **AFM 3 Core Advanced** sparse 20B with 1–4B active parameters; [Apple ML Research](https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models), Jul/Sep 2026; [Apple Docs](https://developer.apple.com/documentation/foundationmodels/analyzing-images-with-multimodal-prompting)), OR a local **MLX VLM** (`Qwen3-VL-4B` / `Gemma 4`).
- **Which pipeline stage it cuts:** Eliminates **100% of network RTT** (250–395 ms saved) and provider `pre_inference_ms` (280 ms saved).
- **Expected stop-speaking-to-first-audio:** **~550–1,050 ms** on M5 (153 GB/s bandwidth) when prewarmed (`estimate`: 75 ms `SpeechTranscriber` + 350–750 ms AFM/MLX image prefill & TTFT + 60–100 ms first clause + 60–80 ms Phonon 31M). On M1/M2 or complex full-screen images, **1,200–2,500 ms+**.
- **Evidence:**
  - **Vendor-claimed (2026):** Apple reports M5 GPU neural accelerators give **3.3×–4× faster TTFT** than M4 in compute-bound prompt prefill, and AFM 3 Core Advanced swaps experts from NAND with 1–4B active params ([Apple ML Research](https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models)). No public millisecond TTFT benchmark exists for `FoundationModels` multimodal image prompting on M5.
- **Cost:** **$0** forever (zero API fees, offline).
- **Vision and tool support:** **Yes (macOS 27+)**: native `Attachment(image)` + `@Tool` + `@Generable` (plus Vision `OCRTool` recommended by Apple for dense screen text). However, **much weaker reasoning and multi-step computer-use / shell reliability** than frontier cloud models; NAND-swapped `AFM 3 Core Advanced` also risks latency spikes on 16 GB Macs under memory pressure.
- **Terms-of-service status:** First-party Apple OS SDK framework (requires macOS 27+ for multimodal `FoundationModels`).
- **Works on Sign in with ChatGPT route:** N/A (local).
- **Effort to integrate into native Swift:** **Low-Medium (~3–5 days)** — pure Swift `import FoundationModels` (`LanguageModelSession`), using `@Tool` wrappers around `exec_command` / `cua_repl_js`.
- **Risks / failure modes:** **Least-evidenced TTFT for screen images** (especially on 16 GB Macs running Xcode/Chrome + Parakeet + Phonon simultaneously, where unified memory contention or NAND expert swapping can stall TTFT past 1 s); macOS 27+ requirement excludes macOS 15–26 users; weak complex reasoning/CUA accuracy.

---

# Network Deep Dive: India Round-Trip Latency & Protocol Effects

Direct `curl` timing measured from this Mac in India (`+05:30`, IPv6-capable) on **8 Dec 2026** (comparing cold TCP+TLS vs 2nd warm keepalive request on the same HTTP/2 connection):

| Endpoint | Region / Routing | Cold TCP / TLS | **Warm 2nd-req TTFB (Origin RTT proxy)** | Key Takeaway |
|---|---|---|---|---|
| `asia-south2-aiplatform.googleapis.com` | GCP Delhi | 12 ms / 28 ms | **15.4 ms** | Near-zero RTT for Delhi users; check model support. |
| `api.in.deepgram.com` | Deepgram India | 922 ms* / 967 ms | **36.2 ms** | **8× faster than US `api.deepgram.com`** once socket is open (*first DNS was slow). |
| `asia-south1-aiplatform.googleapis.com` | GCP Mumbai | 20 ms / 35 ms | **52.0 ms** | Best production regional Vertex endpoint in India (`gemini-3.8-flash`, `3.8-live`, `2.5-flash`). |
| `api.anthropic.com` | Cloudflare India edge → US | 24 ms / 40 ms | **246.9 ms** | Fastest US-hosted warm origin TTFB measured. |
| `api.groq.com` | Cloudflare India edge → US | 47 ms / 86 ms | **255.4 ms** | Standard India→US hop behind edge. |
| `api.cerebras.ai` | Cloudflare India edge → US | 75 ms / 188 ms | **259.6 ms** | Standard India→US hop behind edge. |
| `api.cartesia.ai` | CloudFront India edge → US | 26 ms / 41 ms | **278.7 ms** | Standard India→US hop. |
| `api.x.ai` | Cloudflare India edge → US | 50 ms / 96 ms | **279.7 ms** | Standard India→US hop. |
| `asia-southeast1-aiplatform.googleapis.com` | GCP Singapore | 36 ms / 52 ms | **281.1 ms** | On this ISP path, SG routed no faster than `us-central1` (~281 vs 287 ms)! |
| `us-central1-aiplatform.googleapis.com` | GCP Iowa | 20 ms / 62 ms | **286.8 ms** | Baseline India→US GCP backbone. |
| `api.deepgram.com` | US direct (no India edge) | 789 ms / 1,091 ms | **291.3 ms** | Always use `api.in.deepgram.com` instead. |
| `api.elevenlabs.io` | GCP global routing | 21 ms / 39 ms | **313.9 ms** | Despite multi-region marketing, standard `/v1/voices` hit ~314 ms warm. |
| `api.openai.com` | Cloudflare India edge → US | 29 ms / 47 ms | **346–360 ms** | Matches Oko’s Nov 18 ~250 ms WS RTT + validation overhead. |
| `generativelanguage.googleapis.com` | AI Studio India edge → backend | 20 ms / 38 ms | **144 ms (1st) / 395 ms (2nd)** | Terminates TLS locally in India (38 ms), then proxies over Google backbone. |
| `api.sambanova.ai` | AWS Tokyo (`13.231.10.212`) | **1,431 ms / 2,256 ms** | **2,830 ms** (1st) | Severe cold TCP handshake issue observed from India. |

**Published regional reference (India fiber):** AWS `ap-south-1` / GCP `asia-south1` intra-India RTT **5–35 ms**; India→`us-east` **200–230 ms**; India→`us-west` **250–300 ms** ([aiccloud.in](https://www.aiccloud.in/)).

**What actually cuts network latency in Swift:**
1. **Persistent WebSocket opened at PTT-down (or panel open):** Eliminates DNS + TCP + TLS (35–190 ms, or **967–1,090 ms** on non-edge endpoints like Deepgram) AND avoids OpenAI’s **1.5 s** per-request SIWC auth check.
2. **India-regional endpoints where available:** Vertex `asia-south1` (**52 ms**) and Deepgram `api.in.deepgram.com` (**36 ms**) cut ~200–250 ms off every turn vs US endpoints.
3. **IPv4 fallback / Happy Eyeballs guard:** Oko’s [Nov 18 report](file:///Users/aryaveer/Projects/mac-voice-companion/evaluations/harness-latency-2026-11-18/REPORT.md) caught broken cellular hotspot IPv6 adding **640–720 ms** to every fresh `URLSession` connection (`ENETUNREACH` after 4.2 s). Persistent sockets + fast IPv4 connect prevent this.
4. **WebRTC vs WebSocket:** WebRTC removes TCP head-of-line blocking on lossy Indian mobile/Wi-Fi networks (important for continuous voice), but adds ICE/STUN/DTLS setup (~200–500 ms unless pre-connected) and requires native `WebRTC.xcframework`. For Oko’s **push-to-talk** UX, a **pre-warmed persistent WebSocket** on `URLSessionWebSocketTask` avoids WebRTC dependency weight while staying near zero connection overhead.

---

# Google Ecosystem Deep Dive (AI Studio, Vertex AI, Live API, Regions, Tiers)

1. **Model Matrix (8 Dec 2026, from [aistudio.google.com/docs/models](https://aistudio.google.com/docs/models) & [pricing.md](https://aistudio.google.com/docs/pricing.md)):**
   - **Live S2S:** `gemini-4-live` (2 Dec 2026, `thinkingLevel` `MINIMAL`/`LOW`/`MEDIUM`/`HIGH`, Proactive Video, 2,000+ voices, **0.39 s** AA/Google TTFA) supersedes `gemini-3.8-live` (15 Sep 2026), `gemini-3.8-live-extended-thinking`, `gemini-3.1-flash-live-preview` (shut down Nov 2026), and `gemini-2.5-flash-native-audio-preview-12-2025`.
   - **Fast Text+Vision+Tools:** `gemini-3.5-flash-lite` ($0.30/$2.50 per 1M, **`minimal` thinking default**, 1M input / 64K output), `gemini-4-hydrogen` ($1.50/$7.50 per 1M, `low`/`medium`/`high`/`xhigh`, 1M unified, implicit caching 4,096+ tok at 95% off), `gemini-3.8-flash` ($0.75/$3.75 promo through 31 Dec 2026, then $1.50/$7.50 on 1 Jan 2027). (`gemini-2.5-flash` is deprecated and auto-routes to `3.5-flash-lite`; `2.5-pro` auto-routes to `3.8-flash`.)
   - **Dedicated Speech Components:** `gemini-3.5-transcribe-live` (WSS STT with `interim_input_transcription`), `gemini-3.8-flash-lite-tts` ($0.50 text / $6.00 audio per 1M promo through 31 Dec 2026 -> $1/$12 Jan 1).
2. **Free Tiers & Rate Limits:**
   - **AI Studio Free tier** is available in **India** ([available-regions.md](https://aistudio.google.com/docs/available-regions.md)) for `gemini-4-live` (**65,000 TPM**), `gemini-4-hydrogen`, `gemini-3.8-flash`, and `gemini-3.5-flash-lite` (exact Flash/Hydrogen Free RPM/TPM/RPD are dynamically enforced per project in the AI Studio console, not published as static constants; RPD resets midnight Pacific; [rate-limits.md](https://aistudio.google.com/docs/rate-limits.md)).
   - **Privacy trap:** AI Studio **Free tier** allows Google to use prompts/screenshots to train products ([terms.md](https://aistudio.google.com/docs/terms.md)). Paid Tier 1+ disables training and unlocks **250k TPM** (`gemini-4-live`), rising to **600k TPM** (Tier 2: $100 spend + 3 days) and **15M TPM** (Tier 3: $1,000 spend + 30 days).
   - **Vertex AI:** **$300 / 90-day Free Trial** across GCP regions including `asia-south1`; **no permanent free tier**. Express Mode routes globally only (no `asia-south1`).
3. **Can a Google Subscription Pay for Oko? (NO):**
   - **Consumer OAuth / Gemini CLI Piggybacking Ban:** On **18 June 2026**, Google terminated personal Google account & Google AI Pro/Ultra access to Gemini CLI (migrating consumers to Antigravity CLI), and updated ToS to explicitly ban third-party apps from piggybacking on Gemini CLI / Code Assist OAuth tokens ([geminicli.com ToS](https://geminicli.com/docs/resources/tos-privacy/)).
   - **What DOES exist:** **Google AI Pro** ($10/mo Cloud credits) and **AI Ultra** ($40–$100/mo Cloud credits) grant monthly credits redeemable onto a **Paid Gemini API key** (requires a linked billing account with $5 minimum prepay balance; [google-ai-plans.md](https://aistudio.google.com/docs/google-ai-plans.md)). A power user can paste their own API key funded by those credits into Oko, but Oko **cannot** use "Sign in with Google" to bill a user's consumer Gemini subscription directly.
4. **Vertex AI near India vs AI Studio:**
   - `asia-south1` (Mumbai, **52 ms** warm TTFB) and `asia-southeast1` (Singapore, **281 ms** measured from our ISP) support Vertex Gemini Live API for **`gemini-live-2.5-flash-native-audio` / `3.8-live`** (+~10% regional pricing premium).
   - **`gemini-4-live` is only live on AI Studio (`generativelanguage.googleapis.com`) as of 8 Dec 2026**; Vertex AI / Gemini Enterprise rollout is "coming soon."
5. **Gemini 4 Live Engineering Details for Oko:**
   - **PTT mode:** Set `realtimeInputConfig.automaticActivityDetection.disabled = true`, stream PCM16 while key is held, send `activityStart` on press and `activityEnd` on release — zero end-of-speech VAD wait (saves 500–800 ms!).
   - **Vision cost/speed:** Set `mediaResolution: "LOW"` (**280 tokens/image**) for ambient context or `"MEDIUM"` (**560**) / `"HIGH"` (**1,120**) when reading dense code/spreadsheets.
   - **Connection limits:** 10-min WebSocket limit (`GoAway` + 2-hr `sessionResumption` handles), 2-min max audio+video session *unless* `contextWindowCompression: { slidingWindow: {} }` is enabled (makes sessions unlimited!).

---

# OpenAI Responses WebSocket & Sign-in-with-ChatGPT Summary

Every documented lever for cutting first-token latency on OpenAI’s stack:
1. **Persistent WebSocket (`wss://api.openai.com/v1/responses`)** — already in Oko; removes 1.5 s per-request SIWC auth check (60-min max socket, `store: false` compatible).
2. **`previous_response_id` continuation on the open socket** — avoids re-uploading conversation history & prior tool loops (up to ~40% faster on 20+ tool-call rollouts per vendor docs). Prohibited on SIWC HTTP with `store: false`, allowed connection-locally over WebSocket.
3. **`generate: false` key-down warm-up** — prepares request state on key-down once the screenshot is captured (~240 ms into speech hold), returning a response ID to chain on release. **Unverified on SIWC route** (test whether SIWC accepts `generate: false` and whether it prefills image tokens!).
4. **`reasoning.effort: "none"`** — supported on **`gpt-6-luna`** and `gpt-5.4-nano`; **rejected with HTTP 400** on `gpt-6-astra`, `gpt-6.1-sol`, `gpt-6.2-sol`, `gpt-6.2-astra` ([reasoning.md](https://developers.openai.com/api/docs/guides/reasoning.md)). Oko currently uses `effort: low` (`luna`); dropping to `none` saved ~150–230 ms on Sol in Nov 18 tests and puts Luna at 1,151 ms on bare `Hi!`.
5. **Prompt Caching rules (GPT-5.6+)** — 1,024-token minimum; top-level `instructions` is placed *after* `input` and **never cached** on GPT-6.2 Sol/Astra (Oko already moved global rules into a leading `developer` message on 20 Nov!). Supports explicit `prompt_cache_breakpoint` (up to 4 writes, 1.25× write / 0.05×–0.1× read, 30-min TTL) and `prompt_cache_options.prewarm`.
6. **`image_url.detail: "low"`** — caps images at 512×512 on `gpt-6-astra` / `gpt-5.6-luna` (watch out: on `gpt-5.4` `low` uses 2048px/6,144 patches!). Only useful when the user doesn't need tiny text OCR; Oko’s 1280 JPEG already cut tokens ~3.8×.
7. **`service_tier` (`fast`/`priority`/`ultrafast`) & `Predicted Outputs`:** `fast` = 2× price, up to 2.5× speed; `ultrafast` available on `gpt-6.2-astra/sol`. **All are ignored (`default`) or crash the socket (`fast`) on Sign in with ChatGPT.** `Predicted Outputs` is Chat Completions only.
8. **SIWC ToS gap:** Free self-service SIWC is limited to **open-source tools and local personal projects** ([SIWC Cookbook](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt.md)); a closed-source distributed app needs OpenAI waitlist approval.

---

# Four Complete End-to-End Stacks (Stop Speaking -> First Audio)

All stacks below assume Oko captures the screen (`~240 ms`) and opens/pings its socket **during the PTT key hold** (median 2.1 s hold in Oko), and measure **wall time from key release to first audible speaker PCM**:

### Stack A: Best Quality & Fastest Under 1 s (Paid API — Google `gemini-4-live`)
- **Pipeline:** PTT Mic PCM16 (16 kHz) → Persistent WSS (`gemini-4-live`, `thinking_level: MINIMAL`, `automaticActivityDetection.disabled: true`, `mediaResolution: LOW/MEDIUM`) → `StreamingPCMPlayer` (24 kHz)
- **Additive Latency Budget:**
  - Local mic drain + send `activityEnd`: **~20 ms** *(Oko hardware/AVAudioEngine estimate)*
  - India → AI Studio edge → serving backend RTT: **~250–350 ms** *(est. from our 38 ms edge / 144–395 ms HTTP check + AA 390 ms total)*
  - Server `gemini-4-live` first audio chunk delta (with screenshot pre-sent at key-down): **~180–330 ms** *(derived from 0.39 s AA/Google US clean benchmark; +100–200 ms margin for screenshot+tool schema)*
  - Local PCM playback buffer start: **~20 ms** *(Oko `StreamingPCMPlayer`)*
  - **Total Stop-to-First-Audio:** **~470–720 ms** *(well under 1 s!)*
- **Cost:** **~$0.011–$0.013/min** (~$0.002/screenshot; or **$0** on AI Studio Free tier up to 65k TPM with data training).
- **Stage with LEAST evidence:** **Real India→AI Studio `gemini-4-live` TTFA when a 1280×800 screenshot + Oko’s tool schemas (`cua_repl_js`, `exec_command`) are attached.** Google’s 0.39 s and AA’s 0.39 s were measured in the US on audio-only / synthetic benchmarks (2 Dec 2026); no India or vision-loaded live latency measurement exists yet.

### Stack B: Best Cascade Under 1 s with Full Oko Tool/CUA Power (Cheapest Paid / Free-Tier Option)
- **Pipeline:** Local **Apple `SpeechTranscriber .fastResults`** (or **Parakeet Ultra**) → **Clause-Split Oko Swift Harness** → **Anthropic `claude-haiku-5-5` (`effort: low/minimal`)** *(or **Google `gemini-3.5-flash-lite` (`minimal`)** for Free tier / **$0.30/1M**; or **Cerebras `qwen-3.8-27b` (`reasoning_effort: none`)**)* → **Phonon 31M** (`sentencesOnly = false`, 40–60 scalar first clause) → `StreamingPCMPlayer`
- **Additive Latency Budget (with `claude-haiku-5-5` / `gemini-3.5-flash-lite`):**
  - Local STT (`SpeechTranscriber .fastResults` / `Parakeet`): **75–92 ms** *(Oko Nov 18 measured medians)*
  - Request build + JSON serialize (1280 JPEG already encoded on key-down): **15 ms** *(estimate)*
  - India → Origin warm socket/HTTP/2 RTT: **~247 ms** (`api.anthropic.com` warm TTFB measured by us; or **52 ms** if `gemini-3.5-flash-lite` in Vertex `asia-south1`, **~260 ms** on Cerebras)
  - Model prefill (cached developer prompt + 1 screenshot) + first 5–8 word clause: **~350–500 ms** *(est. from OpenRouter Haiku 5.5 0.52 s TTFT @ 175 tok/s; or Cerebras `qwen-3.8-27b` 0.64 s p50 TTFT)*
  - Local Phonon 31M synthesis of first clause + PCM play: **70–90 ms** *(Micdrop 30–100 ms + Oko 82 ms measured)*
  - **Total Stop-to-First-Audio:** **~757–944 ms** (with `claude-haiku-5-5` / Vertex `3.5-flash-lite`), **~850–1,120 ms** (with Cerebras `qwen-3.8-27b`).
- **Cost:** **`gemini-3.5-flash-lite` AI Studio Free tier = $0** (trains on data); Paid Haiku 5.5 = **$0.10/1M in / $0.50/1M out** (~**$0.0002–$0.0005 per turn** with 1280 JPEG + caching!).
- **Stage with LEAST evidence:** **Measured TTFT with an attached desktop screenshot + Oko’s tool schemas on `claude-haiku-5-5`, `gemini-3.5-flash-lite` (`minimal`), and Cerebras `qwen-3.8-27b` (`none`).** Public benchmarks (OpenRouter/HN) measure text prompts, not 1,300–2,048 token vision prefill!

### Stack C: Fastest Possible on User’s Free "Sign in with ChatGPT" Route
- **Pipeline:** Local **`SpeechTranscriber .fastResults` / `Parakeet`** → Persistent OpenAI SIWC WebSocket (`wss://api.openai.com/v1/responses`) + **`gpt-6-luna` (`reasoning.effort: none`)** + **key-down `generate: false` warm-up (with 1280 JPEG, `detail: low` for non-OCR turns)** + **`previous_response_id` continuation** → **Clause-Split Phonon 31M** (`sentencesOnly = false`)
- **Additive Latency Budget:**
  - Local STT (`SpeechTranscriber .fastResults` / `Parakeet`): **75–92 ms** *(Oko Nov 18 measured)*
  - Key-release transcript send + India→OpenAI WS RTT: **~250 ms** *(Oko Nov 18 measured)*
  - OpenAI `pre_inference_ms` on SIWC route: **~280 ms** *(Oko Nov 18 measured)*
  - `gpt-6-luna` (`none`) first clause when screenshot was already prewarmed at key-down: **~350–500 ms** *(estimate; Oko Nov 18 bare `Hi!` Luna `none` model time was 450–580 ms, so even with `generate: false` it sits near ~400 ms)*
  - Local Phonon 31M (clause-split) + playback: **70–90 ms** *(Oko/Micdrop measured)*
  - **Total Stop-to-First-Audio:** **~1,025–1,210 ms** *(occasionally ~950 ms, structurally blocked from consistently beating 1.0 s by the 530 ms fixed India+OpenAI floor).*
- **Cost:** **$0 to Oko** (uses user’s ChatGPT Plus/Pro plan quota; ToS requires open-source/personal status or waitlist approval).
- **Stage with LEAST evidence:** **Whether `generate: false` + `previous_response_id` actually executes on the SIWC WebSocket route and prefills image patches without billing surprises or socket errors.** (`SPEED.md` left this untested as of 20 Nov 2026.)

### Stack D: Fully On-Device Apple Silicon Stack ($0 Forever, Offline, Zero Network RTT)
- **Pipeline:** Apple **`SpeechTranscriber` (`.fastResults`, macOS 26+/27)** → **Apple `FoundationModels` (`LanguageModelSession` on macOS 27 `AFM 3 Core`/`Core Advanced` with `Attachment(CGImage)` + `@Tool` + `.prewarm()`)** *(or local 4-bit MLX VLM like `Qwen3-VL-4B`)* → **Clause-Split Phonon 31M**
- **Additive Latency Budget (on founder’s M5 16 GB, macOS 27):**
  - Local `SpeechTranscriber .fastResults`: **74–78 ms** *(Oko Nov 18 measured on M5)*
  - Request build + image resize: **15 ms** *(estimate)*
  - Local `FoundationModels` / MLX VLM image prefill + TTFT + first clause: **~350–800 ms** *(estimate on M5; unmeasured)*
  - Local Phonon 31M (clause-split) + PCM start: **70–90 ms** *(Oko/Micdrop measured)*
  - **Total Stop-to-First-Audio:** **~510–980 ms** on M5 *(estimate; degrades >1.5 s on M1/M2 or under 16 GB RAM pressure).*
- **Cost:** **$0** forever (offline, zero API keys).
- **Stage with LEAST evidence:** **On-device multimodal `FoundationModels` TTFT & `@Tool` accuracy on macOS 27 with a 1280×800 desktop screenshot on a 16 GB M5.** Apple published relative preference evaluations (Jul/Sep 2026), not millisecond TTFT numbers for `Attachment(image)` + tools, and CUA/shell accuracy will be much lower than `gpt-6-luna` / `claude-haiku-5-5` / `gemini-4-live`.

---

# Bottom-Line Engineering Takeaways for Oko

1. **Immediate 350+ ms free win on *every* cascade stack (1–2 days work):** Change `PhononSpeechProvider.segmentationPolicy` in [PhononSpeechProvider.swift](file:///Users/aryaveer/Projects/mac-voice-companion/Sources/Voice/Speech/PhononSpeechProvider.swift#L66) from `.sentences` to bounded clauses (`sentencesOnly: false` with a tight initial lookahead in `BoundedSpeechPhrasePlanner`), removing the 423 ms sentence-end stall; and test `SpeechTranscriber .fastResults` on the founder’s real Indian-English voice corpus (~74–78 ms vs Parakeet’s 92 ms).
2. **Only architectural leap that comfortably clears <1 s from India today:** **`gemini-4-live`** (`thinking_level: MINIMAL`, PTT `activityStart`/`activityEnd`, key-down screenshot at `mediaResolution: LOW/MEDIUM`, **~470–720 ms** expected). Run a live India spike probe on `generativelanguage.googleapis.com` with a real 1280×800 screenshot + Oko’s `cua_repl_js`/`exec_command` schema to verify real p50/p95 from India and check whether `outputAudioTranscription` preserves Oko’s `oko` host-action blocks.
3. **If staying on text+vision+tool cascade (for Oko’s Markdown host-actions & reliable CUA):** **`claude-haiku-5-5`** ($0.10/$0.50 per 1M, **247 ms** warm India RTT!) or **`gemini-3.5-flash-lite` (`minimal`)** (or `gemini-4-hydrogen` `low`) paired with clause-split Phonon 31M is far more likely to break ~800–950 ms than OpenAI SIWC’s `gpt-6-luna` (which has a 530 ms fixed RTT+`pre_inference_ms` floor).
