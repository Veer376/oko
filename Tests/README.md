# MVC verification map

We distinguish **code tests**, **controlled reliability trials**, **real-world task evaluations**, and **performance benchmarks**. A passing unit test is not a successful Mac task, and a completed native API call is not a verified desktop effect.

| Area | What it answers | Current home |
| --- | --- | --- |
| [Unit](Unit/README.md) | Does a small component obey its contract? | `Tests/*Tests.swift`, `ComputerUse/tests/*.test.mjs`, Python tests |
| [Integration](Integration/README.md) | Do component boundaries and lifecycles work together? | Swift integration tests, `scripts/test-integration.sh` |
| [Reliability](Reliability/README.md) | Is the behavior repeatable under focus contention, Stop, timeouts and restarts? | Native fixture and signed-app acceptance runners |
| [Evaluations](Evaluations/README.md) | What counts as an independent pass, failure or inconclusive result? | `scripts/evaluate-reliability.py`, fixture oracle, JSONL evidence |
| [Metrics](Metrics/README.md) | Which measured quantities and denominators can we report? | Integrated scorecards and verified baseline snapshots |
| [Benchmarks](Benchmarks/README.md) | What are the speed and resource costs under a defined workload? | Existing Codex latency benchmark and targeted timing tests |
| [RealWorld](RealWorld/README.md) | Does the agent complete representative user goals? | **Not yet implemented** |

**Migration policy:** Existing test files are not moved just for appearance. `project.yml` uses the `Tests` tree; `ComputerUse/package.json` matches `tests/*.test.mjs`; `scripts/test-integration.sh` discovers Python files under `Tests`. Moving files without changing those selectors can silently skip tests. New tests can be organized by purpose once their runners are updated and test counts verified before/after.

**Current commands:** `scripts/test-integration.sh automated` for the configured app checks; `(cd ComputerUse && npm run check)` for TypeScript/Node/Python; `python3 scripts/evaluate-reliability.py --help` for **read-only** scorecards. Real signed-GUI operations are opt-in and require the native-fixture/desktop-safety procedure; ordinary unit runs should never click the user's desktop.
