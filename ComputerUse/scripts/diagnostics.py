#!/usr/bin/env python3
"""Read bounded local diagnostic metadata; never execute or replay recorded operations."""

import argparse
import collections
import hashlib
import json
import math
import os
from pathlib import Path
import re
import stat

UUID = re.compile(r"^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$", re.I)
HASH = re.compile(r"^[0-9a-f]{64}$", re.I)
ENUMS = {
    "event": "browser_dispatch span_start span_end tool_start tool_end execution_start execution_end native_start native_end native_receipt native_step recovery revoke cleanup".split(),
    "method": "list_apps get_app_state click drag paste perform_secondary_action press_key scroll select_text set_value type_text browser".split(),
    "tool": "list_apps list_windows get_window_state click double_click right_click drag scroll type_text press_key hotkey set_value select_text native_paste bring_to_front launch_app invoke_menu end_session close_window browser_prepare get_browser_state browser_click browser_key browser_navigate browser_pointer browser_type".split(),
    "outcome": "completed refused unknown failed".split(),
    "reason": "provider_error no_dispatch cancelled timeout worker_exit reset turn_ended close cleanup_failed cleanup_confirmed invalid_output pending_work worker_timeout startup_error evaluation_error host_stop host_turn_end host_expired host_disconnect control_idle".split(),
    "decision": "ineligible_target identity_unavailable snapshot_changed window_changed incomplete_snapshot ambiguous_identifier identity_changed current_target_unavailable rebound".split(),
    "requestedDelivery": "background foreground unspecified".split(),
    "actualDelivery": "background foreground not_applicable unknown".split(),
    "route": "accessibility synthetic_events global_input system_api dom trusted_input".split(),
    "effect": "confirmed partial unverifiable suspected_noop refused".split(),
    "phase": "tool_call admission evaluator_startup extension_worker_startup browser_preflight browser_credentials browser_factory cdp_readiness browser_operation browser_readiness browser_permission target_resolution document_validation snapshot locator_resolution locator_action navigation pointer_preparation browser_cleanup response".split(),
    "browserOperation": "list select tabs new bind claim snapshot screenshot url title close goto back forward reload locator".split(),
    "browserAction": "click fill press count innerText textContent allTextContents getAttribute isVisible isEnabled check uncheck".split(),
    "connectionState": "cold warm reused not_required".split(),
    "processRole": "server extension_worker".split(),
    "mcpTool": "js js_reset js_add_node_module_dir turn_ended release_control get_status".split(),
    "delivery": "not_dispatched dispatched unknown".split(),
    "code": "policy_idle_expired policy_absolute_expired policy_expired authorization_denied authorization_revoked app_not_approved missing_macos_permission competing_client native_context_reset transport_failure cleanup_unconfirmed helper_update_required invalid_policy invalid_configuration bootstrap_failure execution_failed".split(),
    "failurePhase": "bootstrap readiness authorization dispatch evaluation cleanup transport".split(),
    "cleanup": "not_required pending confirmed unconfirmed".split(),
}
FIELDS = "role subrole roleDescription title description value valueDescription help identifier url placeholderValue".split()
# Mirror the runtime's closed failure-origin contract at the reader boundary.
# A JSON journal is input data, not permission to expose arbitrary strings.
FAILURE_ORIGINS = {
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
MAX_BYTES = 4 * 1024 * 1024
MAX_RUNS = 256
HEALTH_COUNTERS = ("queued", "written", "dropped", "writeErrors", "retentionErrors")


def clean(value, run_id):
    if (
        not isinstance(value, dict)
        or value.get("runId") != run_id
        or value.get("event") not in ENUMS["event"]
    ):
        raise ValueError("invalid event")
    sequence = value.get("sequence")
    timestamp = value.get("timestamp")
    if (
        type(sequence) is not int
        or sequence < 1
        or not isinstance(timestamp, str)
        or not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z", timestamp)
    ):
        raise ValueError("invalid correlation")
    result = {"runId": run_id, "sequence": sequence, "timestamp": timestamp}
    for key in ("runtimeBuild", "configuredNativeBuild"):
        item = value.get(key)
        result[key] = (
            item.lower()
            if isinstance(item, str) and HASH.fullmatch(item)
            else "unavailable"
        )
    for key, allowed in ENUMS.items():
        if isinstance(value.get(key), str) and value[key] in allowed:
            result[key] = value[key]
    origin = value.get("failureOrigin")
    if (isinstance(origin, dict) and type(origin.get("kind")) is str
            and type(origin.get("stage")) is str
            and origin["stage"] in FAILURE_ORIGINS.get(origin["kind"], ())):
        result["failureOrigin"] = {
            "kind": origin["kind"], "stage": origin["stage"]}
    for key in ("execution", "generation", "pending", "count", "sourceSequence"):
        if type(value.get(key)) is int and 0 <= value[key] <= 9007199254740991:
            result[key] = value[key]
    for key in ("late", "moved"):
        if type(value.get(key)) is bool:
            result[key] = value[key]
    elapsed = value.get("elapsedMs")
    if type(elapsed) in (int, float) and math.isfinite(elapsed) and elapsed >= 0:
        result["elapsedMs"] = elapsed
    for key in (
        "operationId",
        "correlationID",
        "hostRunID",
        "toolCallID",
        "interactionID",
        "submissionID",
        "spanId",
        "parentSpanId",
        "targetAlias",
        "documentAlias",
        "sourceInstanceID",
    ):
        item = value.get(key)
        if isinstance(item, str) and UUID.fullmatch(item):
            result[key] = item.lower()
    source_timestamp = value.get("sourceTimestamp")
    if isinstance(source_timestamp, str) and re.fullmatch(
        r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z", source_timestamp
    ):
        result["sourceTimestamp"] = source_timestamp
    if type(value.get("schemaVersion")) is int and value["schemaVersion"] in (1, 2):
        result["schemaVersion"] = value["schemaVersion"]
    if isinstance(value.get("changedFields"), list):
        result["changedFields"] = list(
            dict.fromkeys(
                item
                for item in value["changedFields"][:11]
                if isinstance(item, str) and item in FIELDS
            )
        )
    return result


def read_run(base, run_id):
    path = base / run_id
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or stat.S_ISLNK(info.st_mode):
        raise ValueError("run directory refused")
    rows, corrupt, errors, truncated = [], 0, 0, False
    # A live writer may rotate while this snapshot is read. Sequence deduplication
    # avoids double counting; this is a bounded snapshot, not an atomic audit export.
    for name in ("previous.jsonl", "events.jsonl"):
        try:
            fd = os.open(path / name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        except FileNotFoundError:
            continue
        except OSError:
            errors += 1
            continue
        with os.fdopen(fd, "rb") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode):
                errors += 1
                continue
            data = stream.read(MAX_BYTES + 1)
        if len(data) > MAX_BYTES:
            truncated = True
            data = data[:MAX_BYTES].rsplit(b"\n", 1)[0] + b"\n"
        for line in data.splitlines():
            try:
                rows.append(clean(json.loads(line), run_id))
            except (ValueError, TypeError, OverflowError):
                corrupt += 1
    rows = sorted(
        {row["sequence"]: row for row in rows}.values(), key=lambda row: row["sequence"]
    )
    report = {
        "runId": run_id,
        "events": len(rows),
        "corruptLines": corrupt,
        "readErrors": errors,
        "truncated": truncated,
        "failureEvents": sum(is_failure(row) for row in rows),
    }
    try:
        fd = os.open(path / "closed.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as stream:
            if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                raise ValueError("marker refused")
            data = stream.read(1025)
        marker = json.loads(data) if len(data) <= 1024 else None
        if not isinstance(marker, dict) or marker.get("runId") != run_id:
            raise ValueError("invalid marker")
        health = marker.get("captureHealth")
        if isinstance(health, dict):
            checked = {
                key: health[key]
                for key in HEALTH_COUNTERS
                if type(health.get(key)) is int and 0 <= health[key] <= 9007199254740991
            }
            # A partially written marker must not silently turn missing loss
            # counters into zero. A complete close marker includes every
            # counter published by DiagnosticJournal.health().
            if len(checked) == len(HEALTH_COUNTERS):
                report["captureHealthAtClose"] = checked
            else:
                report["invalidCloseHealth"] = True
        else:
            report["invalidCloseHealth"] = True
    except FileNotFoundError:
        pass  # Active and historical runs may have no capture-health marker.
    except (OSError, ValueError, TypeError):
        report["readErrors"] += 1
    if "captureHealthAtClose" not in report and not report.get("invalidCloseHealth"):
        # A live writer's explicitly flushed status checkpoint authenticates
        # byte prefixes; a normal uncheckpointed active run stays incomplete.
        try:
            fd = os.open(path / "checkpoint.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            with os.fdopen(fd, "rb") as stream:
                if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
                    raise ValueError("checkpoint marker refused")
                data = stream.read(4097)
            marker = json.loads(data) if len(data) <= 4096 else None
            if not isinstance(marker, dict) or marker.get("runId") != run_id:
                raise ValueError("invalid checkpoint")
            raw_health = marker.get("captureHealth")
            if not isinstance(raw_health, dict) or any(
                type(raw_health.get(key)) is not int
                or not 0 <= raw_health[key] <= 9007199254740991
                for key in HEALTH_COUNTERS
            ):
                raise ValueError("invalid checkpoint health")
            files = marker.get("files")
            if not isinstance(files, list) or len(files) > 2:
                raise ValueError("invalid checkpoint files")
            selected, used = [], set()
            for item in files:
                if not isinstance(item, dict):
                    raise ValueError("invalid checkpoint file")
                name, length, digest = item.get("name"), item.get("bytes"), item.get("sha256")
                if (name not in ("previous.jsonl", "events.jsonl") or name in used
                        or type(length) is not int or not 0 <= length <= MAX_BYTES
                        or not isinstance(digest, str) or not HASH.fullmatch(digest)):
                    raise ValueError("invalid checkpoint metadata")
                used.add(name)
                fd = os.open(path / name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
                with os.fdopen(fd, "rb") as stream:
                    info = os.fstat(stream.fileno())
                    if not stat.S_ISREG(info.st_mode) or info.st_size < length:
                        raise ValueError("checkpoint prefix unavailable")
                    prefix = stream.read(length)
                if len(prefix) != length or hashlib.sha256(prefix).hexdigest() != digest.lower():
                    raise ValueError("checkpoint prefix changed")
                if prefix and not prefix.endswith(b"\n"):
                    raise ValueError("checkpoint partial line")
                selected.extend(clean(json.loads(line), run_id) for line in prefix.splitlines())
            if (len(selected) != raw_health["written"]
                    or [row["sequence"] for row in selected] != list(range(1, len(selected) + 1))):
                raise ValueError("checkpoint sequence mismatch")
            rows = selected
            report["captureHealthAtCheckpoint"] = {key: raw_health[key] for key in HEALTH_COUNTERS}
            report["events"] = len(rows)
            report["failureEvents"] = sum(is_failure(row) for row in rows)
        except FileNotFoundError:
            pass
        except (OSError, ValueError, TypeError):
            report["checkpointInvalid"] = True
    reasons = []
    if corrupt:
        reasons.append("corrupt_lines")
    if report["readErrors"]:
        reasons.append("read_errors")
    if truncated:
        reasons.append("file_truncated")
    if rows and (
        rows[0]["sequence"] != 1
        or any(b["sequence"] != a["sequence"] + 1 for a, b in zip(rows, rows[1:]))
    ):
        reasons.append("sequence_gap_or_rotation")
    health = report.get("captureHealthAtClose") or report.get("captureHealthAtCheckpoint")
    if health is None:
        reasons.append("open_capture_or_health_unavailable")
        if report.get("invalidCloseHealth"):
            reasons.append("close_health_incomplete")
        if report.get("checkpointInvalid"):
            reasons.append("checkpoint_invalid")
    elif any(health.get(key, 0) for key in ("dropped", "writeErrors")):
        reasons.append("capture_loss")
    if health is not None:
        if health["queued"]:
            reasons.append("pending_queue_at_close" if "captureHealthAtClose" in report
                           else "pending_queue_at_checkpoint")
        # A zero-loss close marker is not sufficient when records were removed
        # or truncated after the writer closed. Compare the writer's durable
        # count with both the readable count and final sequence number.
        if (health["written"] != len(rows)
                or (rows and rows[-1]["sequence"] != health["written"])):
            reasons.append("closed_record_count_mismatch")
    starts = {
        row["spanId"]
        for row in rows
        if row["event"] == "span_start" and row.get("spanId")
    }
    ends = {
        row["spanId"]
        for row in rows
        if row["event"] == "span_end" and row.get("spanId")
    }
    report["openSpanCount"] = len(starts - ends)
    if report["openSpanCount"]:
        reasons.append("unfinished_spans")
    report["incomplete"] = bool(reasons)
    report["incompleteReasons"] = reasons
    report["schemaVersions"] = sorted({row.get("schemaVersion", 1) for row in rows})
    return rows, report


def is_failure(row):
    return (
        row.get("outcome") in ("failed", "refused", "unknown")
        or row.get("effect") == "refused"
        or (
            row.get("event") == "recovery"
            and row.get("decision") not in (None, "rebound")
        )
        or row.get("reason")
        in (
            "provider_error",
            "timeout",
            "worker_exit",
            "cleanup_failed",
            "invalid_output",
            "worker_timeout",
            "startup_error",
            "evaluation_error",
        )
    )


def incidents(rows):
    """Correlate evidence, not effects: one failed operation is one incident.

    Only execution_end is treated as a propagated operation failure. Independent
    timeout/cleanup failures remain visible even when that execution had a failed
    operation. Uncorrelated historical events remain separate incidents.
    """
    operations, execution_rows, tool_rows, uncorrelated = {}, {}, {}, []
    for row in rows:
        if row.get("operationId"):
            operations.setdefault(row["operationId"], []).append(row)
        elif "execution" in row:
            execution_rows.setdefault(
                (row["execution"], row.get("generation")), []
            ).append(row)
        elif row.get("toolCallID"):
            tool_rows.setdefault((row.get("hostRunID"), row["toolCallID"]), []).append(
                row
            )
        elif is_failure(row):
            uncorrelated.append([row])
    failed_operations = [
        peers for peers in operations.values() if any(is_failure(row) for row in peers)
    ]
    failed_executions = {
        (row["execution"], row.get("generation"))
        for peers in failed_operations
        for row in peers
        if "execution" in row
    }
    candidates = list(failed_operations)
    for key, peers in execution_rows.items():
        failures = [
            row
            for row in peers
            if is_failure(row)
            and not (row["event"] == "execution_end" and key in failed_executions)
        ]
        if failures:
            # Nonfailure peer rows supply context, but suppressed parent failure
            # rows must not re-enter the evidence count or cause selection.
            candidates.append(
                [row for row in peers if not is_failure(row) or row in failures]
            )
    failed_tools = {
        (row.get("hostRunID"), row["toolCallID"])
        for peers in candidates
        for row in peers
        if row.get("toolCallID") and is_failure(row)
    }
    for key, peers in tool_rows.items():
        # A tool response wraps its operation/execution outcome; admission or
        # independent cleanup failures remain their own evidence.
        selected = [
            row
            for row in peers
            if not (row["event"] == "tool_end" and key in failed_tools)
        ]
        if any(is_failure(row) for row in selected):
            candidates.append(selected)
    candidates.extend(uncorrelated)
    for peers in candidates:
        failures = [row for row in peers if is_failure(row)]
        concrete = next(
            (
                row
                for row in failures
                if row.get("event") == "recovery" and row.get("decision")
            ),
            None,
        )
        # Prefer a concrete lifecycle cause over the generic provider wrapper.
        cause = next(
            (
                row
                for row in failures
                if row.get("reason") and row["reason"] != "provider_error"
            ),
            None,
        )
        cause = cause or next((row for row in failures if row.get("reason")), None)
        fingerprint = {}
        for key in (
            "runtimeBuild",
            "configuredNativeBuild",
            "method",
            "tool",
            "browserOperation",
            "browserAction",
            "phase",
            "code",
            "failurePhase",
        ):
            fingerprint[key] = next(
                (row[key] for row in failures if key in row),
                next((row[key] for row in peers if key in row), "unavailable"),
            )
        fingerprint["reason"] = (
            cause.get("reason", "unavailable") if cause else "unavailable"
        )
        fingerprint["decision"] = concrete["decision"] if concrete else "unavailable"
        yield {
            "fingerprint": fingerprint,
            "failureEvents": len(failures),
            "lateEvents": sum(bool(row.get("late")) for row in peers),
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", type=Path, required=True)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("summary")
    inspect = commands.add_parser("inspect")
    inspect.add_argument("--run")
    inspect.add_argument("--interaction")
    inspect.add_argument("--host-run")
    inspect.add_argument("--tool-call")
    inspect.add_argument("--operation")
    inspect.add_argument("--limit", type=int, default=100)
    args = parser.parse_args()
    try:
        info = args.directory.lstat()
        if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
            parser.error("diagnostic directory refused")
        if args.command == "inspect":
            selectors = {
                "interactionID": args.interaction,
                "hostRunID": args.host_run,
                "toolCallID": args.tool_call,
                "operationId": args.operation,
            }
            selectors = {
                key: value.lower()
                for key, value in selectors.items()
                if value is not None
            }
            if (
                not 1 <= args.limit <= 1000
                or any(not UUID.fullmatch(value) for value in selectors.values())
                or (args.run is not None and not UUID.fullmatch(args.run))
                or (not args.run and not selectors)
            ):
                parser.error("a UUID run or selector and limit 1..1000 are required")
            run_ids = (
                [args.run]
                if args.run
                else sorted(
                    path.name
                    for path in args.directory.iterdir()
                    if UUID.fullmatch(path.name)
                )
            )
            records, reports = [], []
            for run_id in run_ids[:MAX_RUNS]:
                try:
                    rows, report = read_run(args.directory, run_id)
                    reports.append(report)
                    records.extend(
                        row
                        for row in rows
                        if all(
                            row.get(key) == value for key, value in selectors.items()
                        )
                    )
                except (OSError, ValueError):
                    reports.append(
                        {
                            "runId": run_id,
                            "readErrors": 1,
                            "incomplete": True,
                            "incompleteReasons": ["read_errors"],
                        }
                    )
            records.sort(
                key=lambda row: (row["timestamp"], row["runId"], row["sequence"])
            )
            omitted = max(0, len(records) - args.limit)
            single = reports[0] if args.run and len(reports) == 1 else {"runs": reports}
            print(
                json.dumps(
                    {
                        **single,
                        "selectors": selectors,
                        "matches": len(records),
                        "shown": min(len(records), args.limit),
                        "omittedRecords": omitted,
                        "omittedRuns": max(0, len(run_ids) - MAX_RUNS),
                        "selectionIncomplete": bool(
                            omitted
                            or len(run_ids) > MAX_RUNS
                            or any(report.get("incomplete") for report in reports)
                        ),
                        "records": records[-args.limit :],
                        "snapshotMayRaceActiveRotation": True,
                        "clockNote": "elapsedMs is measured in the emitting process; sourceTimestamp is not a shared monotonic clock",
                    },
                    indent=2,
                )
            )
            return
        run_ids = sorted(
            path.name for path in args.directory.iterdir() if UUID.fullmatch(path.name)
        )
        groups, reports = {}, []
        for run_id in run_ids[:MAX_RUNS]:
            try:
                rows, report = read_run(args.directory, run_id)
                reports.append(report)
                failed_executions = {
                    (row["execution"], row.get("generation"))
                    for row in rows
                    if row.get("operationId") and "execution" in row and is_failure(row)
                }
                report["propagatedExecutionEndEvents"] = sum(
                    row["event"] == "execution_end"
                    and is_failure(row)
                    and (row.get("execution"), row.get("generation"))
                    in failed_executions
                    for row in rows
                )
            except (OSError, ValueError):
                reports.append({"runId": run_id, "readErrors": 1})
                continue
            for incident in incidents(rows):
                signature = tuple(incident["fingerprint"].values())
                group = groups.setdefault(
                    signature,
                    {
                        "fingerprint": incident["fingerprint"],
                        "count": 0,
                        "failureEvents": 0,
                        "late": 0,
                        "lateEvents": 0,
                        "runs": collections.Counter(),
                    },
                )
                group["count"] += 1
                group["failureEvents"] += incident["failureEvents"]
                group["late"] += incident["lateEvents"] > 0
                group["lateEvents"] += incident["lateEvents"]
                group["runs"][run_id] += 1
        print(
            json.dumps(
                {
                    "runs": reports,
                    "omittedRuns": max(0, len(run_ids) - MAX_RUNS),
                    "failureGroups": sorted(
                        groups.values(), key=lambda group: -group["count"]
                    ),
                    "limits": {"runs": MAX_RUNS, "bytesPerFile": MAX_BYTES},
                    "snapshotMayRaceActiveRotation": True,
                    "countUnit": "correlated_incidents",
                    "captureHealthIsCloseSnapshot": True,
                },
                indent=2,
            )
        )
    except (OSError, ValueError):
        parser.exit(1, "Unable to read diagnostic metadata.\n")


if __name__ == "__main__":
    main()
