"""Pure validation for the distinct signed-GUI workflow matrix."""

import importlib.util
import pathlib
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("p3_workflows", ROOT / "scripts/run-p3-signed-workflows.py")
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class DistinctP3WorkflowsTests(unittest.TestCase):
    def setUp(self):
        self.fixture = dict(pid=15041, windows=[
            dict(windowId=49563, text="Hello A", clicks=2, selection=[0, 0]),
            dict(windowId=49565, text="Hello B", clicks=3, selection=[0, 0]),
        ])

    def test_matrix_has_twelve_distinct_tasks(self):
        self.assertEqual(len(MODULE.WORKFLOWS), 12)
        self.assertEqual(len(set(MODULE.WORKFLOWS)), 12)
        for index, name in enumerate(MODULE.WORKFLOWS, 1):
            prompt, expected = MODULE.make_workflow(name, self.fixture, index)
            self.assertIn("ONLY the disposable Native Fixture", prompt)
            self.assertLessEqual(len(prompt.encode("utf8")), 4000)
            self.assertIn("aClicks", expected)
            self.assertIn("bClicks", expected)

    def test_combined_click_and_unicode_set_value_postconditions(self):
        _, clicks = MODULE.make_workflow("click-both", self.fixture, 5)
        self.assertEqual((clicks["aClicks"], clicks["bClicks"]), (3, 4))
        _, both = MODULE.make_workflow("set-both", self.fixture, 6)
        self.assertEqual((both["aClicks"], both["bClicks"]), (2, 3))
        self.assertIn("नमस्ते", both["aText"])
        self.assertIn("🌍", both["bText"])

    def test_select_text_uses_independent_exact_utf16_oracle(self):
        prompt, expected = MODULE.make_workflow("select-a-substring", self.fixture, 10)
        self.assertEqual(expected["aText"], "P3 VERIFY TARGET 10")
        self.assertEqual(expected["aSelection"], [10, 6])
        self.assertIn("selectText", prompt)

    def test_read_only_workflows_require_no_fixture_mutations(self):
        before = MODULE.state_view(self.fixture)
        for workflow in ("screenshot-a", "read-both"):
            _, expected = MODULE.make_workflow(workflow, self.fixture, 11)
            self.assertTrue(MODULE.matches(before, expected))

    def test_unexpected_sibling_mutation_or_double_click_fails(self):
        before = MODULE.state_view(self.fixture)
        _, expected = MODULE.make_workflow("click-a", self.fixture, 1)
        altered = dict(before, aClicks=before["aClicks"] + 2)
        self.assertFalse(MODULE.still_plausible(altered, before, expected))
        altered = dict(before, bText="not authorized")
        self.assertFalse(MODULE.still_plausible(altered, before, expected))

    def test_screenshot_requires_a_completed_read_that_actually_returned_image_bytes(self):
        self.assertFalse(MODULE.screenshot_native_receipt([]))
        self.assertFalse(MODULE.screenshot_native_receipt([("get_app", False), ("get_app_state", False)]))
        self.assertFalse(MODULE.screenshot_native_receipt([("get_app_state", False)] * 2))
        self.assertTrue(MODULE.screenshot_native_receipt([("get_app", False), ("get_app_state", True)]))


if __name__ == "__main__":
    unittest.main()
