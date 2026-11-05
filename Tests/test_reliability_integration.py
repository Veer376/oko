"""P2: independent outcomes and diagnostics remain separate evidence channels."""

import json
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import uuid
from types import SimpleNamespace
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from reliability_integration import integrated_scorecard, trace_coverage  # noqa: E402


class ReliabilityIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.interaction = str(uuid.uuid4())
        self.other = str(uuid.uuid4())
        self.tool = str(uuid.uuid4())

    def evidence(self, **kw):
        row = {
            "schemaVersion": 1,
            "scenarioID": "native.one-click",
            "buildID": "signeddriver123",
            "environment": "deterministic_fixture",
            "interactionID": self.interaction,
            "toolCallID": self.tool,
            "startStateCaptured": True,
            "endStateCaptured": True,
            "delivery": "completed",
            "checks": [{"name": "window_a.click_count", "source": "fixture_oracle",
                        "expected": 4, "observed": 4}],
        }
        row.update(kw)
        return row

    def timeline(self, **kw):
        row = {
            "schemaVersion": 1,
            "interactionID": self.interaction,
            "incomplete": False,
            "outputOmittedEvents": 0,
            "computerUseExpected": True,
            "interactionEvents": [
                {"event": "agentPhase", "details": {"durationMS": 12,
                  "userText": "NEVER SHOW THIS"}},
                {"event": "agentPhase", "details": {"durationMS": 18}},
            ],
            "tools": [{
                "toolCallID": self.tool,
                "coverage": {"appObserved": True, "backendObserved": True},
                "diagnosis": {"verdict": "operation_completed_unverified"},
                "appEvents": [{"event": "computerUseToolEnded",
                               "details": {"durationMS": 31}}],
                "backendEvents": [{"event": "native_end", "elapsedMs": 27,
                                   "outcome": "completed"}],
            }],
        }
        row.update(kw)
        return row

    def test_independent_score_is_not_inferred_from_native_receipt(self):
        independent_mismatch = self.evidence(checks=[
            {"name": "window_a.click_count", "source": "fixture_oracle",
             "expected": 4, "observed": 3}])
        report = integrated_scorecard([independent_mismatch], lambda _: self.timeline())
        self.assertEqual(report["results"][0]["verdict"], "failed")
        self.assertEqual(report["results"][0]["traceCoverage"], "complete")
        self.assertEqual(report["scorecards"][0]["verifiedPassRate"], 0.0)
        self.assertEqual(report["toolDiagnosticVerdicts"], {
            "operation_completed_unverified": 1})

    def test_mixed_unattributed_operations_are_inconclusive_not_false_failure(self):
        other_tool = str(uuid.uuid4())
        completed = self.timeline()["tools"][0]
        refused = {
            "toolCallID": other_tool,
            "coverage": {"appObserved": True, "backendObserved": True},
            "diagnosis": {"verdict": "refused_before_dispatch"},
            "appEvents": [], "backendEvents": [],
        }
        # A subset of an incomplete trace can show a conflict, but can never
        # prove that the operation causing the observed effect was identified.
        trace = self.timeline(tools=[completed, refused], incomplete=True,
                              outputOmittedEvents=8)
        evidence = self.evidence(delivery="refused", expectedDelivery="completed",
                                 toolCallID=None)
        report = integrated_scorecard([evidence], lambda _: trace)
        result = report["results"][0]
        self.assertEqual((result["verdict"], result["reason"]),
                         ("inconclusive", "unattributed_mixed_native_operations"))
        self.assertEqual(result["unjoinedVerdict"], "failed")
        self.assertEqual(report["unattributedMixedOperationInteractions"], 1)
        self.assertEqual(report["scorecards"][0]["inconclusive"], 1)
        self.assertEqual(report["scorecards"][0]["failed"], 0)
        self.assertEqual(report["traceCoverage"]["incomplete"], 1)
        self.assertEqual(report["processLocalLatency"], [])

        # Explicit selectors prevent a foreign receipt being attributed to
        # the checked native operation. Nor can a mixed receipt hide a real
        # independent postcondition mismatch.
        selected = integrated_scorecard([self.evidence(
            delivery="refused", expectedDelivery="completed")], lambda _: trace)
        self.assertEqual(selected["results"][0]["verdict"], "failed")
        mismatch = integrated_scorecard([self.evidence(
            delivery="refused", expectedDelivery="completed", toolCallID=None,
            checks=[{"name": "window_a.click_count", "source": "fixture_oracle",
                     "expected": 4, "observed": 3}])], lambda _: trace)
        self.assertEqual(mismatch["results"][0]["reason"], "postcondition_mismatch")

    def test_incomplete_or_unpaired_receipts_never_invent_mixed_attribution(self):
        ambiguous = self.evidence(delivery="refused", expectedDelivery="completed",
                                  toolCallID=None)
        for trace in (None, self.timeline(incomplete=True),
                      self.timeline(tools=[
                          self.timeline()["tools"][0],
                          {"toolCallID": str(uuid.uuid4()),
                           "coverage": {"appObserved": True, "backendObserved": False},
                           "diagnosis": {"verdict": "refused_before_dispatch"}}])):
            with self.subTest(trace=trace is not None):
                report = integrated_scorecard([ambiguous], lambda _: trace)
                self.assertEqual(report["results"][0]["verdict"], "failed")
                self.assertEqual(report["unattributedMixedOperationInteractions"], 0)

    def test_missing_and_uncertain_traces_do_not_change_oracle_outcome(self):
        cases = [
            (None, "missing", "timeline_unavailable"),
            (self.timeline(interactionID=self.other), "incomplete", "interaction_mismatch"),
            (self.timeline(incomplete=True), "incomplete", "capture_or_selection_incomplete"),
            (self.timeline(outputOmittedEvents=2), "incomplete", "capture_or_selection_incomplete"),
            (self.timeline(tools=[]), "incomplete", "no_linked_computer_use"),
            (self.timeline(computerUseExpected=False), "incomplete", "no_linked_computer_use"),
            (self.timeline(schemaVersion=99), "incomplete", "invalid_timeline"),
            (self.timeline(tools=[{"toolCallID": self.other}]), "incomplete", "tool_not_linked"),
            (self.timeline(tools=[{"toolCallID": self.tool, "coverage": {
                "appObserved": True, "backendObserved": False}}]), "incomplete", "unpaired_tool_events"),
        ]
        for timeline, status, reason in cases:
            with self.subTest(reason=reason):
                report = integrated_scorecard([self.evidence()], lambda _: timeline)
                self.assertEqual(report["results"][0]["verdict"], "passed")
                self.assertEqual(report["results"][0]["traceCoverage"], status)
                self.assertEqual(report["results"][0]["traceReason"], reason)
                self.assertEqual(report["processLocalLatency"], [])

    def test_unknown_native_delivery_is_inconclusive_despite_perfect_trace(self):
        report = integrated_scorecard([self.evidence(delivery="unknown")],
                                      lambda _: self.timeline())
        self.assertEqual(report["results"][0]["verdict"], "inconclusive")
        self.assertEqual(report["results"][0]["reason"], "native_effect_uncertain")

    def test_tool_selector_rejects_wrong_uuid_without_trusting_other_tools(self):
        result = integrated_scorecard([self.evidence(toolCallID=self.other)],
                                      lambda _: self.timeline())
        self.assertEqual(result["results"][0]["traceReason"], "tool_not_linked")

    def test_missing_or_invalid_correlation_ids_do_not_load_foreign_traces(self):
        for field in ({"interactionID": "../secret"}, {"interactionID": None},
                      {"toolCallID": "arbitrary-tool"}):
            with self.subTest(field=field):
                calls = []
                result = integrated_scorecard([self.evidence(**field)],
                                              lambda key: calls.append(key) or self.timeline())
                self.assertEqual(result["results"][0]["verdict"], "passed")
                self.assertNotEqual(result["results"][0]["traceCoverage"], "complete")
                self.assertEqual(calls, [])

    def test_deduplicated_process_local_latency_and_redaction(self):
        rows = [self.evidence(), self.evidence(scenarioID="native.sibling-isolation")]
        calls = []
        report = integrated_scorecard(rows, lambda key: calls.append(key) or self.timeline())
        self.assertEqual(calls, [self.interaction])
        self.assertEqual(report["traceCoverage"], {
            "complete": 2, "incomplete": 0, "missing": 0,
            "denominator": 2, "distinctCompleteInteractions": 1})
        timing = {(v["source"], v["event"]): v for v in report["processLocalLatency"]}
        self.assertEqual(timing[("companion", "agentPhase")]["samples"], 2)
        self.assertEqual(timing[("companion", "agentPhase")]["p50MS"], 12)
        self.assertEqual(timing[("companion", "agentPhase")]["p95MS"], 18)
        self.assertEqual(timing[("computer_use", "native_end")]["p95MS"], 27)
        self.assertTrue(timing[("computer_use", "native_end")]["smallSample"])
        self.assertNotIn("NEVER SHOW THIS", json.dumps(report))
        self.assertEqual(report["toolDiagnosticVerdicts"], {
            "operation_completed_unverified": 1})

    def test_bad_duration_types_and_strings_are_not_metrics(self):
        trace = self.timeline(interactionEvents=[
            {"event": "bad", "details": {"durationMS": True}},
            {"event": "bad", "details": {"durationMS": -1}},
            {"event": "bad", "details": {"durationMS": "19"}},
            {"event": "bad payload", "details": {"durationMS": 19}},
        ])
        report = integrated_scorecard([self.evidence()], lambda _: trace)
        self.assertNotIn("bad", [v["event"] for v in report["processLocalLatency"]])

    def test_fractional_node_intervals_are_preserved_without_accepting_nonfinite(self):
        trace = self.timeline(
            interactionEvents=[
                {"event": "fractional", "details": {"durationMS": 1.25}},
                {"event": "fractional", "details": {"durationMS": True}},
                {"event": "fractional", "details": {"durationMS": float("nan")}},
                {"event": "fractional", "details": {"durationMS": -3.0}},
            ],
            tools=[{
                **self.timeline()["tools"][0],
                "backendEvents": [
                    {"event": "native_end", "elapsedMs": 2.75},
                    {"event": "native_end", "elapsedMs": float("inf")},
                ],
            }],
        )
        report = integrated_scorecard([self.evidence()], lambda _: trace)
        intervals = {(x["source"], x["event"]): x for x in report["processLocalLatency"]}
        self.assertEqual(intervals[("companion", "fractional")]["p50MS"], 1.25)
        self.assertEqual(intervals[("computer_use", "native_end")]["p95MS"], 2.75)
        self.assertEqual(intervals[("computer_use", "native_end")]["samples"], 1)

    def test_source_capture_gaps_count_per_interaction_and_never_repeat_private_labels(self):
        trace = self.timeline(incomplete=True,
                              incompleteReasons=["app_capture_health_stale",
                                                 "backend_capture_or_selection_incomplete",
                                                 "backend_capture_or_selection_incomplete",
                                                 "PRIVATE PROMPT"])
        rows = [self.evidence(), self.evidence(scenarioID="native.sibling-isolation")]
        report = integrated_scorecard(rows, lambda _: trace)
        self.assertEqual(report["captureGapReasons"], {
            "app_capture_health_stale": 1,
            "backend_capture_or_selection_incomplete": 1,
        })
        self.assertEqual(report["traceCoverage"]["incomplete"], 2)
        self.assertEqual(report["processLocalLatency"], [])
        self.assertNotIn("PRIVATE PROMPT", str(report))

    def test_cli_reads_bounded_snapshots_and_rejects_symlink(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            evidence = root / "evidence.jsonl"
            evidence.write_text(json.dumps(self.evidence()) + "\n")
            snapshots = root / "timelines"
            snapshots.mkdir()
            trace_file = snapshots / (self.interaction + ".json")
            trace_file.write_text(json.dumps(self.timeline()))
            command = [sys.executable, str(ROOT / "scripts/evaluate-reliability.py"),
                       "--input", str(evidence), "--timeline-directory", str(snapshots)]
            result = subprocess.run(command, capture_output=True, text=True, check=True)
            self.assertEqual(json.loads(result.stdout)["traceCoverage"]["complete"], 1)
            trace_file.unlink()
            (root / "target.json").write_text(json.dumps(self.timeline()))
            trace_file.symlink_to(root / "target.json")
            result = subprocess.run(command, capture_output=True, text=True, check=True)
            self.assertEqual(json.loads(result.stdout)["traceCoverage"]["missing"], 1)

    def test_live_cli_requires_exact_backend_run_uuid_and_routes_it_to_inspector(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            evidence = root / "evidence.jsonl"
            row = self.evidence(backendRunID="not-a-uuid")
            evidence.write_text(json.dumps(row) + "\n")
            command = [sys.executable, str(ROOT / "scripts/evaluate-reliability.py"),
                       "--input", str(evidence), "--backend-directory", str(root)]
            rejected = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(rejected.returncode, 2)
            self.assertIn("invalid", rejected.stderr.lower())

        spec = importlib.util.spec_from_file_location(
            "p2_read_only_cli", ROOT / "scripts/evaluate-reliability.py")
        cli = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cli)
        backend_run = str(uuid.uuid4())
        with patch.object(cli.subprocess, "run", return_value=SimpleNamespace(
                returncode=0, stdout=b'{}')) as mocked:
            self.assertEqual(cli.read_live_timeline(self.interaction, Path("/tmp"), None,
                                                     backend_run), {})
            requested = mocked.call_args.args[0]
            self.assertEqual(requested[requested.index("--backend-run") + 1], backend_run)


if __name__ == "__main__":
    unittest.main()
