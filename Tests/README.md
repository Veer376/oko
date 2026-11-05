# MVC verification map

We distinguish **code tests**, **controlled reliability trials**, **real-world task evaluations**, and **performance benchmarks**. A passing unit test is not a successful Mac task, and a completed native API call is not a verified desktop effect.

| Area | What it answers | Current home |
| --- | --- | --- |
| [Unit](Unit/README.md) | Does a small component obey its contract? | `Tests/Unit/test_*.py`, `Tests/*Tests.swift`, `ComputerUse/tests/*.test.mjs` |
| [Integration](Integration/README.md) | Do component boundaries and lifecycles work together? | `Tests/Integration/test_*.py`, Swift integration tests, `scripts/test-integration.sh` |
| [Reliability](Reliability/README.md) | Is the behavior repeatable under focus contention, Stop, timeouts and restarts? | `Tests/Reliability/test_*.py` (runner contracts); opt-in native fixture and signed-app acceptance runners |
| [Evaluations](Evaluations/README.md) | What counts as an independent pass, failure or inconclusive result? | `Tests/Evaluations/test_*.py`, `scripts/evaluate-reliability.py`, fixture oracle, JSONL evidence |
| [Metrics](Metrics/README.md) | Which measured quantities and denominators can we report? | Integrated scorecards and verified baseline snapshots |
| [Benchmarks](Benchmarks/README.md) | What are the speed and resource costs under a defined workload? | Existing Codex latency benchmark and targeted timing tests |
| [RealWorld](RealWorld/README.md) | Does the agent complete representative user goals? | **Not yet implemented** |

**Discovery contract:** P0–P4 Python contract tests now live under `Tests/Unit`, `Tests/Integration`, `Tests/Reliability`, and `Tests/Evaluations`. Each directory has `__init__.py` so Python 3.9+ `unittest discover -s Tests` recurses into it. `scripts/test-integration.sh` keeps the legacy reliability/timeline discovery patterns and also runs P3 harness-contract tests. XcodeGen (`project.yml`) excludes Python tests and package markers from Swift XCTest resources while retaining `Tests/Fixtures/*.py`. Keep `Tests/*Tests.swift` in place: some scripts refer to their current paths. Keep `ComputerUse/tests/*.test.mjs` in the runtime package: its npm runner intentionally selects that location. Do not move other app tests or P3 historical evidence for cosmetic consistency.

**Source regression gate (safe: no desktop input):**

```sh
bash scripts/test-p0-p4-source.sh
```

This runs the three P2–P3 Python test groups with baseline discovery-count checks (29 + 9 + 23), the full Computer Use package checks, and the separate P4 viewer checks. It does **not** run real desktop fixture acceptance, the signed-app GUI, or the broad Swift/XCTest suite. Current reorganized verification is recorded in [`docs/COMPUTER_USE_P0_P4_STRUCTURE_VERIFICATION_2026-11-05.md`](../docs/COMPUTER_USE_P0_P4_STRUCTURE_VERIFICATION_2026-11-05.md); the historical signed-fixture and Swift baseline is in [`docs/COMPUTER_USE_P0_P4_HANDOFF_2026-11-05.md`](../docs/COMPUTER_USE_P0_P4_HANDOFF_2026-11-05.md).

**Individual contract test commands:**

```sh
python3 -B -m unittest discover -s Tests -p 'test_reliability_*.py'
python3 -B -m unittest discover -s Tests -p 'test_computer_use_timeline.py'
python3 -B -m unittest discover -s Tests -p 'test_p3_*.py'
(cd ComputerUse && npm run check)
(cd DeveloperTools/DiagnosticsViewer && npm run check)
```

The default `test_*.py` discovery also includes unrelated speech/diagnostic tests. The existing TTS benchmark has a missing source-script dependency, tracked separately from P0–P4. A green scoped Computer Use check is not a green repository-wide suite.

**Other commands:** `scripts/test-integration.sh automated` for the configured Swift/app checks; `python3 scripts/evaluate-reliability.py --help` for **read-only** scorecards. Real signed-GUI operations are opt-in and require the native-fixture/desktop-safety procedure; ordinary unit runs should never click the user's desktop.
