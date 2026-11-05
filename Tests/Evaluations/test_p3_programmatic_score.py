import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "scripts"))
from score_p3_programmatic import trial_row
from reliability_evaluation import evaluate


class P3HeadlessScoreTests(unittest.TestCase):
    interaction = "0be907f0-fbb8-4af9-b5e3-d92a1843aaad"

    def test_completed_native_receipt_and_fixture_counters_pass(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            (folder / "app-diagnostics").mkdir()
            (folder / "app-diagnostics/events-a.jsonl").write_text(json.dumps(
                {"event": "computerUseToolCompleted", "context": {"interactionID": self.interaction},
                 "details": {"outcome": "completed"}}) + "\n")
            (folder / "result.json").write_text(json.dumps(dict(
                scenario="p3.programmatic.click-b", status="completed", elapsedMs=8375,
                interactionID=self.interaction,
                expectedAClicks=1, observedAClicks=1, expectedBClicks=2, observedBClicks=2,
                siblingTextUnchanged=True)))
            row, info = trial_row(folder)
            self.assertEqual(evaluate(row)["verdict"], "passed")
            self.assertEqual(info["recordedReceiptCount"], 1)

    def test_pre_dispatch_interruption_is_failed_task_not_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            (folder / "result.json").write_text(json.dumps(dict(
                scenario="p3.programmatic.signed_fixture_click_a", status="interrupted",
                interactionID=self.interaction,
                expectedTargetClicks=1, observedTargetClicks=0,
                expectedSiblingClicks=0, observedSiblingClicks=0)))
            row, _ = trial_row(folder)
            self.assertEqual(row["delivery"], "not_dispatched")
            self.assertEqual(evaluate(row)["verdict"], "failed")

    def test_missing_result_is_inconclusive(self):
        with tempfile.TemporaryDirectory() as tmp:
            row, _ = trial_row(pathlib.Path(tmp))
            self.assertEqual(evaluate(row)["verdict"], "inconclusive")

    def test_complete_join_requires_both_sources(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            (folder / "app-diagnostics").mkdir()
            (folder / "app-diagnostics/events-a.jsonl").write_text(json.dumps(
                {"event": "computerUseToolCompleted", "context": {"interactionID": self.interaction},
                 "details": {"outcome": "completed"}}) + "\n")
            ident = "0be907f0-fbb8-4af9-b5e3-d92a1843aaad"
            (folder / "result.json").write_text(json.dumps(dict(
                scenario="p3.programmatic.click-a", status="completed",
                interactionID=ident, expectedAClicks=2, observedAClicks=2,
                expectedBClicks=1, observedBClicks=1)))
            (folder / "timeline.json").write_text(json.dumps(dict(
                interactionID=ident, incomplete=False,
                tools=[dict(coverage=dict(appObserved=True, backendObserved=False))])))
            _, info = trial_row(folder)
            self.assertFalse(info["traceComplete"])

    def test_tool_receipt_from_different_interaction_cannot_claim_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            (folder / "app-diagnostics").mkdir()
            (folder / "app-diagnostics/events-a.jsonl").write_text(json.dumps(dict(
                event="computerUseToolCompleted", details=dict(outcome="completed"),
                context=dict(interactionID="11111111-1111-4111-8111-111111111111"))) + "\n")
            (folder / "result.json").write_text(json.dumps(dict(
                scenario="p3.programmatic.click-a", status="completed",
                interactionID=self.interaction, expectedAClicks=1, observedAClicks=1,
                expectedBClicks=0, observedBClicks=0)))
            row, info = trial_row(folder)
            self.assertEqual(info["recordedReceiptCount"], 0)
            self.assertEqual(evaluate(row)["verdict"], "inconclusive")

    def test_preflight_native_effect_changes_are_a_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            (folder / "app-diagnostics").mkdir()
            (folder / "app-diagnostics/events-a.jsonl").write_text(json.dumps(dict(
                event="computerUseToolCompleted", details=dict(outcome="completed"),
                context=dict(interactionID=self.interaction))) + "\n")
            (folder / "result.json").write_text(json.dumps(dict(
                scenario="p3.programmatic.stop-inflight-fresh-a", status="completed",
                interactionID=self.interaction, expectedAClicks=2, observedAClicks=2,
                expectedBClicks=1, observedBClicks=1,
                preflightEffectsUnchanged=False)))
            row, _ = trial_row(folder)
            self.assertEqual(evaluate(row)["verdict"], "failed")

    def test_unverified_preflight_native_delivery_never_gets_a_pass(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp)
            (folder / "app-diagnostics").mkdir()
            (folder / "app-diagnostics/events-a.jsonl").write_text(json.dumps(dict(
                event="computerUseToolCompleted", details=dict(outcome="completed"),
                context=dict(interactionID=self.interaction))) + "\n")
            (folder / "result.json").write_text(json.dumps(dict(
                scenario="p3.programmatic.stop-inflight-fresh-a", status="completed",
                interactionID=self.interaction, expectedAClicks=2, observedAClicks=2,
                expectedBClicks=1, observedBClicks=1,
                preflightEffectsUnchanged=True, preflightNativeDispatchAbsent=False)))
            row, _ = trial_row(folder)
            self.assertEqual(evaluate(row)["verdict"], "inconclusive")

    def test_fixed_candidate_keeps_runner_start_gap_in_denominator(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            (root / "manifest.json").write_text(json.dumps(dict(
                schemaVersion=1, candidate="fixed_xctest_debug_build_not_signed_gui",
                scenarioPlan=["click-a", "click-b"],
                provenance={"MacVoiceCompanion:0": "a" * 64})))
            first = root / "trial-001"
            (first / "app-diagnostics").mkdir(parents=True)
            (first / "app-diagnostics/events-a.jsonl").write_text(json.dumps(dict(
                event="computerUseToolCompleted", details=dict(outcome="completed"),
                context=dict(interactionID=self.interaction))) + "\n")
            (first / "result.json").write_text(json.dumps(dict(
                scenario="p3.programmatic.click-a", status="completed",
                interactionID=self.interaction, expectedAClicks=1, observedAClicks=1,
                expectedBClicks=0, observedBClicks=0)))
            (root / "trial-002").mkdir()
            script = pathlib.Path(__file__).resolve().parents[2] / "scripts/score_p3_programmatic.py"
            done = subprocess.run([sys.executable, str(script), "--evidence-root", str(root)],
                                  capture_output=True, text=True, check=True)
            report = json.loads(done.stdout)
            self.assertEqual((report["scorecards"][0]["passed"],
                              report["scorecards"][0]["inconclusive"]), (1, 1))
            self.assertEqual(report["cohort"]["attempted"], 2)
            self.assertEqual(report["results"][1]["expectedScenario"], "p3.programmatic.click-b")


if __name__ == "__main__":
    unittest.main()
