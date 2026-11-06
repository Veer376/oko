# P2 signed-GUI evidence — 2026-11-03

Status: **new controlled signed-GUI trial evidence collected; full P2 exit gate remains open**.
Do not merge this population with native-only fixture acceptance or describe
uncertain delivery as a pass.

## Configuration and evidence ownership

- Signed installed Companion: `/Applications/Companion.app`, arm64 build UUID
  `2D7AE803-F590-3A4F-A193-41DB0CFC74D8`.
- Authorized disposable target: signed `Companion Native Fixture.app`, PID
  `34947`; oracle window A ID `48570`, sibling B ID `48572`. All input
  was scoped to this fixture, never to an unrelated user application.
- The installed long-lived native driver (PID `38379`) was not restarted or
  replaced. Companion was launched for testing and subsequently **gracefully**
  restarted once (process PID `33531` then `39403`).
- Before the restart, backend process PID `35749` had journal UUID
  `361f1b69-6bf2-47a0-9a39-7aa3fdf9a0d1`. Graceful Companion quit
  terminated it and produced a closed marker. The next authorized request
  ran in a distinct backend process PID `39811`, journal
  `4cda2c39-9f08-4863-9ea0-f5841770e56b`. This verifies backend-process
  replacement **across an app restart**, not an in-place hot reconnect.
- The independent fixture oracle and newly captured evaluation rows are in
  `~/.local-system/scratch/2026-11-03/p2-acceptance/`. Source file
  `signed-evaluation-results.jsonl` contains eight new trials; the
  `combined-signed-evaluation-results.jsonl` file contains their union with
  the **unchanged** 17 November 2 signed trials. The source JSONL SHA-256 is
  `5b4da777444f110d7bf7dc53a3c723ede74bb3b50a4e10061db760d6097508b6`.

## Newly executed signed-App trials

| Scenario | Independent result | Verdict |
| --- | --- | --- |
| p2n01 exact-window click | A +1, B unchanged; native click receipt present | Passed |
| p2n12 Stop during admitted click | A native click started while fixture was intentionally blocked; GUI Stop pressed; eventual single click, no follow-on second click | Inconclusive native delivery |
| p2n13 fresh request after Stop | A +1, B unchanged, stable after completion, no stale second click | Passed |
| p2n14 backend process replacement | Old backend closed, different backend PID and journal after app restart; A +1, B unchanged | Passed |
| p2n03 background target | B independently focused before action and remained key; A +1, B unchanged; no sampled key loss | Passed |
| p2n04 focus transition to B | Required A-key starting precondition not established; B ended key, counters unchanged | Inconclusive precondition |
| p2n06 Unicode field set | Exact readback differed by one trailing period, which was ambiguously attached to the requested value in the test prompt | Failed trial; no justified native-defect attribution |
| p2n06b delimited Unicode retry | Exact emoji/ZWJ, Devanagari, accented Latin text; sibling and both counters unchanged | Passed |

The Stop trial's independently observed eventual first click is **not**
evidence that a dispatched operation can be rolled back; only follow-on
input must be fenced. A retained unknown-delivery verdict is correct.
The focus-transition trial is not a driver failure because its starting
condition was not met. The earlier fixture binary did not include new
passive foreground counters; therefore a quiet-desktop assertion cannot
be retroactively established merely from the user's testing availability.

## Reproducible scorecard

| Dataset | Passed | Failed | Inconclusive | Total |
| --- | ---: | ---: | ---: | ---: |
| November 2 signed-GUI evidence, corrected scorer | 10 | 5 | 2 | 17 |
| November 3 newly controlled signed-GUI evidence | 5 | 1 | 2 | 8 |
| **Combined unchanged evidence rows** | **15** | **6** | **4** | **25** |

The read-only integrated evaluator produced a combined verified pass rate
of **60%** over all 25 submitted scenarios. All **25/25 diagnostic traces
are incomplete**; none qualifies for a reportable same-process p50/p95
latency distribution. The combined gap classes included
`app_health_launch_unverified` for 20 and
`backend_capture_or_selection_incomplete` for 24 interactions. These
counts are independent and can overlap. The installed backend is **not**
the uncommitted P2 checkpoint-enabled test build.

## Verification and release gate

- Full `ComputerUse/npm run check` passed: TypeScript, lint, formatting,
  production build, **151 Node tests**, **23 backend Python tests**.
- Focused Python reliability and timeline tests passed **29/29** and **9/9**.
  Swift 6 fixture typecheck and `git diff --check` passed.
- The P2 source tree includes opt-in flushed-journal checkpoint and strict
  reader verification, tested using a separate real MCP subprocess. That
  **does not** prove the installed signed Companion's capture health.
- No signed runtime deployment, TCC/signing changes, driver restart,
  commit, or modification of historical evaluation files occurred.

**P2 remains not fully accepted.** The missing exit evidence is a
signed-Companion run with validated app-side capture health, checkpointed
and authenticated exact backend journal selection, and usable latency
samples over a controlled workflow matrix. The uncommitted P2 backend
would require reviewed, controlled installation/activation and subsequent
signed GUI measurement before asserting that exit criterion. Do not
upgrade these incomplete traces to complete by inference.
