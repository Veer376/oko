# Computer Use P0–P4 — source verification and test organization

**Date:** November 5, 2026. **Source baseline:** `354ec1e` (`p0-p4-source-baseline-2026-11-05`). **Branch:** `closure/p0-p4-2026-11-05`.

This is an incremental source-control closeout, **not** a new signed-app acceptance campaign, installed-driver change, or merge into `main`. The original P0–P4 evidence and its limitations remain in [the baseline handoff](COMPUTER_USE_P0_P4_HANDOFF_2026-11-05.md).

## Organization decision

Reuse the existing [verification map](../../../Tests/README.md) rather than introducing a second phase-specific test tree:

| Test area | Organized Python contract cases | Purpose |
| --- | --- | --- |
| `Tests/Unit/` | `test_reliability_analysis.py` | Pure classifier and summary rules |
| `Tests/Integration/` | `test_reliability_integration.py`, `test_reliability_closed_journal.py` | Diagnostic join, safe read-only CLI and journal integrity |
| `Tests/Reliability/` | `test_p3_fixed_cohort.py`, `test_p3_signed_gui.py`, `test_p3_signed_stop.py`, `test_p3_signed_workflows.py` | Contract tests for P3 runners, scheduling, Stop and recovery |
| `Tests/Evaluations/` | `test_reliability_evaluation.py`, `test_computer_use_timeline.py`, `test_p3_programmatic_score.py` | Scoring and evidence-completeness rules |

Each Python category has an `__init__.py` for Python 3.9 `unittest` recursion. The XcodeGen spec excludes these Python unit tests and markers from Swift XCTest *resources*, while keeping `Tests/Fixtures/*.py` and all Swift suites. Existing Swift test filenames remain where XcodeGen and scripts expect them. JavaScript tests stay under `ComputerUse/tests/` to preserve the package's Node discovery contract. Archived P0–P4 diagnostic reports remain in their original paths to avoid rewriting historical evidence.

## Fresh verification performed after the reorganization

| Check | Result | Boundary |
| --- | --- | --- |
| `bash scripts/test-p0-p4-source.sh` — Python discovery | **29 + 9 + 23 = 61/61 passed** | Covers the original P2–P3 groups; baseline minimum counts prevent silently dropped suites |
| Computer Use `npm run check` | **151/151 Node**, **24/24 Python** passed; lint, format, types and build passed | Runtime package checks, not independent desktop-effect acceptance |
| P4 Viewer `npm run check` | **10/10** passed; TypeScript and Vite build passed | Developer inspector checks only |
| `xcodegen generate --spec project.yml` | **Passed** | Swift project rebuilt from declared sources |
| `xcodebuild build-for-testing` | **Passed** | Unsigned test build, not a deployed app |
| `xcodebuild test-without-building` — `CodexClientTests`, `ComputerUseBridgeTests` | **127/127 passed**, zero failures | Focused Swift runtime/bridge tests; not a broad Swift suite or signed GUI test |
| `bash -n` and `git diff --check` | **Passed** | Script syntax and whitespace |

Test logs and the `.xcresult` are kept outside Git under `~/.local-system/scratch/2026-11-05/` (`p0p4-source-gate.log`, `p0p4-swift-build.log`, `p0p4-swift-scoped.log`, `p0p4-swift-scoped.xcresult`).

**Not green:** `python3 -B -m unittest discover -s Tests -p 'test_*.py'` still executes 98 passing cases and reports one import error: `Tests/Benchmarks/Voice/test_tts_benchmark.py` imports missing `scripts/benchmark-tts-mlx.py`. This is a pre-existing unrelated TTS dependency, not a new regression. The broad Swift automated suite was not repeated here; its historical `APIResponsesRuntimeTests` stall remains a separate test-host issue, not a certified pass.

## Verification semantics and P5 boundary

- Source test success, a native completion receipt, independent desktop-effect success, and diagnostic coverage are separate facts. The November 4 signed-app P3 result (24/24 controlled fixture outcomes and 24/24 complete contemporaneous snapshots) remains the accepted **previously measured candidate**, not a new measurement in this closeout.
- No raw journals, prompts, screenshots or private artifacts were moved into Git. No signed app or driver was reinstalled, no TCC permissions were changed, and no `main` changes were absorbed.
- Known limits remain: three unresolved JavaScript evaluator errors; initial five-minute gap before a model/tool event; bounded historical journal retention; unrelated TTS test import issue; broad Swift test-host stall; real-world Mac tasks not benchmarked.
- **Next phase:** branch P5 from the accepted structured closure tip after review. Begin with sanitized evaluator exception classification and reproducible failing cases; retain no-replay/unknown-effect fences and real signed-fixture acceptance as separate gates.
