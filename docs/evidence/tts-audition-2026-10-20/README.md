# Fixed-text TTS audition — 20 October 2026

The requested casual engineering paragraph is in [paragraph.txt](paragraph.txt). All models received the same seven sentences, individually and in order. No expression tags, cloned reference recordings, inserted silence, crossfades, denoising, normalization or speed changes. Default speed; preset voices differ. Independent calls may introduce sentence-boundary effects. This auditions actual model/runtime/preset combinations; it is not a blind quality benchmark or a production integration.

| Least → most peak sampled physical footprint | Voice | Peak footprint | Peak RSS | Generation time, take 1 / 2 | Audio duration, take 1 / 2 |
| --- | --- | --- | --- | --- | --- |
| Pocket TTS | Alba preset | 0.843 GiB | 0.838 GiB | 2.96 / 2.99 s | 27.52 / 27.76 s |
| Kokoro-82M | af_heart | 2.117 GiB | 2.197 GiB | 3.30 / 3.19 s | 34.42 / 34.42 s |
| Chatterbox Nano | bundled conds.pt | 3.259 GiB | 3.791 GiB | 16.05 / 12.18 s | 27.72 / 28.36 s |

- Pocket: [take 1](pocket-1.wav), [take 2](pocket-2.wav).
- Kokoro: [take 1](kokoro-1.wav), [take 2](kokoro-2.wav).
- Nano: [take 1](nano-1.wav), [take 2](nano-2.wav).

## Measurement contract

Apple M5, 16 GiB; native arm64 Python 3.11.15; CPU, four intra-op threads and one inter-op thread. One fresh process per model, two sequential takes seeded 123 and 124. Models ran serially. `proc_pid_rusage` sampled the process every 10 ms from before imports through both takes; sampled peaks can miss short transients. RSS and physical footprint are separate OS accounting views and must not be added. Ranking uses peak physical footprint of the whole tested process, including runtime, model load and text frontend; it is not a model-only budget, device-memory guarantee, measured leak, minimum achievable memory, or app-plus-system total. Baseline was not subtracted. No deliberate memory-pressure stress was applied.

Dependencies and the main weights were downloaded before successful inference. Pocket's first attempt exposed an extra outer inference-mode context in the harness conflicting with its streaming thread; the successful run uses the model's own context and overwrites the incomplete failed WAV. No production code was changed for this experiment. First-run startup is cache/import sensitive; not a controlled launch-latency benchmark.

Pocket uses native audio streaming; Kokoro emits a sentence at a time; official Nano is sentence batch generation. Saved WAVs concatenate the produced PCM immediately, without simulating native app playback or real-time starvation. First-chunk timings in JSON therefore describe different emission granularities and should not be directly ranked as perceived first-response latency. Nano's first sentence also incurs cold runtime costs. PCM is clipped to valid int16 during encoding; generated files contain no full-scale clipped samples in the validation scan. This does not establish freedom from crackle, mispronunciation or skipped words. No audio was automatically played, and no quality ranking is claimed.

Kokoro's large measured process includes its PyTorch and spaCy/Misaki English frontend. ONNX/MLX or another frontend/runtime could give a different memory result. Nano's 110M headline does not describe the complete loaded pipeline/decoder or these unquantized official weight files. Pocket uses public preset embeddings and does not require voice-cloning model access.

## Exact tested implementations

- Kokoro 0.9.4, `hexgrad/Kokoro-82M`, PyTorch 2.14.1 CPU; Misaki 0.9.4, spaCy 3.8.16, en_core_web_sm 3.8.0.
- Pocket TTS 4.0.0, `english_2026-09_2`, PyTorch 2.14.1 CPU. Public non-cloning weights revision `575d14372df89a4534bcb989870a34e77544b09f`; preset embedding repository pinned by installed package to `a3055dcb533cf2ec90458008a01e7cef550bae2a`.
- Chatterbox 0.1.7 from official source commit `5de7a54aa4e5e2baadb0182dde554908b48b85c2`, `ResembleAI/chatterbox-nano`, PyTorch 2.6.0 CPU. Built-in voice and upstream default generation/watermark path retained.
- Download commit/ETag metadata for Kokoro/Nano is in `download-revisions.json`; waveform hashes and format are in `audio-manifest.json`. Per-process metrics are in the three `*-metrics.json` files.

`measure.py` is the executed harness. It expects the temporary layout `/private/tmp/companion-tts-audition` with separate `pocket-env` and `nano-env` environments and `kokoro-model`/`nano-model` weight directories, and `paragraph.txt` alongside it. It does not provision dependencies. These environments/assets remain temporary; no app setting, model selection or application dependency was modified.

## Primary implementation references

- [Kokoro model](https://huggingface.co/hexgrad/Kokoro-82M)
- [Pocket TTS](https://github.com/kyutai-labs/pocket-tts)
- [Chatterbox Nano](https://huggingface.co/ResembleAI/chatterbox-nano)

Listen for natural pacing, word preservation, technical pronunciation and scratch/click artifacts, and compare both takes for consistency before choosing a production candidate. Peak footprint alone is not the selection criterion.
