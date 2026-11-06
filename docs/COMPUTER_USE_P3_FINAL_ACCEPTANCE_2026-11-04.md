# Computer Use P3 — Signed-app evaluation acceptance

**Decision (November 4, 2026): P3 accepted for the reproducible disposable-fixture benchmark, with recorded limitations.** This is *not* a claim that arbitrary end-user Mac tasks, voice entry, or the standalone Xcode test host have perfect reliability. P4 (read-only Diagnostics Viewer) can start using these real, versioned evaluation records.

## Fixed candidate and evidence

- Installed signed Companion: `/Applications/Companion.app`; bundle ID `dev.macvoicecompanion.prototype`.
- Candidate executable SHA-256: `38cbeb0fed6483039ccf2be59cfb2535fbbe6940878f67a092c135ae4aa3ef8c`.
- Pinned signed CUA driver executable SHA-256: `90fb4c50beec61c4b44e5711cbc8b456804eb2c18cc8efe529a53a0856954d23`. The installed driver was not rebuilt or replaced for these tests.
- Fixture PID **15041**, windows **49563** and **49565**; independent published state (not model assertions) was used as the postcondition oracle.
- Private sanitized evidence: `~/.local-system/scratch/2026-11-04/p3-final/`. Machine-readable aggregate: `P3_FINAL_SCORECARD.json`. Each trial retains its own `baseline.json`, `result.json` and `timeline.json`.
- These P3 source and documentation changes remain **uncommitted** in `.worktrees/p2-diagnostics` for review. Earlier failures and preliminary evidence were not discarded.

## Scorecard: actual signed Companion → Codex → CUA → native driver

| Metric | Result | Measurement and scope |
| --- | ---: | --- |
| Repeatability trial success | **12/12** | Four each of click A, click B, Unicode set A; independently verified |
| Distinct desktop workflow success | **12/12** | 12 different controlled workflows, including cross-window actions, Unicode fields, exact `select_text`, PNG capture, and read-only observation |
| Overall signed task success | **24/24 (100%)** | **Sample result, not a population success-rate estimate** |
| Signed task evidence complete at capture | **24/24 (100%)** | All 24 saved timeline snapshots show complete app/backend correlation and independently confirmed task state |
| Native operations completed | **88** | Counted `native_end` completed receipts in the saved joined timelines; **0** failed/refused native completions |
| Repeatability latency p50 / p95 | **15.0035 / 36.647 seconds** | GUI **Send → independent fixture effect**; nearest-rank p95 |
| Distinct-workflow latency p50 / p95 | **11.464 / 18.368 seconds** | GUI **Send → terminal app event**; different endpoint: **do not merge the two latency series** |
| Native-deterministic suite | **12/12 passed** | Previously verified native acceptance, independent of model planning |
| Native admitted Stop/recovery | **3/3 passed** | Previous controlled native Stop cohort, separate from signed-Companion GUI checks |

## Signed GUI Stop, recovery, and failure classifications

1. **Stop during preparation:** actual installed app exposed Stop and interrupted in about **0.144 s**; zero fixture effects. A fresh request in the *same conversation* then clicked only A (**A=1, B=0**, about **9.34 s**). Its one-tool trace was complete. This is the exact same-conversation recovery scenario that failed in the previous installed binary.
2. **Stop after JS tool admission:** the signed app entered Computer Use JS execution; Stop was pressed and backend evidence confirmed **no native operation dispatched**, completed cleanup, and an interrupted app phase. A fresh request **in the same conversation** produced the expected B click (**B increased 7→8; A remained 9**) in about **5.738 s**. This independently verifies post-Stop recovery, not merely an agent response.
3. The **second recovered request's retrospective timeline** is marked `backend_capture_or_selection_incomplete`. This is **not a task failure**, and it must not be counted as a completely captured trace. The active backend's two rotating journal segments exceeded the older authenticated checkpoint. Historical records cannot safely be reconstructed, and the reader correctly refused certification. The 24 earlier signed task timelines were captured as complete at their test-time boundaries.
4. The distinct **screenshot** trial originally stopped with `screenshot_receipt_missing` because the scorer incorrectly required a native method literally named `screenshot`. The actual facade performs screenshot capture through `get_app_state`; the backend recorded two completed `get_app_state` operations and the tool verified PNG signature bytes. The original `result.json` is preserved, with a separate **`trial-011/screenshot-audit.json`** explaining the correction. No screenshot operation was retried or silently relabeled.
5. The historical *previous-build* same-conversation `preparationFailed(cancelled)` case, and the old locked-session/Xcode-host inconclusive runs, remain historical evidence. They are not silently included as passes for the newly installed signed build.

## Gate judgment and limits

**Accepted P3 gate:** An independently reproducible baseline exists **on the actual installed, signed GUI**, rather than an XCTest stub. It checks actual task effects, exact target/sibling state, native receipts, tool joins, Stop fencing and fresh-request recovery. There is no need to wait for the intermittent **separate XCTest test-host startup** to obtain a signed-app baseline.

**Residual engineering work (tracked, not hidden):**

- **Diagnostic retention/capture barrier:** longer sessions can rotate away records not covered by the newest authenticated checkpoint. A future diagnostics improvement should support explicit bounded retention or export of sealed per-interaction evidence; P4 must show `incomplete` when a full historical trace is unverifiable. Do not reclassify such traces as complete.
- **Headless XCTest host:** occasionally launches but does not run its test body (`NSCocoaErrorDomain 4097` observed). Not used for the signed-GUI acceptance metric; keep a separate tooling issue.
- **Generalization:** 24 known fixture tasks are not a production success-rate estimate. Voice input, arbitrary user apps, macOS permissions, sleep/wake and background contention require their own future cohorts. Do not claim these were tested here.
- **Capture rate denominators:** The 24-task cohort has 0/24 incomplete traces **at capture**; the *additional* after-active-Stop recovery has 1 incomplete retrospective trace. Do not combine these into a false zero-gap claim across every probe.

## Regression status and transition to P4

- `ComputerUse/npm run check`: TypeScript, lint, format, build, **151/151 Node tests** and **24/24 backend Python tests** passed on November 4.
- Targeted `python3 -m unittest discover -s Tests -p 'test_p3_*.py'`: **23/23** passed.
- Broad root `Tests/test_*.py` discovery also encountered an unrelated **missing `scripts/benchmark-tts-mlx.py`** reference in the worktree, so it is **not claimed as a green repository-wide test run**. This does not alter the dedicated P3 results.
- The next phase is **P4 — read-only Developer diagnostics UI**, using the saved P3 scorecard and per-interaction timelines; surface distinct `failed` / `inconclusive` / `trace incomplete` statuses, do not execute native actions in the viewer.

**Sign-off:** P3 evaluation milestone closed for the tested signed-build/fixture scope, with honest baseline and explicit limitations. **Not** a blanket production reliability certification.
