# Codex latency: implemented contract

October 15, 2026. The target is under one second median to first visible answer
text for simple warm requests. This is not a timeout, a guarantee, or a measured
result of the implementation. Model inference is remote.

## Runtime and request path

Shortcut press and opening the conversation panel request metadata preparation.
Preparation starts alongside recording/window capture and sends no model turn,
prompt, image or user input. Silence still submits nothing. A healthy process
remains available across interactions; no idle timer was added.

The existing coordinator owns one preparation task for the selected conversation.
Submission joins that task. The client actor coalesces preparation, validates the
runtime/home, checks authentication and model support, and starts or resumes the
thread. A newly prepared thread is persisted only for the still-selected chat.
Background preparation does not add an answer row or change the turn phase.

On the same connection, subsequent turns reuse authentication/model readiness and
the prepared thread instead of repeating account/read and thread/resume. Account
updates and structured authentication failures invalidate auth readiness; thread
closure invalidates the loaded thread. Connection retirement invalidates both.
No user input is automatically replayed after uncertain dispatch.

Every production turn explicitly selects `gpt-6-luna`, `effort: low`, and Standard
service tier. Model/effort support is checked against model/list; unsupported
settings fail explicitly. Instructions, history, tools, skills and frozen context
are preserved. Fast tier, effort-routing and configuration UI are not included.

First nonempty answer text publishes immediately to the compact response and the
conversation timeline. Subsequent updates retain 75 ms coalescing and terminal
items remain authoritative. Commentary/reasoning/tool progress is not an answer.

## Timing evidence

Existing monotonic elapsed timestamps and local IDs correlate the following:

| Observation | Owner / interpretation |
| --- | --- |
| submissionAccepted, queueWaitEnded | Coordinator; queue duration excludes preparation/model work |
| processLaunching/processLaunched; initialize RPC start/resolution | Process creation and handshake; a launched PID is not proof of readiness |
| account/read, model/list, thread/start/resume RPCs | Metadata preparation, including any backend waiting |
| preparationStarted/Completed/Failed, preparationReady | Preparation outcome and cached readiness |
| contextReady | Frozen input context resolved before the client run |
| clientRunStarted, inputDispatched, turnAcknowledged | Client run, queuing turn/start for transport, matching RPC acknowledgement |
| firstReasoningEvent, firstToolActivity, firstAnswerReceived | Once per accepted run; answer text excludes known commentary |
| firstCompactAnswerPublished, firstTimelineAnswerPublished | UI state handed to consumers, not proof that pixels have appeared |
| turnSummary | One per run when it ends: tokens, input sizes, tool counts, preparation and first-answer times, outcome and failure category. See [DIAGNOSTICS.md](../diagnostics/DIAGNOSTICS.md) |
| codexSignal | A Codex error, warning, model reroute or context compaction, as fixed labels |

`details.codex` contains only the fixed model, allowlisted Low/Medium effort, and
optional connection warmth. Ordinary diagnostics contain no prompts, summaries,
credentials or raw model text. Existing capture-health counters qualify results.

Acknowledgement-to-output includes Codex scheduling, network/backend wait and model
generation. It is not a measurement of pure reasoning. Missing reasoning events
do not prove the model did no reasoning. `observedElapsedMS` preserves original receive timing when a first-output marker
is confirmed only after turn acknowledgement. Existing pre-acknowledgement events remain
buffered and filtered by the acknowledged turn, including out-of-order completion.

## Cancellation flow checks

| Flow | Guard and result |
| --- | --- |
| Shortcut preparation overlaps submission/history | Shared client and coordinator tasks; one initialize and thread creation |
| Stop while preparation/context is pending | Invalidate coordinator token, retire metadata resources, preserve paused queue; no input dispatch |
| Reset/Quit/chat change while preparation awaits RPC | Cancel owner task and close owned connection; token/epoch checks reject late thread IDs |
| Auth changes or expires | Invalidate readiness; surface failure without replay, recheck for the next explicit request |
| Old text/completion arrives during replacement work | Existing run/turn/generation checks reject it |

These are source flow checks supported by fixture tests, not hardware or live
provider reproductions.

## Opt-in benchmark and acceptance

Run `python3 scripts/benchmark-codex-latency.py --fixture` to validate the harness.
Run with `--live` only when deliberately authorizing five fresh-process metadata
preparations and forty short model turns using Companion's existing sign-in.
The runner writes a new temporary directory (or a new `--output` directory), builds
an isolated test host, and never replaces/relaunches the running app.

Live samples disable shell, code execution, computer use, image generation, apps,
multi-agent and configured MCP tools, disable web search, and use a read-only
scratch workspace. The app's home/config/auth are not copied or edited by the
runner. Codex still owns normal authentication refresh. No microphone is opened.

Five cold samples report preparation, initialize, account and thread durations.
Twenty pairs alternate Medium/Low order, using identical short questions and a
fresh empty thread per sample on one warm process. Reports include median/p95,
failures, first client text, acknowledgement, completion, diagnostic health and
local run IDs. Queued samples are explicitly zero; observed tool-using samples are
separated. Incorrect live arithmetic answers and missing milestones fail the run.
Failures are retained without automatic retries; partial reports are saved after
each sample. Fixture numbers are synthetic and cannot establish model speed.

Signed-app acceptance separately checks visible first text, shortcut preparation,
rapid cancellation and conversation continuity. Speech startup is a separate
metric. Native rendering and live latency remain unverified until those checks
are explicitly authorized and run.

## Validation recorded October 15

- Focused client/coordinator/timeline/diagnostic suite: 94 tests, one explicit
  benchmark opt-in skip, zero failures.
- Automated integration suite: 201 tests, zero failures.
- Diagnostic CLI: 36 tests, zero failures.
- Fixture benchmark: five cold preparations plus forty warm samples, zero
  failures, zero dropped records/write failures. Report:
  `/private/tmp/companion-latency-fixture-verified/report.json`.
- Unsigned Release build passed. No app was replaced or relaunched.

Live timing, signed UI rendering, hardware/voice acceptance and the one-second
target remain unverified. These checks do not establish a speed improvement.
The Python benchmark runner requires Python 3.11+ (standard-library TOML parsing).
