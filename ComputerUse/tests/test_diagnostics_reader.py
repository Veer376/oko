"""Read-only journal completeness regressions; never opens a live backend."""

import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import uuid


READER = Path(__file__).resolve().parents[1] / "scripts/diagnostics.py"
spec = importlib.util.spec_from_file_location("cua_diagnostics_reader", READER)
reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reader)


class CloseMarkerIntegrityTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.run_id = str(uuid.uuid4())
        self.run = self.root / self.run_id
        self.run.mkdir()

    def write_events(self, count=2):
        records = [
            {
                "runId": self.run_id,
                "sequence": i,
                "timestamp": "2026-11-02T10:00:00.000Z",
                "event": "tool_start",
            }
            for i in range(1, count + 1)
        ]
        (self.run / "events.jsonl").write_text(
            "".join(json.dumps(row) + "\n" for row in records), encoding="utf-8"
        )

    def write_marker(self, **overrides):
        health = {
            "queued": 0, "written": 2, "dropped": 0,
            "writeErrors": 0, "retentionErrors": 0,
        }
        health.update(overrides)
        (self.run / "closed.json").write_text(json.dumps({
            "runId": self.run_id, "captureHealth": health,
        }), encoding="utf-8")

    def report(self):
        return reader.read_run(self.root, self.run_id)[1]

    def test_failure_origin_survives_bounded_reader_without_raw_error(self):
        self.write_events(count=1)
        row = {
            "runId": self.run_id, "sequence": 1,
            "timestamp": "2026-11-02T10:00:00.000Z",
            "event": "execution_end", "outcome": "failed",
            "failureOrigin": {"kind": "js_rejection", "stage": "settle"},
            "error": "PRIVATE_ERROR", "codeSource": "PRIVATE_SOURCE",
        }
        (self.run / "events.jsonl").write_text(json.dumps(row) + "\n")
        rows, _ = reader.read_run(self.root, self.run_id)
        self.assertEqual(rows[0]["failureOrigin"], {
            "kind": "js_rejection", "stage": "settle"})
        self.assertNotIn("PRIVATE", json.dumps(rows))
        row["failureOrigin"] = {"kind": "PRIVATE_ERROR", "stage": "settle"}
        (self.run / "events.jsonl").write_text(json.dumps(row) + "\n")
        rows, _ = reader.read_run(self.root, self.run_id)
        self.assertNotIn("failureOrigin", rows[0])

    def test_closed_complete_and_matching_count(self):
        self.write_events()
        self.write_marker()
        report = self.report()
        self.assertFalse(report["incomplete"])
        self.assertEqual(report["events"], 2)
        self.assertEqual(report["captureHealthAtClose"]["written"], 2)

    def test_missing_trailing_event_is_detected_despite_contiguous_sequences(self):
        self.write_events(count=1)
        self.write_marker(written=2)
        report = self.report()
        self.assertTrue(report["incomplete"])
        self.assertIn("closed_record_count_mismatch", report["incompleteReasons"])
        self.assertNotIn("sequence_gap_or_rotation", report["incompleteReasons"])

    def test_partial_close_marker_never_assumes_zero_drop_count(self):
        self.write_events()
        self.write_marker()
        marker = self.run / "closed.json"
        data = json.loads(marker.read_text())
        data["captureHealth"].pop("dropped")
        marker.write_text(json.dumps(data), encoding="utf-8")
        report = self.report()
        self.assertTrue(report["incomplete"])
        self.assertNotIn("captureHealthAtClose", report)
        self.assertIn("close_health_incomplete", report["incompleteReasons"])

    def test_boolean_counter_and_unflushed_close_are_not_certified(self):
        self.write_events()
        self.write_marker(written=True)
        self.assertIn("close_health_incomplete", self.report()["incompleteReasons"])
        self.write_marker(queued=1)
        self.assertIn("pending_queue_at_close", self.report()["incompleteReasons"])

    def test_missing_marker_and_zero_events_are_not_certified(self):
        self.write_events(count=0)
        self.assertIn("open_capture_or_health_unavailable", self.report()["incompleteReasons"])

    def test_exact_backend_run_avoids_unrelated_incomplete_historical_run(self):
        self.write_events()
        self.write_marker()
        stale_id = str(uuid.uuid4())
        stale = self.root / stale_id
        stale.mkdir()
        (stale / "events.jsonl").write_text(json.dumps({
            "runId": stale_id, "sequence": 1,
            "timestamp": "2026-11-02T10:00:00.000Z", "event": "tool_start",
            "interactionID": str(uuid.uuid4()),
        }) + "\n", encoding="utf-8")
        interaction_id = str(uuid.uuid4())

        def query(*flags):
            process = subprocess.run([
                sys.executable, str(READER), "--directory", str(self.root),
                "inspect", "--interaction", interaction_id, *flags,
            ], capture_output=True, text=True, check=True)
            return json.loads(process.stdout)

        # With only an interaction selector, unknown records in unrelated
        # open runs prevent global lossless attribution (conservative).
        self.assertTrue(query()["selectionIncomplete"])
        # An independently observed run ID can instead select the exact
        # complete owner; this is never inferred from timestamps.
        selected = query("--run", self.run_id)
        self.assertFalse(selected["selectionIncomplete"])
        self.assertEqual(selected["runId"], self.run_id)


if __name__ == "__main__":
    unittest.main()
