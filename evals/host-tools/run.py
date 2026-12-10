#!/usr/bin/env python3
"""Times opening and copying as an `oko` action against the same asks as function tools.

    python3 evals/host-tools/run.py prepare --name ab --repeats 3
    python3 evals/host-tools/run.py run evals/host-tools/runs/<date>-<name>      (quit your Oko first)
    python3 evals/host-tools/run.py report evals/host-tools/runs/<date>-<name>

prepare writes runs/<date>-<name>/:
    run.json     the jobs (task × arm × repeat, order shuffled), model and effort
    prompts/     each arm's main prompt, made from Sources/Agent/prompts.md as it is that day
    tools.json   the clipboard and open tool definitions the tool arms send
    answers/     filled by `run`, one JSON file per job

    arm         main prompt                                   tools sent
    block       prompts.md as shipped (open, copy_to_clipboard) exec_command, view_image, web_search
    tool        open and copy moved to the tools               + clipboard, open
    tool-first  tool, plus "write your first line, then call"  + clipboard, open

run builds Oko's test bundle and runs Tests/Evals/HostToolLatencyEvalTests. Each job is one turn on the
made-up grocery-list window. A clipboard or open call gets a fixed success result; any other tool is
"not available". report writes report.md with medians per arm, measured from the moment the turn starts.
"""
from __future__ import annotations

import argparse
import datetime
import json
import os
import plistlib
import random
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EVAL = Path(__file__).resolve().parent
PROMPT = ROOT / "Sources" / "Agent" / "prompts.md"
SCREEN = ROOT / "docs" / "oko-harness" / "benchmark" / "tasks" / "screens" / "plain-window.png"

# (old, new) edits that turn the shipped prompt into the tool arms. Each old text must appear exactly once.
TOOL_EDITS = [
    ("- **Act on screen in one step:** click, type, press keys, open things, copy to the clipboard.\n",
     "- **Act on screen in one step:** click, type and press keys.\n"
     "- **Open and copy:** `open` a file, folder, app, website or Settings pane; `clipboard` reads what the user "
     "copied, or saves text or files for them to paste.\n"),
    ("- With `open`, refuse programs, installers, profiles, or opening files in Terminal/launchers—explain, omit block.\n", ""),
    ("; `open(path,with?)` (max 3/reply: file/folder `~`, app, `http(s)://`, `x-apple.systempreferences:`); "
     "`copy_to_clipboard(text)` / `copy_to_clipboard(files:[...])` (1/reply, max 5 absolute paths).", "."),
]
FIRST_EDIT = ("- **Short, natural spoken sentences:**",
              "- **Opening or copying:** write your first line, then call `open` or `clipboard`. When it works, add nothing.\n"
              "- **Short, natural spoken sentences:**")
ARMS = ["block", "tool", "tool-first"]
# words, kind; get tasks have no block equivalent, so only the tool arms run them.
TASKS = [
    {"id": "copy-text", "words": "Copy the command that lists hidden files in a folder.", "kind": "save"},
    {"id": "copy-file", "words": "Copy ~/Desktop/Report.pdf so I can paste it into Slack.", "kind": "save"},
    {"id": "open-app", "words": "Open Safari.", "kind": "open"},
    {"id": "open-site", "words": "Open withoko.com.", "kind": "open"},
    {"id": "open-folder", "words": "Open my Downloads folder.", "kind": "open"},
    {"id": "read-clipboard", "words": "What's on my clipboard?", "kind": "get"},
    {"id": "use-clipboard", "words": "Turn what I copied into a one-line reminder.", "kind": "get"},
]


def edited(text: str, edits: list[tuple[str, str]]) -> str:
    for old, new in edits:
        if text.count(old) != 1:
            sys.exit(f"The shipped prompt changed; this edit no longer applies:\n{old}")
        text = text.replace(old, new)
    return text


def tool_definitions() -> list[dict]:
    return json.loads((EVAL / "tools.json").read_text(encoding="utf-8"))


def prepare(args: argparse.Namespace) -> None:
    run_dir = EVAL / "runs" / f"{datetime.date.today().isoformat()}-{args.name}"
    if run_dir.exists() and not args.force:
        sys.exit(f"{run_dir.relative_to(ROOT)} exists. Pick another --name, or --force.")
    (run_dir / "answers").mkdir(parents=True, exist_ok=True)
    (run_dir / "prompts").mkdir(exist_ok=True)
    shipped = PROMPT.read_text(encoding="utf-8")
    tool = edited(shipped, TOOL_EDITS)
    prompts = {"block": shipped, "tool": tool, "tool-first": edited(tool, [FIRST_EDIT])}
    for arm, text in prompts.items():
        (run_dir / "prompts" / f"{arm}.md").write_text(text, encoding="utf-8")
    (run_dir / "tools.json").write_text(json.dumps(tool_definitions(), indent=2), encoding="utf-8")
    jobs = []
    for task in TASKS:
        for arm in ARMS:
            if arm == "block" and task["kind"] == "get":
                continue
            for repeat in range(1, args.repeats + 1):
                name = f"{task['id']}-{arm}-{repeat}"
                jobs.append({"taskId": task["id"], "kind": task["kind"], "arm": arm, "repeat": repeat,
                             "words": task["words"], "promptPath": str(run_dir / "prompts" / f"{arm}.md"),
                             "tools": arm != "block", "screenPath": str(SCREEN),
                             "outputPath": str(run_dir / "answers" / f"{name}.json")})
    random.Random(args.seed).shuffle(jobs)
    run = {"runName": run_dir.name, "model": args.model, "effort": args.effort,
           "toolsPath": str(run_dir / "tools.json"), "jobs": jobs}
    (run_dir / "run.json").write_text(json.dumps(run, indent=2), encoding="utf-8")
    print(f"{len(jobs)} jobs in {run_dir.relative_to(ROOT)}")


def oko_is_running() -> bool:
    state = subprocess.run(["/usr/bin/pgrep", "-x", "Oko"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if state.returncode not in (0, 1):
        sys.exit("Couldn't check for a running Oko. Nothing was sent.")
    return state.returncode == 0


def run(args: argparse.Namespace) -> int:
    run_dir = Path(args.run_dir).resolve()
    manifest = run_dir / "run.json"
    if not manifest.is_file():
        sys.exit(f"No run.json in {run_dir}. Run prepare first.")
    derived = Path(os.environ.get("COMPANION_TEST_DERIVED_DATA", "/tmp/oko-host-tools-eval-derived-data"))
    if not args.skip_build:
        subprocess.run(["xcodegen", "generate", "--spec", "project.yml"], cwd=ROOT, check=True)
        build = ["xcodebuild", "build-for-testing", "-project", "Oko.xcodeproj", "-scheme", "Oko",
                 "-configuration", "Debug", "-destination", "platform=macOS", "-derivedDataPath", str(derived),
                 "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO"]
        print("Building the test bundle…")
        if subprocess.call(build, cwd=ROOT) != 0:
            return 1
    if args.build_only:
        return 0
    if oko_is_running():
        sys.exit("Quit Oko before this run: its ChatGPT session must keep sole use of its sign-in. "
                 "The run starts a test copy of Oko of its own; leave that one open until the run ends.")
    plans = sorted((derived / "Build" / "Products").glob("Oko*.xctestrun"))
    if not plans:
        sys.exit("xcodebuild didn't produce an .xctestrun file.")
    with open(plans[0], "rb") as f:
        plan = plistlib.load(f)
    for config in plan.get("TestConfigurations", []):
        for target in config.get("TestTargets", []):
            for key in ("EnvironmentVariables", "TestingEnvironmentVariables"):
                target.setdefault(key, {})["OKO_HOST_TOOL_EVAL"] = "1"
                target[key]["OKO_HOST_TOOL_EVAL_CONFIG"] = str(manifest)
    with tempfile.NamedTemporaryFile(dir=plans[0].parent, prefix=".oko-host-tools-", suffix=".xctestrun", delete=False) as tmp:
        plistlib.dump(plan, tmp)
        temp_plan = Path(tmp.name)
    try:
        test = ["xcodebuild", "test-without-building", "-xctestrun", str(temp_plan),
                "-destination", "platform=macOS,arch=arm64", "-parallel-testing-enabled", "NO",
                "-only-testing:OkoTests/HostToolLatencyEvalTests/testRunHostToolLatencyEval"]
        print("Running the jobs through Oko's harness…")
        code = subprocess.call(test, cwd=ROOT)
    finally:
        temp_plan.unlink(missing_ok=True)
    report(argparse.Namespace(run_dir=str(run_dir)))
    return code


def median(values: list[int]) -> str:
    values = [v for v in values if v is not None]
    if not values:
        return "–"
    q = statistics.quantiles(values, n=4) if len(values) > 1 else [values[0]] * 3
    return f"{statistics.median(values) / 1000:.2f} s ({q[0] / 1000:.2f}–{q[2] / 1000:.2f}, n={len(values)})"


def report(args: argparse.Namespace) -> int:
    run_dir = Path(args.run_dir).resolve()
    answers = [json.loads(p.read_text(encoding="utf-8")) for p in sorted((run_dir / "answers").glob("*.json"))]
    meta = json.loads((run_dir / "run.json").read_text(encoding="utf-8"))
    lines = [f"# Host tools latency, {meta['runName']}", "",
             f"Model `{meta['model']}`, effort `{meta['effort']}`. Times from the start of the turn; median (quartiles, n).",
             "First spoken = first answer text Oko speaks today (not commentary). First text = any text, commentary included.", ""]
    failed = [a for a in answers if a.get("error")]
    for kinds, title in ((("save", "open"), "Save and open"), (("get",), "Read the clipboard")):
        lines += [f"## {title}", "", "| Arm | First spoken | First text (any phase) | Action reached Oko | Turn finished | Requests |",
                  "|---|---|---|---|---|---|"]
        for arm in ARMS:
            rows = [a for a in answers if a["arm"] == arm and a["kind"] in kinds and not a.get("error")]
            if not rows:
                continue
            requests = statistics.median([len(a["requests"]) for a in rows])
            lines.append(f"| {arm} | {median([a.get('firstSpokenMS') for a in rows])} | "
                         f"{median([a.get('firstTextMS') for a in rows])} | {median([a.get('actionMS') for a in rows])} | "
                         f"{median([a['totalMS'] for a in rows])} | {requests:g} |")
        lines.append("")
    tool_rows = [a for a in answers if a["arm"] != "block" and not a.get("error")]
    follow = [r for a in tool_rows for r in a["requests"][1:] if r.get("firstTextMS") is not None]
    lines += ["## The request after the tool call", "",
              f"- Time to first text, from its own start: {median([r['firstTextMS'] - r['startMS'] for r in follow])}",
              f"- Duration: {median([r['finishedMS'] - r['startMS'] for r in follow])}", ""]
    lines += ["## Text before the call", ""]
    for arm in ("tool", "tool-first"):
        rows = [a for a in tool_rows if a["arm"] == arm and a["kind"] != "get"]
        before = [a for a in rows if a.get("textBeforeCall")]
        phases = sorted({p for a in before for p in a.get("phasesBeforeCall", [])})
        lines.append(f"- {arm}: {len(before)} of {len(rows)} wrote text before the call; phases {phases or '–'}")
    lines += ["", "## Every answer", "", "| Job | Before the call | Spoken | Calls |", "|---|---|---|---|"]
    for a in sorted(answers, key=lambda a: (a["taskId"], a["arm"], a["repeat"])):
        calls = "; ".join(f"{c['name']} {c['arguments']}" for c in a.get("calls", []))
        statements = "; ".join(s["raw"] for s in a.get("statements", []))
        cell = lambda s: (s or "").replace("|", "\\|").replace("\n", " ⏎ ")[:160]
        lines.append(f"| {a['taskId']} {a['arm']} {a['repeat']} | {cell(a.get('textBeforeCall'))} | "
                     f"{cell(a.get('spokenText'))} | {cell(calls or statements)} |")
    if failed:
        lines += ["", "## Failed jobs", ""] + [f"- {a['taskId']} {a['arm']} {a['repeat']}: {a['error']}" for a in failed]
    (run_dir / "report.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"Wrote {(run_dir / 'report.md').relative_to(ROOT)}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Host tools latency eval")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("prepare")
    p.add_argument("--name", required=True)
    p.add_argument("--repeats", type=int, default=3)
    p.add_argument("--model", default="gpt-6.2-sol")
    p.add_argument("--effort", default="medium")
    p.add_argument("--seed", type=int, default=11)
    p.add_argument("--force", action="store_true")
    r = sub.add_parser("run")
    r.add_argument("run_dir")
    r.add_argument("--skip-build", action="store_true")
    r.add_argument("--build-only", action="store_true")
    s = sub.add_parser("report")
    s.add_argument("run_dir")
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args)
        return 0
    if args.command == "run":
        return run(args)
    return report(args)


if __name__ == "__main__":
    sys.exit(main())
