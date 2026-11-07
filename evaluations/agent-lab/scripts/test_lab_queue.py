#!/usr/bin/env python3
"""Isolated queue/handoff acceptance test; never accesses desktop."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
CLI = HERE / "lab_queue.py"


def call(root, *args):
    env = dict(os.environ, AGENT_LAB_ROOT=str(root))
    result = subprocess.run([sys.executable, str(CLI), *args], env=env, text=True, capture_output=True)
    assert result.returncode == 0, (result.stdout, result.stderr)
    return json.loads(result.stdout)


with tempfile.TemporaryDirectory(prefix="cua-agent-lab-test-") as temporary:
    root = Path(temporary)
    for source in ("templates", "task-bank"):
        shutil.copytree(ROOT / source, root / source)
    (root / "runs").mkdir()
    (root / "state").mkdir()

    a = call(root, "start-execution", "--lane", "A")
    assert a["status"] == "claimed" and a["task"].endswith("TASK-011.md"), a
    assert call(root, "start-execution", "--lane", "B")["status"] == "busy"
    assert call(root, "claim-verification", "--lane", "A")["status"] == "none"
    assert call(root, "finish-execution", "--run-id", a["run_id"], "--status", "failed")["status"] == "finalized"

    b = call(root, "start-execution", "--lane", "B")
    assert b["status"] == "claimed" and b["task"].endswith("TASK-008.md"), b
    review_a = call(root, "claim-verification", "--lane", "A")
    assert review_a["status"] == "claimed" and review_a["run_id"] == a["run_id"]
    assert call(root, "claim-verification", "--lane", "A")["status"] == "none"
    assert call(root, "finish-verification", "--run-id", a["run_id"], "--verdict", "fail")["status"] == "finalized"
    assert "status: failed" in (root / "runs" / a["run_id"] / "execution.md").read_text()

    call(root, "finish-execution", "--run-id", b["run_id"], "--status", "blocked")
    review_b = call(root, "claim-verification", "--lane", "B")
    assert review_b["status"] == "claimed" and review_b["run_id"] == b["run_id"]
    call(root, "finish-verification", "--run-id", b["run_id"], "--verdict", "inconclusive")
    summary = call(root, "status")
    assert summary["total_runs"] == 2 and not summary["desktop_claim_exists"]
    assert {run["verification"] for run in summary["recent"]} == {"fail", "inconclusive"}
    print("PASS: atomic execution claim, lane selection, incomplete-run exclusion, independent verification claim, finalize and release")
