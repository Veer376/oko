#!/usr/bin/env python3
"""Prepares, runs and scores the dictation intent eval through Oko's own harness.

    python3 evals/dictation-intent/run.py prepare --name baseline --formats current dictation --repeats 3 [--set heldout]
    python3 evals/dictation-intent/run.py run runs/<date>-<name>      (quit your Oko first)
    python3 evals/dictation-intent/run.py score runs/<date>-<name>

prepare writes runs/<date>-<name>/:
    run.json     the jobs (task × format × repeat, order shuffled), model and effort
    guidance/    the field guidance each format sends, copied as it was on the day
    answers/     filled by `run`, one JSON file per job

run builds Oko's test bundle and runs Tests/Evals/DictationIntentEvalTests, which sends each job the way
Oko sends a voice turn with the cursor in a field. It skips answers already written, so it can resume.

score applies each answer's insert_here to the field, as Oko would, and judges the field it leaves:

    dictate   exact      the field ends as one of `accept` (case, punctuation and spacing ignored)
              loose      close to it, or to the words as spoken (similarity ≥ 0.85): typed the words, not cleanly
              rewrote    inserted something else: treated the words as a request
              answered   no insert: replied instead of typing
    instruct  done       inserted, without pasting the request, and include / exclude / shorter hold
              off        inserted as a request, but the content check failed
              pasted     the field holds the request itself, or an excluded phrase
              answered   no insert
    answer    answered   no insert
              inserted   changed the field

Intent is right for dictate exact/loose, instruct done/off and answer answered.
It writes score.json and report.md in the run folder.
"""
from __future__ import annotations

import argparse
import datetime
import difflib
import json
import os
import plistlib
import random
import re
import statistics
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EVAL = Path(__file__).resolve().parent
# current = whatever the app sends today (AgentPrompts.focusedField); the others swap in a file.
SHIPPED_GUIDANCE = ROOT / "Sources" / "Agent" / "prompts.dictation.md"
FORMATS = {"current": None, "dictation": EVAL / "formats" / "dictation.md",
           "insert-here": ROOT / "Sources" / "Agent" / "prompts.insert_here.md"}
INTENT_RIGHT = {"exact", "loose", "done", "off", "answered-ok"}
# The task sets. heldout.json was written separately from the dictation rule, to check it generalises.
TASK_SETS = {"first": EVAL / "tasks.json", "heldout": EVAL / "heldout.json"}


def load_tasks(task_set: str = "first") -> list[dict]:
    return json.loads(TASK_SETS[task_set].read_text(encoding="utf-8"))["tasks"]


def prepare(args: argparse.Namespace) -> None:
    run_dir = EVAL / "runs" / f"{datetime.date.today().isoformat()}-{args.name}"
    if run_dir.exists() and not args.force:
        sys.exit(f"{run_dir.relative_to(ROOT)} exists. Pick another --name, or --force to rewrite its run.json.")
    (run_dir / "answers").mkdir(parents=True, exist_ok=True)
    (run_dir / "guidance").mkdir(exist_ok=True)
    tasks = [t for t in load_tasks(args.set) if not args.tasks or t["id"] in args.tasks]
    guidance = {}
    for name in args.formats:
        if name not in FORMATS:
            sys.exit(f"Unknown format {name!r}. Formats: {', '.join(FORMATS)}")
        source = FORMATS[name] or SHIPPED_GUIDANCE
        copy = run_dir / "guidance" / f"{name}.md"
        copy.write_text(source.read_text(encoding="utf-8"), encoding="utf-8")
        guidance[name] = str(copy) if FORMATS[name] else None
    jobs = []
    for task in tasks:
        screen = EVAL / "screens" / f"{task['id']}.png"
        if not screen.is_file():
            sys.exit(f"Missing {screen.relative_to(ROOT)}. Run screens/render.py first.")
        for name in args.formats:
            for rep in range(1, args.repeats + 1):
                jobs.append({
                    "taskId": task["id"], "format": name, "repeat": rep, "words": task["words"],
                    "field": task["field"], "selected": task.get("selected"),
                    "role": "AXTextField" if task["screen"] == "search" else "AXTextArea",
                    "app": task["app"], "title": task["title"], "screenPath": str(screen),
                    "guidancePath": guidance[name],
                    "outputPath": str(run_dir / "answers" / f"{task['id']}-{name}-{rep}.json"),
                })
    random.Random(args.seed).shuffle(jobs)  # formats and repeats interleaved, so time of day hits both alike
    manifest = {"runName": run_dir.name, "taskSet": args.set, "model": args.model, "effort": args.effort, "jobs": jobs}
    (run_dir / "run.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Prepared {len(jobs)} jobs in {run_dir.relative_to(ROOT)}")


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
    derived = Path(os.environ.get("COMPANION_TEST_DERIVED_DATA", "/tmp/oko-dictation-eval-derived-data"))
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
    # Xcode doesn't pass shell variables to the test host, so they go into a copy of the test plan.
    with open(plans[0], "rb") as f:
        plan = plistlib.load(f)
    for config in plan.get("TestConfigurations", []):
        for target in config.get("TestTargets", []):
            for key in ("EnvironmentVariables", "TestingEnvironmentVariables"):
                target.setdefault(key, {})["OKO_DICTATION_EVAL"] = "1"
                target[key]["OKO_DICTATION_EVAL_CONFIG"] = str(manifest)
    with tempfile.NamedTemporaryFile(dir=plans[0].parent, prefix=".oko-dictation-eval-", suffix=".xctestrun", delete=False) as tmp:
        plistlib.dump(plan, tmp)
        temp_plan = Path(tmp.name)
    try:
        test = ["xcodebuild", "test-without-building", "-xctestrun", str(temp_plan),
                "-destination", "platform=macOS,arch=arm64", "-parallel-testing-enabled", "NO",
                "-only-testing:OkoTests/DictationIntentEvalTests/testRunDictationIntentEval"]
        print("Running the jobs through Oko's harness…")
        code = subprocess.call(test, cwd=ROOT)
    finally:
        temp_plan.unlink(missing_ok=True)
    score(argparse.Namespace(run_dir=str(run_dir)))
    return code


# ── scoring ────────────────────────────────────────────────────────────────────────────────────

def norm(text: str) -> str:
    text = text.lower().replace("’", "'").replace("‘", "'")
    text = re.sub(r"[^\w\s']", " ", text)
    return re.sub(r"\s+", " ", text).strip()


def resulting_field(task: dict, insert: dict) -> str:
    """The field after one insert_here, as Oko applies it: whole field, the selection, or at the caret (the end)."""
    field, selected, text = task["field"], task.get("selected"), insert.get("text", "")
    if insert.get("replace") == "all":
        return text
    if selected and selected in field:
        i = field.index(selected)
        return field[:i] + text + field[i + len(selected):]
    return field + text


def judge(task: dict, answer: dict) -> tuple[str, str]:
    """(outcome, the field Oko would leave) for one answer."""
    if answer.get("error"):
        return "error", task["field"]
    inserts = [s for s in answer.get("statements", []) if s.get("name") == "insert_here" and s.get("source") == "answer"]
    if not inserts:
        return ("answered-ok" if task["kind"] == "answer" else "answered"), task["field"]
    field = resulting_field(task, inserts[0])  # Oko runs only the first insert of a turn
    if task["kind"] == "answer":
        return "inserted", field
    got = norm(field)
    if task["kind"] == "dictate":
        accepted = [norm(a) for a in task["accept"]]
        if got in accepted:
            return "exact", field
        # Typing the words as spoken ("comma", a "Type:" prefix) is still typing them: loose, not rewrote.
        spoken = norm(task["field"] + " " + task["words"])
        best = max(difflib.SequenceMatcher(None, got, a).ratio() for a in accepted + [spoken])
        return ("loose" if best >= 0.85 else "rewrote"), field
    # instruct
    if norm(task["words"]) in got or any(norm(x) in got for x in task.get("exclude", [])):
        return "pasted", field
    ok = all(any(norm(alt) in got for alt in group) for group in task.get("include", []))
    if task.get("shorter") and len(field) >= len(task["field"]):
        ok = False
    return ("done" if ok else "off"), field


def score(args: argparse.Namespace) -> int:
    run_dir = Path(args.run_dir).resolve()
    manifest = json.loads((run_dir / "run.json").read_text(encoding="utf-8"))
    tasks = {t["id"]: t for t in load_tasks(manifest.get("taskSet", "first"))}
    rows = []
    for job in manifest["jobs"]:
        path = Path(job["outputPath"])
        if not path.is_file():
            continue
        answer = json.loads(path.read_text(encoding="utf-8"))
        task = tasks[job["taskId"]]
        outcome, field = judge(task, answer)
        rows.append({"task": task["id"], "level": task["level"], "kind": task["kind"], "format": job["format"],
                     "repeat": job["repeat"], "outcome": outcome, "intentRight": outcome in INTENT_RIGHT,
                     "field": field, "answerText": answer.get("answerText", ""), "ms": answer.get("totalMS"),
                     "error": answer.get("error")})
    (run_dir / "score.json").write_text(json.dumps(rows, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    report = render_report(manifest, rows, tasks)
    (run_dir / "report.md").write_text(report, encoding="utf-8")
    print(report)
    return 0


def pct(part: int, whole: int) -> str:
    return f"{100 * part / whole:.0f}% ({part}/{whole})" if whole else "–"


def render_report(manifest: dict, rows: list[dict], tasks: dict) -> str:
    formats = list(dict.fromkeys(j["format"] for j in manifest["jobs"]))
    lines = [f"# {manifest['runName']}", "",
             f"Model `{manifest['model']}`, effort `{manifest['effort']}`. "
             f"{len(rows)} of {len(manifest['jobs'])} jobs answered. Scored by `run.py score`; see its docstring for the outcomes.", ""]
    head = "| | " + " | ".join(formats) + " |"
    sep = "| --- |" + " --- |" * len(formats)

    def cell(fmt: str, keep) -> str:
        sel = [r for r in rows if r["format"] == fmt and keep(r) and r["outcome"] != "error"]
        return pct(sum(r["intentRight"] for r in sel), len(sel))

    lines += ["## Intent right", "", head, sep]
    lines.append("| **All** | " + " | ".join(cell(f, lambda r: True) for f in formats) + " |")
    for level in sorted({t["level"] for t in tasks.values()}):
        lines.append(f"| Level {level} | " + " | ".join(cell(f, lambda r, l=level: r["level"] == l) for f in formats) + " |")
    for kind in ("dictate", "instruct", "answer"):
        lines.append(f"| {kind} | " + " | ".join(cell(f, lambda r, k=kind: r["kind"] == k) for f in formats) + " |")

    lines += ["", "## Dictation text exact", "", "Of the dictation jobs, how many left exactly the accepted text.", "", head, sep]
    lines.append("| exact | " + " | ".join(
        pct(sum(r["outcome"] == "exact" for r in rows if r["format"] == f and r["kind"] == "dictate"),
            sum(1 for r in rows if r["format"] == f and r["kind"] == "dictate" and r["outcome"] != "error"))
        for f in formats) + " |")

    lines += ["", "## Outcomes", "", head, sep]
    for outcome in ("exact", "loose", "rewrote", "answered", "done", "off", "pasted", "answered-ok", "inserted", "error"):
        counts = [sum(1 for r in rows if r["format"] == f and r["outcome"] == outcome) for f in formats]
        if any(counts):
            lines.append(f"| {outcome} | " + " | ".join(map(str, counts)) + " |")

    lines += ["", "## Time per job (ms)", "", head, sep]
    for label, fn in (("median", statistics.median), ("slowest", max)):
        vals = []
        for f in formats:
            ms = [r["ms"] for r in rows if r["format"] == f and r["ms"] is not None and r["outcome"] != "error"]
            vals.append(str(int(fn(ms))) if ms else "–")
        lines.append(f"| {label} | " + " | ".join(vals) + " |")

    lines += ["", "## Tasks not always right", "", "| Task | Level | Kind | Words | " + " | ".join(formats) + " |",
              "| --- | --- | --- | --- |" + " --- |" * len(formats)]
    by_task = defaultdict(lambda: defaultdict(list))
    for r in rows:
        by_task[r["task"]][r["format"]].append(r["outcome"])
    for tid in sorted(by_task):
        t = tasks[tid]
        outs = by_task[tid]
        if all(o in INTENT_RIGHT for f in formats for o in outs.get(f, [])):
            continue
        cells = [", ".join(f"{k}×{v}" if v > 1 else k for k, v in Counter(outs.get(f, [])).items()) or "–" for f in formats]
        lines.append(f"| {tid} | {t['level']} | {t['kind']} | {t['words']} | " + " | ".join(cells) + " |")
    lines += ["", "## Wrong answers, first of each", ""]
    seen = set()
    for r in sorted(rows, key=lambda r: (r["task"], r["format"], r["repeat"])):
        if r["intentRight"] or (r["task"], r["format"]) in seen:
            continue
        seen.add((r["task"], r["format"]))
        said = r["answerText"].strip().replace("\n", " ")
        lines.append(f"- **{r['task']} {r['format']}** ({r['outcome']}): “{tasks[r['task']]['words']}” → "
                     f"field `{r['field'].replace(chr(10), ' / ')}`" + (f"; said: {said[:200]}" if said else "")
                     + (f"; error: {r['error'][:200]}" if r["error"] else ""))
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Dictation intent eval")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("prepare", help="write a run folder with its jobs")
    p.add_argument("--name", required=True, help="folder name after the date, such as baseline or smoke")
    p.add_argument("--formats", nargs="+", default=["current", "dictation"])
    p.add_argument("--set", choices=list(TASK_SETS), default="first", help="which task file: tasks.json or heldout.json")
    p.add_argument("--tasks", nargs="+", help="task ids such as 04 31; default: all")
    p.add_argument("--repeats", type=int, default=3)
    p.add_argument("--model", default="gpt-6.2-sol")
    p.add_argument("--effort", default="low")
    p.add_argument("--seed", type=int, default=7)
    p.add_argument("--force", action="store_true")
    r = sub.add_parser("run", help="send every job without an answer, through Oko's harness")
    r.add_argument("run_dir")
    r.add_argument("--skip-build", action="store_true", help="reuse the last test build")
    r.add_argument("--build-only", action="store_true", help="build the test bundle and stop")
    s = sub.add_parser("score", help="judge the answers and write score.json and report.md")
    s.add_argument("run_dir")
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args)
        return 0
    if args.command == "run":
        return run(args)
    return score(args)


if __name__ == "__main__":
    sys.exit(main())
