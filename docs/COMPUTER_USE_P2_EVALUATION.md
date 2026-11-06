# P2 — Computer Use diagnostics and reliability evaluation

Status: **implementation under review; live signed-app baseline not yet measured**.
The P0/P1 native/signed-GUI acceptance checkpoint on 2 November 2026 remains
valid and is not counted again as newly gathered P2 statistical evidence.

## Ownership and evidence

- Swift `DiagnosticStore` and the Computer Use Node journal retain their own
  bounded writers. `scripts/computer-use-timeline.py` joins their **read-only**
  output by interaction/tool UUID; no additional always-on capture is created.
- `scripts/evaluate-reliability.py` owns independent fixture/signed-app
  postconditions, and can now correlate the outcome with a trace using
  `--backend-directory` or `--timeline-directory`. Its `traceCoverage` is a
  distinct metric from `verifiedPassRate`. A driver receipt, even a successful
  one, does not prove the target application's postcondition.
- A native fixture runner emits `evaluation-results.jsonl` from *separate
  AppKit oracle readbacks* for nine of its acceptance checks. Stop-after-dispatch
  deliberately remains inconclusive. Checks that only inspect REPL replies or
  screenshots do not become independent evidence by assertion.
- A signed **Companion** interaction needs its own independently observed
  target state and real `interactionID`; native fixture results stay in the
  `deterministic_fixture` population and are not promoted to `signed_app`.

## Signed-app evaluation matrix (15 controlled runs)

Run against disposable, explicitly authorized target windows with a separate
oracle, **not** arbitrary user applications. For each run, capture the actual
Companion interaction UUID, any CUA tool-call UUID, the running app build UUID,
the target's numeric/boolean start/end state, delivery uncertainty, and a
read-only joined timeline. Do not use a request or tool receipt as the oracle.

| ID | Workflow | Independent pass condition |
| --- | --- | --- |
| S01 | Exact-window click | Target counter +1; sibling unchanged |
| S02 | Repeat exact click | Each of three separately observed requests increments exactly once |
| S03 | Target background window | Target +1 while sibling remains key and unchanged |
| S04 | Focus transitions | Focus oracle reports the specifically requested window |
| S05 | Native scrolling | Separate NSScrollView oracle reports expected offset delta |
| S06 | Unicode field set | Target content equals generated test seed; sibling unchanged |
| S07 | Text selection | Exact UTF-16 start/length and unchanged sibling selection |
| S08 | Type + caret movement | Target field/caret state matches expected values |
| S09 | Accessibility snapshot | Independent target identity matches requested window; receipt alone insufficient |
| S10 | Unsupported action | Refusal plus unchanged independently observed target state |
| S11 | Authorization/policy denial | Refusal plus no unintended state change |
| S12 | Stop during admitted native operation | No post-Stop follow-on input; ambiguous in-flight effect stays inconclusive |
| S13 | Fresh request after Stop | One verified target action; old context does not act again |
| S14 | Backend reconnect | No replay; newly authorized request can act once |
| S15 | Failure/recovery/focus contention | Record original failure and later recovery separately; never discard failed trials |

These are **planned runs**, not claims of completed P2 results. A run is
`inconclusive` when its independent starting/ending state is missing, native
effect is unknown, or the evidence source is only a tool receipt. If a postcondition
disagrees with the expectation, keep `failed`, even if the tool reported success.
Separate the signed-driver baseline from the signed-Companion baseline.

## Operating procedure

1. Check the working tree, active Companion/CUA ownership, installed driver
   digest, TCC permissions and the disposable fixture. Do not restart or take
   over a live session to improve sample size. The Local System ownership-lease
   fix `ae8b9f2` requires a safe server restart before testing idle takeover.
2. For each controlled case, gather before/after oracle evidence *outside*
   the agent's tool receipt, then emit a minimal JSONL evaluation row using the
   schema documented in `DIAGNOSTICS.md`. Include `interactionID` and `toolCallID`
   **only if actually observed**. A missing identifier is not reconstructed from
   timing or proximity.
3. Produce a read-only joined diagnostic report using the *installed runtime's*
   backend directory, currently
   `~/Library/Application Support/CompanionComputerUse/upstream-native/diagnostics`.
   The top-level legacy diagnostics folder is not a substitute.
4. Compute independent outcome and trace completeness separately:

   ```sh
   python3 scripts/evaluate-reliability.py \
     --input /private/path/to/signed-evaluation-results.jsonl \
     --backend-directory "$HOME/Library/Application Support/CompanionComputerUse/upstream-native/diagnostics"
   ```

   This command does not enable recording, run Codex, or dispatch native input.
   For offline reproducibility, use `--timeline-directory` with existing
   `INTERACTION_UUID.json` joiner snapshots instead.
5. Report separate denominators for `passed`, `failed`, `inconclusive`,
   `traceCoverage` and each environment/build; never drop inconclusive runs.
   p50/p95 is allowed only for **individual same-process measured intervals**,
   with sample counts. A complete workflow latency requires a separately
   instrumented single-clock interval, not summed cross-process spans.

## First live read-only diagnostic finding

On November 2, a metadata-only join for interaction
`eb2cedbe-d7d9-4fa0-b6fe-e99172c6b14c` showed a Computer Use request with
one tool linked across Swift and Node, but **incomplete backend capture or
selection**. The diagnosed tool outcome was `refused_before_dispatch`, and
the app emitted failure events. The join using the legacy top-level backend
folder incorrectly showed `unpaired_tool_events`; the installed profile actually
points to the `upstream-native` home. This is a *diagnostic coverage finding*,
not an independently verified desktop-task failure rate. No native input was
executed to collect it.

## P2 exit criteria

The integration code and synthetic tests passing is an engineering gate, **not**
the reliability baseline. P2 is complete only when the signed GUI produces a
reproducible, independently verified 15-run dataset, reportable trace coverage,
failure taxonomy, usable same-clock timing distributions where available, and
an explicitly documented inconclusive rate. Historical intermittent sibling
focus failures and direct-capture permission rechecks remain distinct follow-ups.

## First controlled P2 native fixture trials — November 2, 2026

The runner used the installed signed `CuaDriverLocal.app` executable, an
**isolated socket** and a disposable signed AppKit fixture. It did not replace
or restart the user's installed Companion or default driver daemon. Evidence is
kept in the local ignored `ComputerUse/research/evidence/upstream-repl/` tree:

| Trial | Native acceptance | Independent evidence score | Interpretation |
| --- | --- | --- | --- |
| `2026-11-02T15-00-59.215Z-130ff009-c717-4a1b-896c-d3d2b6f93dfa` | Two checks, then timed out waiting for sibling B to become key | 1 passed, 0 failed, 8 inconclusive | Fixture focus precondition failed; other scenarios were *not executed*, not silently discarded |
| `2026-11-02T15-25-38.037Z-9b2436d6-33b4-4f0d-b140-061485555eec` | All 11 native checks passed | 8 passed, 0 failed, 1 inconclusive | Stop-after-dispatch remains effect-uncertain by contract |

An isolated follow-up AppKit `focus` command between trials acknowledged and
reported fixture B as key, with the fixture foreground. This narrows the
original failure to an **intermittent focus/precondition or desktop-ownership
interaction**, but does not prove its cause or a native-driver regression.
Both the failure and subsequent passing run are retained; neither is hidden
behind retry. The combined 18-row scorecard is **9 passed, 0 failed, 9
inconclusive** (verified pass rate 50% including unexecuted scenarios). This
is a small, mixed-condition native-fixture dataset, **not** an estimate of
signed-Companion user-task reliability and not evidence that Stop preempts a
previously delivered native effect.

The fixture's configured executable digest label is
`configured_90fb4c50beec61c4b44e`, matching the expected installed local
binary prefix; it does not by itself attest the process which owned the
private daemon socket. The scripted environment records the specific P2
fixture process and socket separately from installed runtime identity.

## Signed Companion GUI — independent P2 trial checkpoint (November 2)

**17 controlled signed-GUI requests executed**, against an independently
observable, disposable signed AppKit fixture. The real installed Companion
image UUID was `2D7AE803-F590-3A4F-A193-41DB0CFC74D8`; the installed
Companion and default signed native driver were not replaced or restarted.
Each request has its own actual Companion interaction UUID, target-state
postconditions and a bounded read-only timeline snapshot. Private evidence:
`~/.local-system/scratch/2026-11-02/p2-gui-eval/`.

The **provisional** scorecard is 10 passed, 4 failed, 3 inconclusive out of
17 (58.82% verified passes including inconclusives). This is **not** a
customer-task success estimate. The four failed classifications include two
background/key focus *precondition* failures, one ambiguous punctuation in an
exact-text test (a corrected trial passed), and one known scorer attribution
defect described below. All original mismatches remain in the evidence; none
has been silently dropped or counted as a success.

Verified independent effects include three successive one-click requests with
no sibling clicks, exact Unicode `setValue` after correcting the test prompt,
UTF-16 selection of `REPL`, an unprovided random fixture marker recovered by
read-only accessibility, and unsupported-action/nonexistent-window refusals
without target mutation. GUI Stop was observed and acknowledged; the fixture
stayed unchanged, but native admission was not proved and Stop is therefore
inconclusive. Fresh request after Stop clicked target A exactly once, with
sibling B unchanged. The scrolling trial independently moved the gesture
viewport from 0 to 250 points while leaving the fixture counters unchanged.

**Open classification defect:** the scrolling interaction had both completed
native tool receipts *and* a refused tool receipt. The scratch scorer chose
`refused` for the whole task and reported `unexpected_native_delivery`, even
though the independent scroll postcondition succeeded. Resolve this using
operation-level causality before reclassifying; do not overwrite the original
row or infer a correct overall delivery solely from one receipt. The keyboard
test had an `uncertain_effect` receipt and retains an inconclusive verdict
despite its mismatched target value/caret, with an audit of that correction.

**Diagnostics coverage:** all 17 bounded joined snapshots were classified
`incomplete`, zero `complete`. The currently running CUA backend journal lacks
a close-time capture health marker and hence reports
`open_capture_or_health_unavailable`; the reader also encounters historical
rotation gaps, and some joined traces hit the 64 KiB output limit. This is not
license to ignore missing events or mark an active writer as lossless. No
complete-trace p50/p95 baseline can yet be claimed. Improve per-interaction
bounded capture verification without restarting another owner's live daemon,
and keep incomplete latency samples visibly separate from a reliable baseline.

**Outstanding P2 categories:** reliable background/key focus transitions,
verified admitted-native GUI Stop, signed GUI backend *process* reconnect,
and complete trace coverage/latency populations. The 17 requests do **not**
imply all 15 distinct planned workflow categories were fully accepted. A
separate intentional backend restart was not performed, to preserve the live
installed app and any existing clients.

## November 3 — read-only attribution and capture-volume correction

The **original 17 signed-GUI evidence rows remain immutable**: their unjoined
classification is 10 passed / 4 failed / 3 inconclusive. The new joined
scorecard is **10 passed / 3 failed / 4 inconclusive**, with the same 17-row
denominator. In S05 (scroll), multiple distinct, paired native tool receipts
include both completed operations and a refusal, but the original evidence
does **not** identify which operation caused the independently observed scroll.
`integrated_scorecard` now conservatively labels that discrepancy
`unattributed_mixed_native_operations` and retains `unjoinedVerdict=failed`.
It does **not** turn an observed scroll into a proven pass. A selected, valid
tool-call UUID and independent state observation are needed for conclusive
operation-level attribution. A genuine postcondition mismatch is still failed.

**Window focus and concurrent desktop use:** the user may have been actively
working on the same Mac during the previous trials. Foreground ownership was
not independently recorded across those requests, so interference is a
plausible explanation, **not an established cause**. The two focus-related
failures remain in historical evidence. Future focus-sensitive acceptance
must capture fixture/window key and foreground ownership before and after
each operation, and explicitly classify an interrupted precondition as
inconclusive rather than a driver defect. Do not obtain a convenient baseline
by taking focus from the user or by silently retrying failed cases.
The evaluator now accepts optional `preconditions` (up to eight, independent
Boolean expected/observed readings); an unmet condition produces
`test_precondition_not_met`, and missing/non-independent evidence produces
`precondition_not_independent`, both inconclusive. The GUI trial harness must
still **actually capture** these observations; the scorer cannot infer
foreground ownership retrospectively. A passing precondition leaves genuine
postcondition failures intact.

The read-only timeline joiner now supports `--evaluation-view`. It discards
duplicate chronology and projects each event to the allowlisted receipt and
same-process duration fields *after* source coverage is inspected. This
reduces output-limit truncation without changing capture-health verdicts.
In a synthetic 140-app/140-backend-event test, the regular 64 KiB view
discarded events, while the compact view retained all events and source-loss
flags. Read-only rejoins of S01 and S05 from the existing installed journals
had **zero output-size omissions**, but remain incomplete due to stale app
capture health and backend open-run/selection uncertainty. The earlier 17
stored snapshots likewise remain incomplete and are **not** retroactively
certified. A full read-only rejoin of **all 17** historical interaction UUIDs
against the existing journals produced 10 passed / 3 failed / 4 inconclusive,
with **0 complete, 17 incomplete, 0 missing** traces. Sixteen reported
`capture_or_selection_incomplete` and one `no_linked_computer_use`.
There is still no complete-trace latency baseline.

Focused verification: 23 Python reliability tests, 9 timeline tests, and
3 Node fixture-evidence tests passed. No installed app/driver was restarted,
no GUI focus was taken, no live native input was dispatched and no signing or
permission setting was altered. The changes remain uncommitted in the P2
worktree for review.

## November 3 — continued source-integrity and sealed-fixture validation

The Computer Use inspector had a separate false-completeness possibility:
a syntactically valid `closed.json` could omit loss counters, or report more
successfully written records than remained readable after the last event was
lost. The reader now rejects partial close health, mismatched writer/readable
counts, and nonempty queues at close. These findings remain **incomplete**
rather than silently treated as healthy. Five Python reader tests and the
existing Node journal tests cover the correction.

The compact joiner now retains finite fractional millisecond durations from
the app and backend; previously app-side fractional samples could disappear.
The integrated scorecard additionally counts allowlisted capture-loss reasons
per distinct interaction, without converting partial captures into latency
populations. A **synthetic closed-journal end-to-end test** exercises
backend-reader -> metadata joiner -> independent scorer, and proves the
healthy fixture reports complete while a missing trailing event reports
incomplete and yields no reportable latency. These are isolated, synthetic
tests, **not** new signed-GUI success evidence.

Backend lifecycle unit tests also exercised graceful EOF, crash/retirement,
reset with pending native work, unknown-after-dispatch, and disconnect fencing.
No default daemon restart, physical GUI operation, app installation, or user
window-focus takeover was performed. Signed-GUI process reconnect and
admitted-native GUI Stop remain unverified acceptance categories.

### Passive focus-interference evidence, ready for future native fixture trials

The disposable `NativeFixture.swift` oracle now publishes only three additional
fields: `foregroundOwned` (the fixture is the foreground application),
`foregroundTransitionCount`, and `externalForegroundSampleCount`. Its existing
100 ms state sampler observes these values without collecting the names,
process IDs, titles, or contents of other applications. The native background
window scenario now attaches a `fixture.foreground_stable` precondition
derived from the independently sampled values before and after the action.
If foreign foreground activity was observed, the evaluator can mark the
trial **inconclusive** instead of blaming the native driver; if the installed
fixture predates this field, the precondition remains **unverified**, not a
fabricated pass. Sampling cannot rule out a switch shorter than the 100 ms
observation interval. This change was source-typechecked but the fixture was
**not built, signed, launched or used for live acceptance** in this continuation.

The signed-Companion GUI acceptance harness still needs corresponding
foreground-ownership observations and separate execution of the remaining
process-reconnect/Stop categories. These cannot be inferred from the offline
unit tests or the historical November 2 screenshots.

### Final non-disruptive verification for this continuation

- Focused Computer Use Node tests: **54 passed / 0 failed** (journal,
  fixture-evidence, runtime, connection retirement and runtime diagnostics).
- Python tests: **41 passed / 0 failed** (27 reliability, 9 timeline,
  5 backend-reader), including the sealed-journal positive/negative path.
- `tsc --noEmit`, Prettier checks of changed JavaScript and Swift 6 AppKit
  fixture typecheck: passed. These are source/offline checks, not a signed GUI
  exercise.
- Read-only rejoin of the 17 historical signed-GUI interactions: **10 passed,
  3 failed, 4 inconclusive** for independent effects, with **0 complete /
  17 incomplete** traces. Aggregated source gaps: stale app capture health
  in 17 interactions and backend capture/selection incompleteness in 16.
  No complete-trace latency distribution is asserted.

Next acceptance is conditional on a separately controlled, quiet desktop
window and exact app/driver build identities. Do not retry focus-sensitive
native input against the user's active desktop, and do not restart the live
installed driver solely to manufacture a closed diagnostic marker. This
checkpoint remains uncommitted in the isolated P2 worktree.

## November 3 — subsequent P2 acceptance work

An isolated integration test now starts two different real MCP backend
subprocesses against the same temporary runtime root, with a confirmed
retirement between them. It verifies that the first process's lease is
rejected by the second, that retained JavaScript bindings are absent, and
that a fresh lease can run normally. This is **not** the signed Companion GUI
reconnection test; no installed driver or foreground desktop was used.

The independent scorecard now treats a verified wrong postcondition as
**failed** even if the tool's delivery was `unknown`. The immutable 17 signed
GUI evidence rows now yield **10 passed, 5 failed, 2 inconclusive**.
Specifically, `signed.s08.keyboard_type_caret` and
`signed.s04.focus_transition_to_b` move from inconclusive to failed because
independent observations disagree with the expected state. The latter does
not establish a driver defect: foreground interference was not independently
captured in that historical trial. Earlier result tables document prior
scorer behavior, not the latest classification.

Full Computer Use checks passed: TypeScript typecheck, lint, formatting,
build, 148 Node tests and 22 backend Python tests. The focused P2 reliability
and timeline Python suites also passed. P2 remains **not fully accepted**:
the historical 17 traces are still incomplete, and signed GUI Stop,
reconnection, and latency acceptance remain outstanding. All P2 changes
remain uncommitted in the isolated worktree.

## November 3 — non-disruptive live capture checkpoint capability

The root limitation in the earlier backend traces was the inability to
verify capture health while a journal was still open. Added an **opt-in**
checkpoint to the Computer Use backend, disabled in the default environment.
With `COMPANION_CUA_DIAGNOSTIC_CHECKPOINT=1`, `get_status` flushes diagnostics
after its own terminal event and atomically publishes a bounded checkpoint
of journal byte prefixes, hashes, and health counters. The separate reader
authenticates the exact prefix, excludes later events and refuses to certify
missing, mutated, truncated, rotated or symlink-backed data. No user-content
data or new desktop control privilege is exposed by the marker.

Confirmed by an isolated **real MCP subprocess** test: get_status produces a
complete read-only diagnostic prefix while the process is running; a later JS
operation is not silently included, and a fresh status request extends the
verified prefix. Independent tests confirm corrupt prefixes and discarded
rotation history cannot become complete evidence. The source was built and
focused journal/connection tests passed. This is **not** an installed signed
Companion acceptance test. In particular, historical 17-row P2 results remain
10 passed / 5 failed / 2 inconclusive with 0 complete traces. The installed
backend was not restarted; the user's active Chrome desktop was not disturbed.

The remaining P2 exit work is still an independently observed controlled
signed-GUI scenario matrix, including admitted-native Stop, genuine GUI
reconnect, correct focus-interference classification and current Companion
capture health. No earlier result has been upgraded without that evidence.

### Exact-run source selection

`get_status` in the opt-in backend now exposes its nonsecret diagnostic run
UUID. A new `--backend-run` flag on the read-only timeline joiner, and an
optional validated `backendRunID` in each evidence row, let the evaluator
inspect **only** that exact backend journal. This avoids treating unrelated
historical open journals as losses from the current run. A dedicated test
confirms the default all-runs query remains conservatively incomplete, while
the explicitly selected healthy run can be complete; malformed run IDs are
rejected. The caller must capture the run identity from the real status
response, never infer ownership from a timestamp.

During this continuation another independently started disposable native
fixture was observed in the P2 worktree, with a separate scratch oracle. It
was left running and unmodified. No extra signed-GUI results are attributed
to this work merely because that fixture is present.

### Source-only validation checkpoint

The opt-in checkpoint was verified end to end with the actual isolated MCP
subprocess: status returned the same diagnostic run UUID as the journal,
read-only inspection certified its flushed prefix without process shutdown,
and later operations remained excluded until a second checkpoint. Altered
prefixes, symlinks, excessive rotation and missing close-health counters
remain incomplete. Exact-run selection and invalid run ID refusal have their
own regression coverage. `ComputerUse/` typecheck, lint and formatting passed;
the backend Python suite passed **23/23**. P2 Python reliability, timeline and
reader tests passed **29/29**, **9/9** and **6/6** respectively. A prior full
Computer Use suite after checkpoint introduction passed **151 Node tests**;
targeted status and reconnect tests were rerun after adding run identity.

**Exit gate remains open:** The signed, installed Companion is a different
process/build from the isolated test backend; the installed code was not
replaced or restarted. A separately running P2 native fixture and an active
user desktop were observed during this continuation. To avoid corrupting
that independent session or hijacking the foreground, no new signed GUI
Stop, reconnect or 15-case reliability matrix was performed. The last
historical signed-GUI tally is **10 passed, 5 failed, 2 inconclusive** with
**0 of 17 complete traces**. New live signed-GUI measurements must have
current app capture health and the exact verified backend run ID before P2
can be marked accepted.
