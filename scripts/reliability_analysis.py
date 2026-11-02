"""Conservative, metadata-only interpretation of existing Companion/CUA events.

This module never reads raw prompts, screenshots, clipboard data or application content.
A native RPC success is intentionally *not* a task success verdict.
"""

from collections import Counter

# Explicit operation failure evidence, never guessed from untrusted error prose.
FAILURES = {
    "authorization_denied": ("permission", "Computer Use authorization was denied"),
    "authorization_revoked": ("permission", "Computer Use authorization was revoked"),
    "missing_macos_permission": ("permission", "A macOS permission is missing"),
    "app_not_approved": ("policy", "The target application is outside approved scope"),
    "competing_client": ("ownership", "Another client owns Computer Use"),
    "policy_idle_expired": ("session", "Computer Use session expired from inactivity"),
    "policy_absolute_expired": (
        "session",
        "Computer Use session reached its lifetime limit",
    ),
    "native_context_reset": ("execution", "Native evaluator state was reset"),
    "transport_failure": ("transport", "Computer Use transport failed"),
    "cleanup_unconfirmed": ("cleanup", "Native cleanup could not be confirmed"),
    "bootstrap_failure": ("startup", "Computer Use failed to start"),
    "helper_update_required": (
        "compatibility",
        "Installed native helper is incompatible",
    ),
}


def _outcome(row, *, backend):
    if backend:
        return row.get("outcome")
    details = row.get("details") or {}
    return details.get("outcome") if isinstance(details, dict) else None


def classify_tool(entry):
    """Return a bounded verdict for one tool, not the user's entire task."""
    app, backend = entry.get("appEvents", []), entry.get("backendEvents", [])
    if not app or not backend:
        return {
            "verdict": "insufficient_evidence",
            "category": "missing_trace",
            "explanation": "The tool has no confirmed events from both processes.",
            "confidence": "high",
            "effectVerified": False,
        }
    # Unknown after dispatch dominates any earlier success or benign receipt.
    if any(
        r.get("outcome") == "unknown" or r.get("delivery") == "unknown" for r in backend
    ):
        return {
            "verdict": "uncertain_effect",
            "category": "native_uncertainty",
            "explanation": "The native effect may have occurred; observe before retrying.",
            "confidence": "high",
            "effectVerified": False,
        }
    for row in reversed(backend):
        code = row.get("code")
        if isinstance(code, str) and code in FAILURES:
            category, explanation = FAILURES[code]
            return {
                "verdict": "refused_or_failed",
                "category": category,
                "explanation": explanation,
                "confidence": "high",
                "effectVerified": False,
            }
    if any(
        r.get("delivery") == "not_dispatched" or r.get("outcome") == "refused"
        for r in backend
    ):
        return {
            "verdict": "refused_before_dispatch",
            "category": "policy_or_capability",
            "explanation": "A request was refused; no native dispatch was confirmed.",
            "confidence": "medium",
            "effectVerified": False,
        }
    if any(_outcome(r, backend=True) == "failed" for r in backend) or any(
        _outcome(r, backend=False) in ("failed", "rejected") for r in app
    ):
        return {
            "verdict": "operation_failed",
            "category": "tool_or_transport",
            "explanation": "A tool or transport failure was recorded.",
            "confidence": "high",
            "effectVerified": False,
        }
    if any(r.get("effect") == "confirmed" for r in backend):
        return {
            "verdict": "native_effect_reported",
            "category": "native_receipt",
            "explanation": "The native helper reported an effect; the overall task was not independently evaluated.",
            "confidence": "medium",
            "effectVerified": False,
        }
    if any(_outcome(r, backend=True) == "completed" for r in backend):
        return {
            "verdict": "operation_completed_unverified",
            "category": "native_receipt",
            "explanation": "A native operation completed, but its desktop effect was not independently established.",
            "confidence": "medium",
            "effectVerified": False,
        }
    return {
        "verdict": "insufficient_evidence",
        "category": "missing_terminal_receipt",
        "explanation": "No conclusive terminal native outcome was observed.",
        "confidence": "medium",
        "effectVerified": False,
    }


def summarize(report):
    """Compact derived evidence, independent of any model-generated content."""
    tools = report.get("tools", [])
    verdicts = Counter()
    for tool in tools:
        finding = classify_tool(tool)
        tool["diagnosis"] = finding
        verdicts[finding["verdict"]] += 1
    timings = []
    rows = [(r, "companion") for r in report.get("interactionEvents", [])]
    for tool in tools:
        rows += [(r, "companion") for r in tool.get("appEvents", [])]
        rows += [(r, "computer_use") for r in tool.get("backendEvents", [])]
    for row, source in rows:
        details = row.get("details") if source == "companion" else row
        if not isinstance(details, dict):
            continue
        ms = details.get("durationMS" if source == "companion" else "elapsedMs")
        if type(ms) is not int or ms < 0 or ms > 86_400_000:
            continue
        name = row.get("event")
        if not isinstance(name, str) or len(name) > 64:
            continue
        timings.append({"source": source, "event": name, "durationMS": ms})
    # Source-owned failures are useful for voice and Codex interactions that never
    # request native input. These are evidence signals, not guessed root causes.
    app_failures = []
    for row, source in rows:
        if source != "companion" or not isinstance(row, dict):
            continue
        details = row.get("details")
        if not isinstance(details, dict) or details.get("outcome") not in (
            "failed",
            "rejected",
            "incomplete",
        ):
            continue
        subsystem, event = row.get("subsystem"), row.get("event")
        if not isinstance(subsystem, str) or not isinstance(event, str):
            continue
        if len(subsystem) > 40 or len(event) > 64:
            continue
        finding = {
            "subsystem": subsystem,
            "event": event,
            "outcome": details["outcome"],
        }
        code = details.get("code")
        if type(code) is int and -100000 <= code <= 100000:
            finding["code"] = code
        app_failures.append(finding)
    # Individual intervals may overlap; never add them to claim end-to-end latency.
    timings.sort(key=lambda x: x["durationMS"], reverse=True)
    return {
        "taskOutcome": "not_evaluated",
        "appFailureSignals": app_failures[:16],
        "omittedAppFailureSignals": max(0, len(app_failures) - 16),
        "toolVerdicts": dict(sorted(verdicts.items())),
        "longestObservedIntervals": timings[:10],
        "timingNote": "Intervals may overlap. No end-to-end latency is inferred by summing them.",
        "diagnosticCompleteness": "incomplete"
        if report.get("incomplete")
        else "bounded_snapshot",
    }


def chronology(report, limit=80):
    """One sortable wall-clock view, without pretending clocks are monotonic across processes."""
    import datetime
    import re

    events = []
    for source, rows, tool_id in [
        ("companion", report.get("interactionEvents", []), None),
        *[
            (source, tool.get(field, []), tool.get("toolCallID"))
            for tool in report.get("tools", [])
            for source, field in [
                ("companion", "appEvents"),
                ("computer_use", "backendEvents"),
            ]
        ],
    ]:
        for i, row in enumerate(rows):
            event = row.get("event")
            timestamp = row.get("timestamp")
            if not isinstance(event, str) or not re.fullmatch(
                r"[A-Za-z][A-Za-z0-9_]{0,63}", event
            ):
                continue
            if not isinstance(timestamp, str):
                continue
            try:
                clock = datetime.datetime.fromisoformat(
                    timestamp.replace("Z", "+00:00")
                )
                if clock.tzinfo is None:
                    continue
            except ValueError:
                continue
            details = row.get("details") if source == "companion" else row
            details = details if isinstance(details, dict) else {}
            item = {"timestamp": clock.isoformat(), "source": source, "event": event}
            if tool_id:
                item["toolCallID"] = tool_id
            for key in ("outcome", "effect", "delivery"):
                value = details.get(key)
                if isinstance(value, str) and re.fullmatch(r"[a-z][a-z_]{0,39}", value):
                    item[key] = value
            ms = details.get("durationMS" if source == "companion" else "elapsedMs")
            if type(ms) is int and 0 <= ms <= 86_400_000:
                item["durationMS"] = ms
            events.append((clock, source, i, item))
    events.sort(key=lambda x: (x[0], x[1], x[2]))
    return {
        "events": [item for _, _, _, item in events[:limit]],
        "omittedEvents": max(0, len(events) - limit),
        "clockNote": "Wall-clock order is approximate across processes; process-local durations remain authoritative.",
    }
