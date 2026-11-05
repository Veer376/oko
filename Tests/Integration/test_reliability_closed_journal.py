"""Offline P2 evidence path: sealed backend journal -> joiner -> independent scorer.

Synthetic metadata only. No desktop, app process, device, or installed daemon.
"""

import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
import uuid


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from reliability_integration import integrated_scorecard  # noqa: E402


def load_script(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


backend_reader = load_script("p2_backend_diagnostics", ROOT / "ComputerUse/scripts/diagnostics.py")
timeline_joiner = load_script("p2_timeline_joiner", ROOT / "scripts/computer-use-timeline.py")


class ClosedJournalIntegrationTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.backend_root = Path(directory.name)
        self.run_id, self.interaction, self.tool, self.launch = [str(uuid.uuid4()) for _ in range(4)]
        self.run = self.backend_root / self.run_id
        self.run.mkdir()
        self.rows = [
            {"runId": self.run_id, "sequence": n,
             "timestamp": "2026-11-02T10:00:00.000Z",
             "interactionID": self.interaction, "toolCallID": self.tool,
             "event": event, **extra}
            for n, event, extra in [
                (1, "native_start", {}),
                (2, "native_end", {"outcome": "completed", "elapsedMs": 2.75}),
                (3, "tool_end", {"outcome": "completed"}),
            ]
        ]
        (self.run / "closed.json").write_text(json.dumps({
            "runId": self.run_id,
            "captureHealth": {"queued": 0, "written": 3, "dropped": 0,
                              "writeErrors": 0, "retentionErrors": 0},
        }), encoding="utf-8")
        self.write_events()

    def write_events(self, rows=None):
        (self.run / "events.jsonl").write_text(
            "".join(json.dumps(row) + "\n" for row in (self.rows if rows is None else rows)),
            encoding="utf-8",
        )

    def score(self):
        backend_rows, backend_health = backend_reader.read_run(self.backend_root, self.run_id)
        backend = {"records": backend_rows,
                   "selectionIncomplete": backend_health["incomplete"],
                   "matches": len(backend_rows), "shown": len(backend_rows),
                   "omittedRecords": 0, "omittedRuns": 0}
        app = {"hasMore": False, "warnings": [], "records": [{
            "event": "computerUseToolStarted",
            "context": {"interactionID": self.interaction, "toolCallID": self.tool,
                        "launchID": self.launch},
            "details": {"durationMS": 4.5, "prompt": "NOT AN EVALUATION VALUE"},
        }]}
        app_status = {"records": [{"status": {
            "launchID": self.launch, "stale": False, "writerStale": False,
            "health": {"droppedRecords": 0, "encodingFailures": 0,
                       "writeFailures": 0, "rotationFailures": 0},
        }}]}
        trace = timeline_joiner.join_reports(
            self.interaction, app, backend, app_status=app_status,
            evaluation_view=True)
        evidence = {"schemaVersion": 1, "scenarioID": "native.sealed-journal",
                    "buildID": "testfixture123", "environment": "deterministic_fixture",
                    "interactionID": self.interaction, "toolCallID": self.tool,
                    "startStateCaptured": True, "endStateCaptured": True,
                    "delivery": "completed", "expectedDelivery": "completed",
                    "checks": [{"name": "fixture.click_count", "source": "fixture_oracle",
                                "expected": 1, "observed": 1}]}
        result = integrated_scorecard([evidence], lambda _: trace)
        return backend_health, trace, result

    def test_sealed_journal_produces_complete_trace_and_fractional_timings(self):
        backend, trace, score = self.score()
        self.assertFalse(backend["incomplete"])
        self.assertFalse(trace["incomplete"])
        self.assertEqual(score["traceCoverage"]["complete"], 1)
        self.assertEqual(score["scorecards"][0]["passed"], 1)
        samples = {(x["source"], x["event"]): x for x in score["processLocalLatency"]}
        self.assertEqual(samples[("computer_use", "native_end")]["p95MS"], 2.75)
        self.assertEqual(samples[("companion", "computerUseToolStarted")]["p50MS"], 4.5)
        self.assertNotIn("NOT AN EVALUATION VALUE", json.dumps(trace))

    def test_truncated_journal_cannot_establish_complete_trace_or_latency(self):
        self.write_events(self.rows[:-1])
        backend, trace, score = self.score()
        self.assertIn("closed_record_count_mismatch", backend["incompleteReasons"])
        self.assertTrue(trace["incomplete"])
        self.assertEqual(score["traceCoverage"]["complete"], 0)
        self.assertEqual(score["traceCoverage"]["incomplete"], 1)
        self.assertEqual(score["processLocalLatency"], [])
        # Oracle success and trace completeness have independent denominators.
        self.assertEqual(score["scorecards"][0]["passed"], 1)


if __name__ == "__main__":
    unittest.main()
