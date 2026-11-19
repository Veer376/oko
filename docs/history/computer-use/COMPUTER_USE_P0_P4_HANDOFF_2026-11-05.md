# Computer Use P0–P4 closure and P5 starting baseline

**Scope:** This is a source-control handoff for Mac Voice Companion's native Computer Use, diagnostics, controlled acceptance, and private developer inspector. The accepted results below describe the specific previously tested signed application and disposable fixture. Committing source does **not** install or deploy a new signed application.

## Delivered milestones

| Milestone | Source and evidence | Acceptance boundary |
| --- | --- | --- |
| **P0 — native** | `ComputerUse/`, pinned `Veer376/cua` driver, `docs/history/computer-use/COMPUTER_USE_P0_P1_CHECKPOINT_2026-11-02.md` | Native signed fixture acceptance (11 scenarios) |
| **P1 — agent integration** | Companion Codex → Computer Use → CUA driver, same checkpoint | Signed GUI-to-driver real action and Stop/reconnect checks |
| **P2 — diagnostics** | `ComputerUse/src/diagnostics`, `scripts/computer-use-timeline.py`, reliability scripts, `docs/history/computer-use/COMPUTER_USE_P2_CLOSURE_2026-11-03.md` | Separate app/backend events, verified IDs, capture completeness and refusal to invent missing events |
| **P3 — repeatability** | `Tests/Evaluations`, `Tests/Reliability`, `scripts/run-p3-*`, `docs/history/computer-use/COMPUTER_USE_P3_FINAL_ACCEPTANCE_2026-11-04.md` | 24/24 independent fixture task passes and 24/24 trace-complete snapshots; 88 completed native operations, zero reported failed native completions in these cohorts |
| **P4 — developer inspector** | `DeveloperTools/DiagnosticsViewer/` | Private localhost, read-only TypeScript/React trace explorer, evaluations and capture health; includes selected-live interaction visibility and prior first-event gap, not raw captured content |

Read the individual acceptance reports for exact candidate hashes, denominators, timings, screenshot-audit exception and limits. **A 24/24 fixed-fixture result is not a general production reliability estimate.** The archived P3 evidence remains in the user's private local scratch area, not in Git; do not copy screenshots, prompts, journals, browser sessions, or native capability credentials into the repository.

## Baseline checks at closure (2026-11-05)

- `(cd ComputerUse && npm run check)`: TypeScript, lint, format, build, **151/151 Node tests**, **24/24 backend Python tests** passed.
- `(cd DeveloperTools/DiagnosticsViewer && npm run check)`: TypeScript, **10/10 tests**, production Vite build passed.
- `python3 -m unittest discover -s Tests -p 'test_*.py'`: **98 passed and 1 pre-existing import error** in tracked `Tests/Benchmarks/Voice/test_tts_benchmark.py`, because `scripts/benchmark-tts-mlx.py` is absent from the original base revision. Do not mislabel this run as green or change TTS scope during the Computer Use handoff.
- A separate scoped run of the **98 P0–P4 Python tests** (excluding the existing broken TTS test) passed with no failures or errors.
- `scripts/test-integration.sh automated`: Xcode generated and compiled the project, but the broad test run made no progress at a separate `APIResponsesRuntimeTests` test and was stopped after more than four minutes. It is **not** a full passing Swift suite.
- `xcodebuild test-without-building` targeting `CodexClientTests` and `ComputerUseBridgeTests`: **127/127 passed, 0 skipped and 0 failures**, verified from the `.xcresult` summary generated on November 5, 2026. This is the scoped Swift integration result, **not** a substitute for the incomplete broad run.
- `git diff --check`: no whitespace errors at closure. Installer/signed-app binaries were not replaced in this source-only handoff.

## Known issues deliberately outside P0–P4 acceptance

1. **Three agent-generated Computer Use JS evaluation failures:** one had a completed native read before the evaluator error; all returned `evaluation_error` / `execution_failed`. These identify the JS evaluation boundary but **do not** establish whether our evaluator or the agent's generated JavaScript is defective. Preserve native delivery certainty and prohibit automatic replay of uncertain effects.
2. **An observed five-minute gap before the first model/tool event** during one real Companion interaction. The app log cannot attribute it conclusively to model inference, network/provider latency, or the Antigravity integration.
3. **Historical backend journal retention:** long sessions can rotate away unsealed evidence. Incomplete traces stay incomplete; correct task state and trace coverage are separate.
4. **Swift test-host / unrelated TTS benchmark harness issues**, as described above. Their incomplete or failed runs remain visible rather than silently counted as passes.
5. **Live developer inspector coverage:** app-only lifecycle/tool events are viewable; native failure root causes require authenticated CUA journal records or a controlled reproduction. The inspector is not a full distributed trace synchronized across process clocks.

## P5 — recommended next development branch

Start P5 from the closure branch tip, not a test-running detached HEAD. Prefer `p5/js-runtime-reliability` or equivalent after recording the exact closure commit. Do **not** silently merge the handoff into `main`, rewrite P0–P4 evidence, or deploy a new driver as part of source cleanup.

Priorities: isolate the three failure modes with sanitized source/exception classifications; deterministic evaluator, VM worker and facade contract tests; cancellation and unknown-effect fences; mocked/native-fixture integration; and real signed-app acceptance. Require a failing regression before each fix and a passing case afterward. Unit success, receipt success, and independent desktop-effect success remain separate gates.
