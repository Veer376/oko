"""Offline evaluation of independently checked, numeric/boolean fixture assertions.

This reader does not execute native input. No transcripts, prompts, selectors, paths,
clipboard text or screenshots belong in result records. A tool receipt cannot by
itself establish task success.
"""

from collections import Counter, defaultdict
import math
import re

SCENARIO = re.compile(r"[a-z][a-z0-9_.-]{1,63}\Z")
BUILD = re.compile(r"[A-Za-z0-9._-]{4,64}\Z")
SOURCES = {"fixture_oracle", "signed_app_state"}
ENVIRONMENTS = {"deterministic_fixture", "signed_app"}
MAX_CHECKS = 32
MAX_PRECONDITIONS = 8


def evaluate(row):
    """Evaluate one independent fixture report without trusting a pass flag."""
    if (
        not isinstance(row, dict)
        or type(row.get("schemaVersion")) is not int
        or row.get("schemaVersion") != 1
    ):
        raise ValueError("unsupported evaluation schema")
    scenario, build, env = (
        row.get("scenarioID"),
        row.get("buildID"),
        row.get("environment"),
    )
    if not isinstance(scenario, str) or not SCENARIO.fullmatch(scenario):
        raise ValueError("invalid scenario")
    if not isinstance(build, str) or not BUILD.fullmatch(build):
        raise ValueError("invalid build identity")
    if env not in ENVIRONMENTS:
        raise ValueError("invalid execution environment")
    checks = row.get("checks")
    if not isinstance(checks, list) or len(checks) > MAX_CHECKS:
        raise ValueError("invalid check collection")
    statuses = []
    for check in checks:
        if not isinstance(check, dict):
            raise ValueError("invalid check")
        name, source = check.get("name"), check.get("source")
        if not isinstance(name, str) or not SCENARIO.fullmatch(name):
            raise ValueError("invalid check label")
        if source not in SOURCES:
            # It may be a valid tool receipt, but it's not independent app-state evidence.
            statuses.append("unverified")
            continue
        if source == "fixture_oracle" and env != "deterministic_fixture":
            statuses.append("unverified")
            continue
        if source == "signed_app_state" and env != "signed_app":
            statuses.append("unverified")
            continue
        expected, observed = check.get("expected"), check.get("observed")
        if type(expected) not in (int, bool, float) or type(observed) not in (
            int,
            bool,
            float,
        ):
            statuses.append("unverified")
        elif (
            (type(expected) is not type(observed))
            or not math.isfinite(expected)
            or not math.isfinite(observed)
            or abs(expected) > 1e12
            or abs(observed) > 1e12
        ):
            statuses.append("unverified")
        else:
            statuses.append("passed" if expected == observed else "failed")
    # Optional, independently observed conditions under which the trial was
    # valid. A user changing the foreground desktop during a focus trial must
    # not be counted as a native-driver failure. Historical rows without these
    # observations retain their original classifications.
    preconditions = row.get("preconditions", [])
    if (not isinstance(preconditions, list) or len(preconditions) > MAX_PRECONDITIONS
            or ("preconditions" in row and not preconditions)):
        raise ValueError("invalid precondition collection")
    precondition_statuses = []
    for condition in preconditions:
        if not isinstance(condition, dict):
            raise ValueError("invalid precondition")
        name, source = condition.get("name"), condition.get("source")
        if not isinstance(name, str) or not SCENARIO.fullmatch(name):
            raise ValueError("invalid precondition label")
        valid_source = ((source == "fixture_oracle" and env == "deterministic_fixture")
                        or (source == "signed_app_state" and env == "signed_app"))
        expected, observed = condition.get("expected"), condition.get("observed")
        if not valid_source or type(expected) is not bool or type(observed) is not bool:
            precondition_statuses.append("unverified")
        else:
            precondition_statuses.append("met" if expected == observed else "unmet")
    delivery = row.get("delivery", "unknown")
    expected_delivery = row.get("expectedDelivery", "completed")
    accepted = ("completed", "refused", "not_dispatched", "unknown")
    if delivery not in accepted or expected_delivery not in accepted[:-1]:
        raise ValueError("invalid delivery")
    if (
        type(row.get("startStateCaptured")) is not bool
        or type(row.get("endStateCaptured")) is not bool
    ):
        raise ValueError("invalid capture flags")
    if not row["startStateCaptured"] or not row["endStateCaptured"] or not checks:
        verdict, reason = "inconclusive", "missing_independent_state"
    elif "unverified" in precondition_statuses:
        verdict, reason = "inconclusive", "precondition_not_independent"
    elif "unmet" in precondition_statuses:
        verdict, reason = "inconclusive", "test_precondition_not_met"
    elif "failed" in statuses:
        # An independently observed wrong effect remains a failed task even
        # if the native tool receipt was uncertain or disappeared. Receipt
        # uncertainty cannot erase an actual postcondition mismatch.
        verdict, reason = "failed", "postcondition_mismatch"
    elif "unverified" in statuses:
        verdict, reason = "inconclusive", "check_not_independent"
    elif delivery == "unknown":
        verdict, reason = "inconclusive", "native_effect_uncertain"
    elif delivery != expected_delivery:
        verdict, reason = "failed", "unexpected_native_delivery"
    else:
        verdict, reason = "passed", "verified_postconditions"
    return {
        "scenarioID": scenario,
        "buildID": build,
        "environment": env,
        "verdict": verdict,
        "reason": reason,
        "checks": len(checks),
        "verifiedChecks": sum(v != "unverified" for v in statuses),
        **({"preconditions": len(preconditions),
            "verifiedPreconditions": sum(v != "unverified" for v in precondition_statuses)}
           if preconditions else {}),
    }


def scorecard(rows):
    if len(rows) > 500:
        raise ValueError("evaluation batch exceeds limit")
    results = [evaluate(row) for row in rows]
    by_build = defaultdict(list)
    for result in results:
        by_build[(result["buildID"], result["environment"])].append(result)
    groups = []
    for (build, env), items in sorted(by_build.items()):
        counts = Counter(item["verdict"] for item in items)
        n = len(items)
        groups.append(
            {
                "buildID": build,
                "environment": env,
                "total": n,
                "passed": counts["passed"],
                "failed": counts["failed"],
                "inconclusive": counts["inconclusive"],
                "verifiedPassRate": round(counts["passed"] / n, 4) if n else None,
                "rateDenominator": "all_submitted_scenarios_including_inconclusive",
            }
        )
    return {
        "schemaVersion": 1,
        "scorecards": groups,
        "results": results,
        "warning": "Only fixture/signed-app postconditions count. This does not evaluate other user tasks.",
    }
