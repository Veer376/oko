# Computer Use P3 — Programmatic Codex evaluation and first reliability findings

**Status: partial P3 acceptance; not a P3 sign-off.** Captured November 3, 2026.
Code remains **uncommitted** in `.worktrees/p2-diagnostics`. No deployed MVC
app, signed driver, macOS signing or TCC grants were changed for these trials.

## Source pipeline (important distinction)

The opt-in `Tests/CompanionProgrammaticAgentE2ETests.swift` invokes the
**production MVC code** from a separate XCTest host:

`CodexAgentCoordinator.submit → CodexAppServer → CodexClient (app-server) → ComputerUseBridge → Node MCP → signed Veer376/CuaDriverLocal → disposable Native Fixture`.

- Codex launches with MVC's **own** `CODEX_HOME` at
  `~/Library/Application Support/MacVoiceCompanion/Codex`, **not** `~/.codex`
  or a new `codex exec` CLI run.
- The test uses a separate temporary conversation-defaults domain, sandboxed
  scratch directory, and private Computer Use backend. It does **not** inject
  into the running Companion GUI's existing stdio process.
- The CUA backend allowlists only
  `dev.macvoicecompanion.computeruse.fixture`. Its native driver is the
  existing installed `CuaDriverLocal.app`; the shared desktop lease and
  background-only policy remain in force.
- The original live installed Companion is deliberately left untouched.
  This test-host acceptance is **not signed-GUI, voice, or GUI Stop evidence**.

## Recorded programmatic P3 trials — every attempt retained

Source: `~/.local-system/scratch/2026-11-03/p3-headless-e2e/`.
Recompute with:

```bash
python3 scripts/score_p3_programmatic.py \
  --evidence-root ~/.local-system/scratch/2026-11-03/p3-headless-e2e
```

| Trial | Requested test | Independent verdict | Source-local elapsed | Trace |
| --- | --- | --- | ---: | --- |
| 001 | click A | **failed**; startup `account/read` cancelled, A did not increment | 2,133 ms | not live-joined |
| 002 | click A | **failed**; reproduced `account/updated` preparation invalidation | 1,060 ms | not live-joined |
| 003 | click A | **passed**; A +1, B unchanged | 9,941 ms | historical app health stale on later read |
| 004 | click B | **passed**; B +1, A unchanged | 8,712 ms | historical app health stale on later read |
| 005 | set A text | **passed**; exact text set, B unchanged | 8,367 ms | historical app health stale on later read |
| 006 | test-host startup | **inconclusive**; Xcode runner stalled before the test body; no oracle captured | — | no interaction created |
| 007 | click A again | **passed**; A +1, B unchanged | 8,555 ms | **complete** live app/backend join; 1 linked tool |
| 008 | pre-dispatch Stop, then fresh click A | **passed**; first input retired before dispatch, new input caused A +1 only | 10,024 ms | **complete** live app/backend join; 1 linked tool |
| 009 | in-flight JS Stop, then fresh click A | **passed**; JS request was started and cancelled, fixture unchanged before new input; new input caused A +1 | 8,120 ms (fresh request only) | **complete** live app/backend join; fresh request linked `reset` and `js` |
| 010 | same scenario, stricter preflight proof | **passed**; backend proved cancelled JS had `not_dispatched` native delivery, completed cleanup and zero native starts before fresh A +1 | 5,540 ms (fresh request only) | **complete** live join; 1 linked `js` tool |

Experimental mixed-revision result: **7 passed / 2 failed / 1 inconclusive**
out of 10 attempts, including the runner-start gap in the denominator. The
seven successful submission-to-verdict measurements were
`[5540, 8120, 8367, 8555, 8712, 9941, 10024] ms` (median **8,555 ms**). These runs mix
cold startup, different model turns, one cancelled request and changing
development code; **do not** use them as a production success-rate or latency
comparison. Earlier traces that were collected after test-host exit cannot be
retroactively described as fully healthy, even though the fixture results and
backend events remain available.

Raw per-trial `result.json` contains numeric/boolean fixture postconditions
and interaction UUID. `timeline.json` is saved in-process when available.
`scripts/score_p3_programmatic.py` uses the existing independent-check scorer,
validates per-interaction completed tool receipts, and marks missing runner
evidence **inconclusive** rather than silently omitting it. The tool receipt
itself does not prove an application effect.

The final scorecard is at
`~/.local-system/scratch/2026-11-03/p3-headless-e2e/scorecard.json`;
SHA-256 `f2509cb420737f7e2fc9d50ddfff209585907174de3ceec4e83bae8e3bddb95a`.
Of ten attempts, **four** have saved complete, in-process joined traces;
earlier runs must not inherit those capture-coverage claims.

## Verified reliability issue: startup account notification race

The first two real test runs reached Codex app-server initialization, then
`account/read` was cancelled by an `account/updated` notification. No native
tool call was dispatched and the fixture counters stayed unchanged. The
follow-up instrumentation emitted
`preparationInvalidatedByAccountNotification` during the second failure.

`CodexClient.prepare(conversation:)` now retries **only metadata preparation**
once if the account-notification revision changes while preparing. Explicit
Stop, client retirement, or unrelated failures do not qualify; no model turn
and no uncertain native effect is replayed. New fixture-driven unit tests
cover one successful recovery and bounded failure under repeated notifications.
The next real Codex → CUA → fixture runs succeeded, and trial 008 verified
pre-dispatch Stop followed by a fresh independent submission.

## Controlled in-flight Computer Use Stop and recovery (trial 009)

The first Codex turn was deliberately made to await a never-resolving JS
promise **without invoking any native desktop method**. Its exact interaction
emitted `computerUseRequestStarted` for MCP `js`, then `stopRequested` and
`runEnded(cancelled)`. The independently saved fixture still had A=3, B=1,
and unchanged text before any recovery attempt.

Only after observing the interrupted phase and unchanged fixture did the
test submit a **new** request. That request executed `reset` then `js` and
produced A=4, B=1. The fresh interaction's joined trace was complete, with
**two** linked CUA tool calls and no capture gaps. The submitted-to-verdict
time for the fresh request was 8,120 ms; it does not include the first turn's
model latency or Stop cleanup, and these intervals must not be added across
processes as if they shared a clock.

This is **verified in-flight JS transport cancellation and recovery**, not
proof that macOS can cancel or roll back an already-dispatched mouse click.
That native unknown-effect case remains open.

In trial 010 the harness additionally **refused a fresh submission until**
read-only backend journal evidence linked the first JS tool call to
`delivery=not_dispatched`, a completed cleanup record and **zero**
`native_start` records. The fixture was independently unchanged before that
decision; the new turn then verified A=5, B=1, with a complete paired trace.
The evaluator explicitly marks an unproven native preflight as inconclusive
even if a later fixture counter happens to match.

## Focus P2 failure — clearer causal classification

P2's `signed.p2f.s04_focus_transition` remains a **FAILED requested task**:
the correct B button was clicked, but B did not become key. P3 source review
shows why a focus guarantee must **not** be inferred from that receipt:

- The native CUA adapter explicitly requests `delivery_mode: 'background'`
  (`ComputerUse/src/native/provider.ts`).
- Backend status explicitly reports `foregroundPolicy: 'background_only'`
  (`ComputerUse/src/server.ts`).
- There is no authorized foreground-window activation operation exposed by
  the current Companion CUA facade. `AXRaise` was independently refused in
  P2; do not interpret that refusal as proof macOS can never activate windows.

**Classification:** current **capability/contract gap** for a task requiring
foreground activation, not evidence of a mis-targeted click. The actual P2
requested postcondition still failed. A separate explicit, permission-gated
foreground activation API and an independently checked focus transition
would be needed before promising that behavior. Do **not** silently convert
the background-only native adapter into foreground control during P3.

## Remaining P3 acceptance gates

1. Repeatability under *one fixed, pinned candidate* (not mixed source
   revisions), with bounded 10+ sample fixture cohorts and complete live
   diagnostic capture. Preserve failed and inconclusive attempts.
2. **Native-effect-uncertain** Stop/retirement and fencing, including stale
   input refusal, second Stop, crash/reconnect, and no automatic retry of
   uncertain effects. In-flight JS transport Stop and fresh-run reset are
   now verified; native input cancellation is not.
3. Separate signed-app GUI test acceptance, real user permission state,
   native focus capability decisions, and any microphone-origin path.
4. Preserve the P2 signed-GUI baseline **13/16 independently passed** as
   a different cohort; do not compare it directly with these XCTest runs.

## Reproduction

```bash
COMPANION_P3_AGENT_E2E=1 \
COMPANION_P3_SCENARIO=stop-fresh-a \
COMPANION_P3_ORACLE=/absolute/private/fixture/oracle \
COMPANION_P3_OUTPUT=/absolute/private/fresh-result-directory \
scripts/test-p3-programmatic-agent.sh
```

Other supported scenarios are `click-a`, `click-b`, `set-a`,
`stop-inflight-fresh-a`. This harness
requires an **already-running signed disposable fixture** and refuses to run
without explicit environment opt-in; every attempt needs fresh evidence.
The Xcode project generation ignores duplicate test-documentation markdown
resource names but retains real test-data resources.

## Regression evidence

- `xcodebuild` selected `CodexClientTests`, `CodexAgentCoordinatorTests`,
  `ComputerUseBridgeTests`: **141/141 passed** (XCTest result bundle, no skips).
- `ComputerUse/npm run check`: **151 Node tests, 24 Python tests passed**, and
  TypeScript, lint, formatting and build stages succeeded.
- `python3 -m unittest discover -s Tests -p test_p3_programmatic_score.py`:
  **7/7 passed**; independently misattributed tool receipts and preflight
  mutations deliberately fail scoring.
- `python3 -m unittest discover -s Tests -p test_reliability*.py`:
  **29/29 passed**.
- `python3 -m unittest discover -s Tests -p test_computer_use_timeline.py`:
  **9/9 passed**.
- The installed `/Applications/Companion.app`, signed `CuaDriverLocal.app`,
  installed CUA profile and other user applications were not replaced.
