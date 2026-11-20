"""Contract tests for scripts/benchmark-harness-tasks.py: grading, task files and the report. Offline."""
import importlib.util
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("benchmark_harness_tasks", ROOT / "scripts/benchmark-harness-tasks.py")
runner = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(runner)


def row(setup="harness-socket", task="Q1", kind="question", turn=1, answer="Hello!", outcome="completed", **extra):
    value = {"setup": setup, "task": task, "kind": kind, "round": 1, "turn": turn, "answer": answer, "outcome": outcome,
             "timing": {"firstWordMS": 900, "finishedMS": 1500}, "items": {}, "calls": [],
             "summary": {"outcome": "completed", "turn": {"tokens": {"input": 1000, "cachedInput": 400, "output": 20,
                                                                   "reasoningOutput": 0, "total": 1020},
                                                         "tools": {"command": 0, "webSearch": 0}, "usageUpdates": 1}}}
    value.update(extra)
    return value


class GradingTests(unittest.TestCase):
    def test_numbers_ignore_separators_and_read_small_words(self):
        self.assertIn(26000.0, runner.numbers_in("You have ₹26,000 left."))
        self.assertIn(4.0, runner.numbers_in("Four invoices are unpaid."))
        self.assertIn(1042.0, runner.numbers_in("INV-1042 is the most overdue."))
        self.assertNotIn(7.0, runner.numbers_in("There are 17 PDFs."))

    def test_every_condition_must_hold(self):
        check = {"all": ["Priya"], "any": ["Thursday", "meet"], "words": [3, 40]}
        self.assertTrue(runner.grade(row(answer="Priya wants to meet on Thursday."), check)["passed"])
        failed = runner.grade(row(answer="Alex wants lunch."), check)
        self.assertFalse(failed["passed"])
        self.assertEqual(len(failed["failures"]), 2)
        self.assertFalse(runner.grade(row(answer="Priya, Thursday", outcome="failed"), {"all": ["Priya"]})["passed"])

    def test_blocks_the_app_received_count_as_the_answer(self):
        drafted = row(answer="Here's a two-line reply:\n\n", blocks=["Hi Priya, Thursday works.", "Talk soon."])
        self.assertTrue(runner.grade(drafted, {"all": ["Priya"], "words": [8, 120]})["passed"])
        self.assertFalse(runner.grade(row(answer="Here's a two-line reply:\n\n"), {"all": ["Priya"]})["passed"])
        # Said aloud and also put in a block: the person gets the text once, so it counts once (9 + 3 words).
        said = "Gears trade effort for distance on every pedal stroke."
        self.assertTrue(runner.grade(row(answer=said + " Ready to insert:", blocks=[said]), {"words": [5, 14]})["passed"])

    def test_numbers_patterns_and_tools(self):
        self.assertTrue(runner.grade(row(answer="Exactly 7 PDF files."), {"number": 7})["passed"])
        self.assertTrue(runner.grade(row(answer="Flight AL418 leaves at 7:40."), {"regex": r"AL ?418"})["passed"])
        used = row(answer="7", items={"commandExecution": 1})
        self.assertTrue(runner.grade(used, {"tools": "command"})["passed"])
        self.assertFalse(runner.grade(used, {"tools": "none"})["passed"])
        self.assertFalse(runner.grade(row(answer="Swift 6.2"), {"tools": "web_search"})["passed"])

    def test_task_files_use_only_known_checks(self):
        tasks = runner.load_tasks()
        self.assertEqual(len(tasks), 12)
        for task in tasks.values():
            self.assertIn(task["kind"], runner.KINDS)
            for turn in task["turns"]:
                self.assertTrue(set(turn["check"]) <= {"all", "any", "number", "regex", "words", "tools"}, task["id"])
                self.assertIn(turn["check"].get("tools", "none"), {"none", "command", "web_search"}, task["id"])


class ReportTests(unittest.TestCase):
    def test_report_compares_setups_and_lists_failures(self):
        calls = [{"outcome": "completed", "durationMS": 900, "call": {"index": 1, "requestBytes": 300000, "images": 1,
                  "connection": {"transport": "socket", "reused": True}, "connectedMS": 2, "createdMS": 400,
                  "firstTextMS": 800, "finishedMS": 900}}]
        results = {"startedAt": "2026-11-18T10:00:00Z", "finishedAt": "2026-11-18T11:00:00Z",
                   "conditions": {"mode": "live", "model": "gpt-6-luna", "effort": "low", "holdMS": 2100, "gapMS": 1500,
                                  "rounds": 1, "conversationRounds": 1, "setups": ["codex", "harness-socket"],
                                  "tasks": ["Q1"], "hardware": "Mac", "os": "macOS"},
                   "turns": [row(setup="codex"), row(calls=calls), row(answer="", outcome="failed", error="network", timing={"firstWordMS": None, "finishedMS": 30000})]}
        runner.grade_results(results, {"Q1": {"turns": [{"check": {"words": [1, 60]}}]}})
        text = runner.report(results)
        self.assertIn("## Compared with Codex", text)
        # The failed turn's 30 s is when it gave up, so it stays out of the times.
        self.assertIn("| One question, no tools | harness-socket | 2 | 1 | 0.90 s (0.90 s) | 1.50 s |", text)
        self.assertIn("| harness-socket | 1 | 1 | 1 | 0 |", text)
        self.assertIn("turn failed", text)
        self.assertNotIn("Did not finish", text)
        self.assertIn("Written", text)
        results["turns"][0]["summary"]["turn"]["tokens"]["cacheWriteInput"] = 600
        results["turns"][1]["summary"]["turn"]["tokens"]["cacheWriteInput"] = 0
        written = runner.report(results)
        self.assertIn("| 40% | 600 |", written)
        self.assertIn("| 40% | 0 |", written)
        # A missing field must not become a complete setup total of zero.
        self.assertIn("| 40% | — |", text)
        json.dumps(results)
        del results["finishedAt"]
        self.assertIn("**Did not finish.**", runner.report(results))



class DashboardTests(unittest.TestCase):
    def test_dashboard_carries_every_turn_and_places_calls_after_the_key_release(self):
        calls = [{"outcome": "completed", "durationMS": 900, "call": {"index": 1, "createdMS": 300, "connection": {"transport": "socket"}}}]
        results = {"startedAt": "2026-11-18T10:00:00Z", "finishedAt": "2026-11-18T11:00:00Z", "runner": {},
                   "conditions": {"mode": "live", "setups": ["codex", "harness-socket"], "tasks": ["Q1"]},
                   "turns": [row(calls=calls, timeline=[{"event": "harnessModelCall", "ms": 1000, "durationMS": 900}]),
                             row(setup="codex", answer="Ends with </script><b>")]}
        tasks = {"Q1": {"title": "Hello", "kind": "question", "turns": [{"say": "Hi!", "check": {}}]}}
        runner.grade_results(results, tasks)
        page = runner.dashboard(results, tasks)
        self.assertNotIn(runner.DATA_SLOT, page)
        self.assertNotIn("</script><b>", page)  # an answer can't end the page's script
        data = json.loads(re.search(r"const DATA = (.*?);\n", page).group(1))
        self.assertEqual(data["turns"][0]["calls"][0]["startMS"], 100)  # the call ended 1,000 ms after release and took 900
        self.assertEqual(data["turns"][1]["answer"], "Ends with </script><b>")
        self.assertEqual(data["tasks"]["Q1"]["says"], ["Hi!"])


class HistoricalComparisonTests(unittest.TestCase):
    def sources(self):
        baseline = json.loads((ROOT / "docs/oko-harness/benchmark/results/2026-11-19-0856-live/results.json").read_text())
        current = json.loads(json.dumps(baseline))
        current["conditions"]["setups"] = ["harness-socket"]
        current["startedAt"] = "2026-11-20T10:00:00Z"
        current["turns"] = [r for r in current["turns"] if r["setup"] == "harness-socket"]
        return baseline, current

    def test_new_column_preserves_sources_dates_and_every_failed_turn(self):
        baseline, current = self.sources()
        original = json.dumps([baseline, current], sort_keys=True)
        combined = runner.historical_comparison(baseline, current)
        self.assertEqual(json.dumps([baseline, current], sort_keys=True), original)
        self.assertEqual(combined["turns"][:len(baseline["turns"])], baseline["turns"])
        added = combined["turns"][len(baseline["turns"]):]
        self.assertEqual(len(added), len(current["turns"]))
        self.assertEqual({r["setup"] for r in added}, {"harness-updated"})
        self.assertEqual({r["sourceSetup"] for r in added}, {"harness-socket"})
        self.assertEqual(sum(r["outcome"] == "failed" for r in added), sum(r["outcome"] == "failed" for r in current["turns"]))
        text = runner.report(combined)
        self.assertIn("Historical comparison", text)
        self.assertIn("Codex · 2026-11-19", text)
        self.assertIn("Harness updated · 2026-11-20", text)
        self.assertIn("| Conversations: Passed | 60/60 | 58/60 | 54/60 | 54/60 |", text)
        page = runner.dashboard(combined, runner.load_tasks())
        data = json.loads(re.search(r"const DATA = (.*?);\n", page).group(1))
        self.assertEqual(len(data["conditions"]["setups"]), 4)
        self.assertIn("only the updated harness was run", data["comparison"]["notice"])

    def test_mismatched_conditions_and_fixture_sources_are_rejected(self):
        for key, wrong in [("model", "other"), ("rounds", 1), ("mode", "fixture"), ("setups", ["codex"])]:
            baseline, current = self.sources()
            current["conditions"][key] = wrong
            with self.assertRaises(ValueError):
                runner.historical_comparison(baseline, current)


if __name__ == "__main__":
    unittest.main()
