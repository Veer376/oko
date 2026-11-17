# Parakeet Ultra context boosting, November 16, 2026

CTC hints recovered names on this fixture set. Default boosting also changed correctly recognized words often enough to make the transcript worse overall. The strongest case for a follow-up is the personal dictionary with conservative settings. Keep request-card decisions and broad screen text out of automatic transcript replacement.

| Variant | Exact target | Word error rate ↓ | Clips worse vs. plain | Added p50 / p95 |
|---|---:|---:|---:|---:|
| Plain Parakeet Ultra | 95/159 (59.7%) | 12.43% | — | — |
| Scoped, defaults (2–7 hints) | 135/159 (84.9%) | 26.51% | 98/247 | +186 / +204 ms |
| Broad, defaults (76 hints) | 118/159 (74.2%) | 15.51% | 46/247 | +209 / +218 ms |
| Scoped, conservative | 102/159 (64.2%) | 12.65% | 10/247 | +5 / +187 ms |

Plain inference was 60 ms p50 / 68 ms p95. Conservative preflight ran CTC on 46/247 clips; among those clips the added p50 was 186 ms. The CTC files are 103 MB (decimal). Loading them and the tokenizer took 21.4 s on this run's first process load, outside the warm timings. No repeated cold-start measurement was made.

| Spoken target | Plain | Scoped defaults | Broad defaults | Scoped conservative |
|---|---:|---:|---:|---:|
| Aryaveer | 0/12 | 9/12 | 5/12 | 2/12 |
| Abhishek | 4/12 | 12/12 | 11/12 | 9/12 |
| gnaw | 3/12 | 6/12 | 3/12 | 3/12 |
| bade | 5/12 | 12/12 | 6/12 | 5/12 |
| yes | 23/24 | 24/24 | 24/24 | 23/24 |
| no | 19/24 | 19/24 | 19/24 | 19/24 |
| send it | 12/12 | 8/12 | 12/12 | 12/12 |
| don't send it | 16/16 | 16/16 | 16/16 | 16/16 |
| Oko | 1/8 | 8/8 | 8/8 | 1/8 |

- **Personal dictionary:** Across 36 clips with six name hints, conservative boosting recovered 7 targets (4/28 → 11/28) and worsened 0 transcripts. WER fell from 26.92% to 21.80%. Default scoped settings got 25/28 targets while worsening 7 transcripts and introducing an unspoken name on all 8 no-target controls.
- **Pending choices:** With default scoped settings, 12 of 24 human `go`/`stop` clips became a `yes`/`no` response; e.g. `Stop` → `Yes`. Lowering the three-character minimum to include `no` recovered one additional `no` on the full yes/no set, but 16/32 off-card controls began with a card choice, up from 15/32 with the default minimum. The two-option send list changed `Yes, send it now` → `Don't send it now` on all four voices. It introduced affirmative `send it` on 13/16 off-card send controls; even conservative settings did so on 5/16, including `End it here` → `Send it here`. None of the 16 spoken refusals became affirmative.
- **Screen/reply context:** The broad list recovered `Oko` and the human name `Solanki`, but made unrelated edits such as `lunch` → `launch`. It added an unspoken hint to 58/247 transcripts. Scoped defaults added one to 121/247 (including cases where the intended target was also fixed).

**Method.** 247 speech clips: 144 from four local macOS voices (two Indian English), 52 of those utterances rendered with seeded 15 dB white noise, 48 distinct speakers from the held-out [Speech Commands v0.02 release](https://www.tensorflow.org/datasets/catalog/speech_commands), and three human [LibriSpeech/FLEURS fixtures in FluidAudio](https://github.com/FluidInference/FluidAudio/tree/16d0a17471f3da6083b44aaea4c07d1989239140/Tests/FluidAudioTests/ASR/Parakeet/SlidingWindow/Fixtures/Vocabulary). A separate silence clip stayed empty in every arm. The user's names were synthesized; some branded terms and `Aryaveer` used an explicit pronunciation spelling as recorded in the fixture metadata. These deliberately confusable clips are a challenge set. They do not estimate general dictation accuracy or accuracy for a specific speaker.

The probe linked Release objects from FluidAudio `16d0a17471f3da6083b44aaea4c07d1989239140` and matched Oko's `.ultra` `AsrManager` configuration with the installed Parakeet Ultra pack `95eaa59a39d4394f047a4dc5cce480388a60d1b6`. It used the same decoded text, timing, and audio for every variant, and [CTC 110M `accdafd8`](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml/tree/accdafd8cf8a2ff1cabe3c11e54416b405d409aa) via the pinned spotter and rescorer. The exact session initializer at this pin expects a shared tokenizer location; the probe calls the same kernels with an isolated model directory. Default thresholds, including size-dependent behavior, were left intact; conservative sets `cbw = 0`, similarity ≥0.70, disables acoustic rescue, and skips CTC when the library's preflight finds no candidate.

Target accuracy scores the expected name, word, or phrase with exact token matching (ignoring case and punctuation; affirmative `send it` must not be negated). WER counts word substitutions, insertions, and deletions across the full transcript. Warm latency on arm64 macOS 27.0.1 includes per-utterance list preparation and serial rescoring, excluding model load, microphone, context capture, worker IPC and UI. The application was unchanged. Context sources were represented by controlled hint lists.

[Per-clip evidence](results.jsonl) includes references, hypotheses, fixture hashes and timings. [Summary](summary.json) breaks metrics down by cohort and target. [Corpus generator](corpus.py), [probe](Probe.swift) and [scoring script](score.py) are included for reruns.
