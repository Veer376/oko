# Oko harness open issues

## Open block and narration consistency

November 20 request-layout acceptance: a three-item file/folder/app request emitted only two `open` blocks. An isolated repeat emitted all three, but the answer also claimed the system app could not be opened. Other open forms passed. The harness preserved the emitted blocks; cause and baseline frequency remain unconfirmed. Reproduce before changing the shared host-action prompt. Evidence: `/private/tmp/oko-request-layout-20261120/slice2-verified-acceptance/host-actions.json` and `slice2-open-acceptance/host-actions.json`.

## Open block and narration consistency

November 20 request-layout acceptance: a three-item file/folder/app request emitted only two `open` blocks. An isolated repeat emitted all three, but the answer also claimed the system app could not be opened. Other open forms passed. The harness preserved the emitted blocks; cause and baseline frequency remain unconfirmed. Reproduce before changing the shared host-action prompt. Evidence: `/private/tmp/oko-request-layout-20261120/slice2-verified-acceptance/host-actions.json` and `slice2-open-acceptance/host-actions.json`.

## Bound accumulated screenshots and conversation history

November 20 demo: email and composer requests carried 23–26 images, roughly 30–33 MB and 113k–128k input tokens, taking 41–43 seconds. Local preparation took 0.2–0.3 seconds; most time was inside the API call. After a conversation reset, the model comparison carried five images and roughly 3 MB, completing in 14 seconds including web search. The harness resends earlier screenshots with its history; accumulation is a likely contributor. Upload versus provider delay and OBS’s contribution remain unconfirmed. [History assembly](../../Sources/Agent/Harness/OkoAgentRuntime.swift)

Evaluate limiting historical screenshots and compacting older context; compare request size, first-answer latency and task correctness in repeated long conversations.

Implemented on November 20 in [REQUEST_PLAN.md](REQUEST_PLAN.md), slice 3: outgoing requests retain only the latest turn's captured screens; ordinary attachments and the stored transcript remain intact. Conversation compaction stays open. The [November 20 harness-only comparison](benchmark/results/2026-11-20-harness-updated/comparison/REPORT.md) is complete. It does not establish an overall quality improvement against Codex.

## Measure screenshot size and test a smaller capture

The November 19 harness sent the benchmark’s 2560 × 1600 PNG with image detail set to `auto`. Each additional conversation turn added about 4,980 input tokens in the harness and 3,206 in Codex. Oko can measure the tokens for the whole request. Codex’s outgoing image dimensions are unknown. [November 19 baseline](benchmark/README.md#results)

The harness now records pixel width, height, source and requested detail for up to eight new images in a turn, alongside total image count and byte measurements. This lets a benchmark confirm which image reached the request encoder. [Input construction](../../Sources/Agent/Harness/HarnessTurnInput.swift) · [Call diagnostics](../../Sources/Agent/Harness/HarnessTurnDiagnostics.swift)

Implemented on November 20: captures become JPEG quality 80 with a maximum 1280-pixel long side. Two new dense synthetic editor/spreadsheet screens read correctly through the real runtime. Diagnostics report the actual encoded dimensions. See [REQUEST_PLAN.md](REQUEST_PLAN.md), slice 3; compare the new benchmark for the measured performance and remaining quality gaps.

## Retry transient network failures

During the November 19 outage, four harness socket turns failed with the offline error (`-1009`). Codex retried six times and answered after about 34 seconds. The harness can fall back to HTTP before a socket response starts. During this outage, seven subsequent calls used HTTP while the socket cooled down. A turn can still fail if HTTP also finds the Mac offline. [November 19 baseline](benchmark/README.md#results) · [Socket fallback](../../Sources/Agent/Harness/Transport/ModelSocket.swift)

Implemented November 20 in [ModelClient](../../Sources/Agent/Harness/Transport/ModelClient.swift) and [ModelRetryPolicy](../../Sources/Agent/Harness/Transport/ModelRetry.swift): up to six retries before a response begins, with 1/2/4/8/8/8-second cancellable backoffs. No new retry starts outside a 45-second window; individual transport attempts retain their own timeout. The existing WebSocket-to-HTTP fallback and socket cooldown remain. Rejected requests, authentication failures, malformed streams and started responses are not replayed. Recovery after a completed command resends its saved result and never reruns it.

`harnessModelRetry` records retry number, numeric transport error and delay; model-call and turn summaries record retry counts and final outcomes. Controlled tests cover temporary and persistent outages, HTTP recovery during socket cooldown, Stop during backoff and no duplicate text/tool execution. Real Wi-Fi toggling was not tested.

Still open: safely resuming a stream after response delivery begins. Such failures remain explicit; Oko does not silently replay or fabricate a continuation.

## Benchmark accuracy and contradiction checks

The [November 20 run](benchmark/results/2026-11-20-harness-updated/QUALITY.md) completed 100 turns; 96 passed the existing checks, against Codex's saved 100/100. Four checks failed: reply drafting, calendar reading, test-folder lookup and flight-duration estimation. One contradictory free/booked calendar answer also passed the current phrase-based grader. Preserve the raw scores; strengthen contradiction checks and regrade both archives before treating them as task-success rates. The folder failure needs command arguments/results, and the calendar miss needs a paired capture test; their causes are not established.
