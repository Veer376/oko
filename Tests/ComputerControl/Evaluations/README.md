# Evaluation and scoring

**Question:** What independent evidence proves whether an attempt achieved its intended outcome?

The **scenario** states required preconditions and expected postconditions. The **fixture oracle** independently measures the actual app state. The **diagnostics** explain the execution path. The read-only **evaluator** computes `passed`, `failed`, or `inconclusive`, plus trace coverage and process-local latencies.

Existing implementation: `scripts/reliability_evaluation.py`, `scripts/reliability_integration.py`, `scripts/evaluate-reliability.py`, `scripts/computer-use-timeline.py`; scoring and trace tests now live at `Tests/ComputerControl/Evaluations/test_reliability_evaluation.py`, `Tests/ComputerControl/Evaluations/test_computer_use_timeline.py`, and `Tests/ComputerControl/Evaluations/test_p3_programmatic_score.py`. Integration and closed-journal checks are under `Tests/Integration/`. The evaluator does not dispatch native actions.

**Reproduce the controlled cohort locally:**

```sh
python3 scripts/evaluate-reliability.py \
  --input "$HOME/.local-system/scratch/2026-11-03/p2-matrix-2/signed-p2-final.jsonl" \
  --timeline-directory "$HOME/.local-system/scratch/2026-11-03/p2-matrix-2/timelines"
```

Original evidence is private and local; do not commit raw prompts, window contents, screenshots, audio or user files. Preserve the source rows and immutable snapshots, including failures.

## P3: live Codex agent evaluation without the Companion composer

`Tests/CompanionProgrammaticAgentE2ETests.swift` submits through MVC's real
`CodexAgentCoordinator` and app-owned Codex runtime. It talks to the **signed
native driver** but restricts access to the disposable fixture, recording an
independent `result.json` and in-process joined `timeline.json`. Its separate
XCTest host is **not** a signed-Companion GUI test.

`scripts/test-p3-programmatic-agent.sh` runs one opt-in scenario.
`scripts/run-p3-fixed-cohort.py` pins the executable, Node backend, native
driver, fixture, and Swift test source by SHA-256 and executes a 12-scenario
plan against one build. It may proceed to a **different** planned scenario
after a failed attempt only when read-only diagnostics prove no native input
was dispatched, including explicit `not_dispatched` refusals of read-only AX
observations. Such failures can arise from the model **or** unavailable native
access; classify them separately. Missing or uncertain evidence halts the
campaign. It never retries the failed action. See `PROGRAMMATIC_AGENT.md` for setup.

`scripts/score_p3_programmatic.py` scores all attempted scenarios, preserves
model-planning failures, and keeps task success separate from complete
telemetry capture. When a fixed-candidate `manifest.json` exists, the scorecard
uses the pinned test-host build ID instead of mislabeling it mixed-revision.
