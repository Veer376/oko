# L01: spoken continuity and resource diagnosis

20 October 2026. The diagnosis below describes the pre-continuity implementation inspected at `c572bf0`. A subsequent source correction is recorded at the end; diagnosis evidence remains historical. No dependency, model, signing or running-app changes were made.

## Conclusion and scope

The reported assistant voice pauses are **TTS**, distinct from microphone-to-text STT accuracy. The local TTS path is `mlx-community/chatterbox-turbo-4bit`, pinned cached revision `c63817725071d7b5269c7b558772d6e8cbf59cec`, through `mlx-audio==0.5.9`, 24 kHz mono/default voice. STT source offers cloud Gemini (`gemini-3.5-transcribe-live`) and manually selected Groq (`whisper-large-v3-turbo`); no local STT path is implemented. Active transcription selection was not independently read from preferences.

**A continuity mismatch is demonstrated in code:** a generic low-latency text segmenter feeds independently synthesized fragments to a model that normalizes each fragment as a complete utterance. This can change prosody and introduce sentence-ending pauses within a sentence. It is a supported explanation for the complaint, not proof of which phrase caused the user's exact audible pause.

**RAM-caused playback starvation is not established.** The two latest retained playback traces show no recorded mid-reply queue exhaustion. Historical process memory/pressure, per-phrase boundaries and generated output audio were not captured, so the exact acoustic cause remains unresolved. Smaller models remain worthwhile because measured footprint is substantial.

## Existing-run evidence

CLI inspection used launch `B15A875E-9A79-4618-84A4-63A49ABD9963`, with fresh writer/main-actor heartbeats and zero reported dropped records/write failures. All pages for speech/playback since 14:00 UTC were consumed: 19 speech events and 3,676 playback events, no CLI warnings. These are the latest two retained replies in that interval, not an exhaustive all-day study.

The running executable's UUID matches diagnostics: `442993F3-D0C1-3488-8E52-5588E1B6DE4A`. The installed Python resource's SHA-256 matches the checkout (`297e519e5776e9d559743c202ee387cc305832513d442bae0f2014ddad52e35c`). This identifies the inspected run/resource; it does not establish a complete source-to-binary provenance manifest.

| Playback on 20 October, IST | Recorded observations | Interpretation |
| --- | --- | --- |
| 19:53:17–19:56:06 (`863F6C83…`) | 3,597 playback events; minimum drain count 4,800 frames (200 ms); maximum 576,000 frames (24 s); no zero-drain event before cancellation | Producer reached backpressure; recorded queue did not run out. About 171.8 s was scheduled, not necessarily all heard before interruption. |
| 19:59:05–19:59:08 (`A440F659…`) | 79 playback events; zero drain only at terminal completion; maximum 45,060 frames (~1.88 s) | No recorded intermediate starvation. Worker reaped ~30.1 s after natural completion. |

Queue counts are MainActor observations of `.dataPlayedBack` callbacks, not a microphone loopback or sample-accurate device trace. They cannot exclude delayed callbacks, device glitches, or silence already present inside generated PCM. No retained output WAV establishes what was heard.

For the longer reply, model preparation took 2.448 s, while first answer text arrived much later; first PCM followed first received answer text by 0.784 s. Do not attribute the entire preparation-to-first-PCM interval to TTS computation. Both observed model workers were subsequently reaped.

Current read-only snapshot: 16 GiB RAM, app RSS about 84 MiB, no active local-TTS worker, zero swap used. Compression counters are system-wide cumulative values. This snapshot cannot reconstruct memory pressure during earlier speech or prove there was none.

## Source-level mechanisms

1. `Sources/Speech/SpeechCoordinator.swift` starts a 350 ms flush timer. `SpeechTextSegmenter.flushAtWordBoundary()` can emit an unfinished clause after 45 characters; the timer starts on the first pending delta, rather than measuring a full 350 ms of inactivity. The segmenter's 120-character soft boundary can also split within a sentence.
2. `LocalSpeechSession.send()` invokes `model.generate` separately for each phrase, with another hard 120-scalar bound. It supplies no previous sentence/text state to the next call. The `flush`/natural-boundary distinction does not preserve local model continuation.
3. The installed Turbo implementation's `punc_norm()` capitalizes each fragment and appends a full stop when it lacks ending punctuation. Every phrase also gets a fresh speech-token generation; final chunks add silence tokens. These are model/runtime behaviors interacting with our segmentation policy.
4. An executable fixture using the **actual Swift segmenter** emitted an incomplete prefix on the timer flush and a separate final `"to"`. Executing the installed normalizer's function on that tail returned `"To."`. This proves the reachable mismatch, not that the real interaction contained that exact fragmentation.
5. `StreamingPCMPlayer` starts playback after scheduling its first 2,400-frame/100 ms packet. There is no startup cushion or underflow/rebuffer policy. This is vulnerable to variable production latency, although the latest two traces did not demonstrate an underflow.
6. The installed MLX streaming path accumulates speech tokens and renders their growing prefix, emitting the new suffix; finalization renders complete phrase audio again. Smaller intervals increase decode work. Native audio-output streaming is not incremental text-input continuity. The existing phrase cap reduces the cost of growing prefixes; removing it without measurements would revisit the earlier high-memory whole-input path.

## Fresh offline measurements

Two seeded samples per condition, Apple M5/16 GiB, cached model, default voice, no audio device, audio discarded. Same 115-character text for complete-phrase modes; fragment mode uses related wording split around a standalone `to` (not an identical-text comparison). One fresh process per condition, two sequential generations. Conditions ran in fixed order, not randomized; cold caches and output durations differ. These are small engineering experiments, not a subjective quality benchmark or stress test.

| Condition | First generated chunk, after model load | Generation wall time / audio duration | Peak sampled physical footprint |
| --- | --- | --- | --- |
| Current 0.5 s streaming interval | 0.27–0.42 s | 4.39–4.76 s / 5.80–6.16 s | 3.82 GiB |
| 1.0 s streaming interval | 0.35–0.38 s | 3.25–3.27 s / 6.28–6.64 s | 3.97 GiB |
| Whole bounded phrase, non-streaming | 1.30–1.42 s | 1.31–1.42 s / 6.04–6.68 s | 3.81 GiB |
| Three fragments, 0.5 s streaming | 0.27–0.30 s | 4.33–4.42 s / 7.19–7.47 s | 2.91 GiB |

Model-load/import time was 1.03–2.20 s. Loaded RSS was ~1.06 GiB; sampled peak RSS ~1.07–1.10 GiB. These are separate accounting views from footprint and MLX allocation peaks; do not add them. Physical footprint was sampled every 20 ms through `proc_pid_rusage`, so peaks may be missed. Process peak includes loading and both generations. Model file size (~415 MB published) is not runtime RAM.

All sampled modes avoided starvation in an ideal timing simulation starting at the first chunk; this simulation excludes native transport, devices and model-generated silence. Faster full-phrase generation does not prove better audible quality. The fragment condition uses related but different wording, so its audio duration cannot quantify a fragmentation penalty. A 1 s interval traded lower compute time for slightly greater sampled footprint; it is not an automatic lower-RAM fix.

Reproducible script and numerical results: [evidence/tts-2026-10-20](../../../evaluations/evidence/tts-2026-10-20/). The script intentionally uses the current development cache path and dependencies; it performs no downloads or playback. Existing historical experiments in [LOCAL_TTS.md](../../voice/LOCAL_TTS.md) remain labeled as earlier individual measurements.

## Recommended next work

**First correct local text continuity.** Keep the single worker/cancellation/idle owner. Make local segmentation aware that this model needs complete bounded phrases: prefer sentence/clause boundaries, retain short trailing fragments for lookahead, and avoid the generic 350 ms partial flush for this provider. Waiting for a useful boundary costs some first-audio latency; it should be an explicit trade rather than treating an arbitrary fragment as a finished sentence. Preserve text order, Markdown filtering and bounded memory; do not change ElevenLabs' policy incidentally. Do not claim appending commas alone restores a model's missing text context.

**Then tune delivery using measured jitter.** Compare a bounded startup cushion and rebuffer behavior against a whole-bounded-phrase synthesis path and the two streaming intervals. Preserve immediate cancellation and bounded queues. Larger buffers cannot cure sustained slower-than-real-time generation, and they cannot remove silence encoded by the model.

**Measure alternatives before changing the default.**

| Candidate | Reason for a trial | Limit / evidence still needed |
| --- | --- | --- |
| Current Turbo with corrected phrase policy | Separates integration damage from model quality; no new provisioning/runtime | Same ~1 GiB resident baseline and several-GiB transient footprint; audition and pressure measurements still needed |
| Kokoro-82M | Smaller established TTS model and voice catalog | Measure local runtime footprint, pronunciation/language quality, first audio and clause joins; parameter count is not RAM usage |
| Pocket TTS | 100M CPU streaming model; author reports ~6× real-time on M4 Air using two CPU cores | Different runtime/provisioning; benchmark locally and confirm language/voice suitability. Author figures are not our measurements. |
| Chatterbox Nano | Upstream 110M alternative aimed at tighter memory/latency budgets | Validate an available compatible runtime/model path; our pinned MLX 0.5.9 integration does not establish support |
| System speech | Useful explicit lower-resource comparison path | Voice availability, quality and actual system-wide resource cost require testing; no zero-RAM promise |

Current-model selection should not be blamed on quantization without an equivalent full-precision/reference audition. Upstream quality evaluations of Turbo are not a benchmark of this 4-bit MLX conversion, our partial-text policy, or the user's Mac under load. No comparable validated accuracy/MOS score for this exact integrated path was established.

## Missing observation and targeted capture

Before another live reproduction, add content-free correlated observations at the existing speech/player owner:

- **Separate phrasing from starvation:** per-phrase sequence, scalar count, natural/forced/final boundary and queued-text count; first/last generated frame timing and audio duration. No phrase text in ordinary logs.
- **Separate model cost from IPC/UI scheduling:** worker generation/chunk timestamps, native receive timestamps, minimum queued frames, explicit queue-empty-while-input-open and resume duration, plus bounded main-actor heartbeat delay. Aggregate instead of logging every audio sample.
- **Test the pressure hypothesis:** sample app and model-worker RSS/physical footprint, CPU deltas and current system pressure during preparation/synthesis/idle; correlate locally with playback/worker identity. A low free-page count alone is insufficient. Keep bounded peaks/interval summaries, stop sampling after the session, and retain worker reaping evidence.
- **Separate encoded silence from delivery gaps:** a small user-consented fixed-text audition and optional explicit output-PCM capture can distinguish silence inside model audio from an empty playback queue. Do not silently enable content/audio capture or play through the user's devices.
- **Verification before deployment:** deterministic fragment/late-tail tests, slow/jittery producer fixtures, cancellation during preparation/synthesis/rebuffer, stale callbacks, idle expiry and cleanup; compare synthetic pressure metadata without exhausting RAM. Then separately authorize the signed-app reproduction on built-in/Bluetooth routes.

No extra model was installed or selected. No microphone/speakers, signed-app deployment, deliberate memory-pressure stress test or content capture was performed. Full L01 local-STT selection/provisioning remains separate work.

## Primary references checked

- [MLX conversion/model card](https://huggingface.co/mlx-community/chatterbox-turbo-4bit): conversion identity and download size; no integrated-device continuity guarantee.
- [Resemble Chatterbox repository](https://github.com/resemble-ai/chatterbox): Turbo/Nano design and upstream evaluation links. Vendor CPU/performance claims are not local results.
- [MLX Turbo source](https://github.com/Blaizzy/mlx-audio/blob/main/mlx_audio/tts/models/chatterbox_turbo/chatterbox_turbo.py): public implementation reference; causal statements above were also checked against the installed 0.5.9 file rather than assuming current main matches it.
- [Kokoro model card](https://huggingface.co/hexgrad/Kokoro-82M), [Pocket TTS](https://github.com/kyutai-labs/pocket-tts), [Apple speech API](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer): candidate capabilities only, not head-to-head results on this device.

## Continuity source correction — 20 October 2026

Implemented a Chatterbox-specific bounded-clause policy and disabled the generic 350 ms partial flush for this provider. Boundary information now survives coordination and the private worker protocol. Continuations use comma punctuation, while actual sentence endings remain terminal. Sentence/clause preference, one-phrase text lookahead, final tail rebalancing, stable streamed Markdown/URL cleanup and scalar-bounded token fallback preserve the 120-scalar normalized inference cap. Provider code/resources are grouped under Voice/Chatterbox; ElevenLabs retains its adaptive behavior in Voice/ElevenLabs. Shared playback and the model/preload/retirement policy are unchanged.

State-flow reasoning: a turn freezes its provider/policy before any deltas; pending text belongs only to that turn. Cancellation clears its stream/session before replacement; late callbacks cannot drain the new planner. Finalization adds only the matching missing suffix, flushes the retained tail once, and rejects subsequent planner completion. Worker replacement still awaits retirement; timed idle unload while waiting for text still allows a later cold load. These are source-level reasoning plus fixture checks, not hardware reproduction.

Fixed-text A/B files (not user audio): `/private/tmp/companion-continuity-samples/{sentence,long}-{before,after}.wav`. Raw phrase plans and numerical generation results are alongside them. Samples use the actual Swift segmenters, the pre-change hard-split fallback for baseline, the same cached model/default voice, 0.5 s streaming interval and seed 123. Their PCM is concatenated without invented transport gaps. The short sentence changed from two terminal fragments to one sentence; the long example retains three bounded pieces and can still sound imperfect at forced cuts. Different generation paths produce different durations; timings do not establish a quality win or memory improvement. No sample was automatically played.

Audible improvement remains pending listener feedback and signed-app acceptance; do not label PCM generation alone as naturalness acceptance. Pressure-correlated timing/memory capture and alternate-model evaluation remain subsequent L01 work.

Verification: 277 automated Swift integration tests plus four Python protocol tests passed; the cached-model Swift/Python lifecycle smoke passed and unsigned Release built. Detailed logs are linked in [LOCAL_TTS.md](../../voice/LOCAL_TTS.md). Saved [phrase plans and renderer](../../../evaluations/evidence/tts-continuity-2026-10-20/) make the fixed-text A/B trial reproducible. No memory reduction or audible-quality pass is inferred from these checks. Fuller bounded inputs may still increase transient footprint relative to smaller fragments; this remains a measured follow-up rather than a promise.

Listener feedback (20 October): the user could not hear a clear difference in the ~6-second sentence A/B sample and requested a longer comparison. Treat this as **inconclusive**, not a naturalness pass. The ~12–14-second longer passage pair was provided next, with every inference input still capped at 120 scalars. The user subsequently reported **no difference in the longer passage either; both remain problematic**. Naturalness acceptance is **not met**. Signed-app streaming acceptance also remains pending.

Next discriminating check: generate the exact same short/long `after` phrase plans with `stream=False`, preserving model, default voice, seed 123 and the 120-scalar bound. This separates within-phrase streaming reconstruction from phrase-boundary policy without deploying another workaround. Output files are `sentence-batch.wav` and `long-batch.wav` alongside the prior samples. Matching seed does not guarantee identical random draws across different generation paths; one listening pair can guide the next investigation but cannot prove a sole cause. Production remains in streaming mode and no app was replaced.

## Isolated MLX comparison — 20 October follow-up

The [alternate-provider benchmark](../../../evaluations/evidence/tts-mlx-2026-10-20/README.md) adds 26 successful model processes, 95 finite/nonempty WAV outputs, ordered bounded-phrase checks and correlated production/memory/pressure observations. A separate Turbo native-streaming run and a batch comparison are available for listening. These file-only tests bypass app playback, so neither the timing simulation nor valid PCM proves naturalness or resolves the reported scratch/click sound. User listening review remains pending.

The uncapped Kokoro MLX experiment caused critical sampled pressure with substantial cache retention; a 256 MiB allocator-cache limit prevented that observation in the repeated suite. This demonstrates a mechanism in the new Kokoro experiment. It does **not** establish RAM as the cause of the user's earlier Chatterbox pauses or artifacts. No application memory lifecycle, provider, dependency or playback setting was changed by this benchmark. Kokoro/Nano integration and signed-app acceptance remain subsequent work.

### Subsequent provider implementation

Following the benchmark and the user's report of no clear BF16/4-bit difference, Kokoro BF16 and Nano CPU were integrated with shared worker ownership, bounded phrase delivery and separate preparation deadlines. Their cached-model file-only lifecycle tests pass. The current Turbo path and default remain available. See [LOCAL_TTS.md](../../voice/LOCAL_TTS.md) for setup and verification. This does not close L01 naturalness, scratch/click, signed playback or pressure-correlated acceptance; provider availability is not evidence that the original audible issue is solved.
