# Press to listening — follow-up, 9 November 2026

Same frozen snapshot and 35 real voice invocations as report.md. Current live metadata summary still lists the same latest interactions. New metrics include all invocations reaching listening, including four that later had no first speech, rather than only the 26 spoken invocations. No hardware, network inference or app actions were run.

## Endpoint and correction

Listening means the first voicePhase event with phase=listening, emitted after the display state is published. It does not timestamp pixels appearing or acoustic onset. Thirty attempts reach listening; five do not. Do not impute zero latency to those failures.

Correction to the previous report: capturedFrames is updated by receiveWorkerEvent only when AudioSampleWorker publishes MicrophoneEvent.frames, after accumulating about 200 ms of converted samples. A capturedFrames=0 stop snapshot and missing microphoneFirstFrames mean no published chunk reached that boundary. They do not establish that the raw audio worker buffer was empty. This is verified in checkout 12b9d68, the same source revision used in the aggregate. The deployed binary revision remains unknown. The earlier empty-raw-capture inference was too strong.

## Press-relative timing, milliseconds

| Milestone | n | Mean | Median | P90 | P95 | Range |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Preparing state published | 35 | 0.8 | 1.0 | 2.0 | 2.0 | 0–3 |
| Permission granted marker | 35 | 32.2 | 31.0 | 45.6 | 48.1 | 6–62 |
| Engine started (tap/engine setup complete) | 35 | 358.6 | 233.0 | 654.2 | 683.5 | 106–706 |
| First published audio chunk | 30 | 630.8 | 534.5 | 860.1 | 887.8 | 413–897 |
| Transcriber connected | 35 | 414.3 | 385.0 | 567.0 | 623.4 | 114–916 |
| Listening state published | 30 | 639.4 | 547.0 | 863.2 | 891.2 | 417–898 |

## Additive startup breakdown — only the same 30 reached-listening attempts

| Interval | Mean ms |
| --- | ---: |
| Press → permission check (scheduled startup/prelude) | 33.1 |
| Permission check → granted | 0.0 |
| Granted → engine-starting (engine open, route settling, converter worker) | 291.5 |
| Engine-starting → started (tap install + prepare/start) | 44.1 |
| Engine-started → first published chunk (hardware/convert/batch/scheduling) | 262.1 |
| First chunk → listening (provider readiness/state publication) | 8.6 |

Transcriber connection runs in parallel; do not add it to the sequential microphone chain. Engine open, route settling and converter-worker creation are bundled between existing markers. Native tap installation, prepare and start are also bundled. Hardware first sample, converter first output and first controller chunk are not separately timestamped. The source has a 200 ms publication threshold, but the measured engine→chunk interval also includes device delivery, conversion and scheduling; subtracting exactly 200 ms would not measure hardware latency.

Current source imposes at least 250 ms stable route negotiation only when either default input or output is Bluetooth, within a 1.5 s readiness deadline. The logs do not isolate this wait from engine open/converter creation. These are source-derived behaviors, not controlled latency attribution.

## Input transport cohorts

| Input | Reached listening | Mean ms | Median ms | P90 ms | Range ms |
| --- | ---: | ---: | ---: | ---: | --- |
| builtIn | 18 | 523.6 | 517.5 | 570.3 | 417–665 |
| bluetooth | 12 | 813.0 | 787.0 | 896.5 | 737–898 |

Transport is observed input metadata, not a randomized experiment. Bluetooth invocations were earlier and confounded with session/build/device conditions. Physical key-down precedes recorded shortcutPressed by unmeasured polling/synchronous callback work (current poll interval 25 ms); no fixed correction is justified.

## Why errors occur; what is established

- Five short presses released 0.243–0.547 s after recorded press, 0–107 ms after engineStarted. None reached the first published chunk/listening marker. All were labelled localInference. This supports a startup/release ordering and reporting problem, not a verified local-model inference defect. Raw final clip frame count, deployed binary identity, provider finish outcome and exact exception origin are missing. Reproduce with a deterministic recorder/connector fixture around readiness, first chunk and release; verify cancellation and truthful classification without requiring extra speech.
- CAA6DFBF reached listening normally and failed much later at the former 120-second recording limit. It is unrelated to startup latency. Source removes that limit; signed deployed acceptance was not run.
- Native CUA refusal, unknown delivery and JS rejection are separate tool/execution failures. Metadata does not establish one underlying UI cause for all of them.
- D8F0885F reached listening in 826 ms and then had a long post-dispatch wait. The earlier detailed case report attributes 260.073 s to a reused Responses WebSocket before OS error 49 and reconnect; original database rows are no longer retained. Underlying OS/network/socket trigger remains unknown.

## Codex integration judgment

The product needs persistent conversations, tool execution, interruption and truthful progress. Codex app-server supplies those boundaries; official OpenAI documentation describes that intended use: https://developers.openai.com/blog/codex-as-a-platform. This makes using it a reasonable architectural choice. One transport outlier does not establish that replacing the harness improves tail latency.

The observed product weakness is an acknowledged turn that can remain silent/working for minutes without a bounded first-progress policy or visibility into transport retry. CodexClient.swift times out outstanding RPC replies; after turn/start acknowledges, run() waits on active.waiter for turn completion without a separate first-provider-event watchdog. A turn/start deadline therefore cannot bound this observed silent period. Provider transport recovery lives below the app-server protocol.

My recommendation is to retain Codex for now and verify bounded silent-start recovery and meaningful progress before considering a harness replacement. A direct Responses client would give ownership of connection/timeout/reconnect policy, while making the app own conversation/tool-loop/lifecycle correctness. It would still use a network transport; no present measurement proves it faster or more reliable. Do not automatically resend a turn after dispatch: lost acknowledgment/output can conceal tool effects. Test stale/silent connections, slow legitimate starts, interruption and unknown delivery before choosing a policy.

The current Responses WebSocket guide documents reconnection/recovery: https://developers.openai.com/api/docs/guides/websocket-mode. It is current product guidance, not proof of the pinned 0.157.0 runtime’s behavior or this historical error cause. No fixed timeout or automatic replay policy is proposed as already validated.

## Each invocation

| ID | IST start | Input | Engine started ms | First chunk ms | Listening ms |
| --- | --- | --- | ---: | ---: | ---: |
| 1B5C5C24 | 08 Nov 21:26:07 | bluetooth | 581 | 771 | 773 |
| A7634789 | 08 Nov 21:28:27 | bluetooth | 563 | 756 | 759 |
| E598164D | 08 Nov 21:29:09 | bluetooth | 593 | 786 | 788 |
| EF43643D | 08 Nov 21:30:09 | bluetooth | 580 | 773 | 776 |
| BBF2DDFE | 08 Nov 21:30:29 | bluetooth | 706 | 895 | 898 |
| 0102C4AC | 08 Nov 21:30:42 | bluetooth | 667 | 858 | 861 |
| DFFA3D15 | 08 Nov 21:31:23 | bluetooth | 682 | 897 | 898 |
| 5EE77177 | 08 Nov 21:31:59 | bluetooth | 687 | 879 | 883 |
| 39679F5A | 08 Nov 21:35:34 | bluetooth | 589 | 784 | 786 |
| 05AC7C21 | 08 Nov 21:39:05 | bluetooth | 544 | 736 | 737 |
| E5B4760E | 08 Nov 22:17:31 | bluetooth | 575 | 770 | 771 |
| D8F0885F | 08 Nov 23:25:43 | bluetooth | 635 | 825 | 826 |
| D0DD5433 | 09 Nov 01:14:50 | builtIn | 283 | 590 | 665 |
| E4407990 | 09 Nov 09:41:13 | builtIn | 233 | 535 | 536 |
| F16568B6 | 09 Nov 13:57:57 | builtIn | 238 | 545 | 555 |
| E28EEB80 | 09 Nov 13:59:51 | builtIn | 206 | 514 | 516 |
| 6A0346B0 | 09 Nov 14:01:05 | builtIn | 206 | 514 | 517 |
| 2D43E374 | 09 Nov 14:01:44 | builtIn | 203 | 511 | 515 |
| D933BAA1 | 09 Nov 14:01:58 | builtIn | 191 | 499 | 503 |
| 6064E49D | 09 Nov 14:02:45 | builtIn | 205 | — | — |
| D18A6D5C | 09 Nov 14:02:46 | builtIn | 198 | 506 | 509 |
| 47E1832A | 09 Nov 14:06:29 | builtIn | 198 | 506 | 508 |
| BF61A973 | 09 Nov 14:06:50 | builtIn | 112 | 419 | 422 |
| CAA6DFBF | 09 Nov 14:08:52 | builtIn | 209 | 517 | 520 |
| A3E017C9 | 09 Nov 17:45:24 | builtIn | 547 | — | — |
| 8117873C | 09 Nov 17:45:27 | builtIn | 265 | — | — |
| FA5ED96D | 09 Nov 17:45:28 | builtIn | 205 | 513 | 606 |
| 66E0F2EE | 09 Nov 17:46:07 | builtIn | 223 | 531 | 534 |
| CA0B68E7 | 09 Nov 17:49:45 | builtIn | 257 | — | — |
| 88E50116 | 09 Nov 17:49:47 | builtIn | 194 | 502 | 506 |
| DE909AD9 | 09 Nov 17:52:20 | builtIn | 106 | 413 | 417 |
| 1A9A7871 | 09 Nov 18:24:31 | builtIn | 216 | — | — |
| 27928D13 | 09 Nov 18:24:33 | builtIn | 223 | 532 | 539 |
| 50489FD3 | 09 Nov 18:25:30 | builtIn | 204 | 513 | 518 |
| DB4833F8 | 09 Nov 18:29:12 | builtIn | 227 | 534 | 539 |

Verified offline: same-launch monotonic differences, first occurrences, 35/30/5 cohort reconciliation and additive stage identities. Visual span geometry/selection checks are separate from native UI rendering. No production source changes, signed app/hardware tests or transport recovery experiment.
