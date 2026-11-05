# Computer Use P3 — Engineering evaluation and acceptance evidence

**Date:** November 3, 2026 (Asia/Kolkata)
**Branch:** isolated, intentionally **uncommitted** `.worktrees/p2-diagnostics`, HEAD `8fcba32`
**Disposition:** **native reliability acceptance passed; full P3 signed-GUI/agent acceptance NOT CLOSED**.

P3's evaluators, independent fixture checks, per-interaction source joins,
fault-injection runner and repeatability harness are implemented and verified.
The actual Codex agent task results must **not** be promoted to a passing
release metric. The final Mac desktop session was locked and could not provide
valid signed-GUI/focus preconditions. Preserve every failed and inconclusive
result rather than excluding it to improve a score.

## Boundaries: what was tested

1. **Deterministic native contract:** signed installed
   `/Applications/CuaDriverLocal.app` from the Veer376 driver line, test-owned Node MCP
   process, independently observed disposable Native Fixture. The tool runner
   calls an explicit native operation; **no model chooses the action**. The
   binary SHA-256 is captured, but a configured binary hash alone does not
   attest to a source commit or establish the provenance of an already-running
   daemon; source/installation validation is a separate gate.
2. **Agent-level task execution:** MVC's production `CodexAgentCoordinator`,
   `CodexAppServer` and app-owned Codex home in a **separate XCTest host**,
   then Computer Use, the signed driver and the same kind of fixture. The model
   must actually choose and execute the tool. It is **not the installed signed
   Companion GUI**.
3. **GUI acceptance:** the real installed Companion, its native panel,
   authorization, user-facing Stop and signed app diagnostics. This path has
   historical P2 evidence but **no new accepted unlocked P3 GUI cohort**.

**Key invariant:** a successful Codex response, `js` completion or `reset`
receipt is **not** an independently verified desktop action. In every trial,
fixture state is the oracle, task correctness is scored separately from
diagnostic capture completeness, and input with an uncertain native effect is
never replayed automatically.

## P3 evidence summary

| Cohort (separate denominators) | Result | Interpretation |
| --- | --- | --- |
| Signed native deterministic suite, repeat run 02 | **12/12** native actions with exact target/sibling checks | Native API works in tested session |
| Same repeat run 02 | **3/3** admitted-native Stop cycles and **3/3** independent fresh recoveries | No second/late click, cleanup confirmed; first admitted effect remains `unknown_after_dispatch` |
| Signed native repeat run 03 | **12/12** native actions; **3/3** admitted-native Stop/fresh recovery; backend reconnect and test-owned backend `SIGKILL` recovery passed | `SIGKILL` was **after** completed cleanup; signed driver was never killed |
| Experimental headless Codex cohort, mixed development builds | **7 passed / 2 failed / 1 inconclusive**, 10 attempts | Development history only, not a release rate; 4/10 complete live joins |
| Fixed XCTest candidate 1, SHA-256 prefix `8bdd8cb197843e90` | **3 passed / 1 failed**, 4 attempts and 4/4 complete joins | Fourth task did not mutate fixture: Codex used documentation then reset instead of clicking |
| Fixed XCTest candidate 2, same compiled SHA-256 prefix | **0 passed / 12 failed**, 12 attempts and **12/12 complete joins** | Native read-only observation refused, fixture had no effects; Mac session confirmed locked at investigation |

The fixed-candidate runs use a pinned test-host binary, CUA backend, signed
driver binary, fixture binary, and Swift harness source. Candidate 1's three
passing submissions took 8,134, 8,938 and 9,119 ms (median **8,938 ms**).
This is XCTest submission-to-verdict, not microphone-to-effect latency. The
two fixed cohorts are **not additive into a release success rate**: their
desktop session conditions differ.

The first fixed candidate's fourth task had a completed agent reply and
fully joined tool calls, but **zero native dispatch** and **zero observed
clicks** where one was expected. The model consulted documentation and reset; this is a genuine
**agent task failure** and is not attributable to a missed screenshot or
omitted diagnostic event.

In the second fixed candidate, diagnostics for refused observation included
`native_start(method=get_app_state)`, `native_end(outcome=refused,
reason=no_dispatch)` and `tool_end(delivery=not_dispatched)`. No fixture
counter changed in any of the 12 attempts. The evaluator **retained all 12 as
task failures**, with complete captures; the campaign moved to distinct next
scenarios only after each prior failure was proved not dispatched, never
repeated the failed action. At investigation, `CGSessionScreenIsLocked = 1`,
the fixture had `active=false`, both windows had `key=false`, and its own
fixture-only focus command did not establish key-window state. The signed
driver's separate read-only AX probe returned an error while locked. These
observations are **consistent with a locked-session access limitation**;
an unlocked control run is required to prove that is the sole cause.

**Postmortem prevention:** After this finding, the headless Swift harness now
returns an explicit `XCTSkip` before Codex startup if macOS reports a locked
or unverified GUI session. The fixed-cohort CLI also checks
`CGSessionCopyCurrentDictionary()` **before** creating a new evidence cohort or
spending model calls, and refuses to run when locked. That guard was verified
against the currently locked Mac and its XCTest build completed successfully.
The historical 0/12 failures remain unchanged as evidence; they are not
retroactively reclassified as passes.

## Safety-specific tests

`ComputerUse/scripts/p3-native-stop-acceptance.mjs`:

- The fixture publishes an independently confirmed main-thread block.
- A native `click` is **admitted** by the signed driver before Stop.
- Stop returns `cleanup=confirmed`; the target gets at most the admitted
  click, **never** the second queued click, and no late effect after cleanup.
- The first effect remains **unknown after dispatch** even if subsequent
  oracle state shows zero increment; it is not re-labelled a successful
  native action or automatically replayed.
- A **newly authorized** request after cleanup establishes exact +1 click
  with the sibling unchanged.
- A new MCP process cannot recover old JS variables or silently replay input.
- The test-owned backend is then terminated with `SIGKILL` **after confirmed
  lease cleanup**, followed by a separately authorized new-grant action.
  Neither `/Applications/Companion.app` nor the installed signed driver is
  killed or replaced.

The signed native **all-features** acceptance runner independently passed
five pinned clicks but could not establish the sibling-key-window precondition:
the fixture did not become key, so that run stopped before its focus-dependent
cases. This is **not** evidence that an AX background click activates the
window. The current backend advertises `background_only`; foreground focus
must remain a separately declared, permission-gated capability.

## Diagnostic artifacts and their purpose

Raw evidence is local and private; do not commit prompts, user document
contents, application screenshots or capability tokens.

| File | What to inspect |
| --- | --- |
| `~/.local-system/scratch/2026-11-03/p3-fixed-cohort-v2/fixed-12/manifest.json` | Pinned executable/driver/fixture identity and fixed 12-scenario plan |
| `.../trial-001/result.json` | Scenario, immutable interaction ID, expected vs actual fixture state, local elapsed time, task verdict |
| `.../trial-001/app-diagnostics/events-*.jsonl` | App-side Codex, tool admission, Stop, response and run-state events |
| `.../trial-001/cua-home/diagnostics/<run-id>/events.jsonl` | Backend tool/native event records, dispatch and cleanup classification |
| `.../trial-001/timeline.json` | Source-joined per-interaction diagnostics, completeness, tool-specific diagnosis, process-local timings |
| `.../fixed-12/scorecard.json` | Independent all-attempt scoring; 12 failures retained, 12 complete joins |

Other immutable evidence:

- `~/.local-system/scratch/2026-11-03/p3-fixed-cohort-v1/fixed-12/scorecard-v2.json`
  — fixed candidate 1, SHA-256
  `05c4482793c3a69a772baf2584e6b7a6dbbc3f42982ac12ad9d4e3581de2b953`.
- `~/.local-system/scratch/2026-11-03/p3-fixed-cohort-v2/fixed-12/scorecard.json`
  — fixed candidate 2, SHA-256
  `0afd44db07f17b7c8ba5844174ace27cb918a7c3adfe06f15563e0d23332f388`.
- `~/.local-system/scratch/2026-11-03/p3-fixed-cohort-v1/native-stop-repeat-02/result.json`
  — 12 deterministic operations and Stop/recovery; SHA-256
  `009edeaaffb105c3a6639047ed0bb552437e6edb5473098d4cefb39c9a811d8a`.
- `~/.local-system/scratch/2026-11-03/p3-fixed-cohort-v1/native-stop-repeat-03/result.json`
  — includes backend crash/reconnect; SHA-256
  `900f2464b79a3d6a60b23a5c50aaf39611421250ef41e765d7c165ad2790b997`.

## Re-run and release acceptance gates

After a user-initiated **macOS unlock**, observe that the session is unlocked
and the disposable fixture is actually available before beginning. Never
attempt to bypass the lock or relax AX/TCC permissions.

1. **Unlocked fixed-candidate cohort:** rebuild explicitly if source changed,
   pin hashes, run the 12-case plan in a **new private evidence directory**,
   do not exclude failed or inconclusive attempts. Confirm native observation
   availability first and preserve the original locked/failed cohorts.
2. **Signed Companion GUI:** explicitly open its menu-bar **Open conversation**
   panel on an unlocked desktop and run an independently scored GUI sequence
   using the actual installed signed app. Confirm GUI Stop/recovery and source
   capture health under its own build identity. Earlier attempt while locked
   invoked the menu item but exposed no `Companion` AX window, so no accepted
   GUI trial was fabricated.
3. **Reliability decision:** independently assess model planning failures,
   native refusals, wrong-target mutations, unknown-after-dispatch cleanup,
   trace completeness, and app/driver permissions. Do not turn a perfect
   native API cohort into a claim of perfect **agent** task success.

Useful commands (only with a currently running disposable signed fixture):

```sh
COMPANION_P3_AGENT_E2E=1 python3 scripts/run-p3-fixed-cohort.py \
  --oracle '/absolute/private/fixture/oracle' \
  --output '/absolute/private/new-fixed-cohort' \
  --derived '/absolute/private/pinned-derived-data'

python3 scripts/score_p3_programmatic.py \
  --evidence-root '/absolute/private/new-fixed-cohort'
```

## Regression verification and change discipline

Validated: signed pinned native driver fixture operations; Codex/Computer Use
headless live test-host integration; complete app/backend diagnostic joins;
`ComputerUse` TS typecheck, lint, format check and build; 151 Node tests;
24 backend Python tests; 29 evaluation regressions, 9 timeline regressions,
7 P3 score regressions, plus additional fixed-campaign safety tests. The
selected Swift `CodexClient`, `CodexAgentCoordinator`, and bridge suite had
141/141 passing tests in the previous P3 run. No source change here required
replacing the user's installed app or restarting its signed native driver.

**Final status:** P3 test **engineering and evidence collection** are complete
for the native/known scenarios. **P3 release acceptance is open** pending a
valid unlocked signed-GUI run and investigation of the recorded agent-level
failure. This report is deliberately *not* a passing sign-off.
