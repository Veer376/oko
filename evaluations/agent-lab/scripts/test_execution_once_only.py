#!/usr/bin/env python3
"""Queue acceptance: one approved task once globally, never silent repeats.

All commands run against a temporary task bank, never the user's desktop.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CLI = Path(__file__).with_name("lab_queue.py")


def cmd(root: Path, *args: str) -> dict:
    result = subprocess.run(
        [sys.executable, str(CLI), *args],
        env={**os.environ, "AGENT_LAB_ROOT": str(root)},
        capture_output=True, text=True,
    )
    assert result.returncode == 0, (result.stdout, result.stderr)
    return json.loads(result.stdout)


with tempfile.TemporaryDirectory(prefix="cua-once-only-") as path:
    root = Path(path)
    for dirname in ("templates", "task-bank"):
        shutil.copytree(ROOT / dirname, root / dirname)
    # Narrow the disposable bank to three numbered tasks for the exhaust case.
    for task in (root / "task-bank").glob("TASK-[0-9][0-9][0-9].md"):
        if task.stem not in {"TASK-001", "TASK-002", "TASK-003"}:
            task.unlink()
    (root / "runs").mkdir()
    (root / "state").mkdir()

    assert cmd(root, "preview-execution", "--lane", "A")["task_id"] == "TASK-001"
    a = cmd(root, "start-execution", "--lane", "A")
    assert a["status"] == "claimed" and a["task"].endswith("TASK-001.md")
    assert cmd(root, "start-execution", "--lane", "B")["status"] == "busy"
    cmd(root, "finish-execution", "--run-id", a["run_id"], "--status", "blocked")

    # Even a blocked attempt is not silently retried. Both lanes share history.
    assert cmd(root, "preview-execution", "--lane", "A")["task_id"] == "TASK-002"
    b = cmd(root, "start-execution", "--lane", "B")
    assert b["status"] == "claimed" and b["task"].endswith("TASK-002.md")
    cmd(root, "finish-execution", "--run-id", b["run_id"], "--status", "succeeded")

    c = cmd(root, "start-execution", "--lane", "A")
    assert c["status"] == "claimed" and c["task"].endswith("TASK-003.md")
    cmd(root, "finish-execution", "--run-id", c["run_id"], "--status", "unknown")

    for lane in ("A", "B"):
        preview = cmd(root, "preview-execution", "--lane", lane)
        assert preview["status"] == "none" and preview["unattempted_remaining"] == 0, preview
        result = cmd(root, "start-execution", "--lane", lane)
        assert result["status"] == "none", result
        assert not (root / "state" / "desktop.claim").exists(), "Claim leaked after exhaustion"

    assert len(list((root / "runs").glob("RUN-*/execution.md"))) == 3

    # An additional task becomes eligible dynamically after its own separate
    # review/provisioning; scheduler code and prompts need no task-ID changes.
    new = root / "task-bank" / "TASK-004.md"
    source = (root / "task-bank" / "TASK-003.md").read_text()
    new.write_text(source.replace("TASK-003", "TASK-004").replace(
        "title: ", "title: Fresh added task — ", 1))
    new.write_text(
        new.read_text()
    )
    assert cmd(root, "preview-execution", "--lane", "B")["task_id"] == "TASK-004"
    d = cmd(root, "start-execution", "--lane", "B")
    assert d["status"] == "claimed" and d["task"].endswith("TASK-004.md")
    cmd(root, "finish-execution", "--run-id", d["run_id"], "--status", "succeeded")
    assert len(list((root / "runs").glob("RUN-*/execution.md"))) == 4

print("PASS: next-task ID order, global cross-lane uniqueness, blocked/unknown count as attempts, clean exhaustion, dynamic task onboarding")
