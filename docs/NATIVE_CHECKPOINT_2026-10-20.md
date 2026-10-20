# Native checkpoint — 20 October 2026

Status: reviewed checkpoint and bounded validation complete. Full native compatibility is not accepted.

## Reviewed implementation

The selected-candidate manifest now hashes the execution transport/configuration, Node executable, compiled runtime, source adapters, native patches, fixture sources, producer sources and public experiment catalog. Capture and candidate dispatch verify the selection before setup; the ledger recomputes retained raw samples/oracles and trial corpora. CLI and daemon results cannot share an identity. Original failed trials and legacy verdicts remain retained.

The observation producer requires an independently published snapshot after a complete one-second quiet window, with freshness at most 250 ms. Both quiet and publication waits use checked monotonic deadlines so early timer wakeups cannot shorten the interval. An additional 250 ms lab-only publication interval avoids relying on an AX request being longer than the fixture publication period. Action latency excludes settlement. Missing/malformed brackets produce invalid evidence, not a reporter crash or an accepted trial. Paste rows require fresh per-trial clipboard capture, which is still unavailable.

Every retained post-dispatch snapshot checks identity, capture health and sibling effects. Target effects and input remain stable after the first independent after-observation through the late window. Selection visibility gaps and focus transitions are reported explicitly. This detects captured transient mutations even when restored before the last snapshot; it cannot prove absence of effects between publications.

The exact-window value route now attempts AXRaise under serialized foreground ownership before the existing exact-focus proof. PID/window identity, Stop checks, retained-control focus and the eventual value-write checks remain required. Other HID routes retain their existing behavior. This is a localized correction for an observed valid-sibling refusal, not broader authorization to bypass modal boundaries.

## Retained discoveries before the correction

On helper `965e0db1…`, candidate closed-window and old-process refusals each passed ten discovery trials, preserving both fields and late input counts. A valid retained B field after sibling A became key instead refused safely (one trial, no field mutation). The reference succeeded on that sibling trial, refused the old-process trial, and accepted a closed-B action that changed the hidden retained B field. The closed-window reference result fails our stale-target contract; it is not a behavior to reproduce.

A reference value cohort completed ten actions, but samples 3, 5 and 8 lacked the old narrow late-AX bracket; subsequent normalization crashed. The complete receipt and trace are retained. No acceptance was granted and the evidence was not rewritten under the corrected producer.

A later candidate cohort completed ten actions but one timer woke at 999.90 ms. Its strict timing check rejected the cohort. The producer now waits against a monotonic deadline; the original rejected receipt remains retained. A blocked modal setup and a screen-lock precondition failure also remain recorded. The disposable fixture now ends its own sheet before quitting, preventing a sheet from holding cleanup open; actual sheet-present cleanup subsequently passed.

## Verified results

Selected identity: `eadffb2bcf204a1a175319311853bb2dd6bf6cc1ed827b76d8c02bfd50febc3f`; helper `34d20f79…`; fixture `b5a30841…`. The local campaign is `research/evidence/native-milestone/2026-10-20T08-43-26Z-7978077c-270e-48ca-afc9-4502bdad4c6d`. All 151 selected artifact hashes match; all 1,473 reference hash entries match. Independent review recomputed the raw samples, paired trial artifacts, distinct batches and ledger.

| Check | Result | Scope |
| --- | --- | --- |
| Value exploratory | 10/10 per engine | Exact frozen paired scenario, no exclusions |
| Value final | 30/30 per engine | Distinct batches 0, 1, 2; no exclusions |
| Value final median/p95 | Candidate 33.93/43.44 ms; reference 216.60/224.21 ms | Scripted action only; healthy successful pairs |
| Identity discovery | 53/53 | 10 each for sibling, closed, restarted PID and two sheet configurations, plus three pilots; 895 retained snapshots |
| Signed native regression | 39 checks | Candidate fixture corpus on corrected helper |
| Inherited-host Stop/recovery | 34 assertions | Candidate host-pipe corpus, not actual Companion UI |
| Offline suites | 211 JavaScript; 55 Python; 728 native passed, 6 ignored | Hermetic/build checks, separate from signed evidence |

The final 30/30 result gives a descriptive Wilson 95% lower bound of 88.65% for each engine on this scenario; it is not a broad reliability claim. Identity discovery uses global identity `83ab8001…`: its native binary, fixture and frozen identity runner are the same, but later paired-producer edits changed the global identity. Discovery remains version-scoped evidence, not a donation to the final selected ledger.

The strict selected native ledger has **1 matched (`native.value.normal`), 4 unavailable and 80 unresolved**. All stages remain unaccepted. Full results and paths are indexed by `research/native-checkpoint-current.json` and `research/native-checkpoint-2026-10-20.json`; original ledgers and raw evidence remain historical artifacts.

There is a concrete focus difference: all eleven candidate sibling trials leave B key; the reference trial left A key. Value effects now work, but focus compatibility remains unresolved. The corrected helper refused both real attached-sheet configurations without captured document/input mutation. No wrong-sibling or late input was observed across the 53 discovery trials; unobserved intervals remain outside this proof.

## Coverage and acceptance boundaries

The public [coverage map](NATIVE_COVERAGE_MAP.md) enumerates 85 native variants plus 20 cross-stage deadline/Stop/disconnect/client variants. Producer readiness and evidence presence are separate from selected-build acceptance. Discovery trials do not supply ten exploratory plus thirty final paired trials. The physical second-display and alternate-layout scenarios remain unavailable in this environment; permission revocation and representative-app/menu/Catalyst cases still require explicit scenarios and appropriate authorization.

No Git commit, installed Companion backend replacement, private reference authorization inheritance or global TCC setting change was made. The reviewed Git baseline remains `3427ac6`; source changes are retained in the working tree and private local checkpoint snapshots. Reference artifacts, credentials, generated evidence and build outputs remain outside source control.

## Priority after this checkpoint

1. Resolve the measured sibling focus difference against the reference contract; expand exact-window/process/observation and modal comparisons into complete paired scenarios.
2. Add paired fault producers for queued/admitted cancellation, deadlines, helper/evaluator crashes, lost replies, disconnect/reconnect and client contention; keep accepted/delivered/settled/cleanup phases distinct.
3. Add fresh per-trial clipboard read-back and representative document/menu/responder/Catalyst scenarios. Preserve physical hardware/layout blocks and explicit unsupported options.
4. Complete the remaining native paired matrix before claiming native acceptance; then finish running-Chrome and signed Companion/combined-workflow acceptance. Prior recovery/cold-HTML latency gaps remain separate unresolved scenarios.

Both owned test processes are stopped and the comparison lock is absent. Cleanup also passed with a real attached sheet visible. The installed helper was updated under the existing development identity; the installed Companion backend and CLI default remain unchanged. No Git commit was created.
