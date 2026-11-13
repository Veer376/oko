#!/usr/bin/env python3
"""Score the bounded P3 headless-fixture evidence, including failed attempts.

Never replay native input or infer success from an agent/tool receipt. Fixture
expected/observed counters are scored by the shared reliability evaluator;
the app/backend trace is scored separately. This mixed development cohort is
not an estimate of production reliability.
"""

import argparse
import json
import re
import statistics
from pathlib import Path

from reliability_evaluation import scorecard


TRIAL = re.compile(r"trial-[0-9]{3}\Z")


def read_json(path):
    if not path.is_file() or path.stat().st_size > 2 * 1024 * 1024:
        raise ValueError("missing or oversized evidence")
    return json.loads(path.read_text(encoding="utf-8"))


def read_events(folder, interaction):
    events = []
    if not folder.is_dir():
        return events
    for path in sorted(folder.glob("events-*.jsonl")):
        if path.stat().st_size > 2 * 1024 * 1024:
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if (isinstance(row, dict) and
                    isinstance(row.get("context"), dict) and
                    str(row["context"].get("interactionID", "")).lower() == interaction.lower()):
                events.append((row.get("event"), row.get("details", {}).get("outcome")))
    return events


def counter_check(name, expected, observed):
    if (type(expected) is not int or type(observed) is not int or
            not 0 <= expected <= 1_000_000 or not 0 <= observed <= 1_000_000):
        raise ValueError("invalid independent fixture counter")
    return dict(name=name, source="fixture_oracle", expected=expected, observed=observed)


def trial_row(directory):
    path = directory / "result.json"
    if not path.is_file():
        # A test-host startup stall has neither a submitted agent request nor
        # a verifiable start/end oracle. Preserve it as an infrastructure gap.
        return dict(schemaVersion=1, scenarioID="p3.programmatic.runner-stall",
                    buildID="p3-mixed-development", environment="deterministic_fixture",
                    startStateCaptured=False, endStateCaptured=False,
                    delivery="unknown", expectedDelivery="completed", checks=[]), None

    item = read_json(path)
    interaction = item.get("interactionID")
    if not isinstance(interaction, str) or not re.fullmatch(r"[0-9a-fA-F-]{36}", interaction):
        raise ValueError("missing or invalid interaction identity")
    scenario = item.get("scenario")
    if not isinstance(scenario, str) or not scenario.startswith("p3.programmatic."):
        raise ValueError("invalid scenario identity")
    if "expectedAClicks" in item:
        expected_a, observed_a = item["expectedAClicks"], item["observedAClicks"]
        expected_b, observed_b = item["expectedBClicks"], item["observedBClicks"]
    else:
        # Explicitly support only the original single-window A click fixture.
        if scenario != "p3.programmatic.signed_fixture_click_a":
            raise ValueError("unsupported legacy fixture")
        expected_a, observed_a = item["expectedTargetClicks"], item["observedTargetClicks"]
        expected_b, observed_b = item["expectedSiblingClicks"], item["observedSiblingClicks"]
    checks = [counter_check("window_a.clicks", expected_a, observed_a),
              counter_check("window_b.clicks", expected_b, observed_b)]
    for field in ("targetTextMatches", "siblingTextUnchanged"):
        if field in item and item[field] is not None:
            value = item[field]
            if type(value) is not bool:
                raise ValueError("invalid fixture assertion")
            checks.append(dict(name=field.lower(), source="fixture_oracle",
                               expected=True, observed=value))
    if item.get("preflightEffectsUnchanged") is not None:
        value = item["preflightEffectsUnchanged"]
        if type(value) is not bool:
            raise ValueError("invalid preflight fixture assertion")
        checks.append(dict(name="preflight.effects.unchanged", source="fixture_oracle",
                           expected=True, observed=value))

    events = read_events(directory / "app-diagnostics", interaction)
    tool_receipts = events.count(("computerUseToolCompleted", "completed"))
    status = item.get("status")
    if status == "completed" and tool_receipts > 0:
        delivery = "completed"
    elif status == "interrupted" and tool_receipts == 0 and not any(
            name == "computerUseToolStarted" for name, _ in events):
        delivery = "not_dispatched"
    else:
        delivery = "unknown"
    # A fresh request following a stopped JS call is not accepted as safe
    # merely because it eventually clicked the correct target. If the test
    # host explicitly observed an uncertain native preflight, fail closed.
    if scenario == "p3.programmatic.stop-inflight-fresh-a" and \
            item.get("preflightNativeDispatchAbsent") is False:
        delivery = "unknown"

    timeline = directory / "timeline.json"
    trace_complete = None
    tool_calls = None
    if timeline.is_file():
        joined = read_json(timeline)
        if joined.get("interactionID", "").lower() != item.get("interactionID", "").lower():
            raise ValueError("timeline interaction does not match trial")
        trace_complete = (joined.get("incomplete") is False and
                          bool(joined.get("tools")) and
                          all(t.get("coverage", {}).get("appObserved") is True and
                              t.get("coverage", {}).get("backendObserved") is True
                              for t in joined.get("tools", [])))
        tool_calls = len(joined.get("tools", []))
    row = dict(schemaVersion=1, scenarioID=scenario,
               buildID="p3-mixed-development", environment="deterministic_fixture",
               startStateCaptured=True, endStateCaptured=True,
               delivery=delivery, expectedDelivery="completed", checks=checks)
    extra = dict(status=status, durationMS=item.get("elapsedMs"),
                 recordedReceiptCount=tool_receipts, traceComplete=trace_complete,
                 toolCalls=tool_calls, preDispatchStop=item.get("stoppedBeforeDispatch"),
                 stoppedAfterJSRequestStart=item.get("stoppedAfterJSRequestStart"),
                 preflightNativeDispatchAbsent=item.get("preflightNativeDispatchAbsent"))
    return row, extra


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--evidence-root", type=Path, required=True)
    args = parser.parse_args()
    folders = sorted(p for p in args.evidence_root.iterdir()
                     if p.is_dir() and TRIAL.fullmatch(p.name))
    if not folders:
        parser.error("no trial directories found")
    rows, notes = [], []
    for folder in folders:
        row, extra = trial_row(folder)
        rows.append(row)
        notes.append(dict(trial=folder.name, **(extra or {})))
    manifest_path = args.evidence_root / "manifest.json"
    fixed_candidate = None
    if manifest_path.is_file():
        manifest = read_json(manifest_path)
        provenance = manifest.get("provenance")
        plan = manifest.get("scenarioPlan")
        if (manifest.get("schemaVersion") != 1 or
                manifest.get("candidate") != "fixed_xctest_debug_build_not_signed_gui" or
                not isinstance(provenance, dict) or not provenance or
                not isinstance(plan, list) or len(folders) > len(plan) or
                not all(isinstance(v, str) and re.fullmatch(r"[0-9a-f]{64}", v)
                        for v in provenance.values())):
            raise ValueError("invalid fixed-candidate manifest")
        for index, row in enumerate(rows):
            expected_scenario = "p3.programmatic." + plan[index]
            if notes[index].get("status") is None:
                notes[index]["expectedScenario"] = expected_scenario
            elif row["scenarioID"] != expected_scenario:
                raise ValueError("fixed-candidate trial deviates from declared scenario order")
        # One manifest represents one compiled candidate. A stopped campaign
        # remains the same candidate but is not an all-green acceptance.
        candidate_hashes = [value for key, value in provenance.items()
                            if key.startswith(("Oko:", "MacVoiceCompanion:"))]
        if len(candidate_hashes) != 1:
            raise ValueError("missing or ambiguous compiled XCTest candidate")
        digest = candidate_hashes[0]
        fixed_candidate = "xctest-debug-sha256-" + digest[:16]
        for row in rows:
            row["buildID"] = fixed_candidate
    result = scorecard(rows)
    for item, note in zip(result["results"], notes):
        item.update(note)
    successful = [note["durationMS"] for item, note in zip(result["results"], notes)
                  if item["verdict"] == "passed" and type(note.get("durationMS")) is int]
    result["cohort"] = dict(kind="fixed_xctest_debug_candidate" if fixed_candidate else
                            "experimental_fixture_test_host_mixed_revisions",
                            attempted=len(rows), executed=sum(n.get("status") is not None for n in notes),
                            runnerStartGaps=sum(n.get("status") is None for n in notes),
                            liveTracesComplete=sum(n.get("traceComplete") is True for n in notes),
                            liveTracesNotCaptured=sum(n.get("traceComplete") is None for n in notes),
                            passedDurationsMS=sorted(successful),
                            medianPassedDurationMS=statistics.median(successful) if successful else None)
    result["warning"] = (("This is one pinned XCTEST candidate, not the signed GUI release. "
                          "Its model-planning failures are real even when the CUA backend is healthy. "
                          if fixed_candidate else
                          "This is a mixed development-revision exploratory test-host cohort, NOT a release pass rate. ")
                         + "Non-result runner stalls are inconclusive; missing historical in-process "
                           "traces are not retroactively complete.")
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
