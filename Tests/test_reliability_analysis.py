"""Controlled diagnostic interpretation fixtures; not live desktop-task evaluations."""

from pathlib import Path
import sys
import unittest

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))
from reliability_analysis import classify_tool, summarize  # noqa: E402


class ReliabilityAnalysisTests(unittest.TestCase):
    def sample(self, *, backend=None, app=None):
        return {
            "appEvents": app
            if app is not None
            else [{"event": "computerUseToolStarted"}],
            "backendEvents": backend if backend is not None else [],
        }

    def test_twelve_distinct_evidence_scenarios(self):
        cases = [
            ("no backend", [], "insufficient_evidence", "missing_trace"),
            (
                "no companion",
                [{"event": "tool_end", "outcome": "completed"}],
                "insufficient_evidence",
                "missing_trace",
            ),
            (
                "timeout after dispatch",
                [{"event": "native_end", "outcome": "unknown"}],
                "uncertain_effect",
                "native_uncertainty",
            ),
            (
                "uncertain delivery",
                [{"event": "native_end", "delivery": "unknown"}],
                "uncertain_effect",
                "native_uncertainty",
            ),
            (
                "policy refusal",
                [{"event": "native_end", "delivery": "not_dispatched"}],
                "refused_before_dispatch",
                "policy_or_capability",
            ),
            (
                "refused operation",
                [{"event": "native_end", "outcome": "refused"}],
                "refused_before_dispatch",
                "policy_or_capability",
            ),
            (
                "helper error",
                [{"event": "native_end", "outcome": "failed"}],
                "operation_failed",
                "tool_or_transport",
            ),
            (
                "authorization",
                [{"event": "native_end", "code": "authorization_denied"}],
                "refused_or_failed",
                "permission",
            ),
            (
                "competing client",
                [{"event": "native_end", "code": "competing_client"}],
                "refused_or_failed",
                "ownership",
            ),
            (
                "cleanup uncertain",
                [{"event": "native_end", "code": "cleanup_unconfirmed"}],
                "refused_or_failed",
                "cleanup",
            ),
            (
                "native receipt",
                [
                    {
                        "event": "native_receipt",
                        "outcome": "completed",
                        "effect": "confirmed",
                    }
                ],
                "native_effect_reported",
                "native_receipt",
            ),
            (
                "RPC completed, not task",
                [{"event": "tool_end", "outcome": "completed"}],
                "operation_completed_unverified",
                "native_receipt",
            ),
            (
                "missing terminal receipt",
                [{"event": "native_start"}],
                "insufficient_evidence",
                "missing_terminal_receipt",
            ),
        ]
        for label, backend, verdict, category in cases:
            with self.subTest(label=label):
                entry = self.sample(
                    backend=backend, app=[] if label == "no companion" else None
                )
                result = classify_tool(entry)
                self.assertEqual(result["verdict"], verdict)
                self.assertEqual(result["category"], category)
                self.assertFalse(result["effectVerified"])

    def test_unknown_effect_dominates_earlier_success(self):
        result = classify_tool(
            self.sample(
                backend=[
                    {
                        "event": "native_receipt",
                        "outcome": "completed",
                        "effect": "confirmed",
                    },
                    {"event": "execution_end", "outcome": "unknown"},
                ]
            )
        )
        self.assertEqual(result["verdict"], "uncertain_effect")

    def test_companion_failure_without_native_failure_is_not_a_success(self):
        result = classify_tool(
            self.sample(
                backend=[{"event": "native_end", "outcome": "completed"}],
                app=[{"details": {"outcome": "failed"}}],
            )
        )
        self.assertEqual(result["verdict"], "operation_failed")

    def test_app_owned_failure_signals_are_preserved_without_error_prose(self):
        report = {
            "incomplete": False,
            "interactionEvents": [
                {
                    "subsystem": "transcription",
                    "event": "transcriptionFailed",
                    "details": {"outcome": "failed", "code": -42},
                    "errorText": "secret",
                },
                {
                    "subsystem": "codex",
                    "event": "rpcResolved",
                    "details": {"outcome": "rejected", "code": -32603},
                    "prompt": "private",
                },
                {
                    "subsystem": "ui",
                    "event": "uiState",
                    "details": {"outcome": "completed"},
                },
            ],
            "tools": [],
        }
        signals = summarize(report)["appFailureSignals"]
        self.assertEqual(len(signals), 2)
        self.assertEqual(
            signals[0],
            {
                "subsystem": "transcription",
                "event": "transcriptionFailed",
                "outcome": "failed",
                "code": -42,
            },
        )
        self.assertNotIn("secret", str(signals))
        self.assertNotIn("private", str(signals))

    def test_no_unknown_code_or_prompt_contents_are_forwarded(self):
        result = classify_tool(
            self.sample(
                backend=[
                    {
                        "event": "native_end",
                        "code": "totally private message",
                        "outcome": "completed",
                        "prompt": "secret-do-not-log",
                    }
                ]
            )
        )
        self.assertNotIn("private", str(result))
        self.assertNotIn("secret", str(result))

    def test_timings_not_summed_and_task_never_marked_success(self):
        report = {
            "incomplete": False,
            "interactionEvents": [
                {"event": "rpcResolved", "details": {"durationMS": 200}},
                {"event": "codexFirstToken", "details": {"durationMS": 120}},
                {"event": "malformed", "details": {"durationMS": -25}},
                {"event": "noNumber", "details": {"durationMS": "3"}},
            ],
            "tools": [
                self.sample(
                    backend=[
                        {"event": "native_end", "elapsedMs": 80, "outcome": "completed"}
                    ]
                )
            ],
        }
        result = summarize(report)
        self.assertEqual(result["taskOutcome"], "not_evaluated")
        self.assertEqual(
            [r["durationMS"] for r in result["longestObservedIntervals"]],
            [200, 120, 80],
        )
        self.assertEqual(result["diagnosticCompleteness"], "bounded_snapshot")
        self.assertEqual(result["toolVerdicts"], {"operation_completed_unverified": 1})
        self.assertEqual(
            summarize({"incomplete": True, "tools": []})["diagnosticCompleteness"],
            "incomplete",
        )


if __name__ == "__main__":
    unittest.main()
