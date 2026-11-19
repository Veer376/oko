"""Pure regression checks for the fixture-only signed-GUI acceptance runner."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[3] / "scripts/run-p3-signed-gui.py"
spec = importlib.util.spec_from_file_location("p3_signed_gui", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class P3SignedGUITests(unittest.TestCase):
    def setUp(self):
        self.state = dict(pid=78101, windows=[
            dict(windowId=22, clicks=4, text="Existing A"),
            dict(windowId=24, clicks=2, text="Existing B"),
        ])

    def test_independent_campaign_never_repeats_same_native_set_value(self):
        prior, a = module.prompt_for("set-a", self.state, 12, "cohortA")
        later, b = module.prompt_for("set-a", self.state, 12, "cohortB")
        self.assertNotEqual(a, b)
        self.assertNotEqual(prior, later)
        self.assertIn(json.dumps(b), later)

    def test_oracles_preserve_exact_target_and_sibling(self):
        expectation = module.expected_state("click-b", self.state, None)
        self.assertEqual(expectation["aClicks"], 4)
        self.assertEqual(expectation["bClicks"], 3)
        self.assertEqual(expectation["aText"], "Existing A")
        self.assertEqual(expectation["bText"], "Existing B")

    def test_ambiguous_backend_runs_not_silently_selected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ("run-a", "run-b"):
                folder = root / name
                folder.mkdir()
                (folder / "events.jsonl").write_text(json.dumps({
                    "interactionID": "case-1", "event": "tool_start"}) + "\n")
            self.assertEqual(module.backend_runs_for("case-1", root), ["run-a", "run-b"])
            self.assertEqual(module.backend_runs_for("other", root), [])

    def test_backend_interaction_ids_match_case_insensitively(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            run = root / "run-1"
            run.mkdir()
            (run / "events.jsonl").write_text(json.dumps({
                "interactionID": "aa11bb22-1111-2222-3333-444455556666",
                "event": "tool_end"}) + "\n")
            self.assertEqual(module.backend_runs_for(
                "AA11BB22-1111-2222-3333-444455556666", root), ["run-1"])


if __name__ == "__main__":
    unittest.main()
