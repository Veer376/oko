"""Safety invariants for real signed-GUI in-flight JS Stop testing."""

import importlib.util
from pathlib import Path
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "scripts/run-p3-signed-stop-recovery.py"
SPEC = importlib.util.spec_from_file_location("p3_gui_stop", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class SignedGUIStopTests(unittest.TestCase):
    def test_require_proven_no_native_and_completed_cleanup(self):
        evidence = [dict(event="tool_start"),
                    dict(event="tool_end", delivery="not_dispatched"),
                    dict(event="cleanup", outcome="completed")]
        self.assertTrue(MODULE.safe_stop_evidence(evidence))
        self.assertFalse(MODULE.safe_stop_evidence(evidence + [dict(event="native_start")]))
        self.assertFalse(MODULE.safe_stop_evidence(evidence[:2]))
        self.assertFalse(MODULE.safe_stop_evidence([dict(event="cleanup", outcome="completed")]))

    def test_unknown_delivery_does_not_authorize_fresh_input(self):
        self.assertFalse(MODULE.safe_stop_evidence([
            dict(event="tool_end", delivery="unknown_after_dispatch"),
            dict(event="cleanup", outcome="completed")]))
        self.assertFalse(MODULE.safe_stop_evidence([
            dict(event="tool_end", delivery="not_dispatched"),
            dict(event="cleanup", outcome="unknown")]))


if __name__ == "__main__":
    unittest.main()
