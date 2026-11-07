#!/usr/bin/env python3
"""Render an offline, metadata-only Companion evidence map from existing CLIs.

Example:
    python3 scripts/render-observability-map.py --output /tmp/mvc-evidence-map.html

Never starts the agent, launches CUA, captures content, or replays a tool call.
The output is a local point-in-time snapshot; rerun to refresh it.
"""

import argparse
import datetime as dt
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEMPLATE = ROOT / "docs" / "OBSERVABILITY_MAP.html"
CUA_DIR = Path.home() / "Library/Application Support/CompanionComputerUse/diagnostics"
MARKER = '<script id="snapshot-data" type="application/json">{"available":false}</script>'


def cli_json(arguments: list[str]) -> dict:
    result = subprocess.run(
        arguments,
        cwd=ROOT,
        capture_output=True,
        text=True,
        timeout=15,
        check=True,
    )
    data = json.loads(result.stdout)
    if not isinstance(data, dict):
        raise ValueError("Diagnostic CLI returned a non-object")
    return data


def git(*arguments: str) -> str:
    try:
        return subprocess.run(
            ["git", *arguments], cwd=ROOT, capture_output=True,
            text=True, timeout=5, check=True,
        ).stdout.strip()
    except (subprocess.SubprocessError, OSError):
        return ""


def mvc_evidence() -> dict:
    try:
        summary = cli_json([sys.executable, str(ROOT / "scripts/diagnostics.py"), "summary"])
        status_data = cli_json([sys.executable, str(ROOT / "scripts/diagnostics.py"), "status"])
        records = status_data.get("records", [])
        status = next((r["status"] for r in records if isinstance(r, dict) and isinstance(r.get("status"), dict)), {})
        components = [r for r in records if isinstance(r, dict) and "subsystem" in r]
        issue_summary = next((r for r in summary.get("records", []) if isinstance(r, dict) and "recentIssues" in r), {})
        recent = [
            {"event": r.get("lastEvent", "unknown"), "outcome": r.get("outcome", "unknown"), "at": r.get("lastAt", "unknown")}
            for r in issue_summary.get("recentIssues", [])[:5] if isinstance(r, dict)
        ]
        return {
            "available": bool(status),
            "ageSeconds": status.get("ageSeconds"),
            "writerStale": status.get("writerStale", True),
            "health": status.get("health", {}),
            "staleComponents": sum(1 for r in components if r.get("stale")),
            "totalComponents": len(components),
            "recentIssues": recent,
        }
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        return {"available": False, "error": type(exc).__name__}


def cua_evidence(now: dt.datetime) -> dict:
    try:
        data = cli_json([
            sys.executable, str(ROOT / "ComputerUse/scripts/diagnostics.py"),
            "--directory", str(CUA_DIR), "summary",
        ])
        artifacts = list(CUA_DIR.glob("*/events.jsonl"))
        latest = max((p.stat().st_mtime for p in artifacts), default=None)
        age = now.timestamp() - latest if latest else None
        return {
            "available": True,
            "runs": len(data.get("runs", [])),
            "failureGroups": len(data.get("failureGroups", [])),
            "latestArtifactAt": dt.datetime.fromtimestamp(latest, dt.timezone.utc).isoformat(timespec="minutes") if latest else None,
            "hasRecent": bool(age is not None and 0 <= age < 86400),
        }
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        return {"available": False, "error": type(exc).__name__}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True, help="Local HTML output path; contains metadata only")
    args = parser.parse_args()
    now = dt.datetime.now(dt.timezone.utc)
    snapshot = {
        "available": True,
        "generatedAt": now.astimezone().isoformat(timespec="seconds"),
        "git": {"head": git("rev-parse", "--short", "HEAD"), "dirty": bool(git("status", "--porcelain"))},
        "mvc": mvc_evidence(),
        "cua": cua_evidence(now),
    }
    # Prevent metadata from terminating the embedded JSON script element.
    payload = json.dumps(snapshot, ensure_ascii=True, separators=(",", ":")).replace("<", "\\u003c")
    template = TEMPLATE.read_text(encoding="utf-8")
    if template.count(MARKER) != 1:
        raise SystemExit("Map template marker missing or ambiguous")
    result = template.replace(MARKER, f'<script id="snapshot-data" type="application/json">{payload}</script>')
    args.output.parent.mkdir(parents=True, exist_ok=True)
    descriptor = os.open(args.output, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as output:
        output.write(result)
    os.chmod(args.output, 0o600)
    print(f"Rendered: {args.output}")
    print(f"MVC status available: {snapshot['mvc']['available']}; CUA journal available: {snapshot['cua']['available']}")


if __name__ == "__main__":
    main()
