# MLX speech benchmark — 20 October 2026

Benchmark only. No app provider, saved preference, dependency, playback buffer or running application was changed. Pocket TTS was excluded. **Listening acceptance is pending; numerical checks do not establish intelligibility, naturalness or absence of scratch/click artifacts.**

## Findings

- Kokoro MLX is the strongest next integration candidate on measured latency. Explicit BF16 starts warm audio in approximately 0.18–0.20 s, with approximately 2.0–2.1 s of generation for 34–36 s of audio. Its sampled peak physical footprint was 2.09 GiB. This excludes streamed text arrival, playback scheduling, device latency and Codex time.
- The published mixed 4-bit checkpoint showed no meaningful latency advantage over FP32 or explicit BF16, and did not use less sampled physical footprint than explicit BF16. Do not select it on its filename alone; listening feedback is required.
- Unrestricted MLX allocation caching was a demonstrated problem: the successful uncapped Kokoro smoke run reached 11.63 GiB physical footprint, 10.94 GiB retained MLX cache, pressure levels 1/2/4 and approximately 4.64 GiB additional swap. A separately labelled 256 MiB cache limit reduced the comparable smoke footprint to 2.27 GiB, with normal sampled pressure and no additional swap. This configuration was used for every MLX candidate in the repeated suite. It is not an application change.
- Nano CPU is slower and larger in this setup: approximately 1.33–1.34 s warm first audio, 12–15 s generation per paragraph and 3.21 GiB peak footprint. Nano MLX was rejected at compatibility preflight, not silently replaced.
- Current Turbo native streaming produces earlier audio than its batch path, but takes approximately 21–22 s to generate these paragraphs versus 6–7 s in batch mode. Native streaming quality still requires listening.

## Method and limits

Apple M5, 16 GiB; macOS 27.0.1. Models ran sequentially, with each child reaped before the next launch. The same two English paragraphs and actual Swift planner inputs were used across every backend: seven plain phrases and ten expressive phrases, all ≤120 Unicode scalars after normalization. Fixed voices: Kokoro `af_heart`; Nano and Turbo bundled conditioning. No tags in performance comparisons. Default speed; CPU four intra-op threads and one inter-op thread. No microphone or speaker access.

Each of six compatible configurations has three fresh-process plain-passage samples plus five alternating warm samples of each passage after two uncounted priming passages. Separately: Turbo streaming has one measured sample per passage after priming; Nano has one expression-tag sample. Total: 26 successful/reaped model processes, 81 measured takes, 14 priming takes, 95 finite/nonempty float WAVs.

Fresh process does **not** mean empty operating-system file/shader caches. The host was not isolated from other applications; variants ran in a fixed order. The uncapped experiment increased swap before the repeated suite. Small-sample nearest-rank p95 values are reported for transparency, not as reliable population estimates. Negative swap changes reflect system recovery. There were no positive swap changes or non-normal sampled pressure levels in the repeated suite.

Monotonic timestamps separate launch-to-worker entry, import, model/frontend/voice readiness, first generated audio and completion. Readiness includes lazy frontend imports. First-audio timing ends when a synchronized, finite waveform is available; generation time includes conversion and incremental file writing. MLX evaluation is forced before recording arrival. No audio device rendering or end-to-end application latency is measured.

Physical footprint and RSS are sampled at 10 ms, so brief peaks can be missed. MLX allocator counters are recorded independently; **do not add them to physical footprint**. System pressure/compression/swap are sampled about once per second, before launch, during execution, immediately after exit and after three seconds; transient pressure can be missed and system counters are not attributable solely to the model. All retained memory/pressure reads succeeded.

## Fresh process — plain passage

Values are median / nearest-rank p95 in seconds. Readiness is model + frontend + voice, after the import milestone. Launch-to-first includes every intervening stage.

| Configuration | Imports | Readiness | Launch → first audio |
|---|---:|---:|---:|
| Kokoro CPU FP32 | 1.609 / 1.643 | 0.853 / 0.877 | 2.841 / 2.842 |
| Kokoro MLX FP32 (published “BF16”) | 0.110 / 0.110 | 1.353 / 4.407 | 1.715 / 4.758 |
| Kokoro MLX explicit BF16 | 0.113 / 0.113 | 1.586 / 1.855 | 1.950 / 3.081 |
| Kokoro MLX mixed 4-bit | 0.111 / 0.112 | 1.530 / 1.548 | 1.886 / 2.099 |
| Nano CPU FP32 | 1.925 / 2.759 | 3.174 / 4.675 | 6.493 / 8.961 |
| Current Turbo MLX 4-bit, batch | 0.448 / 7.107 | 1.230 / 3.044 | 2.371 / 12.054 |

## Warm — plain passage

Median / nearest-rank p95 in seconds; audio duration is median. Each row has five measured takes.

| Configuration | First audio | Full generation | Audio duration |
|---|---:|---:|---:|
| Kokoro CPU FP32 | 0.319 / 0.335 | 3.137 / 3.257 | 34.42 |
| Kokoro MLX FP32 (published “BF16”) | 0.201 / 0.203 | 1.999 / 2.006 | 34.42 |
| Kokoro MLX explicit BF16 | 0.204 / 0.205 | 2.015 / 2.022 | 34.42 |
| Kokoro MLX mixed 4-bit | 0.201 / 0.203 | 1.983 / 1.991 | 34.05 |
| Nano CPU FP32 | 1.334 / 1.463 | 12.310 / 12.581 | 27.84 |
| Current Turbo MLX 4-bit, batch | 0.633 / 1.014 | 6.483 / 7.544 | 28.50 |

## Warm — expressive passage

Median / nearest-rank p95 in seconds; audio duration is median. Each row has five measured takes.

| Configuration | First audio | Full generation | Audio duration |
|---|---:|---:|---:|
| Kokoro CPU FP32 | 0.287 / 0.288 | 3.367 / 3.540 | 36.05 |
| Kokoro MLX FP32 (published “BF16”) | 0.182 / 0.182 | 2.114 / 2.127 | 36.08 |
| Kokoro MLX explicit BF16 | 0.180 / 0.183 | 2.114 / 2.122 | 36.05 |
| Kokoro MLX mixed 4-bit | 0.180 / 0.181 | 2.121 / 2.123 | 36.23 |
| Nano CPU FP32 | 1.342 / 1.363 | 14.833 / 15.450 | 30.08 |
| Current Turbo MLX 4-bit, batch | 0.623 / 0.697 | 7.275 / 7.959 | 30.86 |

## Memory

Peaks across cold/warm/priming and supplemental processes for each configuration. GiB = 2³⁰ bytes. All rows used normal sampled system pressure; all MLX rows used the explicit 256 MiB cache limit.

| Configuration | Peak physical footprint | Peak RSS | Peak MLX active allocation |
|---|---:|---:|---:|
| Kokoro CPU FP32 | 2.111 | 2.191 | — |
| Kokoro MLX FP32 (published “BF16”) | 2.277 | 0.767 | 1.603 |
| Kokoro MLX explicit BF16 | 2.090 | 0.698 | 1.422 |
| Kokoro MLX mixed 4-bit | 2.207 | 0.727 | 1.542 |
| Nano CPU FP32 | 3.209 | 4.226 | — |
| Current Turbo MLX 4-bit, batch | 2.535 | 1.362 | 1.892 |

## Verified precision and Nano compatibility

The pinned `mlx-community/Kokoro-82M-bf16` file actually has 548 FP32 tensors (327,115,152 bytes). Its configuration and loader do not cast them to BF16. The pinned “4-bit” checkpoint has 87 U32-packed tensors and 635 FP32 tensors (282,749,025 bytes); it is mixed precision, not an entirely 4-bit pipeline. See [checkpoint precision](checkpoint-precision.json).

The explicit BF16 experiment uses MLX `Module.set_dtype(mx.bfloat16)` after loading that same pinned source, forces evaluation, and casts the loaded voice tensor to BF16. All 548 model parameter tensors were verified BF16. Model architecture and synthesis operations were unchanged; operator-internal promotions may still occur. Conversion/readiness overhead is included. This is a separate configuration, not a relabelling of the published checkpoint.

Nano MLX requires 12 layers, width 768, 12 heads; both installed MLX Audio 0.5.9 and recorded current upstream construct 24 layers, width 1024, 16 heads. The model card explicitly requires accompanying runtime/converter fixes, which its package does not supply. Therefore no Nano MLX weight download or synthesis was attempted. No compatible quantized Nano MLX variant was found in the recorded search. This does not establish that no private or future implementation can work. See [preflight evidence](metadata/nano-mlx/compatibility.json).

Primary sources: [Kokoro published BF16 checkpoint](https://huggingface.co/mlx-community/Kokoro-82M-bf16/tree/a71e4d38b236d968966a2002c4c895dbd12b1c3c), [Kokoro mixed 4-bit checkpoint](https://huggingface.co/mlx-community/Kokoro-82M-4bit/tree/e4468a460f6f70b9125a003e0adb1ab7d4904bbd), [Nano conversion requirements](https://huggingface.co/Rybib/chatterbox-nano-fp16-mlx/blob/8ee4e917e76c0f0bd3d0e1f5355c2a8074c0988e/README.md), [upstream hard-coded architecture](https://github.com/Blaizzy/mlx-audio/blob/4510ba631faf5676b2bf4633161756664d154e28/mlx_audio/tts/models/chatterbox_turbo/models/t3/gpt2.py).

## Audio and production timing checks

All WAVs retain generated float32 samples without clipping, gain normalization, crossfades, inserted silence or trimming. All were finite, nonempty, 24 kHz mono; no samples exceeded ±1. This rules out those particular data errors in these outputs, not audible artifacts. Ordered phrase delivery/counts and normalized input bounds passed.

Every run records chunk arrival and playable duration. An immediate-playback timeline simulation predicted no buffer starvation in these generated runs, including native Turbo streaming. This simulation excludes the app’s buffering/backpressure, actual speaker scheduling and text-arrival delays. Encoded model pauses can still sound discontinuous. Intelligibility, omitted/repeated spoken words, pronunciation and scratch/click sounds have **not** been independently established by waveform checks. User listening feedback is pending.

| Configuration | Plain audio | Funny/technical audio |
|---|---|---|
| Kokoro CPU FP32 | [Listen](audio/kokoro-cpu-warm-02-plain.wav) | [Listen](audio/kokoro-cpu-warm-03-expressive.wav) |
| Kokoro MLX FP32 (published “BF16”) | [Listen](audio/kokoro-mlx-bf16-warm-02-plain.wav) | [Listen](audio/kokoro-mlx-bf16-warm-03-expressive.wav) |
| Kokoro MLX explicit BF16 | [Listen](audio/kokoro-mlx-actual-bf16-warm-02-plain.wav) | [Listen](audio/kokoro-mlx-actual-bf16-warm-03-expressive.wav) |
| Kokoro MLX mixed 4-bit | [Listen](audio/kokoro-mlx-4bit-warm-02-plain.wav) | [Listen](audio/kokoro-mlx-4bit-warm-03-expressive.wav) |
| Nano CPU FP32 | [Listen](audio/nano-cpu-warm-02-plain.wav) | [Listen](audio/nano-cpu-warm-03-expressive.wav) |
| Current Turbo MLX 4-bit, batch | [Listen](audio/turbo-mlx-4bit-warm-02-plain.wav) | [Listen](audio/turbo-mlx-4bit-warm-03-expressive.wav) |

Separate native streaming: [Turbo plain](audio/turbo-mlx-4bit-stream-02-plain.wav), [Turbo expressive](audio/turbo-mlx-4bit-stream-03-expressive.wav). Kokoro and Nano results are completed-phrase generation, not native sub-phrase streaming.

Separate Nano expression-tag sample: [listen](audio/nano-cpu-tags-00-tags.wav). Script: `Our cache forgot everything. [chuckle] That's privacy by design! [sigh] Time to read the logs.` It is excluded from plain-text comparisons; tag recognition and delivery need listening acceptance.

## Reproduction and retained artifacts

- [Manifest](manifest-bf16.json) records isolated executable/model paths, options and every phrase; paths are machine-local and must be adjusted on another installation. [Revisions](revisions.json), [CPU model revisions](cpu-model-revisions.json), [environment pins](environment), and [fixture hashes](harness/fixture-source-hashes.json) pin provenance. The CPU Kokoro environment retains unrelated packages from the earlier audition, including Pocket; Pocket was never loaded or benchmarked in this suite.
- [Raw metrics](metrics/summary.json), per-process timelines, memory/pressure samples and logs are retained here. [Verification](metrics/verification.json), [audio hashes/checks](metrics/audio-validation.json), [production timing](metrics/production-timelines.json), and [artifact manifest](artifact-manifest.json) describe completeness. Fifteen unchanged representative WAVs are archived here. All 95 original WAVs remain at `/private/tmp/companion-tts-mlx-benchmark/results-bounded`; temporary files may be removed by the operating system.
- [Excluded attempts](excluded-attempts) retain the uncapped pressure experiment, two harness voice-argument smoke failures corrected before the repeated suite, and the intentionally aborted first controller. Do not pool them with the completed repeated suite. One aborted controller was interrupted during cooldown after its third child had exited; that sample lacks the final pressure record.
- Scripts: `python3 scripts/export-tts-benchmark-phrases.py OUTPUT plain.txt expressive.txt tags.txt` exports actual Swift planner fixtures without changing app source. `python3 scripts/benchmark-tts-mlx.py --manifest MANIFEST --output OUTPUT` executes the suite. Use a new output directory; `--candidate NAME` limits execution, `--smoke` performs a single fresh-process run, and `--summarize` reads existing output only.
- To repeat, provision the pinned environments and pinned local model snapshots explicitly before inference. Inference forces offline mode; no automatic downloads, fallback, provider switching, microphone capture or playback. Reusing temporary paths without inspecting the saved pins is not reproducible.
- Five benchmark-helper tests passed; the exported actual Swift planner asserted preserved word order and ≤120-scalar inputs for both paragraphs and the tag sample. Product integration tests and signed-app/hardware tests were not run because this increment changes benchmark tooling/evidence only.

## Next integration boundary

Pending listening review, prefer Kokoro MLX explicit BF16 as the first candidate; retain FP32 as its comparison. Do not promote mixed 4-bit without a demonstrated quality/memory advantage. Nano CPU remains a slower optional candidate; Nano MLX requires a verified compatible public runtime before adoption. No new provider has been integrated by this benchmark.

Preserve current selection/default, existing Turbo/ElevenLabs, and saved raw preference values. Subsequent integration adds Kokoro preset selection and Nano’s bundled voice only. One local-worker owner must await retirement before another provider loads; retain cancellation, serialized inference, backpressure and idle retirement. Separate preparation deadlines from first-synthesis deadlines. Apply and verify the measured cache bound in the future MLX worker rather than assuming framework defaults are small. Listening acceptance, app playback behavior and packaging remain open.

## Subsequent decision and integration

The user reported **no clear difference** between the BF16 and mixed 4-bit samples, then authorized BF16 integration. This is not artifact-free listening acceptance. Kokoro BF16 and Nano CPU are subsequently implemented alongside the preserved Turbo/ElevenLabs choices, with a shared local-worker owner; the original default remains unchanged. See [current provider behavior and verification](../../../docs/voice/LOCAL_TTS.md). The measurements and frozen benchmark harness above remain historical evidence; they are not new signed-app measurements.
