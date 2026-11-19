# Oko diagnostics

The custom harness uses the same local store and native exports. The harness guide maps each field to a support question and explains how to review a shared bundle. [Harness diagnostics](../oko-harness/DIAGNOSTICS.md)

## Implemented evidence pipeline

`DiagnosticStore` owns bounded admission, local sequence numbers, manifests, retention and file writes. The admission lock guards sequence/health/capture cutoffs; its utility queue owns files. State/resource owners emit typed metadata or snapshots without awaiting disk. `InteractionTraceStore` preserves its in-memory timeline interface and mirrors events into schema v2; its legacy writer is disabled in the running app, while historical v1 files remain readable by the CLI.

Metadata links opaque launch, conversation, interaction, recording, submission/run, connection, RPC, thread/turn alias and playback IDs. Process observations have connection scope: stderr cannot independently identify which concurrent turn produced a line. The CLI exposes those links for narrower timeline queries. Scene IDs are reserved for future context capture; there is no screenshot capture here.

RPC ownership retains method, start time and local correlation. Rejections expose numeric codes in metadata rather than raw server error text. Process launch/EOF/frame/write/exit/reap paths, transcription queues, capture recovery, speech/playback and UI transitions are observable. Snapshots report phases, counters, resources and freshness; unknown or old observations must not be interpreted as currently idle.

## Storage and capture contract

Root: `~/Library/Application Support/MacVoiceCompanion/Diagnostics`. Files use `0600`, directories `0700`. Metadata uses 1 MiB segments with seven-day/16 MiB retention and a 2,048-record admission limit. Content backlog is capped at 4 MiB. Retention reserves space for the next segment/session, so evidence may be evicted before the nominal total cap. Collection losses and file failures are visible independently of the failed writer; nothing is uploaded.

Content collection begins automatically when Oko starts; there is no manual 15-minute diagnostic window or enable flag. It accepts selected prompt/transcript/agent/error text, sanitized stderr during authenticated agent work, and bounded, redacted Computer Use JavaScript, arguments and text responses. It does **not** retain raw microphone PCM or screenshot/image bytes in continuous mode. Authentication/configuration requests suppress process content; raw RPC envelopes, authentication/configuration responses and unknown protocol payloads are not copied. Known keys and recognized credential patterns are redacted before text writes, but redaction is best effort: tool arguments and text can still contain private application data. Stderr fragments spanning a capture or eligibility boundary are discarded through the next newline so a credential suffix cannot escape its prefix's redaction.

Recording rolls over automatically at one hour or 64 MiB per session; it does not require re-arming. Old sessions are retained for up to 24 hours under a 256 MiB total cap, with collection health surfacing dropped/omitted records. Content is not uploaded. Tool calls/results are retried into the new segment at rollover; an actual filesystem write failure triggers rate-limited recovery, rather than an infinite retry loop. Deleting prior content immediately resumes collection of future interactions. The diagnostic collector does not create any additional microphone tap or hardware route. Synthetic/manual store tests still exercise the legacy audio-prefix export format, but normal continuous capture omits microphone samples.

`status.json` updates after 250 ms coalescing and at five-second heartbeats. Its build identity records the app version, bundle ID, Mach-O UUID and OS version. Historical snapshots also contain hardcoded Codex defaults. Use the turn evidence for the effective harness configuration. Per-component timestamps, writer/main-actor heartbeats and collection health support stale-state interpretation. Ten seconds is the CLI freshness threshold, not a turn or microphone timeout.

## Turn summary and Codex signals (November 15, 2026)

Each agent run writes one `turnSummary` record when it ends: on completion, failure, Stop or a closed connection. A run that is refused before it starts writes none. The record holds counts, sizes, durations and fixed labels only. It never holds prompt or answer text, model names, paths or server identifiers.

| Field in `details.turn` | Meaning |
| --- | --- |
| `tokens` | This turn's usage: the thread total at its end, less the total before its first request. Input, cached input, output, reasoning output and total, as Codex reports them. |
| `lastRequest` | The latest model request. Its input is the size of the context that was sent. |
| `largestRequestInput`, `threadTotal`, `contextWindow`, `usageUpdates` | The largest request input in the turn, the thread's running total, the model's context window, and how many usage reports arrived. |
| `input` | What the app sent, summed over the first message and any added to the running turn: messages, text bytes, image count, image bytes and skills. Text bytes include the response-style packet and attachment metadata. Instructions and tool definitions sent when the thread started are not in this number; they show up in the tokens. |
| `tools` | Tool items the agent started: total, command, MCP, dynamic, web search and file change. |
| `preparationMS`, `firstAnswerMS` | From the start of the run to sending the turn, and to the first answer text. `details.durationMS` is the whole run. |
| `errors`, `retries`, `warnings`, `compactions`, `reroutes` | Counts of the signals below during the turn. |
| `failure`, `httpStatus` | Set only when the turn failed. `failure` is Codex's own error category, or a `client…` label when the app saw the failure itself. |

Codex notifications that are not part of the answer write a `codexSignal` record with `details.signal`: an error (with its category, HTTP status and whether Codex will retry), a warning, a configuration warning, a deprecation notice, a model reroute or a context compaction. Only an error that Codex will not retry has the outcome `failed`. The text of an error and of a warning goes to content capture, redacted like other text. The text of a configuration warning or deprecation notice is not kept, because it can quote a file.

`python3 scripts/diagnostics.py turns` lists the summaries, newest first.

Its cursor names the snapshot by fingerprint, so a page holds about eight turns however many launches are on disk. A cursor expires when a new turn is recorded.

Token counts come from `thread/tokenUsage/updated`. Five real turns on 15 November 2026 confirmed the token counts, input sizes, web search count, times and playback totals: each turn's tokens equalled the change in the thread total. Not yet seen in a real record: a computer-use turn (whether its tool call arrives as a `dynamicToolCall` item), a failed turn, a retry and a compaction.

Speech playback writes its totals once, on `playbackStopped`, in `details.playback`: buffers, frames, peak queued frames, backpressure waits and gaps. A gap is the queue emptying while more audio is expected, which also happens between phrases. Before this change every 100 ms buffer wrote two records, and those were about half of all recorded bytes. The live `status.json` playback state is still updated per buffer, without a record.

## Agent and menu access

Start with `python3 scripts/diagnostics.py summary`; drill down with `inspect`, `timeline`, `sessions` and `artifact`. [Command reference](../../.agents/skills/diagnose/references/inspection.md) describes pagination, output bounds, selectors and content flags. The implementation lives with `$diagnose`; the repository CLI delegates to it. JSON defaults to 20 records/8 KiB, with explicit limits up to 64 KiB.

Menu exports use the same metadata/content distinction. Ordinary bundles exclude captured text/audio. The menu selects the current/latest capture from this launch; CLI `sessions` can discover older retained sessions. Selecting captured-content export or the CLI's `--include-content --session ID` includes the chosen session without preview. Both write completeness manifests and committed prefixes; WAV headers are reconstructed for copied prefixes. Missing artifacts, incomplete audio, collection loss and unreadable crash evidence stay labeled. Offline replay checks every manifest-listed file and reconstructs events only. Deterministic fake-server cases exercise event orders without live Codex/model/tool actions.

## Joined interaction evidence and evaluation (November 2, 2026)

The Swift v2 diagnostic store and Node CUA journal remain separate, bounded local
writers. `scripts/computer-use-timeline.py` is a **read-only joiner**, not a new
capture service, driver, tracing SDK or replay engine. It selects by trusted
interaction ID and tool-call UUID, and emits a compact chronology, individual
measured intervals, tool-level failure classification and explicit missing-evidence
reasons. Cross-process timestamps give an approximate order, **not** a common
monotonic latency measurement; stage durations are never added together.

```sh
python3 scripts/computer-use-timeline.py \
  --interaction INTERACTION_UUID \
  --backend-directory "$HOME/Library/Application Support/CompanionComputerUse/upstream-native/diagnostics"
```

This is a bounded snapshot: app CLI pagination, backend journal omissions,
writer loss, stale launch health, unrelated launches and truncated output are
flagged. The current runtime profile release is shown separately as an **inspection-time**
snapshot; it is not proof of which release produced historical records. An app
image UUID is associated only with a matching observed launch. Voice-only and
non-CUA Codex interactions do not require a Computer Use tool receipt.

The new `analysis` and `chronology` fields are derived from metadata,
not independent proof that a UI effect occurred. A native operation can be
completed, refused, failed or unknown after dispatch; a tool receipt does not
establish task success. Unknown native effects must be re-observed, not retried.

`reliability_analysis.py` maps allowlisted error codes into conservative
failure explanations. `taskOutcome` is always `not_evaluated` in a timeline;
that is intentional. The optional offline scorecard can count *independently
observed* fixture/app postconditions when an authorized test harness produces a
JSONL record:

```sh
python3 scripts/evaluate-reliability.py --input /private/path/to/evaluation-results.jsonl
```

### P2 integrated evidence and diagnosis (review worktree)

The scorecard can now join **existing** independent verification rows with the
bounded timeline, preserving both evidence types independently:

```sh
python3 scripts/evaluate-reliability.py \
  --input /private/path/to/evaluation-results.jsonl \
  --backend-directory "$HOME/Library/Application Support/CompanionComputerUse/upstream-native/diagnostics"
```

The backend directory above is for the currently installed `upstream` runtime;
confirm its actual `home` in the installed `connection.json` after a release
change. The older top-level `CompanionComputerUse/diagnostics` directory can
contain unrelated or stale records and falsely suggest an unpaired tool.
Alternatively, save each read-only `computer-use-timeline.py` JSON result as
`INTERACTION_UUID.json` and use `--timeline-directory PRIVATE_DIRECTORY`.
For newly gathered joined evaluations, the live reader requests the compact
`computer-use-timeline.py --evaluation-view` projection automatically. This
retains paired tool IDs, native receipt categories, bounded elapsed/duration
measurements, and all source-loss/capture-health indicators while omitting
duplicate event chronology and unrelated event metadata. It **does not**
make an actively written backend journal with no closed capture-health marker
complete. Prior stored snapshots are not silently repaired.

If an interaction contains both completed and refused native operations,
neither receipt describes the entire interaction. When the independently
checked effect has no attributed tool-call ID, a joined delivery discrepancy
is `inconclusive` (`unattributed_mixed_native_operations`), not a confirmed
failure or a pass. The original unjoined classification is retained on that
row, and genuine independent postcondition failures remain failed.

**Outcome precedence:** given independently captured state and valid trial
preconditions, a verified wrong postcondition is `failed` even when native
delivery is `unknown`. A matching independent observation with unknown delivery
remains `inconclusive`. Neither state gaps nor unverified focus preconditions
are converted into confirmed native failures.

For focus-sensitive signed-GUI trials, include independent Boolean `preconditions`
in the evaluation row, e.g. `fixture.foreground_stable` expected `true`,
observed from a separate target/foreground oracle. The `source` must match
the environment (`signed_app_state` for signed GUI or `fixture_oracle` for
native fixture). An observed false precondition is `inconclusive` rather than
a measured native-driver failure. Missing evidence is also inconclusive.
The evaluator does **not** collect foreground state itself; an acceptance
harness must record it before/during/after the trial. Historical trials without
that observation are left unchanged.

### Closed-run evidence integrity (November 3 P2 continuation)

The Computer Use backend reader now requires **all five valid close-health
counters** (`queued`, `written`, `dropped`, `writeErrors`, `retentionErrors`)
instead of implicitly treating absent loss counters as zero. When a close
marker is present, its recorded `written` count must agree with both readable
records and their final sequence number. A marker with remaining queued work
is incomplete. The bounded, read-only inspector reports
`close_health_incomplete`, `closed_record_count_mismatch` or
`pending_queue_at_close`, as applicable. A missing marker remains
`open_capture_or_health_unavailable`; an active journal is **not** certified
by this change. These checks do not touch the installed backend process.

The integrated evaluator also exposes `captureGapReasons`: allowlisted source
health/selection reasons counted **once per distinct interaction UUID**,
separately from pass/fail and trace coverage. Unrecognized or user-supplied
text is never copied into the summary. Node and app durations may be
fractional milliseconds; finite nonnegative values are retained, but invalid
or non-finite values are omitted. Latency percentiles are still withheld for
incomplete traces. The deterministic sealed-journal integration fixture proves
the positive read -> timeline -> independent scorecard path and verifies that
removing one previously written event invalidates it. It does **not** prove
complete capture from the running installed driver.

The disposable native fixture can also publish sampled foreground ownership
(`foregroundOwned`, `foregroundTransitionCount`,
`externalForegroundSampleCount`) without foreign application identity. The
native background-window acceptance runner attaches an independent Boolean
`fixture.foreground_stable` precondition to its scorecard row. This catches
observed desktop interruptions, **not** every possible sub-100 ms switch;
missing fields from an older fixture become an unverified precondition.

### Opt-in live backend capture boundary

The native Computer Use backend does not need to exit solely for a P2 trace
snapshot. Starting **the test backend** with
`COMPANION_CUA_DIAGNOSTIC_CHECKPOINT=1` enables an opt-in bounded checkpoint
after the `get_status` tool's terminal diagnostic event. The writer flushes
its queue and publishes private `checkpoint.json` containing only health
counters and SHA-256 hashes/byte lengths of the selected journal prefixes.
It does not persist new input contents or grant desktop privileges.

The read-only `ComputerUse/scripts/diagnostics.py` inspector validates every
prefix against a private regular file opened with `O_NOFOLLOW`; records beyond
the checkpoint are excluded. A missing marker, bad checksum, partial health,
sequence gap, dropped events, changed/rotated prefix or unreadable source
means **incomplete**, never a claimed lossless observation. A finalized
`closed.json` still takes precedence. This is a bounded **backend-only**
source health improvement; Oko's own signed-app capture health must
also be current and independently valid for a complete joined trace.

The checkpoint is disabled unless the backend was explicitly launched with
the opt-in environment value. It is not retroactively applied to an installed
runtime and does not require restarting the user's running native driver.

For an opt-in backend, `get_status` also returns `diagnostics.runId` (a UUID,
not an authorization token). Capture this exact run ID alongside the real
Oko interaction UUID. `computer-use-timeline.py --backend-run <UUID>`
passes the exact run to the read-only backend inspector. Equivalently, a
source-owned evaluation JSONL row may contain `backendRunID`; the live-join
evaluator validates it and selects only that run. This prevents unrelated
older, open journals from contaminating the *new* run's completeness result.
Without a verified run selector, the inspector deliberately retains its
conservative all-runs completeness policy. A run ID must never be guessed
from the wall clock or association with another process.

For a join, each independent JSONL row includes the original `interactionID`
UUID and, where available, `toolCallID` UUID. Source-independent verdicts remain
`passed`, `failed` or `inconclusive`; the parallel `traceCoverage` reports
`complete`, `incomplete` or `missing` with a reason. Paired app/backend events
do **not** verify a desktop effect. Interactions without CUA correlation do
not become successes merely because an app emitted Codex events. The output's
per-event p50/p95 is computed from **process-local** durations on complete
bounded traces; samples under 20 are flagged and stages are never summed to
invent an end-to-end measurement. A current runtime-profile release is not a
historical per-run binary attestation. The join never invokes native input,
turns on content capture, or loads screenshots/prompts.

The optional native fixture acceptance runner now saves a private
`evaluation-results.jsonl` beside its report when actually executed. Only
separately read AppKit oracle state enters its numerical/boolean assertions;
unknown effects after Stop remain `inconclusive`, and runner-only / tool-receipt
checks are not upgraded to independent task verification. These rows use
`environment: deterministic_fixture` because a signed *driver* is not a signed
*Oko GUI*. Its `configured_…` build label fingerprints the requested
executable, not the running daemon's provenance. Those fixture rows have no
Oko `interactionID` and therefore intentionally produce **missing**
cross-process trace coverage in integrated mode.

See [COMPUTER_USE_P2_EVALUATION.md](../history/computer-use/COMPUTER_USE_P2_EVALUATION.md) for the
scenario matrix and acceptance criteria. Existing P0/P1 acceptance remains a
separate historical result; do not reuse it as an invented P2 sample.

Each line is an object with `schemaVersion: 1`, a safe `scenarioID`, `buildID`,
`environment` (`deterministic_fixture` or `signed_app`), boolean
`startStateCaptured`/`endStateCaptured`, `delivery`, optional
`expectedDelivery` (default `completed`), and `checks`. Each check has a safe
`name`, `source` (`fixture_oracle` or `signed_app_state`), plus numerical/boolean
`expected` and `observed`. `tool_receipt` is deliberately **not** an independent
source. Absent state, unknown effects, or missing evidence produce `inconclusive`;
verified postcondition mismatch produces `failed`. Successful safety refusals
can be tested using `expectedDelivery: refused` and an independent unchanged
state check. The rate denominator includes inconclusive runs; fixture and signed
app evidence are scored separately per build. No transcripts, screenshot content,
clipboard, prompts, paths, selectors or user text belong in these records.

These are evaluation *infrastructure and diagnostic-fixture tests*, not a claim
that real audio ducking, keyboard focus, typeText or signed-app desktop tasks
have passed. Those require separately authorized, controlled physical acceptance
runs and genuine postcondition capture from the target application.

## Native performance and crash evidence

Signposted intervals cover microphone readiness, transcription finalization, RPC, first agent/speech output and UI layout. Use Instruments' Points of Interest alongside Time Profiler to evaluate actual CPU/layout behavior; counters alone do not establish performance regressions. Diagnostic admission microbenchmarks measure the producer cost separately from signed-app/hardware acceptance.

For a stuck app, first inspect `status` and heartbeat ages. After explicit authorization, locate only the Oko process and use macOS `sample PID 5 -file OUTPUT` for a five-second hang sample. Treat the sample as potentially sensitive; do not collect other processes or trigger a broad system dump by default.

App crash reports are under `~/Library/Logs/DiagnosticReports`. Ordinary bundles include `crashes.json`: readability, exception category, parsed timestamp and image UUID for up to five recent reports from Oko or older builds. Raw stacks, paths and prose are excluded. The CLI includes raw `.ips` files only with `--include-system-reports` and after checking app identity. Match the report's image UUID against `dwarfdump --uuid APP_BINARY` and `dwarfdump --uuid APP_DSYM` before symbolication. Retain the matching signed build and dSYM; a different build's symbols cannot establish source locations. Missing reports or symbols remain unknowns.

## Verification boundaries

Deterministic Swift/Python tests cover admission/rotation/failure health, capture scope/accounting/redaction, converter-tail/audio gaps, RPC rejection/timeout/correlation, safe artifact reads, cursor/budget behavior and export/replay completeness. Build checks do not prove native microphone/playback behavior. Signed-app capture indication, Bluetooth/rapid presses, playback restoration and active-session exports remain explicit manual acceptance; changing diagnostic state must not open hardware or replay services.

Validation on October 12, 2026:

- Focused Swift checks: 51 tests, zero failures; final coordinator/client follow-up: 25 tests, zero failures.
- `scripts/test-integration.sh automated`: 31 tests, zero failures. Full suite: 214 executed, four explicit live-service/microphone/speaker skips, zero failures.
- Python CLI: 35 tests, zero failures, including original Foundation numeric dates, large artifact indexes, escaped excerpts and missing manifests. Independent fixtures additionally checked exact progressive pagination, standalone RPC discovery, summary-only interpretation and incomplete-evidence capture planning. Review findings were checked against actual source/fixtures and corrected.
- Signed Release build and strict/deep signature verification passed with the existing Apple Development identity. Application and dSYM UUIDs match: `559F43D2-0DF8-31D5-950D-1BCD18DBDA57` (arm64).
- Short producer fixture: mean 3.26 µs per metadata admission (1,000 calls), 66.49 µs per short text admission (100 calls), excluding flush. This measures synthetic producer cost under ordinary writer contention, not maximum-size redaction, tail latency, concurrent producers or native audio overhead.

Before signed-app acceptance, install/relaunch requires specific authorization. Then verify the persistent capture indicator, Stop leaving application work alive, export during capture producing a labeled prefix, no capture after relaunch, Bluetooth rapid presses, and movie/speech playback restoration. Record build UUID, route and timestamps; start content capture only when text/audio is needed to answer the unresolved question.

Codex latency observations include once-per-run reasoning/tool/answer milestones, queue wait, metadata RPC durations, and separate compact/timeline publication. `details.codex` preserves only the fixed Luna model, allowlisted Low/Medium effort and connection warmth; the progressive CLI retains this metadata. Publication is not a native-render timestamp. See [CODEX_LATENCY.md](../agent/CODEX_LATENCY.md).
