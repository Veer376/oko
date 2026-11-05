#!/usr/bin/env python3
"""Join bounded metadata from the existing app/backend inspectors. Never replay actions."""

import argparse
import json
import math
import os
import re
import stat
from pathlib import Path
import subprocess
import sys
import tempfile
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parent))
from reliability_analysis import summarize, chronology

ROOT = Path(__file__).resolve().parents[1]
BACKEND = ROOT / "ComputerUse"


def identifier(value):
    try:
        return str(uuid.UUID(value))
    except (ValueError, TypeError, AttributeError):
        raise ValueError("invalid local identifier") from None


def read_inspector(command):
    # File-backed capture bounds our memory even if a reader's output grows.
    try:
        with tempfile.TemporaryFile() as output:
            result = subprocess.run(
                command,
                stdout=output,
                stderr=subprocess.DEVNULL,
                timeout=20,
                check=False,
            )
            output.seek(0)
            data = output.read(2 * 1024 * 1024 + 1)
        if result.returncode or len(data) > 2 * 1024 * 1024:
            return {"unavailable": "reader_failed_or_output_limit"}
        value = json.loads(data)
        return (
            value
            if isinstance(value, dict)
            else {"unavailable": "invalid_reader_report"}
        )
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return {"unavailable": "reader_unavailable"}


def runtime_profile_snapshot(path):
    """Read only safe release identity. The current profile is NOT historical process proof."""
    try:
        info = path.lstat()
        if (
            not stat.S_ISREG(info.st_mode)
            or stat.S_ISLNK(info.st_mode)
            or info.st_uid != os.getuid()
            or info.st_mode & 0o077
            or not 0 < info.st_size <= 16 * 1024 * 1024
        ):
            raise ValueError("insecure profile")
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, "rb") as stream:
            value = json.loads(stream.read(16 * 1024 * 1024 + 1))
        release = value.get("release") if isinstance(value, dict) else None
        if not isinstance(release, str) or not re.fullmatch(r"[0-9a-f]{20}", release):
            raise ValueError("invalid release")
        return {
            "available": True,
            "release": release,
            "provider": "upstream"
            if value.get("provider") == "upstream"
            else "unknown",
            "browserConfigured": any(
                k in value
                for k in (
                    "browserMode",
                    "browserPairingRoot",
                    "openclaw",
                    "openclawTrial",
                )
            ),
            "inventoryCount": len(value["files"])
            if isinstance(value.get("files"), dict)
            else 0,
            "provenance": "current_profile_only_not_per_interaction",
        }
    except (OSError, ValueError, TypeError, KeyError):
        return {"available": False, "provenance": "current_profile_unavailable"}


def join_reports(
    interaction,
    app,
    backend,
    *,
    app_status=None,
    tool=None,
    runtime_profile=None,
    max_bytes=65536,
    evaluation_view=False,
):
    """Inputs come from allowlisting inspectors, not raw diagnostic files."""
    interaction = identifier(interaction)
    tool = identifier(tool) if tool else None
    groups, general, reasons = {}, [], []
    app_by_tool = {}

    def tool_id(value):
        try:
            key = identifier(value)
        except ValueError:
            return None
        return key if not tool or key == tool else None

    def group(key):
        return groups.setdefault(
            key, {"toolCallID": key, "appEvents": [], "backendEvents": []}
        )

    for row in app.get("records", []):
        if not isinstance(row, dict) or not isinstance(row.get("context"), dict):
            continue
        ctx = row["context"]
        try:
            if identifier(ctx.get("interactionID")) != interaction:
                continue
        except ValueError:
            continue
        key = tool_id(ctx.get("toolCallID"))
        if key:
            app_by_tool.setdefault(key, []).append(row)
        elif not tool:
            general.append(row)
    for row in backend.get("records", []):
        if not isinstance(row, dict):
            continue
        try:
            if identifier(row.get("interactionID")) != interaction:
                continue
        except ValueError:
            continue
        key = tool_id(row.get("toolCallID"))
        if key:
            group(key)["backendEvents"].append(row)

    # Model/agent tools are not necessarily native Computer Use tools.
    for key, rows in app_by_tool.items():
        if key in groups or any(
            str(row.get("event", "")).startswith("computerUse") for row in rows
        ):
            group(key)["appEvents"].extend(rows)
        elif not tool:
            general.extend(rows)
    computer_use_expected = bool(tool or groups)
    if not computer_use_expected and any(
        str(r.get("event", "")).startswith("computerUse") for r in general
    ):
        computer_use_expected = True

    if app.get("unavailable"):
        reasons.append("app_reader_unavailable")
    if app.get("hasMore"):
        reasons.append("app_page_remaining")
    if app.get("warnings") or app.get("omittedWarningCount"):
        reasons.append("app_capture_warnings")
    statuses = app_status.get("records", []) if isinstance(app_status, dict) else []
    status = next(
        (
            row["status"]
            for row in statuses
            if isinstance(row, dict) and isinstance(row.get("status"), dict)
        ),
        {},
    )
    health = status.get("health", {})
    required_health = (
        "droppedRecords",
        "encodingFailures",
        "writeFailures",
        "rotationFailures",
    )
    if not isinstance(health, dict) or any(
        type(health.get(key)) is not int or health[key] < 0 for key in required_health
    ):
        reasons.append("app_capture_health_unavailable")
        health = {}
    elif any(value for value in health.values() if type(value) is int):
        reasons.append("app_capture_loss")
    launches = {
        row.get("context", {}).get("launchID", "").lower()
        for row in app.get("records", [])
        if isinstance(row, dict) and isinstance(row.get("context"), dict)
    }
    if not status.get("launchID") or launches != {str(status["launchID"]).lower()}:
        reasons.append("app_health_launch_unverified")
    if status.get("stale", True) or status.get("writerStale", True):
        reasons.append("app_capture_health_stale")
    if backend.get("unavailable") and computer_use_expected:
        reasons.append("backend_reader_unavailable")
    if backend.get("selectionIncomplete") and computer_use_expected:
        reasons.append("backend_capture_or_selection_incomplete")
    if computer_use_expected and not groups:
        reasons.append("no_linked_tool_events")
    tools = list(groups.values())[:64]
    if len(groups) > len(tools):
        reasons.append("tool_output_limit")
    for entry in tools:
        entry["coverage"] = {
            "appObserved": bool(entry["appEvents"]),
            "backendObserved": bool(entry["backendEvents"]),
        }
        if (
            not all(entry["coverage"].values())
            and "unpaired_tool_events" not in reasons
        ):
            reasons.append("unpaired_tool_events")
    report = {
        "schemaVersion": 1,
        "interactionID": interaction,
        "computerUseExpected": computer_use_expected,
        **({"toolCallID": tool} if tool else {}),
        "incomplete": bool(reasons),
        "incompleteReasons": reasons,
        "clockNote": "Keep each source sequence and process-local duration; timestamps do not establish a shared monotonic clock.",
        "appPage": {
            key: app[key]
            for key in (
                "hasMore",
                "nextCursor",
                "warnings",
                "omittedWarningCount",
                "unavailable",
            )
            if key in app
        },
        "backendPage": {
            key: backend[key]
            for key in (
                "matches",
                "shown",
                "omittedRecords",
                "omittedRuns",
                "selectionIncomplete",
                "unavailable",
            )
            if key in backend
        },
        "appCapture": {
            key: status[key]
            for key in ("launchID", "generatedAt", "stale", "writerStale", "health")
            if key in status
        },
        "snapshotMayRaceActiveWriters": True,
        "runtimeProfileAtInspection": runtime_profile
        if runtime_profile is not None
        else {"available": False},
        "interactionEvents": general,
        "tools": tools,
        "omittedTools": len(groups) - len(tools),
        "outputOmittedEvents": 0,
    }
    # The current app image identity is evidence about the observed launch only.
    # Never attach it to an older interaction unless the launch correlation matches.
    build = status.get("build")
    if isinstance(build, dict):
        try:
            if (
                not report["incomplete"]
                or "app_health_launch_unverified" not in reasons
            ):
                report["appCapture"]["imageUUID"] = identifier(build.get("imageUUID"))
        except ValueError:
            pass
    report["analysis"] = summarize(report)
    if evaluation_view:
        # Evaluation needs correlation, receipt classifications and same-process
        # durations, not duplicate chronology or verbose per-event metadata.
        # Preserve source-reader incompleteness and capture-health indicators;
        # projection alone is not proof of a lossless source journal.
        def valid_duration(value):
            return (type(value) in (int, float) and math.isfinite(value)
                    and 0 <= value <= 86_400_000)

        def projected_app(row):
            result = {"event": row.get("event")}
            details = row.get("details")
            if isinstance(details, dict) and valid_duration(details.get("durationMS")):
                result["details"] = {"durationMS": details["durationMS"]}
            return result

        def projected_backend(row):
            result = {key: row[key] for key in ("event", "outcome") if key in row}
            if valid_duration(row.get("elapsedMs")):
                result["elapsedMs"] = row["elapsedMs"]
            # This second allowlist is deliberate: raw backend records are not
            # trusted merely because the journal writer normally sanitizes them.
            origin = row.get("failureOrigin")
            stages = {
                "source_syntax": ("transform", "compile"),
                "repl_transform": ("transform", "compile"),
                "js_exception": ("execute",),
                "js_rejection": ("settle",),
                "facade_validation": ("facade",),
                "native_refusal": ("native",),
                "native_uncertain": ("native",),
                "deadline": ("execute", "worker"),
                "worker_failure": ("worker",),
                "unclassified": ("unknown",),
            }
            if (isinstance(origin, dict) and isinstance(origin.get("kind"), str)
                    and isinstance(origin.get("stage"), str)
                    and origin["stage"] in stages.get(origin["kind"], ())):
                result["failureOrigin"] = {
                    "kind": origin["kind"], "stage": origin["stage"]}
            return result

        report["interactionEvents"] = [projected_app(row) for row in general]
        for entry in tools:
            entry["appEvents"] = [projected_app(row) for row in entry["appEvents"]]
            entry["backendEvents"] = [projected_backend(row) for row in entry["backendEvents"]]
        report["evaluationProjection"] = "allowlisted_events_v1"
    else:
        report["chronology"] = chronology(report)

    def size():
        return len(json.dumps(report, separators=(",", ":")).encode())

    # The source readers own pagination. Trimming here is explicit, never a pass.
    while size() > max_bytes:
        candidates = [
            report["interactionEvents"],
            *[e[k] for e in tools for k in ("appEvents", "backendEvents")],
        ]
        largest = max(candidates, key=len)
        if not largest:
            raise ValueError("output metadata exceeds bound")
        largest.pop()
        report["outputOmittedEvents"] += 1
        if "output_byte_limit" not in reasons:
            reasons.append("output_byte_limit")
        report["incomplete"] = True
        report["analysis"] = summarize(report)
        if not evaluation_view:
            report["chronology"] = chronology(report)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--interaction", required=True)
    parser.add_argument("--tool-call")
    parser.add_argument(
        "--app-root",
        type=Path,
        default=Path.home()
        / "Library/Application Support/MacVoiceCompanion/Diagnostics",
    )
    parser.add_argument("--backend-directory", type=Path, required=True)
    parser.add_argument("--backend-run", help="Exact backend diagnostic run UUID, observed from its status; avoids unrelated historical runs")
    parser.add_argument(
        "--runtime-profile",
        type=Path,
        default=Path.home()
        / "Library/Application Support/CompanionComputerUse/installed/upstream/connection.json",
    )
    parser.add_argument("--max-bytes", type=int, default=65536)
    parser.add_argument("--evaluation-view", action="store_true",
                        help="Emit compact allowlisted events for independent scorecards")
    args = parser.parse_args()
    try:
        interaction = identifier(args.interaction)
        tool = identifier(args.tool_call) if args.tool_call else None
        backend_run = identifier(args.backend_run) if args.backend_run else None
        if not 4096 <= args.max_bytes <= 65536:
            raise ValueError("invalid output bound")
        app_command = [
            sys.executable,
            str(ROOT / "scripts/diagnostics.py"),
            "timeline",
            "--root",
            str(args.app_root),
            "--interaction",
            interaction,
            "--limit",
            "200",
            "--max-bytes",
            "65536",
        ]
        backend_command = [
            sys.executable,
            str(BACKEND / "scripts/diagnostics.py"),
            "--directory",
            str(args.backend_directory),
            "inspect",
            "--interaction",
            interaction,
            "--limit",
            "400",
        ]
        if backend_run:
            backend_command += ["--run", backend_run]
        if tool:
            app_command += ["--tool", tool]
            backend_command += ["--tool-call", tool]
        status_command = [
            sys.executable,
            str(ROOT / "scripts/diagnostics.py"),
            "status",
            "--root",
            str(args.app_root),
        ]
        report = join_reports(
            interaction,
            read_inspector(app_command),
            read_inspector(backend_command),
            app_status=read_inspector(status_command),
            tool=tool,
            runtime_profile=runtime_profile_snapshot(args.runtime_profile),
            max_bytes=args.max_bytes,
            evaluation_view=args.evaluation_view,
        )
        print(json.dumps(report, separators=(",", ":")))
    except ValueError:
        parser.exit(2, "Invalid trace selector or output bound.\n")


if __name__ == "__main__":
    main()
