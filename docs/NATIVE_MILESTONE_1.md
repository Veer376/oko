# Native milestone 1 — current evidence

Updated 20 October 2026. **In progress; full native stage not accepted.** Current selected-candidate and ledger authority is `research/native-checkpoint-current.json`. Earlier results in `research/native-milestone-1.json` and `research/native-milestone-acceptance-ledger.json` remain historical build-specific evidence.

The resumed checkpoint in [NATIVE_CHECKPOINT_2026-10-20.md](NATIVE_CHECKPOINT_2026-10-20.md) supersedes earlier current-build claims below. V2 selection includes the transport/configuration and retained producer contract; historical summaries do not promote a current candidate. The [coverage map](NATIVE_COVERAGE_MAP.md) distinguishes native variants from cross-stage reliability gaps and identifies missing producers separately from demonstrated defects.

## Latest latency correction — opt-in daemon transport

The new `DaemonSocketDriverClient` uses our standalone helper's existing local protocol and explicit CLI session namespace. It retains native policy enforcement, validates version/PID metadata before dispatch, and uses a separate socket per call so Stop does not wait behind an admitted operation. No private reference credentials or helper authorization are reused. The opt-in `COMPANION_CUA_NATIVE_TRANSPORT=daemon` mode requires an explicit socket. CLI remains the default; installed Companion configuration and signed helper are unchanged. Replies are bounded to 64 MiB/30 seconds; post-dispatch transport failure is unknown and never replayed. A changed daemon process requires a fresh provider/authority boundary.

Eighty candidate MCP trials (ten per stale-target variant) have the expected effects. Recovered-click median/p95 fell from 382–387/403–410 ms to 255–267/281–296 ms. A separate ten-reference-observation unique-replacement comparison has median/p95 130.7/167.4 ms versus candidate 254.7/280.7 ms. Its p95 exceeds the max(20%,100 ms) allowance by 13.3 ms. This remains a latency investigation, not an accepted parity gate. Full AX collection/uniqueness and exact desktop/window checks remain intact. Other variants do not yet have repeated reference distributions or thirty final pairs.

Authorized fresh-reference-helper experiments now establish cold-process comparisons rather than comparing a fresh candidate against an hours-old reference. Each rich-format cohort contains **one first-process paste and nine later pastes**, with system/XPC caches uncontrolled. Markdown on the previous CLI path was 337.0 ms versus reference 208.7 ms. On daemon transport, first Markdown was 253.2 versus fresh reference 177.6 ms, within the allowance. First HTML was 393.5 versus reference 280.4 ms, exceeding the allowance by 13.1 ms. The nine later candidate Markdown pastes were 80–102 ms and HTML 84–92 ms; all effects/formatting checks passed. No warm-up was discarded, AppKit import was not replaced, and HTML startup is not declared fixed. Repeated cold lifetimes remain necessary before reporting a cold distribution.

The first signed safety attempt retained native pending-cleanup details but lost their structured error code in the new adapter. Logs prove Stop reached the native checkpoint and final exact cleanup succeeded; the missing code broke pending-cleanup recognition. Normalization now matches the CLI, with an explicit pending-code regression and a rejected code-loss mutant. On corrected code, all 39 signed native checks, 34 inherited-host Stop assertions, 181 JavaScript tests and 48 Python tests pass. All eight stale-target/refusal variants also pass a final corrected-code recheck. No wrong/sibling/one-second delayed mutation was observed in those trials. Owned helper/fixture cleanup is confirmed and all 1,473 reference entries still match.

Timing cohorts precede that error-code correction and retain their exact runtime bytes. Success paths did not change, but the corrected-code eight-case recheck is not a new ten/thirty paired timing gate. The frozen CLI campaign ledger remains historical evidence; daemon transport has no full-stage promotion. Evidence and failed preconditions: `research/native-latency-correction.json`.

## Current correction and signed build

The current helper is `965e0db1c5e95bd6526359a8b97f684c44c6220db4880d3eaa4d09c4e57c2bea`; fixture `fe2fba65c054d7add6bbaf9a51ca1c075c9ab3cc3a33661a209efe4d34ab5f3c`. Its bundle and signing identity are unchanged. The only native source difference from the preceding frozen build is an early observation exit after another clipboard writer changes the original change count. Ownership cannot be re-established by waiting for that retired token. The existing uncertain-result error, no-input-replay contract and conditional restoration remain.

The newer-writer case meets both ten exploratory and thirty final paired gates. Final effects are 30/30 each; reference median/p95 is 128/138 ms and candidate 133/144 ms. Candidate p95 was 306 ms before the correction. Independent fixture records prove one paste, the intended text and preservation of the newer writer. No clipboard contents enter ordinary diagnostic records.

Fresh plain-text, Markdown and HTML exploratory checks each show 10/10 correct effects per engine, including bold formatting for rich inputs. The retained first Markdown trial took 320.75 ms and still fails that exploratory latency threshold. Subsequent diagnosis reproduced the first-rich-use cost in six fresh owned helper lifetimes: 330–352 ms for the first rich paste versus 139–169 ms for subsequent rich pastes. HTML-first has the same cost; plain-text-first does not initialize the rich path. One valid overlapping stack capture records 182 observations in the AppKit HTML-import path, including `NSAttributedString` and its XPC work before clipboard mutation. Sampling counts are not exact elapsed times. This attributes the reproduced class; the exact original trial lacked phase observations.

The implementation keeps native AppKit formatting and exposes first-use cost rather than hiding initialization in a discarded warm-up. Equal-coldness reference comparisons remain unavailable, so neither the old latency failure nor the full gate is promoted. The six controls are candidate-only diagnosis, not additional acceptance trials. Three invalid sampling captures remain retained. The sampler now separates admission from completion, fixes readiness time at the first marker and drains failed child processes. A mutation test detects the original readiness-timestamp overwrite.

Current signed safety evidence remains 39 native checks and 34 inherited-host Stop assertions on this unchanged helper. These exercise the actual helper and disposable fixture, not the signed Companion app's Stop button. Latest checks are 724 macOS unit tests (six explicitly ignored), 173 root JavaScript tests and 48 Python tests. Retained unchanged-code checks are 1,068 core tests (one ignored), 329 CLI tests and 116 focused SDK tests. All 1,473 installed reference entries were reverified after the discovery runs and still match. Owned helper/fixture processes were stopped. Reports: `research/native-rich-paste-diagnosis.json` and `research/native-refetch-discovery.json`.

## Stale-index discovery

One controlled reference/candidate pair per variant agrees on effects; none mutates the sentinel or sibling windows, and no delayed action was observed during the one-second post-return check. These are discovery results, not ten exploratory/thirty final paired gates.

| Perturbation | Observed effect on both engines |
| --- | --- |
| Retained object reordered and moved | Original target acted once |
| Retained object moved | Original target acted once |
| Source order changed | Original target acted once |
| Same object removed and reinserted | Original target acted once |
| Unrelated field value changed | Original target acted once |
| Removed target replaced by one with identical attributes/identifier | Replacement acted once |
| Removed target replaced with a different identifier | Refused; no action |
| Two identical replacement candidates | Refused; no action |

Thus retaining the original object is not a universal reference requirement: a uniquely matching replacement can be valid. Matching predicates beyond these controlled cases remain unresolved. The initial reference reorder attempt remains invalid because an old rollout pointer prevented finalization before its oracle was reset. The coordinator now captures target effects before receipt export and refuses to reset unfinished or unsafe trials. Actual setup and input receipts are retained for the eight valid reference observations.

Recovery latency remains open. One instrumented candidate replacement operation took 386 ms: approximately 50 ms for the original refusal, 49 ms for window validation, 119 ms for a fresh AX snapshot and 163 ms for the final click. The corresponding single reference discovery trial took 152 ms. An ordinary moved-target profile used one click RPC. These observations explain the extra path without establishing a latency distribution or authorizing removal of identity/uniqueness checks. No production recovery code changed in this investigation.

The repeated candidate investigation now contains 80/80 expected effects: ten trials for each of the eight variants above, through the actual candidate MCP. Recovered-click median/p95 spans 382–387/403–410 ms; moved/value-only retained targets span 178–183/193–196 ms; refusal cases span 218–223/244–249 ms. All forty successful recoveries have exactly the expected four-call sequence. Reference still has one discovery observation per variant, so these candidate distributions do not meet the repeated paired gate or establish a latency regression distribution against reference.

The trial checker now verifies the exact permitted instance, action-record/counter agreement, process/window/generation continuity, operation bracketing and a one-second late window. Sibling text/counters, field values and available clipboard fingerprints are checked after the late window as well. Empty clipboard fingerprints supply no clipboard-preservation evidence. Action completion has a separate timestamp from the following AX observation. Seven focused checker tests and all 173 root JavaScript / 48 Python tests pass. Eighteen retained valid historical discovery/profile trials also satisfy the stronger checker. No historical input was replayed.

A read-only transport experiment alternated thirty `list_windows` calls per client on the same owned helper. CLI median/p95 was 33.8/37.4 ms; existing persistent MCP transport was 15.2/19.4 ms. Initial calls are retained separately at 72.9 and 92.4 ms. Exact fixture identity/effects remained stable and the persistent proxy drained/exited cleanly. This measures transport benefit, not input/Stop compatibility or reference equivalence. The persistent client serializes calls; production adoption requires an independently deliverable Stop path, exact transport-session ownership and failure/retirement evidence. Merely replacing the CLI client would not establish those properties. No production transport or native recovery code changed. Owned helper/fixture cleanup is confirmed.

Evidence: `research/native-refetch-repetition.json` and `research/native-transport-profile.json`, with retained receipts, snapshots, RPC records and runtime-source copies. Next: repeated reference observations and final paired stale-target trials; investigate transport/Stop ownership before any production transport change. The original physical-display and broader native-stage gaps remain.

The matrix now follows the frozen acceptance campaign rather than the last diagnostic process session. Diagnostic launches cannot erase or promote accepted evidence; explicit historical session selection remains supported. The current-build ledger remains one matched, four unavailable and eighty unresolved variants.

## Completed preceding frozen campaign

Helper `377ad9b104e26faa30931d64cacf18a655128623f83bf9993dfe8b65a325b483` completed all 36 final batches: 12 cases × 30 trials per engine. Candidate effects passed 360/360; reference passed 330/360, with all 30 failures in Unicode typing. Every counted capture was healthy, source artifacts stayed unchanged, and no final trial was excluded. Eight scenarios met both exploratory and final gates on that build. These results remain version scoped after the clipboard correction; they are not silently promoted to the new helper.

| Case | Effects reference / candidate | Median/p95 ms, reference → candidate | Final result |
| --- | --- | --- | --- |
| paste-markdown | 30/30 / 30/30 | 136/156 → 139/150 | meets_declared_scenario_gate |
| paste-html | 30/30 / 30/30 | 137/156 → 138/147 | meets_declared_scenario_gate |
| paste-newer-writer | 30/30 / 30/30 | 126/153 → 296/306 | investigate_latency |
| value | 30/30 / 30/30 | 213/222 → 53/62 | meets_declared_scenario_gate |
| key-left | 30/30 / 30/30 | 4/10 → 96/107 | meets_declared_scenario_gate |
| key-select-all | 30/30 / 30/30 | 4/10 → 101/111 | investigate_latency |
| selection | 30/30 / 30/30 | 205/218 → 48/54 | meets_declared_scenario_gate |
| cursor-before | 30/30 / 30/30 | 207/218 → 47/54 | meets_declared_scenario_gate |
| cursor-after | 30/30 / 30/30 | 205/217 → 47/52 | meets_declared_scenario_gate |
| paste-text | 30/30 / 30/30 | 129/144 → 138/146 | meets_declared_scenario_gate |
| click | 30/30 / 30/30 | 108/114 → 157/162 | meets_declared_scenario_gate |
| unicode | 0/30 / 30/30 | —/— → —/— | insufficient_timing_evidence |

Select All exceeds the configured p95 allowance by approximately 1 ms and remains a reported regression. Indexed click meets its final gate, but two exploratory reference trials lost the key-window precondition, leaving that scenario's full gate open. Unicode preserves the reference failures: candidate 30/30 versus reference 0/30. There are no commonly successful Unicode pairs from which to calculate comparable successful-completion latency.

The frozen campaign's ledger, traces, exact tool receipts, analysis provenance and retained invalid setup attempts remain in its evidence directory. The two resumed final attempts stopped before native input: one had thumbnail geometry, the other lacked its persistent test binding. Neither counts as a pass. The receipt collector now requires completed setup before an operation and after any explicit REPL reset. A regression test failed before this correction; all 36 retained final receipts pass the stronger chronological validation.

## Evidence authority and limits

Reference input uses the actual Codex `mcp__cua_repl.js` tool. Candidate input uses this repository's MCP server, persistent evaluator, CUA facade, OpenSky adapter, CLI/IPC and signed helper. Each side runs sequentially against the same disposable AppKit fixture. Target-side observations establish effects independently of tool success. Attempt duration, successful completion and application settlement remain separate; failed reference behavior is reported rather than copied.

Thirty successes have a descriptive 95% Wilson interval of approximately 88.6–100% under independent Bernoulli assumptions. These cases do not establish general application reliability, complete API parity or all native method variants. The strict current-build ledger has one matched variant, four explicitly unavailable variants and eighty unresolved variants; missing runners and hardware are not waived. The preceding build's eight matches remain historical evidence.

Earlier observer ownership, focus, exact-window targeting, Select All responder and status-PID corrections remain documented in [observer lifecycle evidence](WINDOW_OBSERVER_LIFECYCLE.md) and retained reports. Builds before helper `377ad9b1…` remain historical.

## Remaining milestone requirements

| ID | Remaining work |
| --- | --- |
| N1 | Menu/responder/Catalyst and representative native application corpus beyond this AppKit fixture. |
| N2 | Exact-build breadth after the clipboard correction, Select All p95, click exploratory focus losses, Unicode compatibility and return/capture/protection correspondence. |
| N3 | Eight discovery pairs agree; full ten/thirty frozen counts, broader matching predicates/flags, absent attributes, AX/image/index consistency and recovery latency remain. |
| N4 | Broader capture/permission-loss acceptance and physical secondary/negative-origin displays. Only the built-in Retina display is available. |
| N5 | Broader crash/disconnect, expiry, queued/deadline, held-input and foreground contention. Current signed Stop/recovery checks and observer ownership tests remain scoped evidence. |
| N6 | Equal-coldness reference timing and full rich-paste gates; multiple clipboard items, write/restore failures, post-write cancellation and alternate layouts. First-rich-use AppKit cost is reproduced. Holds, modifier-assisted clicks and fractional indexed scroll remain unavailable. |

No main Companion deployment, TCC change, credential change, production MCP registration or default-backend replacement occurred. Companion's actual signed Stop/Force Stop, helper supervision and combined voice/native/borrowed-Chrome workflows remain integration acceptance work.
