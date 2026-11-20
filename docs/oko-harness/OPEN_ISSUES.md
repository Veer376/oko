# Oko harness open issues

## Open block and narration consistency

November 20 request-layout acceptance: a three-item file/folder/app request emitted only two `open` blocks. An isolated repeat emitted all three, but the answer also claimed the system app could not be opened. Other open forms passed. The harness preserved the emitted blocks; cause and baseline frequency remain unconfirmed. Reproduce before changing the shared host-action prompt. Evidence: `/private/tmp/oko-request-layout-20261120/slice2-verified-acceptance/host-actions.json` and `slice2-open-acceptance/host-actions.json`.

## Measure screenshot size and test a smaller capture

The harness sends the benchmark’s 2560 × 1600 PNG with image detail set to `auto`. Each additional conversation turn added about 4,980 input tokens in the harness and 3,206 in Codex. Oko can measure the tokens for the whole request. Codex’s outgoing image dimensions are unknown. [November 19 baseline](benchmark/README.md#results)

The harness now records pixel width, height, source and requested detail for up to eight new images in a turn, alongside total image count and byte measurements. This lets a benchmark confirm which image reached the request encoder. [Input construction](../../Sources/Agent/Harness/HarnessTurnInput.swift) · [Call diagnostics](../../Sources/Agent/Harness/HarnessTurnDiagnostics.swift)

Proposed experiment: run Q1–Q4 with the original fixtures and with copies resized to 2048 × 1280. Keep the prompts, model, effort, transport and detail setting fixed. Compare per-task input tokens, cached tokens, time from key release to first word, and pass counts over repeated runs. Q2 requires reading a permission dialog and Q3 requires identifying invoice INV-1042 in a table. Q1 and Q4 carry a screenshot but can be answered from the prompt alone. Use the results to decide whether to change the default. [Benchmark tasks](benchmark/README.md#tasks)

## Retry transient network failures

During the November 19 outage, four harness socket turns failed with the offline error (`-1009`). Codex retried six times and answered after about 34 seconds. The harness can fall back to HTTP before a socket response starts. During this outage, seven subsequent calls used HTTP while the socket cooled down. A turn can still fail if HTTP also finds the Mac offline. [November 19 baseline](benchmark/README.md#results) · [Socket fallback](../../Sources/Agent/Harness/ModelSocket.swift)

Retry transient transport failures with bounded backoff. Diagnostics now preserve the numeric transport error alongside `httpConnectionFailed`, so an offline failure can be distinguished from a timeout. Record retry count and final outcome. [Current error mapping](../../Sources/Agent/Harness/HarnessTurnDiagnostics.swift)

Verify with a simulated outage that a turn can answer once connectivity returns, that a persistent outage ends in a reported failure, and that cancelling during backoff stops the retry. Recovery must avoid repeating an answer already shown or a tool action already performed.
