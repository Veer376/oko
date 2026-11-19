# TTS startup increment — 26 October 2026

## Implemented behavior

- Local warm retention: 60 seconds after natural playback drain or successful preparation. Active synthesis cancels the idle deadline. Waiting for Codex remains bounded; expiry preserves the waiting session so later text can reload. Interruption, failure, Reset, provider change and Quit still retire immediately.
- Only the initial forced phrase uses shorter textual lookahead: 160 stable Unicode scalars instead of 240. A maximum 120-scalar inference still leaves at least 40 scalars buffered, avoiding a deliberately isolated tiny remainder. Later forced phrases keep the original lookahead. Complete sentences/clauses, final rebalancing, token safety, inference bounds and serialization are preserved.
- No first-sentence punctuation guess or partial-flush timer was added. A terminal token without confirming whitespace stays buffered, since a period can still become part of a decimal or URL.

## Controlled real-worker measurement

One cached Kokoro BF16 / `af_heart` production Python worker, explicit warmup, five repetitions per case/variant, alternating before/after order. Text arrives at a **synthetic 80 scalars/second cadence**. Each first inference has identical text and boundary in both variants. Audio is discarded and the worker is terminated and joined afterward. No microphone, speakers, network, app installation or relaunch.

| Median first PCM from first supplied text | Before | After | Difference |
| --- | ---: | ---: | ---: |
| Long unpunctuated passage | 3.436 s | 2.401 s | 1.035 s earlier |
| Complete first sentence | 0.889 s | 0.871 s | Essentially unchanged |

The long passage's planned text-release time moves from 2.975 s to 1.950 s. Dispatch-to-PCM medians are 0.458/0.446 s. This demonstrates reduced **text waiting**, not a faster neural model. The roughly 18 ms sentence difference is ordinary variation and is not attributed to the optimization. Fresh worker preparation took 3.855 s, measured separately; it is excluded from warm results.

This is **not** the latest user's Codex interaction replay, signed-app latency, first audible word, naturalness validation or a one-second response guarantee. Only the first phrase is synthesized in each timing sample; whole-answer continuity/throughput is not established. The 60-second policy is checked by controlled lifecycle tests, not inferred from this direct-worker benchmark.

Concurrent Markdown-to-speech formatting work appeared during this increment. The timing experiment freezes the earlier shared segmenter and planner snapshots, changing **only initial lookahead**, to avoid attributing formatting changes to this optimization. Combined-source regression tests are reported separately below. The bundled Kokoro worker is unchanged.

Raw metrics and source hashes: [results.json](results.json). Ordered phrase plans: [plans.json](plans.json). Synthetic inputs: [fixtures.json](fixtures.json). Source snapshots and [benchmark.py](benchmark.py) preserve reproduction:

```sh
python3 evaluations/evidence/tts-startup-2026-10-26/benchmark.py \
  "$PWD" \
  /private/tmp/companion-tts-startup-repeat
```

## Diagnostic evidence contract

At most once per spoken turn, using the existing monotonic store and playback/interaction identities:

1. `speechFirstPhraseReady`: useful text enqueued, with UTF-8 byte count only.
2. `speechPreparationCompleted`: successful requested preload returned, guarded against cancellation/replacement.
3. `speechFirstPhraseSendStarted`: sender reaches the first phrase after preparation/connection.
4. `localSpeechFirstRequestStarted`: local request accepted before any remaining model load.
5. `localSpeechFirstInferenceDispatchStarted`: request write about to begin, after model readiness; includes local worker connection and request UUIDs.
6. `localSpeechFirstPacketReceived`: validated first PCM frame, before the coordinator/player callback.
7. Existing `speechFirstAudio` and `playbackStarted` distinguish coordinator receipt and player start.

Events may interleave: preparation can finish before or after text is ready. Dispatch-to-packet combines pipe scheduling, frontend processing, inference and serialization; it does not isolate GPU time. `playbackStarted` is player state, not an acoustic measurement. No text, audio bytes, credentials, paths or arbitrary provider errors are recorded. Failed/cancelled preparation cannot emit late success/dispatch events. Counts and ordered identities are tested with a private diagnostic store and deterministic pipe worker.

## Source flow checks

| Flow | Ownership and result |
| --- | --- |
| Warm request before expiry | Same worker; synthesis cancels idle task and validates session after every suspension. |
| Expiry while waiting | Worker retired/reaped, waiting lease preserved; later phrase loads once after retirement. |
| Cancelled preparation / replacement | Old lease invalidated; no late phrase dispatch, audio or success marker; replacement waits for reaping. |
| New shorter first cut | First inference remains bounded; later cuts keep old lookahead; completion preserves all text without replay. |

## Verification

Initial focused tests: 68 passed, including first-cut boundaries, sentence priority, unstable tokens, ordered/content-free milestones, cancelled preparation, warm expiry, replacement and ElevenLabs regressions. The final combined-source `scripts/test-integration.sh automated` run passed **441 Swift tests, nine Python worker tests and two Moonshine setup tests**. This includes the concurrent formatter work and strengthened adaptive-segmentation coverage that checks full text preservation rather than requiring a particular trailing chunk shape. Earlier combined runs caught in-progress formatter failures; they were not counted as passes.

The controlled model experiment completed all 20 warm samples and joined its worker. Python/shell syntax and diff-whitespace checks passed. XcodeGen regenerated the project so the new timing tests are included; no dependency was added for this latency increment. Detailed execution logs are `/private/tmp/companion-tts-latency-2026-10-26/{focused,integration-complete,python-workers,benchmark}.log`.

Signed listening, actual Codex-to-first-audible timing and actual 60-second memory recovery remain pending; the running app was not replaced. The results establish a controlled text-wait reduction, not a blanket 1–1.5-second response time.

### Isolated commit verification

The exact staged TTS-only snapshot (excluding concurrent formatting, steering and other app edits) passed **417 Swift integration tests and 11 Python tests**, with zero failures. It was exported with `git checkout-index` to `/private/tmp/companion-tts-commit/snapshot` and tested with isolated unsigned products. Log: `/private/tmp/companion-tts-commit/integration.log`. The earlier 441-test result above describes the combined working tree, not the isolated commit. The historical frozen segmenter intentionally retains its original trailing blank line so recorded source hashes remain reproducible.
