#!/usr/bin/env python3
"""Fixed-revision, opt-in Oko Codex/CUA reliability campaign.

Only targets an already-running disposable Native Fixture. Executes sequential
XCTest submissions, keeps every trial and refuses to continue if delivery or
independent effects are unknown. Reuses the *same* built host for all trials.
"""

import argparse
import hashlib
import json
import os
import pathlib
import subprocess
import sys


SCENARIOS = (
    "click-a", "click-b", "set-a", "click-a", "click-b", "stop-fresh-a",
    "set-a", "click-b", "stop-inflight-fresh-a", "click-a", "click-b", "set-a",
)


def require_unlocked_desktop():
    """Fail before spending model calls if the macOS GUI session is locked."""
    result = subprocess.run([
        "/usr/bin/swift", "-e",
        'import CoreGraphics; import Foundation; '
        'let s=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]; '
        'let console=(s["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue == true; '
        'let locked=(s["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true; '
        'print(console && !locked ? "unlocked" : "locked_or_off_console")',
    ], capture_output=True, text=True, timeout=30, check=True)
    if result.stdout.strip() != "unlocked":
        raise RuntimeError("macOS desktop is locked or session status unavailable; refuse live P3 GUI evaluation")


def verified_non_dispatch(trial):
    """Allow only a *different* next scenario after a fully observed model miss.

    This is not a retry. A missing/partial journal or any native_start is
    uncertain; in that situation the campaign must halt.
    """
    result_file = trial / "result.json"
    timeline_file = trial / "timeline.json"
    if not result_file.is_file() or not timeline_file.is_file():
        return False
    result = json.loads(result_file.read_text())
    timeline = json.loads(timeline_file.read_text())
    tools = timeline.get("tools")
    if not (result.get("status") == "completed" and
            result.get("toolEffectVerified") is False and
            result.get("diagnosticTraceComplete") is True and
            timeline.get("incomplete") is False and
            isinstance(tools, list) and bool(tools) and
            all(t.get("coverage", {}).get("appObserved") is True and
                t.get("coverage", {}).get("backendObserved") is True and
                any(e.get("event") == "tool_end" for e in t.get("backendEvents", [])) and
                not any(e.get("event") == "native_end" and e.get("outcome") == "completed"
                        for e in t.get("backendEvents", []))
                for t in tools)):
        return False
    # The model may stop after reading documentation, with no native call at
    # all. A cold-start AX observation can also be refused BEFORE dispatch;
    # the latter is safe only with matching native_start/end operation IDs and
    # a terminal tool_end explicitly stating not_dispatched. No other native
    # method or ambiguous/late operation is sufficient evidence.
    for tool in tools:
        starts = [e for e in tool.get("backendEvents", []) if e.get("event") == "native_start"]
        if not starts:
            continue
        ident = str(tool.get("toolCallID", "")).lower()
        if len(ident) != 36:
            return False
        rows = []
        for journal in (trial / "cua-home/diagnostics").glob("*/events.jsonl"):
            if journal.stat().st_size > 2 * 1024 * 1024:
                return False
            for line in journal.read_text().splitlines():
                try:
                    record = json.loads(line)
                except ValueError:
                    return False
                if str(record.get("toolCallID", "")).lower() == ident:
                    rows.append(record)
        admitted = [r for r in rows if r.get("event") == "native_start"]
        terminal = [r for r in rows if r.get("event") == "native_end"]
        ended = [r for r in rows if r.get("event") == "tool_end"]
        if (len(admitted) != len(starts) or len(terminal) != len(admitted) or
                not admitted or len(ended) != 1 or
                ended[0].get("delivery") != "not_dispatched" or
                any(r.get("method") not in ("get_app", "get_app_state", "get_ax_state", "list_apps", "list_windows", "query_elements")
                    for r in admitted) or
                any(not any(t.get("operationId") == s.get("operationId") and
                                t.get("method") == s.get("method") and
                                t.get("outcome") == "refused" and
                                t.get("reason") == "no_dispatch"
                            for t in terminal) for s in admitted)):
            return False
    return True


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_new(path, data):
    with path.open("x", encoding="utf-8") as handle:
        json.dump(data, handle, indent=2, sort_keys=True)
        handle.write("\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--oracle", type=pathlib.Path, required=True)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    parser.add_argument("--derived", type=pathlib.Path, required=True)
    parser.add_argument("--resume-after-verified-nondispatch", action="store_true",
                        help="Continue with subsequent distinct scenarios only when existing misses had zero native starts and complete trace coverage")
    args = parser.parse_args()
    if os.environ.get("COMPANION_P3_AGENT_E2E") != "1":
        parser.error("live evaluation requires explicit COMPANION_P3_AGENT_E2E=1")
    require_unlocked_desktop()
    root = pathlib.Path(__file__).resolve().parent.parent
    oracle = args.oracle.resolve(strict=True)
    output = args.output.absolute()
    assert output != oracle and oracle not in output.parents
    assert args.resume_after_verified_nondispatch or not output.exists(), "cohort output must be new"
    state = json.loads((oracle / "state.json").read_text())
    assert int(state["pid"]) > 0 and len(state["windows"]) >= 2
    built = args.derived / "Build/Products/Debug/Oko.app/Contents/MacOS/Oko"
    driver = pathlib.Path("/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local")
    server = root / "ComputerUse/dist/server.js"
    fixture = root / "ComputerUse/build/Companion Native Fixture.app/Contents/MacOS/fixture"
    tests = root / "Tests/Acceptance/ComputerControl/ProgrammaticAgentE2ETests.swift"
    for path in (built, server, driver, fixture, tests):
        assert path.is_file(), f"missing candidate: {path}"
    pinned = {path.name + ":" + str(i): digest(path)
              for i, path in enumerate((built, server, driver, fixture, tests))}
    manifest = dict(schemaVersion=1, scenarioPlan=list(SCENARIOS), fixturePID=state["pid"],
                    fixtureWindowIDs=[row["windowId"] for row in state["windows"][:2]],
                    provenance=pinned, candidate="fixed_xctest_debug_build_not_signed_gui")
    previous_count = 0
    misses = 0
    if args.resume_after_verified_nondispatch:
        assert output.is_dir(), "missing original cohort"
        assert json.loads((output / "manifest.json").read_text()) == manifest, "candidate provenance changed"
        while (output / f"trial-{previous_count + 1:03d}").is_dir():
            previous_count += 1
        assert 0 < previous_count < len(SCENARIOS), "no partial cohort to resume"
        for index in range(1, previous_count + 1):
            trial = output / f"trial-{index:03d}"
            result = json.loads((trial / "result.json").read_text())
            assert result["scenario"] == "p3.programmatic." + SCENARIOS[index - 1]
            if result.get("toolEffectVerified") is not True:
                assert verified_non_dispatch(trial), "uncertain previous native effect: refuse resume"
                misses += 1
        last = json.loads((output / f"trial-{previous_count:03d}/result.json").read_text())
        assert state["windows"][0]["clicks"] == last["observedAClicks"]
        assert state["windows"][1]["clicks"] == last["observedBClicks"]
    else:
        output.mkdir(mode=0o700)
        write_new(output / "manifest.json", manifest)
    for i in range(previous_count + 1, len(SCENARIOS) + 1):
        scenario = SCENARIOS[i - 1]
        for idx, path in enumerate((built, server, driver, fixture, tests)):
            assert digest(path) == pinned[path.name + ":" + str(idx)], "candidate mutated mid-cohort"
        trial = output / f"trial-{i:03d}"
        environment = os.environ.copy()
        environment.update(COMPANION_P3_ORACLE=str(oracle), COMPANION_P3_OUTPUT=str(trial),
                           COMPANION_P3_DERIVED_DATA=str(args.derived),
                           COMPANION_P3_SCENARIO=scenario, COMPANION_P3_USE_EXISTING_BUILD="1")
        logfile = output / f"trial-{i:03d}-xcodebuild.log"
        print(f"START {i}/{len(SCENARIOS)} {scenario}", flush=True)
        with logfile.open("x", encoding="utf-8") as log:
            proc = subprocess.run(["bash", str(root / "scripts/test-p3-programmatic-agent.sh")],
                                  cwd=root, env=environment, stdout=log, stderr=subprocess.STDOUT,
                                  timeout=290, check=False)
        if not (trial / "result.json").is_file():
            print(f"INCONCLUSIVE trial-{i:03d}: missing result; stop to avoid uncertain replay", flush=True)
            sys.exit(1)
        result = json.loads((trial / "result.json").read_text())
        passed = (proc.returncode == 0 and result.get("status") == "completed"
                  and result.get("toolEffectVerified") is True
                  and result.get("diagnosticTraceComplete") is True)
        if scenario == "stop-fresh-a":
            passed = passed and result.get("stoppedBeforeDispatch") is True
        if scenario == "stop-inflight-fresh-a":
            passed = (passed and result.get("stoppedAfterJSRequestStart") is True
                      and result.get("preflightEffectsUnchanged") is True
                      and result.get("preflightNativeDispatchAbsent") is True)
        safe_miss = (not passed and verified_non_dispatch(trial))
        print(f"{'PASS' if passed else 'VERIFIED_NO_NATIVE_EFFECT' if safe_miss else 'STOP_UNCERTAIN'} {i}/{len(SCENARIOS)} "
              f"duration_ms={result.get('elapsedMs')} trace={result.get('diagnosticTraceComplete')}",
              flush=True)
        if not passed:
            if not safe_miss:
                print(f"Failure retained in {trial}; never replay uncertain native input", flush=True)
                sys.exit(1)
            misses += 1
    for idx, path in enumerate((built, server, driver, fixture, tests)):
        assert digest(path) == pinned[path.name + ":" + str(idx)], "candidate changed"
    print("FIXED CANDIDATE EVALUATION COMPLETE", len(SCENARIOS) - misses,
          "verified passes,", misses, "verified no-native task failures", flush=True)
    if misses:
        sys.exit(1)  # The cohort is complete but does NOT pass acceptance.


if __name__ == "__main__":
    main()
