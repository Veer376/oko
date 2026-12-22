#!/usr/bin/env python3
"""Screenshot size benchmark: how small can the picture of the screen be, and when should an old one leave the chat?

    run.py build                                    build the tests (Oko may stay open)
    run.py all --model gpt-6.3-astra --effort high  every step after the other, in a new results/<date>-<model>-<effort>/
    run.py all --results results/<name>             go on with a run that was stopped
    run.py choose | confirm | format | low | large | time | chats | earlier | wait   one step, with --candidate or --winner

    all:  choose ──► candidate by the rule ──► confirm ──► passes? the winner : the next bigger size is confirmed
                                                                 └──► format, low, large, time, chats, earlier, wait

    jobs of the step ──► take the turn (one program at a time may use the ChatGPT sign-in) ──► quit Oko
        ▲                                                                                       │
        │                                                                                       ▼
    give the turn back, wait for the others ◄── open Oko again ◄── runs of at most 590 s, 19 min in all

It stops for good when ChatGPT reports a usage limit, when --most requests are spent, or after repeated failures.
"""

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

import plan
import questions
import score

ROOT = questions.HERE.parents[3]
TURN = Path("/private/tmp/oko-live-turn")
OKO, LOCK = "/Applications/Oko.app", Path.home() / ".oko/harness/session.lock"
DIAGNOSTICS = Path.home() / ".oko/diagnostics"
TURN_SECONDS = 19 * 60
FINAL = {"usage-limit", "sign-in", "failures", "disk"}


def say(text):
    print(datetime.now().strftime("%H:%M:%S"), text, flush=True)


def running(name):
    return subprocess.run(["pgrep", "-x", name], capture_output=True, text=True).stdout.split()


def oko_idle_seconds():
    files = sorted(DIAGNOSTICS.glob("events-*.jsonl"), key=lambda f: f.stat().st_mtime)
    if not files:
        return float("inf")
    last = json.loads(files[-1].read_text().strip().splitlines()[-1])["timestamp"]
    return (datetime.now(timezone.utc) - datetime.fromisoformat(last.replace("Z", "+00:00"))).total_seconds()


def pids(*command):
    return subprocess.run(command, capture_output=True, text=True).stdout.split()


def installed_oko():
    """The app itself. The unit tests of other sessions also run as "Oko", from their build folders."""
    return [pid for pid in running("Oko") if "".join(pids("ps", "-o", "comm=", "-p", pid)).startswith(OKO)]


def quit_oko():
    """True when nobody uses the ChatGPT sign-in: its lock is free and the installed Oko is closed.
    Asks exactly that process to quit; never forces it, and never within 5 minutes of its last use."""
    app = installed_oko()
    if set(pids("lsof", "-t", str(LOCK))) - set(app):
        return False  # a live test of another session holds the sign-in
    if app and oko_idle_seconds() < 300:
        return False
    for pid in app:
        subprocess.run(["osascript", "-l", "JavaScript", "-e",
                        f'ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationWithProcessIdentifier({pid}).terminate'], capture_output=True)
    for _ in range(30):
        if not installed_oko() and not pids("lsof", "-t", str(LOCK)):
            return True
        time.sleep(1)
    return False


def take_turn(name):
    while True:
        try:
            TURN.mkdir()
        except FileExistsError:
            who = TURN / "who"
            say(f"turn is taken by {who.read_text().strip() if who.exists() else '?'}; asking again in 2 minutes")
            time.sleep(120)
            continue
        (TURN / "who").write_text(name + "\n")
        if quit_oko():
            return
        give_back(reopen=False)
        say("Oko is in use, or a live test has the sign-in; asking again in 2 minutes")
        time.sleep(120)


def give_back(reopen=True):
    if reopen and not installed_oko():
        subprocess.run(["open", OKO])
    (TURN / "who").unlink(missing_ok=True)
    TURN.rmdir()


def spent(results):
    """Requests sent so far, counted from what every run reported, stopped runs included."""
    return sum(json.loads(f.read_text()).get("requests", 0) for f in (questions.raw(results) / "runs").glob("*/results.json"))


def left(jobs, answers):
    done = set()
    if answers.exists():
        done = {r["id"] for r in map(json.loads, answers.read_text().splitlines()) if not r.get("error")}
    return [j for j in jobs if j["id"] not in done]


def watch_builds(process, log):
    """Somebody else's build makes this Mac slow: note when, so timing rounds in that stretch can be dropped."""
    while process.poll() is None:
        others = [p for p in running("xcodebuild") if not is_mine(p)]
        if others or running("swift-frontend"):
            with log.open("a") as file:
                file.write(datetime.now(timezone.utc).isoformat() + "\n")
        time.sleep(5)


def is_mine(pid):
    command = subprocess.run(["ps", "-o", "command=", "-p", pid], capture_output=True, text=True).stdout
    return "ScreenshotSizeBenchmarkTests" in command


def ask(step, jobs, results, options):
    answers = questions.raw(results) / "answers.jsonl"
    here = questions.screens()
    timed, single = step in ("time", "wait"), jobs[0]["thread"] == "picture-size"
    # A job that has begun is finished. One question takes seconds, a chat of 20 turns some minutes.
    spare = 40 if step != "chats" else 260
    while waiting := left(jobs, answers):
        room = options.most - spent(results)
        if room < 1:
            return say(f"stopped: {spent(results)} requests sent, the most allowed is {options.most}")
        while timed and running("xcodebuild"):
            say("somebody is building; timing waits a minute"); time.sleep(60)
        take_turn(options.name)
        reason, began = None, time.monotonic()
        try:
            while (waiting := left(jobs, answers)) and (seconds := TURN_SECONDS - (time.monotonic() - began)) > spare + 50:
                run = questions.raw(results) / "runs" / f"{datetime.now():%m%d-%H%M%S}-{step}"
                run.parent.mkdir(parents=True, exist_ok=True)
                used = {t["screen"] for j in waiting for t in j["turns"] if "screen" in t}
                file = questions.raw(results) / f"jobs-{step}.json"
                file.write_text(json.dumps({
                    "model": options.model, "answers": str(answers), "pictures": str(questions.raw(results) / "pictures"),
                    "maximumRequests": options.most - spent(results), "stopAfterSeconds": int(min(570, seconds) - spare),
                    "parallel": options.parallel, "stopAtPlanPercent": options.plan_percent,
                    "screens": {n: {"png": here[n]["png"], "app": here[n]["app"], "title": here[n]["title"],
                                    "pixels": [p * here[n]["scale"] for p in here[n]["points"]]} for n in used},
                    "jobs": plan.spread(waiting, options.parallel, run.name) if single else waiting}))
                process = subprocess.Popen([sys.executable, str(ROOT / "scripts/test-harness-commands.py"), "--live", "--suite", "screenshot-size",
                                            "--reuse-build", "--derived-data", options.derived_data, "--jobs", str(file), "--output", str(run)],
                                           stdout=subprocess.DEVNULL)
                watch_builds(process, questions.raw(results) / "builds.log")
                told = json.loads((run / "results.json").read_text())
                reason = told.get("stopped") or (None if told["status"].startswith("recorded") else told.get("message", told["status"]))
                say(f"{step}: {told.get('finished', 0)} answered, {len(left(jobs, answers))} left, {spent(results)} requests so far, "
                    f"plan {told.get('planPercent')}% of 5 h, {told.get('planWeekPercent')}% of the week, stopped: {reason}")
                if reason not in (None, "time"):
                    break
        finally:
            give_back()
        if reason in FINAL or (reason and reason != "time"):
            return say(f"stopped for good: {reason}")
        if left(jobs, answers):
            say("gave the turn back; next one in 3 minutes"); time.sleep(180)
    say(f"{step}: done")


def new_folder(options):
    """results/<date>-<model>-<effort>, with a number behind it when that one exists: a run is never written over."""
    name = f"{datetime.now():%Y-%m-%d}-{options.model}-{options.effort}"
    for number in range(1, 100):
        folder = questions.HERE / "results" / (name if number == 1 else f"{name}-{number}")
        if not folder.exists():
            folder.mkdir(parents=True)
            return folder
    raise SystemExit("too many runs today")


def settings(results, options):
    """Model and effort belong to the results: going on with a run keeps the ones it began with."""
    file = results / "run.json"
    if file.exists():
        kept = json.loads(file.read_text())
        options.model, options.effort = kept["model"], kept["effort"]
    else:
        file.write_text(json.dumps({"model": options.model, "effort": options.effort, "began": datetime.now().astimezone().isoformat(timespec="seconds")}, indent=1) + "\n")


def step(name, results, options, candidate=None, winner=None):
    """Asks what is still open of one step. True when every question of it has an answer."""
    hardest = score.hardest(score.load(results, "choose")) if name == "format" else None
    jobs = plan.jobs(name, options.effort, candidate, winner, hardest, questions.raw(results) / "webp")[:options.first]
    answers = questions.raw(results) / "answers.jsonl"
    say(f"{name}: {len(jobs)} jobs, at least {sum('say' not in t for j in jobs for t in j['turns'])} requests, "
        f"{len(left(jobs, answers))} left, {spent(results)} requests sent before")
    if options.dry:
        return False
    ask(name, jobs, results, options)
    return not left(jobs, answers)


def everything(results, options):
    if not step("choose", results, options):
        return
    candidate = score.candidate(score.load(results, "choose"), plan.SIZES)
    candidate = min(candidate, plan.SIZES[1])  # when no smaller size is close enough, the next one is confirmed anyway
    while True:
        say(f"candidate: {candidate} px")
        if not step("confirm", results, options, candidate=candidate):
            return
        tests = score.verdict(score.load(results, "confirm"), plan.arm(candidate))
        if candidate == plan.SIZES[0] or all(ok for _, ok, _ in tests):
            break
        say(f"{candidate} px failed: " + "; ".join(f"{name} ({value:+.1f})" for name, ok, value in tests if not ok))
        candidate = plan.SIZES[plan.SIZES.index(candidate) - 1]
        if candidate == plan.SIZES[0]:
            break  # today's size is what the others were measured against
    say(f"winner: {candidate} px")
    for name in ("format", "low", "large", "time", "chats", "earlier", "wait"):
        if not step(name, results, options, winner=candidate):
            return


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("build", "all", "choose", "confirm", "format", "low", "large", "time", "chats", "earlier", "wait"))
    parser.add_argument("--model", default="gpt-6.3-astra")
    parser.add_argument("--effort", default="high", help="For choosing, confirming, formats and big displays. The rest runs at low, as live mode does.")
    parser.add_argument("--results", type=Path, help="Go on with this run instead of starting a new one.")
    parser.add_argument("--candidate", type=int)
    parser.add_argument("--winner", type=int)
    parser.add_argument("--most", type=int, default=2800, help="Requests over all steps of these results.")
    parser.add_argument("--first", type=int, help="Only the first N jobs: a small try before the whole step.")
    parser.add_argument("--parallel", type=int, default=1, help="Questions at once. 1 uses one open connection, as the app; more is faster and costs more of the plan.")
    parser.add_argument("--plan-percent", type=float, default=90, help="Stop when this much of the 5-hour window is used.")
    parser.add_argument("--derived-data", default=os.environ.get("COMPANION_TEST_DERIVED_DATA", "/private/tmp/oko-screenshot-size"))
    parser.add_argument("--name", default="oko-picture-test", help="What the other sessions read while this one has the turn.")
    parser.add_argument("--dry", action="store_true", help="Say what would be asked, and stop.")
    options = parser.parse_args()
    signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))  # so the turn is given back and Oko opened again
    if options.step == "build":
        out = Path(options.derived_data).resolve() / f"log-{datetime.now():%H%M%S}"
        return subprocess.run([sys.executable, str(ROOT / "scripts/test-harness-commands.py"), "--live", "--suite", "screenshot-size", "--build-only",
                               "--derived-data", options.derived_data, "--output", str(out)]).returncode
    results = options.results.resolve() if options.results else new_folder(options)
    questions.raw(results).mkdir(parents=True, exist_ok=True)
    settings(results, options)
    say(f"results: {results}")
    if options.step == "all":
        everything(results, options)
    else:
        step(options.step, results, options, options.candidate, options.winner)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
