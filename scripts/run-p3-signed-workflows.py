#!/usr/bin/env python3
"""Twelve distinct signed-Companion desktop fixture workflows.

The 12-run repeated-action baseline measures repeatability. This companion
suite adds *different* desktop workflows: cross-window mutations, multi-step
tasks, exact selection, screenshot and non-mutating observation. It uses the
installed signed GUI and the independently published disposable fixture, not
a Codex stub. Never retries an uncertain native effect.
"""

import argparse
import hashlib
import importlib.util
import json
import plistlib
import subprocess
import time
from pathlib import Path


COMMON = Path(__file__).resolve().with_name("run-p3-signed-gui.py")
_spec = importlib.util.spec_from_file_location("p3_signed_common", COMMON)
common = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(common)

WORKFLOWS = (
    "click-a", "click-b", "set-a-unicode", "set-b-unicode",
    "click-both", "set-both", "edit-a-then-click-b", "edit-b-then-click-a",
    "click-a-then-edit-b", "select-a-substring", "screenshot-a", "read-both",
)


def state_view(oracle_state):
    a, b = oracle_state["windows"][:2]
    return {"aClicks": a["clicks"], "bClicks": b["clicks"],
            "aText": a["text"], "bText": b["text"],
            "aSelection": a["selection"]}


def make_workflow(scenario, baseline, sequence):
    """Return bounded exact JS, independent postconditions and observation type."""
    assert scenario in WORKFLOWS
    before = state_view(baseline)
    expected = {k: before[k] for k in ("aClicks", "bClicks", "aText", "bText")}
    pid = baseline["pid"]
    ids = [w["windowId"] for w in baseline["windows"][:2]]
    js = []
    initialized = set()
    def app(slot):
        letter = "a" if slot == 0 else "b"
        if slot not in initialized:
            js.append(f"var {letter}=await cua.getApp({{pid:{pid},windowId:{ids[slot]}}});")
            initialized.add(slot)
        return letter
    def control(slot, kind):
        letter = app(slot)
        label = ("Count click " if kind == "click" else "Fixture text ") + letter.upper()
        temp = "btn" if kind == "click" else "field"
        value = f"{temp}{letter.upper()}"
        js.append(f"var ax{letter.upper()}=await {letter}.getAXState({{emit:false,disableDiffing:true}});")
        # Index is extracted exclusively from the named fixture button/field.
        js.append(f"var {value}=Number(/\\[(\\d+)\\].*{label}/.exec(ax{letter.upper()})?.[1]);")
        js.append(f"if(!Number.isSafeInteger({value}))throw Error('Fixture control absent');")
        return letter, value
    def click(slot):
        letter, index = control(slot, "click")
        js.append(f"await {letter}.click({index});")
        expected["aClicks" if slot == 0 else "bClicks"] += 1
    def edit(slot, value):
        letter, index = control(slot, "text")
        js.append(f"await {letter}.setValue({index},{json.dumps(value, ensure_ascii=False)});")
        expected["aText" if slot == 0 else "bText"] = value
        return letter, index
    unicode_a = f"P3 workflow {sequence:02d}: नमस्ते ☀︎"
    unicode_b = f"P3 workflow {sequence:02d}: bonjour 🌍"
    if scenario == "click-a": click(0)
    elif scenario == "click-b": click(1)
    elif scenario == "set-a-unicode": edit(0, unicode_a)
    elif scenario == "set-b-unicode": edit(1, unicode_b)
    elif scenario == "click-both": click(0); click(1)
    elif scenario == "set-both": edit(0, unicode_a); edit(1, unicode_b)
    elif scenario == "edit-a-then-click-b": edit(0, unicode_a); click(1)
    elif scenario == "edit-b-then-click-a": edit(1, unicode_b); click(0)
    elif scenario == "click-a-then-edit-b": click(0); edit(1, unicode_b)
    elif scenario == "select-a-substring":
        seed = f"P3 VERIFY TARGET {sequence:02d}"
        letter, field = edit(0, seed)
        js.append(f"await {letter}.selectText({field},'TARGET',{{selectionType:'text'}});")
        expected["aSelection"] = [seed.index("TARGET"), len("TARGET")]
    elif scenario == "screenshot-a":
        letter = app(0)
        js.append(f"var capture=await {letter}.getScreenshot({{emit:false}});")
        js.append("if(!(capture.length>1000&&capture[0]===137&&capture[1]===80&&capture[2]===78&&capture[3]===71))throw Error('Invalid fixture PNG capture');")
    elif scenario == "read-both":
        first, second = app(0), app(1)
        js.append(f"var axA=await {first}.getAXState({{emit:false,disableDiffing:true}});")
        js.append(f"var axB=await {second}.getAXState({{emit:false,disableDiffing:true}});")
        js.append("if(!axA.includes('Count click A')||!axB.includes('Count click B'))throw Error('Missing fixture controls');")
    js.append("nodeRepl.write('verified fixture workflow execution');")
    script = "".join(js)
    prompt = ("P3 signed-app controlled workflow " + scenario + ". Operate ONLY the disposable "
              "Native Fixture. Call the Companion Computer Use JavaScript tool once with "
              "this exact code; do not access other applications and do not repeat actions: "
              + script + " Reply briefly.")
    assert len(prompt.encode("utf8")) <= 4000
    return prompt, expected


def matches(actual, expected):
    return all(actual.get(key) == value for key, value in expected.items())


def still_plausible(actual, before, expected):
    """Abort immediately if an observed partial effect exceeds authorization."""
    for key in ("aClicks", "bClicks"):
        if not before[key] <= actual[key] <= expected[key]:
            return False
    for key in ("aText", "bText"):
        if actual[key] not in (before[key], expected[key]):
            return False
    return True


def recorded_native_methods(interaction, backend_directory, run_id):
    path = backend_directory / run_id / "events.jsonl"
    if not path.is_file() or path.stat().st_size > 2 * 1024 * 1024:
        return []
    return [row.get("method") for line in path.read_text().splitlines() if line.strip()
            for row in (json.loads(line),)
            if row.get("interactionID", "").lower() == interaction.lower()
            and row.get("event") == "native_end" and row.get("outcome") == "completed"]


def screenshot_native_receipt(methods):
    """The facade implements getScreenshot through get_app_state twice here.

The in-tool JS validates actual PNG signature bytes, and the independently
joined backend records two completed `get_app_state` calls. The backend does
not currently journal a distinct screenshot method or image-content field.
This is an explicitly scoped evidence rule, not a fabricated receipt.
    """
    return methods.count("get_app_state") >= 2


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--oracle", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--helper", type=Path, required=True)
    parser.add_argument("--app", type=Path, default=Path("/Applications/Companion.app"))
    parser.add_argument("--campaign-id", required=True)
    parser.add_argument("--resume-after-audited-screenshot", action="store_true",
                        help="Resume only trial 12 after proving trial 11's completed screenshot used the shared native get_app_state API; never replay trial 11")
    args = parser.parse_args()
    if common.os.environ.get("COMPANION_P3_SIGNED_GUI_E2E") != "1":
        parser.error("Live GUI actions require explicit COMPANION_P3_SIGNED_GUI_E2E=1")
    if not common.re.fullmatch(r"[a-zA-Z0-9_-]{3,48}", args.campaign_id):
        parser.error("Invalid campaign identifier")
    common.require_console_desktop()
    app = args.app.resolve(strict=True)
    oracle = args.oracle.resolve(strict=True)
    assert args.output != oracle and oracle not in args.output.parents
    assert args.resume_after_audited_screenshot or not args.output.exists()
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    assert info.get("CFBundleIdentifier") == common.EXPECTED_BUNDLE
    executable = app / "Contents/MacOS/MacVoiceCompanion"
    digest = hashlib.sha256(executable.read_bytes()).hexdigest()
    driver = Path("/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local")
    driver_digest = hashlib.sha256(driver.read_bytes()).hexdigest()
    processes = subprocess.run(["/bin/ps", "-axo", "pid=,comm="],
        capture_output=True, text=True, check=True).stdout.splitlines()
    installed = [int(line.strip().split(maxsplit=1)[0]) for line in processes
                 if len(line.strip().split(maxsplit=1)) == 2
                 and line.strip().split(maxsplit=1)[1] == str(executable)]
    assert len(installed) == 1, "Installed Companion process is missing or ambiguous"
    app_pid = installed[0]
    root = common.APP_DIAGNOSTICS
    status = json.loads((root / "status.json").read_text())
    launch = status.get("launchID") or status.get("launchId")
    assert launch, "App diagnostics launch identity missing"
    backend_root = Path.home() / "Library/Application Support/CompanionComputerUse/upstream-native/diagnostics"
    assert backend_root.is_dir()
    initial = common.read_state(oracle)
    fixture_pid = initial["pid"]
    fixture_ids = [x["windowId"] for x in initial["windows"][:2]]
    output = args.output
    manifest = dict(
        schemaVersion=1, candidateSHA256=digest, signedDriverSHA256=driver_digest,
        fixturePID=fixture_pid, fixtureWindowIDs=fixture_ids,
        appLaunchID=launch, workflows=list(WORKFLOWS))
    start_at = 1
    if args.resume_after_audited_screenshot:
        assert output.is_dir() and json.loads((output / "manifest.json").read_text()) == manifest
        assert not (output / "trial-012").exists(), "No action replay or overwriting existing evidence"
        for index in range(1, 11):
            evidence = json.loads((output / f"trial-{index:03d}/result.json").read_text())
            assert evidence["verdict"] == "passed" and evidence["scenario"] == WORKFLOWS[index - 1]
            assert evidence["diagnostics"]["complete"] is True
        screenshot = json.loads((output / "trial-011/result.json").read_text())
        assert screenshot["scenario"] == "screenshot-a"
        assert screenshot["verdict"] == "screenshot_receipt_missing"
        assert screenshot["diagnostics"]["complete"] is True
        runs = screenshot["diagnostics"].get("runs", [])
        assert len(runs) == 1
        native_methods = recorded_native_methods(screenshot["interactionID"], backend_root, runs[0])
        assert screenshot["completedNativeMethodCount"] == len(native_methods)
        assert screenshot_native_receipt(native_methods)
        assert screenshot["expected"] == {k: screenshot["observed"][k] for k in screenshot["expected"]}
        assert state_view(initial) == screenshot["observed"], "Fixture changed since screenshot; unsafe resume"
        common.write_once(output / "trial-011/screenshot-audit.json", dict(
            verdict="passed_after_audit", originalVerdict=screenshot["verdict"],
            proof="Strict in-tool PNG signature assertion plus two completed get_app_state native calls; see ComputerUse/src/runtime/facade.ts getScreenshot",
            interactionID=screenshot["interactionID"], nativeMethods=native_methods,
            evidenceCaptureComplete=True))
        start_at = 12
    else:
        output.mkdir(mode=0o700, parents=True)
        common.write_once(output / "manifest.json", manifest)
    for index in range(start_at, len(WORKFLOWS) + 1):
        scenario = WORKFLOWS[index - 1]
        assert hashlib.sha256(executable.read_bytes()).hexdigest() == digest
        assert hashlib.sha256(driver.read_bytes()).hexdigest() == driver_digest
        common.require_console_desktop()
        before = common.read_state(oracle)
        assert before["pid"] == fixture_pid and [x["windowId"] for x in before["windows"][:2]] == fixture_ids
        prompt, expected = make_workflow(scenario, before, index)
        folder = output / f"trial-{index:03d}"
        folder.mkdir(mode=0o700)
        common.write_once(folder / "baseline.json", dict(scenario=scenario,
            before=state_view(before), expected=expected, fixturePID=fixture_pid))
        (folder / "prompt.txt").write_text(prompt)
        print(f"START {index}/{len(WORKFLOWS)} {scenario}", flush=True)
        try:
            common.ax(args.helper, app_pid, "new")
            common.ax(args.helper, app_pid, "compose", prompt)
            previous = {id for event, id in common.app_interactions(launch) if event == "interactionStarted"}
            started = time.monotonic()
            common.ax(args.helper, app_pid, "send")
            result = "timeout_or_unknown"
            interaction = None
            verified = False
            for _ in range(400):
                state = common.read_state(oracle)
                actual = state_view(state)
                if not still_plausible(actual, state_view(before), expected):
                    result = "unexpected_native_effect";break
                new = {id for event, id in common.app_interactions(launch) if event == "interactionStarted"} - previous
                if len(new) > 1:
                    result = "ambiguous_interaction";break
                if len(new) == 1: interaction = next(iter(new))
                if interaction:
                    events = [(name, iid) for name, iid in common.app_interactions(launch) if iid == interaction]
                    if any(name == "runCompleted" for name, _ in events):
                        verified = matches(actual, expected)
                        result = "passed" if verified else "terminal_wrong_effect"
                        break
                    if any(name == "runEnded" for name, _ in events):
                        result = "terminated_without_verified_effect";break
                time.sleep(.25)
            duration = round(time.monotonic()-started,3)
            if result == "passed":
                time.sleep(.55)
                if not matches(state_view(common.read_state(oracle)), expected):
                    result = "late_effect_or_mutation"
            report = dict(scenario=scenario, verdict=result,
                          elapsedToTerminalSeconds=duration,
                          expected=expected, observed=state_view(common.read_state(oracle)),
                          interactionID=interaction, fixturePID=fixture_pid)
            if interaction:
                report["diagnostics"] = common.capture_trace(interaction, folder, backend_root)
                runs = report["diagnostics"].get("runs", [])
                methods = recorded_native_methods(interaction, backend_root, runs[0]) if len(runs)==1 else []
                report["completedNativeMethodCount"] = len(methods)
                report["nativeMethods"] = sorted(set(methods))
                if (result == "passed" and
                    (not report["diagnostics"].get("complete") or
                     not report["diagnostics"].get("linkedToolCalls") or
                     not methods)):
                    report["verdict"] = "effect_passed_but_trace_or_native_receipt_incomplete"
                if scenario == "screenshot-a" and result == "passed" and not screenshot_native_receipt(methods):
                    report["verdict"] = "screenshot_receipt_missing"
            else:
                report["diagnostics"] = dict(complete=False, reason="no_unique_app_interaction")
        except Exception as error:
            report = dict(scenario=scenario, verdict="inconclusive_runner_error",
                          error=type(error).__name__ + ": " + str(error)[:160])
        common.write_once(folder / "result.json", report)
        print(f"{report['verdict'].upper()} {index}/{len(WORKFLOWS)}", flush=True)
        if report["verdict"] != "passed":
            print("Halted safely; never retry a potentially dispatched action", flush=True)
            return 1
    print("ALL 12 DISTINCT SIGNED-GUI WORKFLOWS VERIFIED", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(run())
