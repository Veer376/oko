"""Correlate independent desktop verdicts with bounded metadata-only timelines."""

from collections import Counter, defaultdict
from math import ceil
import math
import re
import uuid

from reliability_evaluation import scorecard

EVENT = re.compile(r"[A-Za-z][A-Za-z0-9_]{0,63}\Z")
# Only known joiner reasons may be published as aggregate diagnostic metadata.
# Never copy arbitrary strings from historical snapshots into the scorecard.
CAPTURE_GAPS = frozenset({
    "app_capture_health_unavailable", "app_capture_loss",
    "app_health_launch_unverified", "app_capture_health_stale",
    "backend_reader_unavailable", "backend_capture_or_selection_incomplete",
    "no_linked_tool_events", "tool_output_limit", "unpaired_tool_events",
    "output_byte_limit",
})


def canonical_id(value):
    if not isinstance(value, str):
        return None
    try:
        return str(uuid.UUID(value))
    except ValueError:
        return None


def trace_coverage(trace, interaction, tool):
    if trace is None:
        return "missing", "timeline_unavailable", []
    if not isinstance(trace, dict) or trace.get("schemaVersion") != 1:
        return "incomplete", "invalid_timeline", []
    if canonical_id(trace.get("interactionID")) != interaction:
        return "incomplete", "interaction_mismatch", []
    tools = trace.get("tools")
    if not isinstance(tools, list) or len(tools) > 64:
        return "incomplete", "invalid_tools", []
    if trace.get("computerUseExpected") is not True or not tools:
        return "incomplete", "no_linked_computer_use", []
    if tool and not any(
        isinstance(item, dict) and canonical_id(item.get("toolCallID")) == tool
        for item in tools
    ):
        return "incomplete", "tool_not_linked", []
    if trace.get("incomplete") is not False or trace.get("outputOmittedEvents", 0):
        return "incomplete", "capture_or_selection_incomplete", []
    for item in tools:
        if not isinstance(item, dict) or not isinstance(item.get("coverage"), dict):
            return "incomplete", "invalid_tool_coverage", []
        if item["coverage"].get("appObserved") is not True or item["coverage"].get(
            "backendObserved"
        ) is not True:
            return "incomplete", "unpaired_tool_events", []
    return "complete", "paired_bounded_snapshot", tools


def has_unattributed_mixed_operations(trace, interaction, selected_tool):
    """Detect a *positive* receipt conflict, not proof of a complete operation set.

    An interaction can contain a completed native operation and an unrelated
    refusal. Without a selected tool, either receipt is an invalid proxy for
    the delivery of the independently checked effect. Incomplete traces may
    demonstrate this conflict, but can never resolve it or prove success.
    """
    if selected_tool is not None or not isinstance(trace, dict):
        return False
    if trace.get("schemaVersion") != 1 or canonical_id(trace.get("interactionID")) != interaction:
        return False
    tools = trace.get("tools")
    if not isinstance(tools, list) or not 2 <= len(tools) <= 64:
        return False
    observed = set()
    seen = set()
    for tool in tools:
        if not isinstance(tool, dict):
            continue
        tool_id = canonical_id(tool.get("toolCallID"))
        coverage = tool.get("coverage")
        if not tool_id or tool_id in seen or not isinstance(coverage, dict):
            continue
        seen.add(tool_id)
        if coverage.get("appObserved") is not True or coverage.get("backendObserved") is not True:
            continue
        diagnosis = tool.get("diagnosis")
        verdict = diagnosis.get("verdict") if isinstance(diagnosis, dict) else None
        if verdict in ("operation_completed_unverified", "native_effect_reported"):
            observed.add("completed")
        elif verdict == "refused_before_dispatch":
            observed.add("refused")
    return observed == {"completed", "refused"}


def measured_intervals(trace, tools):
    rows = [("companion", row) for row in trace.get("interactionEvents", [])]
    for item in tools:
        rows.extend(("companion", row) for row in item.get("appEvents", []))
        rows.extend(("computer_use", row) for row in item.get("backendEvents", []))
    for source, row in rows:
        if not isinstance(row, dict):
            continue
        event = row.get("event")
        if not isinstance(event, str) or not EVENT.fullmatch(event):
            continue
        details = row.get("details") if source == "companion" else row
        if not isinstance(details, dict):
            continue
        value = details.get("durationMS" if source == "companion" else "elapsedMs")
        # Node performance durations are fractional milliseconds. Boolean,
        # strings, non-finite values and negative durations are never metrics.
        if type(value) in (int, float) and math.isfinite(value) and 0 <= value <= 86_400_000:
            yield source, event, value


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[max(0, ceil(len(ordered) * fraction) - 1)]


def integrated_scorecard(rows, timeline_loader):
    """Task verdicts are exclusively from independent checks, never tool receipts."""
    baseline = scorecard(rows)
    results, coverage = [], Counter()
    tool_verdicts, timings = Counter(), defaultdict(list)
    source_gaps = Counter()
    cache, counted, gap_counted = {}, set(), set()
    attribution_unknown = 0
    for row, evaluation in zip(rows, baseline["results"]):
        interaction = canonical_id(row.get("interactionID"))
        tool = canonical_id(row.get("toolCallID")) if row.get("toolCallID") is not None else None
        if not interaction:
            status, reason, tools = "missing", "interaction_id_missing_or_invalid", []
        elif row.get("toolCallID") is not None and not tool:
            status, reason, tools = "incomplete", "invalid_tool_selector", []
        else:
            if interaction not in cache:
                cache[interaction] = timeline_loader(interaction)
            trace = cache[interaction]
            status, reason, tools = trace_coverage(trace, interaction, tool)
            if (interaction not in gap_counted and isinstance(trace, dict)
                    and trace.get("schemaVersion") == 1
                    and canonical_id(trace.get("interactionID")) == interaction
                    and trace.get("incomplete") is True):
                gap_counted.add(interaction)
                reasons = trace.get("incompleteReasons")
                if isinstance(reasons, list) and len(reasons) <= 32:
                    for gap in set(value for value in reasons
                                   if isinstance(value, str) and value in CAPTURE_GAPS):
                        source_gaps[gap] += 1
            if status == "complete" and interaction not in counted:
                counted.add(interaction)
                for item in tools:
                    finding = item.get("diagnosis")
                    verdict = finding.get("verdict") if isinstance(finding, dict) else None
                    if verdict in (
                        "insufficient_evidence", "uncertain_effect", "refused_or_failed",
                        "refused_before_dispatch", "operation_failed",
                        "native_effect_reported", "operation_completed_unverified",
                    ):
                        tool_verdicts[verdict] += 1
                for source, event, duration in measured_intervals(trace, tools):
                    timings[(source, event)].append(duration)
        # The raw evidence remains unchanged. Only the joined report can
        # conservatively downgrade a false delivery-mismatch classification.
        # An observed mixed receipt set without operation-to-effect attribution
        # is inconclusive, even if every independent postcondition matches.
        if (evaluation["reason"] == "unexpected_native_delivery" and interaction
                and has_unattributed_mixed_operations(cache.get(interaction), interaction, tool)):
            evaluation = {
                **evaluation, "verdict": "inconclusive",
                "reason": "unattributed_mixed_native_operations",
                "unjoinedVerdict": evaluation["verdict"],
                "unjoinedReason": evaluation["reason"],
            }
            attribution_unknown += 1
        coverage[status] += 1
        results.append({
            **evaluation,
            **({"interactionID": interaction} if interaction else {}),
            "traceCoverage": status,
            "traceReason": reason,
        })
    stages = [
        {"source": source, "event": event, "samples": len(values),
         "p50MS": percentile(values, .5), "p95MS": percentile(values, .95),
         "smallSample": len(values) < 20}
        for (source, event), values in timings.items()
    ]
    stages.sort(key=lambda item: (-item["samples"], item["source"], item["event"]))
    # Recompute the joined scorecards after conservative attribution downgrades.
    # Keep the original evidence and unjoined classification accessible per row.
    for group in baseline["scorecards"]:
        matching = [item for item in results if item["buildID"] == group["buildID"]
                    and item["environment"] == group["environment"]]
        counts = Counter(item["verdict"] for item in matching)
        group.update(passed=counts["passed"], failed=counts["failed"],
                     inconclusive=counts["inconclusive"],
                     verifiedPassRate=round(counts["passed"] / len(matching), 4)
                     if matching else None)
    return {
        **baseline,
        "results": results,
        "traceCoverage": {
            "complete": coverage["complete"], "incomplete": coverage["incomplete"],
            "missing": coverage["missing"], "denominator": len(results),
            "distinctCompleteInteractions": len(counted),
        },
        "toolDiagnosticVerdicts": dict(sorted(tool_verdicts.items())),
        "captureGapReasons": dict(sorted(source_gaps.items())),
        "unattributedMixedOperationInteractions": attribution_unknown,
        "processLocalLatency": stages[:64],
        "latencyNote": "Per-event, same-process durations only; nearest-rank p50/p95, not end-to-end task latency. Small samples are flagged. Never sum overlapping stages.",
        "evidenceNote": "Independent postconditions determine state results. A positive conflict between multiple tool receipts without an effect-to-operation selector makes a delivery-mismatch verdict inconclusive, never a pass. Missing telemetry only reduces trace coverage; it cannot prove a delivery.",
    }
