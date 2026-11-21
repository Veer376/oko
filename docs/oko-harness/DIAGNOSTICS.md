# Investigating an Oko harness turn

| Question | Evidence | Example decision |
|---|---|---|
| Is a change worth shipping? | Run the same benchmark tasks on each configuration. Keep correctness, latency and usage together. | Try a 2048-pixel calendar screenshot if the agent can still read the meeting time. |
| Does the implementation handle a known condition? | An integration test supplies the input and failure, then checks an expected result. | Interrupt a streaming request and check that the next answer contains none of its text. |
| What happened on this Mac? | The user's metadata export links the launch, interaction, run, request and tool records. Check capture health first. | A failed model request with network code `-1009` identifies an offline turn. |
| Why did a completed answer miss the goal? | Compare the request, available context, tool choices, results and final answer with an independently known expectation. | In C2 the calendar fixture shows a design review from 2–4. An answer saying 3 pm is free fails even when the runtime completed. |

Logs are the individual observations these investigations use. A new record earns its place when it distinguishes two plausible explanations or changes a support decision. A fact already available on the turn or the model call belongs there. Streaming text, every socket ping and repeated snapshots would make a shared trace harder to read.

## What to inspect

| Observation | Where it lives | What it tells us |
|---|---|---|
| Agent runtime | One `harnessRuntimeSelected` event when the coordinator initializes | The Oko harness uses the Responses API directly. The launch ID links it to build identity and collection health. Older launch records may use `codexRuntimeSelected`. |
| Turn outcome and last stage | `turnSummary` | Whether the turn completed, failed or stopped during configuration, input preparation, workspace preparation, request encoding, model streaming, tool handling or answer assembly. A successful configuration supplies the selected model and effort. Known model names and effort values are allowlisted. |
| Input evidence | `turn.harness` and `turn.input` | New images, source, PNG pixel dimensions and requested detail, number of unavailable scenes and selected skills. Dimensions come from the bytes being attached. The first eight new images have individual entries in the summary. The total includes all new images. A missing field in an older trace means unknown. |
| Model requests | One terminal `harnessModelCall` per request | Its start relative to the harness run, duration, time to the provider's first response event and text, transport and fallback, input size, all images and tool results in history, function calls, hosted searches and reported tokens. `auto` is the requested image detail. The provider's internal image processing is opaque. |
| Local commands | Existing consent, spawn and terminal events with a local tool-call ID | Whether the agent requested access, Oko started a process, and how it ended. The viewer distinguishes refusal, cancellation and failure. Unsupported function requests are counted without storing arbitrary tool names or arguments. |
| Answer | `turn.harness.answer` and the existing content capture | Whether the harness returned text, an action block, or both. The bounded local text capture now takes the final answer text once on completion. A block-only turn has no answer text. Downstream block handling has its own events. |

During a model request the chosen route updates the component snapshot. The terminal call carries the route in the journal. The turn summary preserves the terminal network code separately from the code that led to a socket fallback. A turn refused before the harness accepts it, or a process that dies before writing its summary, can have only outer lifecycle evidence. Check the manifest and writer-health counters before interpreting a missing record.

### Direct Responses WebSocket timing

`modelCall.socketTiming` keeps the latest connected socket attempt’s offsets from the model call start, including when the call falls back to HTTP. It records local send completion, the first received frame, the provider metadata frame (`codex.response.metadata` on the Responses API), the last frame before `response.created`, and receipt of `response.created`. A frame before creation can reset the idle watchdog. Local send completion leaves network delivery unmeasured. `URLSessionWebSocketTask` does not expose per-request TCP queue or retransmission counters.

The viewer shows optional pre-inference and total durations from the provider’s `responsesapi.websocket_timing` frame separately. These values use the provider’s clock and can overlap the client intervals. Timing without a response ID is accepted only between creation and the terminal frame. Missing values are omitted, and captured metadata contains no headers or frame contents.

## Reviewing a user's report

1. Ask for the approximate time, what the person expected, and what they observed. In Oko Settings → Diagnostics, **Export metadata** creates a local bundle the person can choose to share. This is the starting point for startup, delay and failure reports.
2. Point the Diagnostics Viewer at the exported directory with `P4_APP_DIAGNOSTICS`. Select the interaction, then **Agent Observability**. Expand **recorded model requests** for the context and activity of each call. The general diagnostics CLI exposes a subset of the journal fields. Use the native export and viewer for the harness request details. The viewer shows bounded recent journal entries. The exported event segments and manifest remain available for older entries. [Viewer instructions](../../DeveloperTools/DiagnosticsViewer/README.md)
3. If the wording matters, the person can quote the relevant exchange or choose **Export captured content**. That option includes retained, redacted text for the selected capture session, which can cover other interactions. The local viewer shows the selected interaction's prompt and final answer. The ordinary metadata bundle excludes that text. Continuous capture omits screenshot bytes and raw audio.
4. Compare with an independent reference the person supplies or a controlled fixture. Two image inputs in C2 narrow the investigation to a request that included two images. Their count and dimensions cannot identify the calendar's contents, prove legibility, or reveal why the model said “free.” Record the mismatch, retain that uncertainty and use the fixed task to test explanations. [Benchmark tasks](benchmark/README.md#tasks)

The screenshot A/B and network retry behavior are open work. Socket lifetime and warm-up or continuation outcomes need observations at their respective owners when investigating those features. [Open issues](OPEN_ISSUES.md) · [Speed plan](SPEED.md)
