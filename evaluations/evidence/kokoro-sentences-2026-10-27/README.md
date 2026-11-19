# Kokoro sentence integrity — 27 October 2026

## Defect and correction

The shared 120-scalar policy treated commas as clauses and chose a word boundary near the halfway point for final rebalancing. In the reported 207-scalar Firecrawl sentence, that position followed “developer and”. Both streamed and final-only reconstructions inserted a comma there and independently synthesized the fragments. More waiting, or reverting the earlier first-phrase lookahead optimization, would not remove the final rebalancing cut.

Kokoro now selects a sentence-only policy. It waits for a stable sentence ending, not a comma, timer, arbitrary space or character threshold. The existing formatter still owns Markdown and token stability. A genuine unpunctuated final answer remains valid; a tail artificially truncated by the 6,000-character turn budget is discarded with the existing speech-length warning instead of being spoken as a new utterance. LocalSpeechSession forwards the sentence intact without the second 120-scalar split or synthetic punctuation. Turbo, Nano and ElevenLabs keep their policies.

The worker phonemizes the sentence and verifies that the English frontend produces one span of at most **510 phoneme characters** before any inference. Normal American-English substitutions are retained. Raw-phoneme inference bypasses the text pipeline's automatic splitting/truncation. More than one span or over-limit phonemes produce `input_too_long`, mapped to a specific Swift warning and worker retirement; text stays available, with no fallback or automatic retry. This is a deliberate current limitation for oversized sentences, not a complete grammatical splitting solution. The 6,000-scalar Swift/worker text budget and 64 KiB command envelope bound parsing independently of model capacity. Output packet size and PCM acknowledgement/backpressure are unchanged.

Model/voice/BF16 precision/cache limit, one-worker ownership, preparation timing, one-minute idle retirement and immediate interruption are unchanged. Replacement/cancellation still invalidate the lease and await process cleanup. The capture is file-only; no microphone, speakers, signed app replacement or relaunch.

## Paragraph and actual phrase plans

[paragraph.md](paragraph.md) contains the reported generated answer as a regression fixture, **not verified Firecrawl business facts**. [plans.json](plans.json) was exported from the actual Swift formatter/segmenter in bounded and sentence modes. The reconstructed character-stream baseline has six requests; the final-only baseline has six with a different first split. Both new modes produce the same three complete sentences:

| Sentence | Unicode scalars | Frontend phoneme characters |
| --- | ---: | ---: |
| Firecrawl is the web engine … LLM-ready markdown. | 155 | 162 |
| As detailed in this announcement … Altos, and Nexus. | 138 | 152 |
| They're using this capital … AI taps their knowledge! | 207 | 216 |

The third sentence now contains **“developer and research indexes” in one inference input**, with no inserted comma. Tests exercise every single input split, character deltas and final-only input. Actual historical streamed RPCs were not recorded, so the baseline is a reconstruction, not a replay of the user's microphone/session.

## Offline audio and measurement

Same cached Kokoro BF16, `af_heart`, default speed, MLX Audio 0.5.9 and 256 MiB allocator-cache limit. Pinned model revision is retained in [results.json](results.json). Baseline/current workers ran sequentially in fresh processes, were primed once and synthesized the whole passage three times warm. Fixed before-then-after order; OS file/shader caches and other apps were not isolated. Audio is the first measured run, concatenating actual PCM packets without added gaps, crossfades, gains or edits. It excludes native player/device scheduling.

| Metric | Before (six fragments) | After (three sentences) |
| --- | ---: | ---: |
| Median warm text-dispatch → first PCM | 0.253 s | 0.668 s |
| Median whole-passage synthesis | 2.209 s | 2.163 s |
| Median audio duration | 36.25 s | 36.05 s |
| Sampled peak process physical footprint | 2.253 GiB | 2.496 GiB |
| Sampled peak RSS, separate from footprint | 0.683 GiB | 0.712 GiB |

Full sentences cost about 0.42 seconds more first-inference time in this run. Waiting for sentence text adds a separate, unmeasured delay dependent on Codex output. Total generation was similar; this small comparison is not a general speed claim.

The system started at pressure level **2**, and remained there at both post-exit observations. System swap usage rose from 5,715.88 MiB to 6,246.31 MiB after baseline and 6,574.12 MiB after the changed worker. These system-wide changes are confounded by concurrent applications and cannot be assigned solely to either variant. The approximately 0.24 GiB footprint increase is descriptive, not proof of a safe upper memory bound. The worst supported phoneme length and a quiet-host pressure comparison remain unmeasured. The 256 MiB MLX cache is not total process memory.

- [Before audio](before.wav)
- [After audio](after.wav)
- [Raw per-request timing and 10 ms sampled process memory](results.json)
- [Source and output hashes](source-hashes.json)

All audio frames were valid, nonempty 24 kHz mono PCM16. A real oversized sentence was refused with `input_too_long` before emitting PCM. Both processes exited and were joined. File generation and exact phrase preservation demonstrate removal of the artificial text cut; **audible naturalness, pronunciation and scratch/click absence still require listening**. The model may itself pause inside a complete sentence.

The source baseline worker/protocol are frozen under `baseline/`. To repeat on an explicitly provisioned development installation:

```sh
python3 evaluations/evidence/kokoro-sentences-2026-10-27/compare.py \
  "$PWD" \
  "$PWD/evaluations/evidence/kokoro-sentences-2026-10-27/baseline/Kokoro/kokoro_worker.py" \
  /private/tmp/companion-kokoro-sentence-repeat
```

The comparison consumes the retained actual-planner inputs, not arbitrary rewritten prose. It never downloads models or controls the running app.

## Verification

The initial focused suite passed 105 Swift tests; the initial combined automated integration passed 500 Swift tests, 12 Python worker tests and two setup tests. A subsequent opt-in Swift/Python check passed the actual three sentences, same-worker reuse, shortened real idle expiry/reaping and native oversized-input rejection with no audio device. Deterministic tests additionally cover cancellation on the first packet, no silent re-splitting or punctuation insertion, boundary limits, no inference after rejection, final suffix reconciliation, formatting, silent input and other-provider regressions.

The exact isolated Kokoro-only staged snapshot passed **473 Swift integration tests and 14 Python tests**, with zero failures, including the final turn-budget and coordinator-cancellation cases. The snapshot was exported with `git checkout-index`; unrelated working changes were excluded. Final log: `/private/tmp/companion-kokoro-sentence-commit/integration.log`. Syntax, shell, source/audio hashes and diff-whitespace checks passed. Signed listening and actual one-minute memory recovery remain pending. Logs: `/private/tmp/companion-kokoro-sentences-2026-10-27/{focused,integration,live-swift,comparison}.log`.

## Source flow check

| Flow | Guard/result |
| --- | --- |
| Tokens stop after “developer and” | Formatter/planner retain text; no sentence boundary means no synthesis. |
| Real sentence ending arrives | One complete phrase is queued; runtime preserves it; frontend validates before inference. |
| Final answer arrives | Only the remaining suffix is completed; no length-based rebalancing; repeated completion cannot replay text. |
| Turn text budget truncates a sentence | No manufactured final tail is emitted; existing length warning remains. |
| Sentence exceeds model capacity | No fragment PCM emitted; typed failure stops speech and reaps the worker, without replay. |
| Stop/replacement during preparation/inference | Lease invalidated before callbacks; checks after suspension reject old work and acknowledgements. |
