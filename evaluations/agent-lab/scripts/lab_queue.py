#!/usr/bin/env python3
"""Atomic, conservative handoff for the ChatGPT CUA evaluation lab.

Only manages local Markdown records and claims; never sends CUA input.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from datetime import datetime
from zoneinfo import ZoneInfo
from uuid import uuid4

ROOT = Path(os.environ.get("AGENT_LAB_ROOT", Path(__file__).resolve().parents[1])).resolve()
RUNS, TASKS, STATE = ROOT / "runs", ROOT / "task-bank", ROOT / "state"
TERMINAL_EXECUTION = {"succeeded", "failed", "blocked", "cancelled", "unknown"}
TERMINAL_VERIFICATION = {"pass", "fail", "partial", "inconclusive"}
LANES = {"A", "B"}


def now() -> str:
    return datetime.now(ZoneInfo("Asia/Kolkata")).isoformat(timespec="seconds")


def emit(**fields: object) -> None:
    print(json.dumps(fields, sort_keys=True))


def read_field(path: Path, key: str) -> str | None:
    if not path.exists():
        return None
    body = path.read_text(encoding="utf-8")
    front = body.split("---", 2)
    if len(front) < 3:
        return None
    match = re.search(r"(?m)^" + re.escape(key) + r":\s*(.*?)\s*$", front[1])
    return match.group(1).strip().strip('"') if match else None


def replace_frontmatter(path: Path, changes: dict[str, str]) -> None:
    body = path.read_text(encoding="utf-8")
    if not body.startswith("---\n"):
        raise ValueError(f"missing YAML front matter: {path}")
    prefix, front, rest = body.split("---", 2)
    for key, value in changes.items():
        pattern = r"(?m)^" + re.escape(key) + r":\s*.*$"
        if re.search(pattern, front) is None:
            raise ValueError(f"missing contract field {key}")
        front = re.sub(pattern, lambda _: f"{key}: {value}", front, count=1)
    atomic_write(path, prefix + "---" + front + "---" + rest)


def atomic_write(path: Path, body: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + "." + uuid4().hex + ".tmp")
    try:
        temporary.write_text(body, encoding="utf-8")
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def git_head() -> str:
    try:
        return subprocess.check_output(
            ["git", "rev-parse", "--verify", "HEAD"],
            cwd=ROOT, text=True, stderr=subprocess.DEVNULL, timeout=4
        ).strip()
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def safe_run_id(value: str) -> str:
    if not re.fullmatch(r"RUN-[0-9]{8}T[0-9]{6}-[AB]-[a-f0-9]{8}", value):
        raise ValueError("invalid run_id")
    return value


def claim_dir(path: Path, data: dict[str, str]) -> None:
    path.mkdir(parents=True, exist_ok=False)
    atomic_write(path / "owner.json", json.dumps(data, indent=2) + "\n")


def release_dir(path: Path, run_id: str) -> None:
    owner = json.loads((path / "owner.json").read_text(encoding="utf-8"))
    if owner.get("run_id") != run_id:
        raise ValueError("claim belongs to another run; refusing release")
    (path / "owner.json").unlink()
    path.rmdir()


def all_runs() -> list[Path]:
    return sorted((p for p in RUNS.glob("RUN-*/execution.md") if p.is_file()), key=lambda p: p.parent.name)


def start_execution(lane: str) -> None:
    if lane not in LANES:
        raise ValueError("lane must be A or B")
    for folder in (RUNS, STATE, TASKS):
        folder.mkdir(parents=True, exist_ok=True)
    run_id = datetime.now(ZoneInfo("Asia/Kolkata")).strftime("RUN-%Y%m%dT%H%M%S") + f"-{lane}-{uuid4().hex[:8]}"
    claim_path = STATE / "desktop.claim"
    try:
        claim_dir(claim_path, {"run_id": run_id, "lane": lane, "acquired_at": now()})
    except FileExistsError:
        emit(status="busy", lane=lane, claim=str(claim_path),
             reason="Desktop already claimed; never forcibly reap a possibly live session")
        return
    try:
        tasks = [t for t in sorted(TASKS.glob("TASK-*.md"))
                 if read_field(t, "lane") in (lane, "both") and read_field(t, "approved") == "true"]
        if not tasks:
            raise ValueError(f"No approved tasks for lane {lane}")
        counts = {
            read_field(task, "task_id"): sum(
                read_field(run, "task_id") == read_field(task, "task_id") for run in all_runs()
            )
            for task in tasks
        }
        task = min(tasks, key=lambda t: (counts[read_field(t, "task_id")], t.name))
        task_id = read_field(task, "task_id")
        title = read_field(task, "title")
        if not task_id or not re.fullmatch(r"TASK-[A-Z0-9-]+", task_id) or not title:
            raise ValueError("Invalid approved task contract")
        folder = RUNS / run_id
        folder.mkdir(parents=False, exist_ok=False)
        (folder / "artifacts").mkdir()
        template = (ROOT / "templates/execution.md").read_text(encoding="utf-8")
        body = (template.replace("RUN-ID", run_id).replace("LANE", lane)
                .replace("TASK-ID", task_id).replace("TASK-TITLE", title)
                .replace("TIMESTAMP", now()))
        atomic_write(folder / "execution.md", body)
        replace_frontmatter(folder / "execution.md", {"status": "running", "started_at": now(), "repo_commit": git_head()})
        emit(status="claimed", lane=lane, run_id=run_id, task=str(task),
             execution=str(folder / "execution.md"), claim=str(claim_path))
    except Exception:
        # Preserve an already-created run as evidence; release claim if nothing was dispatched.
        release_dir(claim_path, run_id)
        raise


def finish_execution(run_id: str, status: str) -> None:
    if status not in TERMINAL_EXECUTION:
        raise ValueError("invalid execution status")
    run_id = safe_run_id(run_id)
    record = RUNS / run_id / "execution.md"
    if read_field(record, "status") != "running":
        raise ValueError("record is not in running state; refusing overwrite")
    claim_path = STATE / "desktop.claim"
    owner = json.loads((claim_path / "owner.json").read_text(encoding="utf-8"))
    if owner.get("run_id") != run_id:
        raise ValueError("desktop claim does not belong to this run")
    start_str = read_field(record, "started_at")
    ms = "null"
    if start_str and start_str != "null":
        ms = str(max(0, round((datetime.now(ZoneInfo("Asia/Kolkata")) - datetime.fromisoformat(start_str)).total_seconds() * 1000)))
    replace_frontmatter(record, {
        "status": status, "finished_at": now(), "duration_ms": ms,
        "reported_outcome": status
    })
    release_dir(claim_path, run_id)
    emit(status="finalized", run_id=run_id, outcome=status, execution=str(record))


def claim_verification(lane: str) -> None:
    if lane not in LANES:
        raise ValueError("lane must be A or B")
    for execution in all_runs():
        run_id = execution.parent.name
        if read_field(execution, "lane") != lane or read_field(execution, "status") not in TERMINAL_EXECUTION:
            continue
        if (execution.parent / "verification.md").exists():
            continue
        claim = execution.parent / "verification.claim"
        try:
            claim_dir(claim, {"run_id": run_id, "lane": lane, "acquired_at": now()})
        except FileExistsError:
            continue
        try:
            template = (ROOT / "templates/verification.md").read_text(encoding="utf-8")
            body = template.replace("RUN-ID", run_id).replace("LANE", lane)
            atomic_write(execution.parent / "verification.md", body)
            replace_frontmatter(execution.parent / "verification.md", {"status": "reviewing", "started_at": now()})
        except Exception:
            release_dir(claim, run_id)
            raise
        emit(status="claimed", lane=lane, run_id=run_id,
             execution=str(execution), verification=str(execution.parent / "verification.md"))
        return
    emit(status="none", lane=lane, reason="No completed unverified execution for this lane")


def finish_verification(run_id: str, verdict: str) -> None:
    if verdict not in TERMINAL_VERIFICATION:
        raise ValueError("invalid verification verdict")
    run_id = safe_run_id(run_id)
    record = RUNS / run_id / "verification.md"
    if read_field(record, "status") != "reviewing":
        raise ValueError("verification is not reviewing; refusing overwrite")
    claim = record.parent / "verification.claim"
    owner = json.loads((claim / "owner.json").read_text(encoding="utf-8"))
    if owner.get("run_id") != run_id:
        raise ValueError("verification claim owned by another run")
    start_str = read_field(record, "started_at")
    ms = "null"
    if start_str and start_str != "null":
        ms = str(max(0, round((datetime.now(ZoneInfo("Asia/Kolkata")) - datetime.fromisoformat(start_str)).total_seconds() * 1000)))
    replace_frontmatter(record, {
        "status": verdict, "verdict": verdict, "verified_at": now(), "duration_ms": ms
    })
    release_dir(claim, run_id)
    emit(status="finalized", run_id=run_id, verdict=verdict, verification=str(record))


def status() -> None:
    samples = []
    for execution in all_runs()[-12:]:
        verification = execution.parent / "verification.md"
        samples.append({
            "run_id": execution.parent.name,
            "lane": read_field(execution, "lane"),
            "task_id": read_field(execution, "task_id"),
            "execution": read_field(execution, "status"),
            "verification": read_field(verification, "status") if verification.exists() else "missing",
        })
    emit(status="ok", total_runs=len(all_runs()), desktop_claim_exists=(STATE / "desktop.claim").exists(),
         recent=samples)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for sub in ("start-execution", "claim-verification"):
        p = commands.add_parser(sub)
        p.add_argument("--lane", required=True, choices=["A", "B"])
    for sub, arg, choices in (
        ("finish-execution", "--status", TERMINAL_EXECUTION),
        ("finish-verification", "--verdict", TERMINAL_VERIFICATION),
    ):
        p = commands.add_parser(sub)
        p.add_argument("--run-id", required=True)
        p.add_argument(arg, required=True, choices=sorted(choices))
    commands.add_parser("status")
    args = parser.parse_args()
    try:
        if args.command == "start-execution":
            start_execution(args.lane)
        elif args.command == "finish-execution":
            finish_execution(args.run_id, args.status)
        elif args.command == "claim-verification":
            claim_verification(args.lane)
        elif args.command == "finish-verification":
            finish_verification(args.run_id, args.verdict)
        else:
            status()
    except Exception as exc:
        emit(status="error", reason=f"{type(exc).__name__}: {exc}")
        sys.exit(1)


if __name__ == "__main__":
    main()
