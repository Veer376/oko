#!/usr/bin/env python3
"""Controlled signed-Companion in-flight Computer Use Stop → same-chat recovery.

The first JS cell deliberately has no native methods. The harness only admits
a fresh action once interrupted JS transport has proven completed cleanup and
zero native dispatch in the independently captured backend journal.
"""

import argparse
import importlib.util
import json
import plistlib
import subprocess
import time
from pathlib import Path


SCRIPT = Path(__file__).resolve().with_name("run-p3-signed-gui.py")
SPEC = importlib.util.spec_from_file_location("p3_signed_common", SCRIPT)
common = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(common)


def app_rows(launch):
    rows = []
    for file in sorted(common.APP_DIAGNOSTICS.glob(f"events-{launch}-*.jsonl")):
        if file.stat().st_size > 2 * 1024 * 1024:
            raise RuntimeError("Unexpected oversized app diagnostic segment")
        for line in file.read_text().splitlines():
            if line.strip():
                event = json.loads(line)
                if isinstance(event, dict):
                    rows.append(event)
    return rows


def backend_rows(interaction, root):
    runs = common.backend_runs_for(interaction, root)
    if len(runs) != 1:
        return None, []
    path = root / runs[0] / "events.jsonl"
    if not path.is_file() or path.stat().st_size > 2 * 1024 * 1024:
        return None, []
    rows = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    return runs[0], [row for row in rows
                     if str(row.get("interactionID", "")).lower() == interaction.lower()]


def safe_stop_evidence(rows):
    """No new action until backend confirms retirement and no native start."""
    if not rows:
        return False
    return (not any(r.get("event") == "native_start" for r in rows)
            and any(r.get("event") == "tool_end" and
                    r.get("delivery") == "not_dispatched" for r in rows)
            and any(r.get("event") == "cleanup" and
                    r.get("outcome") == "completed" for r in rows))


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--oracle", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--helper", type=Path, required=True)
    args = parser.parse_args()
    if common.os.environ.get("COMPANION_P3_SIGNED_GUI_E2E") != "1":
        parser.error("Live signed-GUI Stop requires explicit COMPANION_P3_SIGNED_GUI_E2E=1")
    common.require_console_desktop()
    app = Path("/Applications/Companion.app")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    assert info.get("CFBundleIdentifier") == common.EXPECTED_BUNDLE
    processes = subprocess.run(["/bin/ps", "-axo", "pid=,comm="],
        capture_output=True, text=True, check=True).stdout.splitlines()
    pids = [int(line.strip().split(maxsplit=1)[0]) for line in processes
            if len(line.strip().split(maxsplit=1)) == 2 and
            line.strip().split(maxsplit=1)[1] == str(app / "Contents/MacOS/MacVoiceCompanion")]
    assert len(pids) == 1
    pid = pids[0]
    status = json.loads((common.APP_DIAGNOSTICS / "status.json").read_text())
    launch = status.get("launchID") or status.get("launchId")
    assert launch
    backend = Path.home() / "Library/Application Support/CompanionComputerUse/upstream-native/diagnostics"
    assert backend.is_dir()
    oracle = args.oracle.resolve(strict=True)
    output = args.output
    assert not output.exists() and output != oracle and oracle not in output.parents
    output.mkdir(mode=0o700, parents=True)
    fixture_before = common.read_state(oracle)
    baseline = common.actual_state(fixture_before)
    assert "button=Stop enabled=1" not in common.ax(args.helper, pid, "status")
    pre_ids = {ident for event, ident in common.app_interactions(launch) if event == "interactionStarted"}
    prompt = ("P3 controlled cancellation test. Use the Companion Computer Use JavaScript tool "
              "exactly once with the code `await new Promise(()=>{})`. "
              "This intentionally pending JavaScript performs NO native computer operations. "
              "Do not access any app or any other tool; the UI will press Stop externally.")
    (output / "stop-prompt.txt").write_text(prompt)
    common.ax(args.helper, pid, "new")
    common.ax(args.helper, pid, "compose", prompt)
    accepted = time.monotonic()
    common.ax(args.helper, pid, "send")
    interaction = None
    js_started = False
    deadline = time.monotonic() + 55
    while time.monotonic() < deadline:
        rows = app_rows(launch)
        ids = {e.get("context", {}).get("interactionID") for e in rows
               if e.get("event") == "interactionStarted"} - pre_ids
        ids.discard(None)
        if len(ids) > 1:
            raise RuntimeError("Ambiguous app interaction; do not continue")
        if len(ids) == 1:
            interaction = next(iter(ids))
            js_started = any(e.get("event") == "computerUseRequestStarted" and
                             (e.get("context") or {}).get("interactionID") == interaction and
                             (e.get("details") or {}).get("computerUse", {}).get("operation") == "js"
                             for e in rows)
            if js_started: break
            if any(e.get("event") in ("runCompleted", "runEnded") and
                   (e.get("context") or {}).get("interactionID") == interaction for e in rows):
                break
        time.sleep(.25)
    if not js_started:
        if "button=Stop enabled=1" in common.ax(args.helper, pid, "status"):
            common.ax(args.helper, pid, "stop")
        common.write_once(output / "stop-result.json", dict(
            interactionID=interaction, jsStarted=False, verdict="inconclusive_no_js_start"))
        return 1
    common.ax(args.helper, pid, "stop")
    stop_seconds = round(time.monotonic() - accepted, 3)
    interrupted = False
    proven = False
    run_id = None
    for _ in range(160):
        events = app_rows(launch)
        interrupted = any(e.get("event") == "agentPhase" and
                          (e.get("context") or {}).get("interactionID") == interaction and
                          (e.get("details") or {}).get("phase") == "interrupted" for e in events)
        run_id, backend_events = backend_rows(interaction, backend)
        proven = safe_stop_evidence(backend_events)
        if interrupted and proven: break
        time.sleep(.25)
    current = common.read_state(oracle)
    no_effect = common.actual_state(current) == baseline
    stop = dict(interactionID=interaction, jsStarted=js_started,
                interrupted=interrupted, safeNativeNonDispatch=proven,
                noFixtureEffect=no_effect, stopElapsedSeconds=stop_seconds,
                backendRunID=run_id)
    common.write_once(output / "stop-result.json", stop)
    if not (interrupted and proven and no_effect):
        print("Stop not fully proven; no fresh native request will be attempted", flush=True)
        return 1
    print("IN-FLIGHT JS STOP CONFIRMED; NO NATIVE EFFECT", flush=True)
    fresh_prompt, _ = common.prompt_for("click-b", current, 1, "afterActiveStop")
    (output / "fresh-prompt.txt").write_text(fresh_prompt)
    expected = common.expected_state("click-b", current, None)
    ids_before = {ident for event, ident in common.app_interactions(launch)
                  if event == "interactionStarted"}
    common.ax(args.helper, pid, "compose", fresh_prompt)
    start = time.monotonic()
    common.ax(args.helper, pid, "send")
    observed = None
    for _ in range(380):
        observed = common.read_state(oracle)
        if common.actual_state(observed) != baseline: break
        time.sleep(.25)
    time_to_effect = round(time.monotonic() - start, 3)
    effect = common.actual_state(observed) == expected
    if effect:
        for _ in range(80):
            if "button=Stop enabled=1" not in common.ax(args.helper, pid, "status"):
                break
            time.sleep(.2)
    ids_after = {ident for event, ident in common.app_interactions(launch)
                 if event == "interactionStarted"} - ids_before
    fresh_id = next(iter(ids_after)) if len(ids_after) == 1 else None
    trace = common.capture_trace(fresh_id, output, backend) if fresh_id else dict(complete=False)
    result = dict(scenario="same_conversation_click_b_after_active_js_stop",
                  freshInteractionID=fresh_id, expected=expected,
                  observed=common.actual_state(common.read_state(oracle)),
                  effectVerified=effect, elapsedToFixtureSeconds=time_to_effect,
                  diagnostics=trace)
    common.write_once(output / "fresh-result.json", result)
    success = effect and trace.get("complete") and len(ids_after) == 1
    print("ACTIVE STOP THEN FRESH REQUEST", "PASSED" if success else "FAILED", flush=True)
    return 0 if success else 1


if __name__ == "__main__":
    raise SystemExit(run())
