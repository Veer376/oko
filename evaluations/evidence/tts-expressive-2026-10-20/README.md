# Expressive engineering sales pitch — 20 October 2026

Same funny technical paragraph for all three models, preserving the prior audition. See [paragraph.txt](paragraph.txt). Expression comes from wording, punctuation, questions and emphasis; no model-specific tags were inserted, since Kokoro and Pocket do not share Nano's tag contract. This is a listening experiment, not an application integration or a guarantee that capitalization produces a particular delivery.

| Peak physical footprint, least → most | Peak RSS | Audio duration, takes 1 / 2 | Generation time, takes 1 / 2 |
| --- | --- | --- | --- |
| Pocket TTS: **0.870 GiB** | 0.963 GiB | 31.84 / 32.72 s | 3.19 / 3.27 s |
| Kokoro-82M: **2.019 GiB** | 1.989 GiB | 36.05 / 36.05 s | 3.60 / 3.39 s |
| Chatterbox Nano: **3.174 GiB** | 3.753 GiB | 29.88 / 30.24 s | 13.81 / 13.73 s |

- Pocket, Alba preset: [take 1](pocket-1.wav), [take 2](pocket-2.wav).
- Kokoro, af_heart: [take 1](kokoro-1.wav), [take 2](kokoro-2.wav).
- Nano, bundled default voice: [take 1](nano-1.wav), [take 2](nano-2.wav).

## Recorded system pressure

Read-only `kern.memorystatus_vm_pressure_level`, `vm.swapusage` and `vm_stat` samples were taken before each process, approximately every second during it, at exit and three seconds later. There were 11 Pocket, 13 Kokoro and 38 Nano samples, with zero read errors. All returned pressure code **1 (normal)**; no warning/critical level was observed at the sampled times. This sysctl returns dispatch-level values, not the internal kernel enum: [Apple source](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_memorystatus_notify.c), `sysctl_memorystatus_vm_pressure_level` and `convert_internal_pressure_level_to_dispatch_level`.

Swap was already **856.81 MiB** before this experiment and remained at that value throughout each model's measurements, with zero additional swap-outs. Pre-existing swap is not evidence these generations caused swapping.

| Model | System compressor occupancy before → sampled peak |
| --- | --- |
| Pocket | 3,419 → 3,419 MiB |
| Kokoro | 3,417 → 3,782 MiB |
| Nano | 3,663 → 5,382 MiB |

These are **system-wide** counters; background applications remain active. Compression activity increased during heavier runs, but cannot be attributed exclusively to the model. Normal pressure does not mean no compression, nor prove quality under a future constrained workload. No deliberate memory pressure, cache purge or stress allocation was performed. One-second polling can miss brief pressure transitions. Process RSS/footprint peaks were sampled separately every 10 ms and may miss short transients; do not add RSS to physical footprint or to compressor occupancy.

## Reproduction and limits

Same tested environments, model revisions, preset voices and four-thread CPU configuration as the [plain audition](../tts-audition-2026-10-20/README.md). One fresh process per model; models ran sequentially; each produced two takes, seeds 123 and 124. The paragraph was split at sentence-ending punctuation identically for all three. Pocket uses native audio streaming; Kokoro/Nano emit sentence audio. WAVs concatenate model output without extra silence, filtering, crossfades, normalization or playback simulation. No actual app audio-device timing, voice-capture overhead or app-plus-children total was measured. File validation found no full-scale clipped samples; this does not establish absence of audible artifacts or word omissions.

`measure.py` is the executed generation/memory harness; `run.py` is the executed system-pressure sampler/serial runner. It expects `/private/tmp/companion-tts-audition` environments and downloaded weights, and writes to the script directory. It does not provision models. Raw per-model metrics and pressure samples, waveform hashes and a numerical summary are retained here. All generation and pressure-monitor processes exited. No app code/settings, provider selection, microphone or speakers were changed or activated.
