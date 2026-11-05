#!/usr/bin/env python3
"""Opt-in fixed-build signed Companion GUI acceptance against a disposable fixture.

Uses the real app's Accessibility composer and an independent fixture oracle.
No model output or completed tool receipt is ever treated as an effect oracle.
Every attempted trial is saved. A failure stops the cohort; it is never retried.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time


PLAN = ("click-a", "click-b", "set-a") * 4
EXPECTED_BUNDLE = "dev.macvoicecompanion.prototype"
APP_DIAGNOSTICS = Path.home() / "Library/Application Support/MacVoiceCompanion/Diagnostics"
PROFILE = Path.home() / "Library/Application Support/CompanionComputerUse/installed/upstream/connection.json"


def read_state(oracle):
    state = json.loads((oracle / "state.json").read_text())
    if len(state.get("windows", [])) < 2:
        raise RuntimeError("Fixture has fewer than two windows")
    return state


def require_console_desktop():
    code = ('import CoreGraphics; import Foundation; '
            'let s=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]; '
            'let console=(s["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue == true; '
            'let locked=(s["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true; '
            'print(console && !locked ? "unlocked" : "unavailable")')
    result = subprocess.run(['/usr/bin/swift', '-e', code], capture_output=True,
                            text=True, timeout=30, check=True)
    if result.stdout.strip() != 'unlocked':
        raise RuntimeError('Mac graphical session is unavailable; live GUI tests are disabled')


def write_once(path, value):
    with path.open("x", encoding="utf-8") as handle:
        json.dump(value, handle, indent=2, sort_keys=True)
        handle.write("\n")


def ax(helper, pid, action, prompt=None):
    result = subprocess.run([str(helper), str(pid), action], input=prompt, text=True,
                            capture_output=True, timeout=12, check=False)
    if result.returncode:
        raise RuntimeError(f"Companion AX {action} failed: {result.stderr.strip()[:180]}")
    return result.stdout


def prompt_for(scenario, before, index, campaign_id):
    target = 1 if scenario == "click-b" else 0
    pid = before["pid"]
    window = before["windows"][target]["windowId"]
    label = "Count click B" if scenario == "click-b" else "Count click A"
    code = (f"var p3Target=await cua.getApp({{pid:{pid},windowId:{window}}});"
            "var p3AX=await p3Target.getAXState({emit:false,disableDiffing:true});")
    code += ("var p3Row=p3AX.split('\\n').find(x=>x.includes(" + json.dumps(
        "Fixture text A" if scenario == "set-a" else label) + "));"
        "if(!p3Row)throw Error('Fixture element unavailable');"
        "var p3Index=Number(/\\[(\\d+)\\]/.exec(p3Row)?.[1]);"
        "if(!Number.isSafeInteger(p3Index))throw Error('Invalid AX index');")
    value = f"P3 signed fixture {campaign_id} text {index:02d}" if scenario == "set-a" else None
    if value is not None:
        code += "await p3Target.setValue(p3Index," + json.dumps(value) + ");"
    else:
        code += "await p3Target.click(p3Index);"
    code += "nodeRepl.write('fixture action complete');"
    prompt = ("P3 fixture-only reliability evaluation. Use the Companion Computer Use "
              "JavaScript tool to run exactly this code. Do not control any other app, "
              "do not repeat the action, and report briefly: " + code)
    return prompt, value


def expected_state(scenario, before, value):
    a, b = before["windows"][:2]
    return dict(aClicks=a["clicks"] + (scenario == "click-a"),
                bClicks=b["clicks"] + (scenario == "click-b"),
                aText=value if scenario == "set-a" else a["text"],
                bText=b["text"])


def actual_state(state):
    a, b = state["windows"][:2]
    return dict(aClicks=a["clicks"], bClicks=b["clicks"],
                aText=a["text"], bText=b["text"])


def app_interactions(launch_id):
    """Read only interaction IDs and event names; never expose message content."""
    rows = []
    for file in sorted(APP_DIAGNOSTICS.glob(f"events-{launch_id}-*.jsonl")):
        if file.stat().st_size > 2 * 1024 * 1024:
            raise RuntimeError("App diagnostic segment too large to inspect safely")
        for line in file.read_text().splitlines():
            if not line.strip():
                continue
            event = json.loads(line)
            context = event.get("context") or {}
            if context.get("interactionID"):
                rows.append((event.get("event"), context["interactionID"]))
    return rows


def backend_runs_for(interaction_id, diagnostic_root):
    matches = set()
    for directory in diagnostic_root.iterdir():
        if not directory.is_dir():
            continue
        for name in ("previous.jsonl", "events.jsonl"):
            file = directory / name
            if not file.is_file():
                continue
            if file.stat().st_size > 2 * 1024 * 1024:
                raise RuntimeError("Backend journal segment too large")
            for line in file.read_text().splitlines():
                if (line.strip() and
                        str(json.loads(line).get("interactionID", "")).lower() == interaction_id.lower()):
                    matches.add(directory.name)
                    break
    return sorted(matches)


def capture_trace(interaction_id, folder, backend_root):
    """Do not select unrelated old runs: require one run joined by actual ID."""
    runs = backend_runs_for(interaction_id, backend_root)
    if len(runs) != 1:
        return dict(complete=False, reason="missing_or_ambiguous_backend_run", runs=runs)
    script = Path(__file__).resolve().parent / "computer-use-timeline.py"
    command = [sys.executable, str(script), "--interaction", interaction_id,
               "--app-root", str(APP_DIAGNOSTICS),
               "--backend-directory", str(backend_root),
               "--backend-run", runs[0], "--evaluation-view"]
    completed = subprocess.run(command, capture_output=True, text=True,
                               timeout=20, check=True)
    timeline = json.loads(completed.stdout)
    write_once(folder / "timeline.json", timeline)
    tools = timeline.get("tools") or []
    coverage = all(t.get("coverage", {}).get("appObserved") and
                   t.get("coverage", {}).get("backendObserved") for t in tools)
    return dict(complete=timeline.get("incomplete") is False and coverage and bool(tools),
                reason=timeline.get("incompleteReasons", []),
                runs=runs, linkedToolCalls=len(tools))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--oracle", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--helper", type=Path, required=True)
    parser.add_argument("--app", type=Path, default=Path("/Applications/Companion.app"))
    parser.add_argument("--campaign-id", required=True)
    parser.add_argument("--require-complete-traces", action="store_true")
    parser.add_argument("--resume-after-verified-capture", action="store_true")
    args = parser.parse_args()
    if os.environ.get("COMPANION_P3_SIGNED_GUI_E2E") != "1":
        parser.error("Explicit COMPANION_P3_SIGNED_GUI_E2E=1 required")
    if not re.fullmatch(r"[A-Za-z0-9_-]{3,48}", args.campaign_id):
        parser.error("Invalid campaign ID")
    require_console_desktop()
    app = args.app.resolve(strict=True)
    oracle = args.oracle.resolve(strict=True)
    output = args.output.absolute()
    assert (args.resume_after_verified_capture or not output.exists()) and oracle != output and oracle not in output.parents
    assert args.helper.is_file()
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    assert info["CFBundleIdentifier"] == EXPECTED_BUNDLE
    executable = app / "Contents/MacOS/MacVoiceCompanion"
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True)
    digest = hashlib.sha256(executable.read_bytes()).hexdigest()
    ps = subprocess.run(["/bin/ps", "-axo", "pid=,comm="], capture_output=True,
                        text=True, check=True).stdout
    processes = [int(row.strip().split(maxsplit=1)[0]) for row in ps.splitlines()
                 if row.strip().endswith(str(executable))]
    if len(processes) != 1:
        raise RuntimeError("Exactly one installed signed Companion process required")
    app_pid = processes[0]
    original = read_state(oracle)
    app_status = json.loads((APP_DIAGNOSTICS / "status.json").read_text())
    launch = app_status["launchID"]
    assert app_status["build"]["bundleID"] == EXPECTED_BUNDLE
    profile = json.loads(PROFILE.read_text())
    backend_root = Path(profile["home"]).resolve(strict=True) / "diagnostics"
    assert backend_root.is_dir(), "Backend diagnostics unavailable"
    manifest = dict(candidateSHA256=digest,
        bundleID=EXPECTED_BUNDLE, appPID=app_pid, fixturePID=original["pid"],
        windows=[w["windowId"] for w in original["windows"][:2]],
        appLaunchID=launch, backendRelease=profile["release"],
        backendCheckpointEnabled=profile.get("diagnosticCheckpoint") is True,
        scenarios=list(PLAN), campaignID=args.campaign_id,
        evaluator="signed_app_gui_actual_codex_cua_native_fixture")
    previous_count = 0
    if args.resume_after_verified_capture:
        assert output.is_dir() and json.loads((output / "manifest.json").read_text()) == manifest
        while (output / f"trial-{previous_count+1:03d}/result.json").is_file():
            previous_count += 1
        assert 0 < previous_count < len(PLAN)
        for index in range(1, previous_count + 1):
            folder = output / f"trial-{index:03d}"
            prior = json.loads((folder / "result.json").read_text())
            assert prior.get("scenario") == PLAN[index-1]
            assert prior.get("observed") == prior.get("expected"), "Prior fixture effect not proven"
            assert prior.get("appRunTerminal") is True
            capture = prior.get("diagnostics") or {}
            if not capture.get("complete"):
                capture = json.loads((folder / "posthoc-trace-check.json").read_text())
            assert capture.get("complete") is True, "Missing independently verified prior capture"
        latest = json.loads((output / f"trial-{previous_count:03d}/result.json").read_text())
        assert latest["observed"] == actual_state(original), "Fixture changed after prior verdict"
        print("RESUME after",previous_count,"previously verified effect(s); no action retried",flush=True)
    else:
        output.mkdir(mode=0o700)
        write_once(output / "manifest.json", manifest)
    for index in range(previous_count+1, len(PLAN)+1):
        scenario = PLAN[index-1]
        require_console_desktop()
        assert hashlib.sha256(executable.read_bytes()).hexdigest() == digest, "Candidate mutated"
        before = read_state(oracle)
        assert before["pid"] == original["pid"]
        assert [w["windowId"] for w in before["windows"][:2]] == [
            w["windowId"] for w in original["windows"][:2]]
        prompt, value = prompt_for(scenario, before, index, args.campaign_id)
        expected = expected_state(scenario, before, value)
        folder = output / f"trial-{index:03d}"
        folder.mkdir(mode=0o700)
        write_once(folder / "baseline.json", dict(scenario=scenario, before=actual_state(before),
                                                  expected=expected, fixturePID=before["pid"]))
        (folder / "prompt.txt").write_text(prompt)
        print(f"START {index}/{len(PLAN)} {scenario}", flush=True)
        try:
            ax(args.helper, app_pid, "new")
            ax(args.helper, app_pid, "compose", prompt)
            earlier_ids = {ident for event, ident in app_interactions(launch)
                           if event == "interactionStarted"}
            started = time.monotonic()
            ax(args.helper, app_pid, "send")
            outcome = "timeout_or_unknown"
            observed = read_state(oracle)
            while time.monotonic() - started < 95:
                observed = read_state(oracle)
                actual = actual_state(observed)
                if actual != actual_state(before):
                    outcome = "passed" if actual == expected else "wrong_effect"
                    break
                time.sleep(.25)
            duration = round(time.monotonic() - started, 3)
            if outcome == "passed":
                terminal = False
                for _ in range(75):
                    status = ax(args.helper, app_pid, "status")
                    if "button=Stop enabled=1" not in status and "button=Force stop" not in status:
                        terminal = True
                        break
                    time.sleep(.2)
                if not terminal:
                    outcome = "effect_verified_but_run_not_terminal"
                else:
                    time.sleep(.45)
                    if actual_state(read_state(oracle)) != expected:
                        outcome = "late_effect_or_mutation"
            report = dict(scenario=scenario, verdict=outcome,
                          elapsedToFixtureSeconds=duration, expected=expected,
                          observed=actual_state(read_state(oracle)), fixturePID=before["pid"])
            new_ids = {ident for event, ident in app_interactions(launch)
                       if event == "interactionStarted"} - earlier_ids
            if len(new_ids) == 1:
                interaction = next(iter(new_ids))
                report["interactionID"] = interaction
                observed_terminal = False
                for _ in range(20):
                    observed_terminal = any(event in ("runCompleted", "runEnded") and ident == interaction
                                            for event, ident in app_interactions(launch))
                    if observed_terminal:
                        break
                    time.sleep(.2)
                report["appRunTerminal"] = observed_terminal
                report["diagnostics"] = capture_trace(interaction, folder, backend_root)
            else:
                report["diagnostics"] = dict(complete=False,
                    reason="missing_or_ambiguous_app_interaction", count=len(new_ids))
            if (args.require_complete_traces and report["verdict"] == "passed" and
                    (not report["diagnostics"].get("complete") or
                     not report.get("appRunTerminal"))):
                report["verdict"] = "effect_passed_but_trace_incomplete"
        except Exception as error:
            report = dict(scenario=scenario, verdict="inconclusive_runner_error",
                          error=type(error).__name__ + ": " + str(error)[:190])
        write_once(folder / "result.json", report)
        print(f"{report['verdict'].upper()} {index}/{len(PLAN)}", flush=True)
        if report["verdict"] != "passed":
            print("Halted safely; missing or uncertain effects must not be replayed.", flush=True)
            return 1
    assert hashlib.sha256(executable.read_bytes()).hexdigest() == digest
    print("ALL 12 SIGNED-GUI FIXED-CANDIDATE TRIALS VERIFIED", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
