# Companion diagnostics

## Implemented evidence pipeline

`DiagnosticStore` owns bounded admission, local sequence numbers, manifests, retention and file writes. The admission lock guards sequence/health/capture cutoffs; its utility queue owns files. State/resource owners emit typed metadata or snapshots without awaiting disk. `InteractionTraceStore` preserves its in-memory timeline interface and mirrors events into schema v2; its legacy writer is disabled in the running app, while historical v1 files remain readable by the CLI.

Metadata links opaque launch, conversation, interaction, recording, submission/run, connection, RPC, thread/turn alias and playback IDs. Process observations have connection scope: stderr cannot independently identify which concurrent turn produced a line. The CLI exposes those links for narrower timeline queries. Scene IDs are reserved for future context capture; there is no screenshot capture here.

RPC ownership retains method, start time and local correlation. Rejections expose numeric codes in metadata rather than raw server error text. Process launch/EOF/frame/write/exit/reap paths, transcription queues, capture recovery, speech/playback and UI transitions are observable. Snapshots report phases, counters, resources and freshness; unknown or old observations must not be interpreted as currently idle.

## Storage and capture contract

Root: `~/Library/Application Support/MacVoiceCompanion/Diagnostics`. Files use `0600`, directories `0700`. Metadata uses 1 MiB segments with seven-day/16 MiB retention and a 2,048-record admission limit. Content backlog is capped at 4 MiB. Retention reserves space for the next segment/session, so evidence may be evicted before the nominal total cap. Collection losses and file failures are visible independently of the failed writer; nothing is uploaded.

Manual capture starts/stops/deletes from the menu. Its menu-bar symbol changes to a recording circle while active, and the open menu states that text and microphone audio are being captured. It accepts selected prompt/transcript/agent/error text, sanitized stderr during authenticated agent work, and 16 kHz mono PCM16 from the existing conversion worker. Authentication/configuration requests suppress process content; raw RPC envelopes, authentication/configuration responses and unknown protocol payloads are not copied. Known keys and recognized credential patterns are redacted before text writes. Arbitrary user text, tool stderr and audio can still contain sensitive information. Stderr fragments spanning a capture or eligibility boundary are discarded through the next newline so a credential suffix cannot escape its prefix's redaction.

Capture stops admitting data after 15 minutes or 64 MiB, stays disabled on relaunch, and retains sessions for 24 hours under a 256 MiB total cap. Stopping capture leaves microphone/Codex/playback lifecycles intact. Accepted writes complete against their original session. PCM artifacts preserve converted sample offsets, converter tails and gaps; cancelled/cutoff prefixes are not presented as whole recordings. No additional microphone tap or hardware route is created.

`status.json` updates after 250 ms coalescing and at five-second heartbeats. Its build identity includes Mach-O UUID and runtime defaults, not account credentials. Per-component timestamps, writer/main-actor heartbeats and collection health support stale-state interpretation. Ten seconds is the CLI freshness threshold, not a turn or microphone timeout.

## Agent and menu access

Start with `python3 scripts/diagnostics.py summary`; drill down with `inspect`, `timeline`, `sessions` and `artifact`. [Command reference](../.agents/skills/diagnose/references/inspection.md) describes pagination, output bounds, selectors and content flags. The implementation lives with `$diagnose`; the repository CLI delegates to it. JSON defaults to 20 records/8 KiB, with explicit limits up to 64 KiB.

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
  --backend-directory "$HOME/Library/Application Support/CompanionComputerUse/diagnostics"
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

For a stuck app, first inspect `status` and heartbeat ages. After explicit authorization, locate only the Companion process and use macOS `sample PID 5 -file OUTPUT` for a five-second hang sample. Treat the sample as potentially sensitive; do not collect other processes or trigger a broad system dump by default.

App crash reports are under `~/Library/Logs/DiagnosticReports`. Ordinary bundles include `crashes.json`: up to five app-named reports' readability, recognized exception category, parsed timestamp and application image UUID. Raw stacks, paths and prose are excluded. The CLI adds raw app-named `.ips` reports only with `--include-system-reports`; missing, unreadable or truncated evidence stays labeled. Match the report's image UUID against `dwarfdump --uuid APP_BINARY` and `dwarfdump --uuid APP_DSYM` before symbolication. Retain the matching signed build and dSYM; a different build's symbols cannot establish source locations. Missing reports/symbols remain unknowns.

## Verification boundaries

Deterministic Swift/Python tests cover admission/rotation/failure health, capture scope/accounting/redaction, converter-tail/audio gaps, RPC rejection/timeout/correlation, safe artifact reads, cursor/budget behavior and export/replay completeness. Build checks do not prove native microphone/playback behavior. Signed-app capture indication, Bluetooth/rapid presses, playback restoration and active-session exports remain explicit manual acceptance; changing diagnostic state must not open hardware or replay services.

Validation on October 12, 2026:

- Focused Swift checks: 51 tests, zero failures; final coordinator/client follow-up: 25 tests, zero failures.
- `scripts/test-integration.sh automated`: 31 tests, zero failures. Full suite: 214 executed, four explicit live-service/microphone/speaker skips, zero failures.
- Python CLI: 35 tests, zero failures, including original Foundation numeric dates, large artifact indexes, escaped excerpts and missing manifests. Independent fixtures additionally checked exact progressive pagination, standalone RPC discovery, summary-only interpretation and incomplete-evidence capture planning. Review findings were checked against actual source/fixtures and corrected.
- Signed Release build and strict/deep signature verification passed with the existing Apple Development identity. Application and dSYM UUIDs match: `559F43D2-0DF8-31D5-950D-1BCD18DBDA57` (arm64).
- Short producer fixture: mean 3.26 µs per metadata admission (1,000 calls), 66.49 µs per short text admission (100 calls), excluding flush. This measures synthetic producer cost under ordinary writer contention, not maximum-size redaction, tail latency, concurrent producers or native audio overhead.

Before signed-app acceptance, install/relaunch requires specific authorization. Then verify the persistent capture indicator, Stop leaving application work alive, export during capture producing a labeled prefix, no capture after relaunch, Bluetooth rapid presses, and movie/speech playback restoration. Record build UUID, route and timestamps; start content capture only when text/audio is needed to answer the unresolved question.

Codex latency observations include once-per-run reasoning/tool/answer milestones, queue wait, metadata RPC durations, and separate compact/timeline publication. `details.codex` preserves only the fixed Luna model, allowlisted Low/Medium effort and connection warmth; the progressive CLI retains this metadata. Publication is not a native-render timestamp. See [CODEX_LATENCY.md](CODEX_LATENCY.md).
