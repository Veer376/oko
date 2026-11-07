#!/usr/bin/env python3
"""Isolated queue/handoff acceptance test; never accesses desktop."""
import hashlib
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

def inject_completed(root, run_id, lane, task_id, status):
    """Add a historical run to a temporary lab; no desktop tools involved."""
    folder = root / "runs" / run_id
    folder.mkdir()
    (folder / "execution.md").write_text(
        f"---\nrun_id: {run_id}\nlane: {lane}\n"
        f"task_id: {task_id}\nstatus: {status}\n---\n"
        "## Executor evidence\nSynthetic queue-test record only.\n",
        encoding="utf-8",
    )


with tempfile.TemporaryDirectory(prefix="cua-agent-lab-test-") as temporary:
    root = Path(temporary)
    for source in ("templates", "task-bank"):
        shutil.copytree(ROOT / source, root / source)
    (root / "runs").mkdir()
    (root / "state").mkdir()

    a = call(root, "start-execution", "--lane", "A")
    assert a["status"] == "claimed" and a["task"].endswith("TASK-001.md"), a
    frozen_card = (root / "runs" / a["run_id"] / "task.md")
    assert frozen_card.read_text() == (root / "task-bank" / "TASK-001.md").read_text()
    frozen_hash = hashlib.sha256(frozen_card.read_bytes()).hexdigest()
    assert f"task_contract_sha256: {frozen_hash}" in (
        root / "runs" / a["run_id"] / "execution.md").read_text()
    assert call(root, "start-execution", "--lane", "B")["status"] == "busy"
    assert call(root, "claim-verification", "--lane", "A")["status"] == "none"
    assert call(root, "finish-execution", "--run-id", a["run_id"], "--status", "failed")["status"] == "finalized"

    b = call(root, "start-execution", "--lane", "B")
    assert b["status"] == "claimed" and b["task"].endswith("TASK-002.md"), b
    # A task bank can change after an executor claims a run. Review must use
    # the frozen copy rather than reinterpret the result against later edits.
    live_card = root / "task-bank" / "TASK-001.md"
    live_card.write_text(live_card.read_text() + "\n## Later editorial addition\nNot part of the claimed run.\n")
    review_a = call(root, "claim-verification", "--lane", "A")
    assert review_a["status"] == "claimed" and review_a["run_id"] == a["run_id"]
    assert "task_id: TASK-001" in (root / "runs" / a["run_id"] / "verification.md").read_text()
    assert "task_contract: task.md" in (root / "runs" / a["run_id"] / "verification.md").read_text()
    assert "Later editorial addition" not in frozen_card.read_text()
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

    # Regression: legacy fixture outcomes must NOT take verifier slots away
    # from the actual 100-task-bank workflows. Prefer a completed task over
    # an older blocked preflight. Preserve the blocked run for later review.
    inject_completed(root, "RUN-20261107T000000-B-aaaaaaaa", "B",
                     "TASK-FIXTURE-CLICK-B", "blocked")
    inject_completed(root, "RUN-20261107T000001-B-bbbbbbbb", "B",
                     "TASK-012", "blocked")
    inject_completed(root, "RUN-20261107T000002-B-cccccccc", "B",
                     "TASK-008", "succeeded")
    inject_completed(root, "RUN-20261107T000003-B-dddddddd", "B",
                     "TASK-011", "running")

    preview = call(root, "preview-verification", "--lane", "B")
    assert preview["task_id"] == "TASK-008" and preview["outcome"] == "succeeded", preview
    assert preview["pending_task_bank_reviews"] == 2, preview
    chosen = call(root, "claim-verification", "--lane", "B")
    assert chosen["run_id"] == preview["run_id"], chosen
    assert "task_id: TASK-008" in (root / "runs" / chosen["run_id"] / "verification.md").read_text()
    assert "task_contract: task-bank/TASK-008.md" in (
        root / "runs" / chosen["run_id"] / "verification.md").read_text()
    second_preview = call(root, "preview-verification", "--lane", "B")
    assert second_preview["task_id"] == "TASK-012", second_preview
    call(root, "finish-verification", "--run-id", chosen["run_id"], "--verdict", "pass")
    blocked = call(root, "claim-verification", "--lane", "B")
    assert blocked["run_id"] == "RUN-20261107T000001-B-bbbbbbbb", blocked
    call(root, "finish-verification", "--run-id", blocked["run_id"], "--verdict", "inconclusive")
    assert call(root, "preview-verification", "--lane", "B")["status"] == "none"
    assert not (root / "runs" / "RUN-20261107T000000-B-aaaaaaaa" / "verification.md").exists()
    assert not (root / "runs" / "RUN-20261107T000003-B-dddddddd" / "verification.md").exists()
    print("PASS: queue claims, lane isolation, terminal-state handoff, substantive-task priority, legacy-fixture exclusion, review finalization")
