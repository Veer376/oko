"""Evidence-based scorecards; these do not execute live desktop input."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from reliability_evaluation import evaluate, scorecard  # noqa: E402


class ReliabilityEvaluationTests(unittest.TestCase):
    def fixture(self, **updates):
        data = {
            "schemaVersion": 1,
            "scenarioID": "native.window-click",
            "buildID": "9f28edf",
            "environment": "deterministic_fixture",
            "startStateCaptured": True,
            "endStateCaptured": True,
            "expectedDelivery": "completed",
            "delivery": "completed",
            "checks": [
                {
                    "name": "target.clicks",
                    "source": "fixture_oracle",
                    "expected": 2,
                    "observed": 2,
                }
            ],
        }
        data.update(updates)
        return data

    def test_controlled_cases(self):
        cases = [
            ("verified click", {}, "passed", "verified_postconditions"),
            (
                "postcondition mismatch",
                {
                    "checks": [
                        {
                            "name": "target.clicks",
                            "source": "fixture_oracle",
                            "expected": 2,
                            "observed": 1,
                        }
                    ]
                },
                "failed",
                "postcondition_mismatch",
            ),
            (
                "unknown delivery",
                {"delivery": "unknown"},
                "inconclusive",
                "native_effect_uncertain",
            ),
            (
                "unexpected refusal",
                {"delivery": "refused"},
                "failed",
                "unexpected_native_delivery",
            ),
            (
                "expected refusal",
                {"delivery": "refused", "expectedDelivery": "refused"},
                "passed",
                "verified_postconditions",
            ),
            (
                "expected no dispatch",
                {"delivery": "not_dispatched", "expectedDelivery": "not_dispatched"},
                "passed",
                "verified_postconditions",
            ),
            (
                "missing starting state",
                {"startStateCaptured": False},
                "inconclusive",
                "missing_independent_state",
            ),
            (
                "missing ending state",
                {"endStateCaptured": False},
                "inconclusive",
                "missing_independent_state",
            ),
            (
                "no assertions",
                {"checks": []},
                "inconclusive",
                "missing_independent_state",
            ),
            (
                "tool receipt not oracle",
                {
                    "checks": [
                        {
                            "name": "target.clicks",
                            "source": "tool_receipt",
                            "expected": 2,
                            "observed": 2,
                        }
                    ]
                },
                "inconclusive",
                "check_not_independent",
            ),
            (
                "nonmatching environment",
                {"environment": "signed_app"},
                "inconclusive",
                "check_not_independent",
            ),
            (
                "unobserved value",
                {
                    "checks": [
                        {
                            "name": "target.clicks",
                            "source": "fixture_oracle",
                            "expected": 2,
                            "observed": None,
                        }
                    ]
                },
                "inconclusive",
                "check_not_independent",
            ),
            (
                "mismatched value types",
                {
                    "checks": [
                        {
                            "name": "target.clicks",
                            "source": "fixture_oracle",
                            "expected": True,
                            "observed": 1,
                        }
                    ]
                },
                "inconclusive",
                "check_not_independent",
            ),
        ]
        for title, overrides, verdict, reason in cases:
            with self.subTest(title=title):
                result = evaluate(self.fixture(**overrides))
                self.assertEqual(
                    (result["verdict"], result["reason"]), (verdict, reason)
                )

    def test_signed_app_oracle_is_accepted_only_in_signed_app(self):
        row = self.fixture(
            environment="signed_app",
            checks=[
                {
                    "name": "audio.restored",
                    "source": "signed_app_state",
                    "expected": True,
                    "observed": True,
                }
            ],
        )
        self.assertEqual(evaluate(row)["verdict"], "passed")
        self.assertEqual(
            evaluate(dict(row, environment="deterministic_fixture"))["verdict"],
            "inconclusive",
        )

    def test_foreground_interference_invalidates_focus_trial_without_hiding_failure(self):
        condition = {"name": "fixture.foreground_stable", "source": "fixture_oracle",
                     "expected": True, "observed": False}
        mismatch = [{"name": "target.clicks", "source": "fixture_oracle",
                     "expected": 2, "observed": 1}]
        interrupted = evaluate(self.fixture(preconditions=[condition], checks=mismatch))
        self.assertEqual((interrupted["verdict"], interrupted["reason"]),
                         ("inconclusive", "test_precondition_not_met"))
        self.assertEqual(interrupted["verifiedPreconditions"], 1)
        # With the independent foreground precondition actually met, the
        # exact same postcondition mismatch remains a real test failure.
        condition["observed"] = True
        valid = evaluate(self.fixture(preconditions=[condition], checks=mismatch))
        self.assertEqual((valid["verdict"], valid["reason"]),
                         ("failed", "postcondition_mismatch"))

    def test_unknown_native_receipt_never_hides_independently_observed_wrong_effect(self):
        observed_wrong = [{"name": "target.clicks", "source": "fixture_oracle",
                           "expected": 2, "observed": 3}]
        mismatched = evaluate(self.fixture(delivery="unknown", checks=observed_wrong))
        self.assertEqual((mismatched["verdict"], mismatched["reason"]),
                         ("failed", "postcondition_mismatch"))
        also_unverified = observed_wrong + [
            {"name": "tool.uncertain", "source": "tool_receipt",
             "expected": 1, "observed": 1}]
        result = evaluate(self.fixture(delivery="unknown", checks=also_unverified))
        self.assertEqual((result["verdict"], result["reason"]),
                         ("failed", "postcondition_mismatch"))
        matching = evaluate(self.fixture(delivery="unknown"))
        self.assertEqual((matching["verdict"], matching["reason"]),
                         ("inconclusive", "native_effect_uncertain"))

    def test_focus_precondition_requires_independent_boolean_observation(self):
        condition = {"name": "fixture.foreground_stable", "source": "tool_receipt",
                     "expected": True, "observed": True}
        result = evaluate(self.fixture(preconditions=[condition]))
        self.assertEqual((result["verdict"], result["reason"]),
                         ("inconclusive", "precondition_not_independent"))
        condition.update(source="fixture_oracle", observed=None)
        self.assertEqual(evaluate(self.fixture(preconditions=[condition]))["reason"],
                         "precondition_not_independent")
        condition.update(observed=True)
        self.assertEqual(evaluate(self.fixture(preconditions=[condition]))["verdict"],
                         "passed")
        for malformed in ([], [None], [{}], [condition] * 9):
            with self.subTest(malformed=malformed):
                with self.assertRaises(ValueError):
                    evaluate(self.fixture(preconditions=malformed))

    def test_malformed_records_refused(self):
        cases = [
            {"scenarioID": "../bad"},
            {"buildID": "x"},
            {"schemaVersion": True},
            {"startStateCaptured": "true"},
            {"delivery": "maybe"},
            {"checks": [None]},
            {"checks": [{}]},
            {
                "checks": [
                    {
                        "name": "check.valid",
                        "source": "fixture_oracle",
                        "expected": float("nan"),
                        "observed": float("nan"),
                    }
                ]
                * 33
            },
        ]
        for broken in cases:
            with self.subTest(broken=next(iter(broken))):
                with self.assertRaises(ValueError):
                    evaluate(self.fixture(**broken))

    def test_inconclusive_denominator_and_build_separation(self):
        rows = [
            self.fixture(),
            self.fixture(delivery="unknown"),
            self.fixture(
                buildID="9f28edg",
                checks=[
                    {
                        "name": "test.valid",
                        "source": "fixture_oracle",
                        "expected": True,
                        "observed": False,
                    }
                ],
            ),
        ]
        result = scorecard(rows)
        self.assertEqual(len(result["scorecards"]), 2)
        self.assertEqual(result["scorecards"][0]["verifiedPassRate"], 0.5)
        self.assertEqual(result["scorecards"][1]["failed"], 1)
        self.assertNotIn("prompt", json.dumps(result))
        with self.assertRaises(ValueError):
            scorecard(rows * 170)

    def test_cli_reads_explicit_local_file(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "eval.jsonl"
            path.write_text(json.dumps(self.fixture()) + "\n")
            result = subprocess.run(
                [
                    sys.executable,
                    str(ROOT / "scripts/evaluate-reliability.py"),
                    "--input",
                    str(path),
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertEqual(json.loads(result.stdout)["scorecards"][0]["passed"], 1)


if __name__ == "__main__":
    unittest.main()
