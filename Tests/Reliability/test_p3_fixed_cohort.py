"""Regression tests for fixed-candidate evaluation continuation safety."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "scripts/run-p3-fixed-cohort.py"
spec = importlib.util.spec_from_file_location("p3_fixed_cohort", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class FixedCohortTests(unittest.TestCase):
    def test_complete_zero_native_failure_allows_distinct_next_scenario(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            (path / "result.json").write_text(json.dumps({
                "status": "completed", "toolEffectVerified": False,
                "diagnosticTraceComplete": True,
            }))
            timeline = {
                "incomplete": False, "tools": [{
                    "coverage": {"appObserved": True, "backendObserved": True},
                    "backendEvents": [{"event": "tool_start"}, {"event": "tool_end"}],
                }],
            }
            (path / "timeline.json").write_text(json.dumps(timeline))
            self.assertTrue(module.verified_non_dispatch(path))
            timeline["tools"][0]["backendEvents"].insert(1, {"event": "native_start"})
            (path / "timeline.json").write_text(json.dumps(timeline))
            self.assertFalse(module.verified_non_dispatch(path))

    def test_capture_gap_or_missing_tool_end_never_allows_resume(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            (path / "result.json").write_text(json.dumps({
                "status": "completed", "toolEffectVerified": False,
                "diagnosticTraceComplete": True,
            }))
            timeline = {
                "incomplete": True, "tools": [{
                    "coverage": {"appObserved": True, "backendObserved": True},
                    "backendEvents": [{"event": "tool_end"}],
                }],
            }
            (path / "timeline.json").write_text(json.dumps(timeline))
            self.assertFalse(module.verified_non_dispatch(path))
            timeline["incomplete"] = False
            timeline["tools"][0]["backendEvents"] = [{"event": "tool_start"}]
            (path / "timeline.json").write_text(json.dumps(timeline))
            self.assertFalse(module.verified_non_dispatch(path))

    def test_native_read_only_refusal_requires_exact_no_dispatch_receipt(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            tool = "11111111-1111-4111-8111-111111111111"
            op = "22222222-2222-4222-8222-222222222222"
            (path / "result.json").write_text(json.dumps({
                "status": "completed", "toolEffectVerified": False,
                "diagnosticTraceComplete": True,
            }))
            (path / "timeline.json").write_text(json.dumps({
                "incomplete": False, "tools": [{
                    "toolCallID": tool,
                    "coverage": {"appObserved": True, "backendObserved": True},
                    "backendEvents": [
                        {"event": "native_start"}, {"event": "native_end", "outcome": "refused"},
                        {"event": "tool_end"},
                    ],
                }],
            }))
            folder = path / "cua-home/diagnostics/test-run"
            folder.mkdir(parents=True)
            journal = folder / "events.jsonl"
            records = [
                {"event": "native_start", "toolCallID": tool, "operationId": op,
                 "method": "get_app_state"},
                {"event": "native_end", "toolCallID": tool, "operationId": op,
                 "method": "get_app_state", "outcome": "refused", "reason": "no_dispatch"},
                {"event": "tool_end", "toolCallID": tool, "delivery": "not_dispatched"},
            ]
            journal.write_text("\n".join(json.dumps(row) for row in records) + "\n")
            self.assertTrue(module.verified_non_dispatch(path))
            records[1]["reason"] = "unknown_after_dispatch"
            journal.write_text("\n".join(json.dumps(row) for row in records) + "\n")
            self.assertFalse(module.verified_non_dispatch(path))


if __name__ == "__main__":
    unittest.main()
