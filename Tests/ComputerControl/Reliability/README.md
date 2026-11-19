# Reliability scenarios

**Question:** Can the same supported operation produce the correct result repeatedly, including adverse conditions?

Dimensions: wrong-window isolation, focus contention, scroll target selection, exact Unicode state, permission denial, Stop with native work in flight, stale-input fencing, timeout, process restart and reconnect.

**Current state:** The November 3 signed-app controlled fixture cohort had 13 pass / 3 fail / 0 inconclusive, with 16/16 complete diagnostic traces. These are **scenario outcomes**, not 3 failing unit tests. See `docs/history/computer-use/COMPUTER_USE_P2_CLOSURE_2026-11-03.md`; preserve all failed trials and the denominators. `ComputerUse/scripts/upstream-native-acceptance.mjs` is a separate native acceptance runner, not the user's complete task benchmark.

**Pass criterion:** Verify starting condition, delivery and actual fixture effect. Following Stop, an already-dispatched effect may be **unknown**: never retry blindly or label unknown as success. Collect repeat counts before claiming reliability.

**P3 native acceptance:** `ComputerUse/scripts/p3-native-stop-acceptance.mjs`
is an opt-in fixture-only runner. It tests 12 repeatable native actions with
target/sibling oracles, repeated Stop **after native admission**, fresh-run
recovery, backend process reconnect, and `SIGKILL` of a test-owned backend
*after confirmed lease cleanup*. It does **not** kill the installed signed
driver or claim to roll back input already delivered before Stop.

**Important distinction:** the deterministic native API can pass its own
reliability suite while Codex fails to select the correct native action.
The latter is an **agent-level task failure**, not a passed native test or
necessarily a defect in the signed CUA driver. Report both separately.

The P3 Python tests here (`test_p3_fixed_cohort.py`, `test_p3_signed_gui.py`,
`test_p3_signed_stop.py`, and `test_p3_signed_workflows.py`) validate the
acceptance runners and scoring decisions with synthetic input; simply running
these tests does not execute the live signed-GUI campaigns.
