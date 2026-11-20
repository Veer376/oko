#!/usr/bin/env python3
"""Run the Oko harness benchmark tasks, grade the answers and write REPORT.md.

  --fixture           Offline: a stand-in model and a fake Codex. Checks the plumbing; numbers mean nothing.
  --live              Real runs on your ChatGPT plan. Quit Oko first; it shares Oko's sign-ins.
  --report-from FILE  Regrade an existing results.json and rewrite its REPORT.md and dashboard.html. No build, no network.

The plan and the task list are in docs/oko-harness/benchmark/README.md.
"""
import argparse
import copy
import datetime
import json
import math
import plistlib
import re
import shutil
import statistics
import subprocess
import tempfile
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BENCHMARK = ROOT / "docs/oko-harness/benchmark"
TASKS = BENCHMARK / "tasks"
DASHBOARD = ROOT / "scripts/benchmark-harness-dashboard.html"
DATA_SLOT = "/*__BENCHMARK_DATA__*/null"
KINDS = {"question": "One question, no tools", "tool": "One question with tools", "conversation": "Conversations"}
SETUP_ORDER = ["codex", "harness-http", "harness-socket"]
NUMBER_WORDS = {"zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                "nine": 9, "ten": 10, "eleven": 11, "twelve": 12}


# ---------------------------------------------------------------- grading

def load_tasks(folder=TASKS):
    return {path.stem: json.loads(path.read_text()) for path in sorted(folder.glob("*.json"))
            if re.fullmatch(r"[A-Z][0-9]+", path.stem)}


def numbers_in(text):
    plain = re.sub(r"(?<=\d),(?=\d)", "", text)
    found = {float(value) for value in re.findall(r"(?<![\w.])\d+(?:\.\d+)?", plain)}
    found |= {float(NUMBER_WORDS[word]) for word in re.findall(r"[a-z]+", text.lower()) if word in NUMBER_WORDS}
    return found


def tools_used(row):
    turn = (row.get("summary") or {}).get("turn") or {}
    tools = turn.get("tools") or {}
    items = row.get("items") or {}
    return {"command": max(tools.get("command", 0), items.get("commandExecution", 0)),
            "web_search": max(tools.get("webSearch", 0), items.get("webSearch", 0))}


def grade(row, check):
    """Every condition in the task's check must hold, and the turn must have completed.

    Oko acts on its `oko` blocks, such as an insert_here draft, instead of showing them, so the
    blocks the app received count as part of the answer. A block that repeats the shown text counts once."""
    shown = row.get("answer") or ""
    flat = " ".join(shown.split())
    blocks = [block for block in row.get("blocks") or [] if " ".join(block.split()) not in flat]
    answer = "\n\n".join([shown, *blocks]).strip()
    text = answer.lower()
    failures = []
    if row.get("outcome") != "completed":
        failures.append(f"turn {row.get('outcome')}")
    if "all" in check:
        missing = [value for value in check["all"] if value.lower() not in text]
        if missing:
            failures.append("missing " + ", ".join(missing))
    if "any" in check and not any(value.lower() in text for value in check["any"]):
        failures.append("none of " + ", ".join(check["any"]))
    if "number" in check and float(check["number"]) not in numbers_in(answer):
        failures.append(f"no {check['number']}")
    if "regex" in check and not re.search(check["regex"], answer, re.IGNORECASE):
        failures.append(f"no match for {check['regex']}")
    if "words" in check:
        count = len(re.findall(r"[\w'’-]+", answer))
        low, high = check["words"]
        if not low <= count <= high:
            failures.append(f"{count} words, not {low}-{high}")
    if "tools" in check:
        used = tools_used(row)
        wanted = check["tools"]
        if wanted == "none" and any(used.values()):
            failures.append("used a tool")
        elif wanted in used and used[wanted] == 0:
            failures.append(f"no {wanted}")
    return {"passed": not failures, "failures": failures}


def grade_results(results, tasks):
    for row in results["turns"]:
        task = tasks.get(row["task"])
        turn = task["turns"][row["turn"] - 1] if task and 0 < row["turn"] <= len(task["turns"]) else None
        row["check"] = grade(row, turn.get("check", {})) if turn else {"passed": False, "failures": ["unknown task"]}
    return results


# ---------------------------------------------------------------- numbers

def median(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def p90(values):
    values = sorted(v for v in values if v is not None)
    return values[math.ceil(0.9 * len(values)) - 1] if values else None


def ms(value):
    return "—" if value is None else f"{value / 1000:.2f} s"


def count(value):
    return "—" if value is None else f"{value:,.0f}"


def share(part, whole):
    return "—" if not whole else f"{part / whole:.0%}"


def change(new, old):
    return "—" if new is None or not old else f"{(new - old) / old:+.0%}"


def plural(number, word):
    return f"{number} {word}{'' if number == 1 else 's'}"


def timing(row, key):
    """Only completed turns are timed: a failed turn ends when it gives up, not when it finishes."""
    return row["timing"].get(key) if row.get("outcome") == "completed" else None


def tokens(row):
    return ((row.get("summary") or {}).get("turn") or {}).get("tokens") or {}


def model_calls(row):
    """The harness records each call; Codex reports one usage update per model request."""
    if row.get("calls"):
        return len(row["calls"])
    return ((row.get("summary") or {}).get("turn") or {}).get("usageUpdates")


def measured(results):
    return [row for row in results["turns"] if row["round"] > 0]


def setups_in(rows):
    seen = {row["setup"] for row in rows}
    return [setup for setup in SETUP_ORDER if setup in seen] + sorted(seen - set(SETUP_ORDER))


def historical_comparison(baseline, current):
    """Add a dated harness column without relabeling or replacing the saved baseline."""
    old, new = baseline["conditions"], current["conditions"]
    if old.get("mode") != "live" or new.get("mode") != "live":
        raise ValueError("Historical comparisons require live results.")
    for key in ("model", "effort", "tasks", "rounds", "conversationRounds", "holdMS", "gapMS", "hardware", "os"):
        if old.get(key) != new.get(key):
            raise ValueError(f"Comparison conditions differ: {key}")
    if set(new["setups"]) != {"harness-socket"} or "codex" not in old["setups"]:
        raise ValueError("Compare one new harness-socket run against an archived Codex baseline.")
    updated = "harness-updated"
    old_date, new_date = baseline["startedAt"][:10], current["startedAt"][:10]
    combined = copy.deepcopy(current)
    combined["conditions"]["setups"] = old["setups"] + [updated]
    combined["turns"] = copy.deepcopy(baseline["turns"])
    for turn in current["turns"]:
        row = copy.deepcopy(turn)
        row["sourceSetup"] = row["setup"]; row["setup"] = updated
        combined["turns"].append(row)
    combined["comparison"] = {
        "updatedSetup": updated,
        "labels": {"codex": f"Codex · {old_date}", "harness-http": f"Harness HTTP · {old_date}",
                   "harness-socket": f"Harness socket · {old_date}", updated: f"Harness updated · {new_date}"},
        "notice": f"Historical comparison: Codex, HTTP and socket baseline from {old_date}; only the updated harness was run on {new_date}. "
                  "Different days, prompts and service conditions can affect the result; this does not isolate the cause of a change.",
        "baseline": {key: baseline.get(key) for key in ("startedAt", "finishedAt", "runner")},
        "current": {key: current.get(key) for key in ("startedAt", "finishedAt", "runner")},
    }
    return combined


# ---------------------------------------------------------------- report

def report(results):
    rows = measured(results)
    conditions = results["conditions"]
    runner = results.get("runner", {})
    setups = setups_in(rows)
    lines = [f"# Harness benchmark, {results['startedAt'][:10]} ({conditions['mode']})", ""]
    if results.get("comparison"):
        lines += ["**" + results["comparison"]["notice"] + "**", ""]
    if conditions["mode"] != "live":
        lines += ["**Fixture run.** A stand-in model and a fake Codex answered. It checks the plumbing; the numbers mean nothing.", ""]
    if results.get("stopReason"):
        lines += [f"**Stopped early:** {results['stopReason']}. Every turn up to the stop is kept below.", ""]
    elif not results.get("finishedAt"):
        lines += ["**Did not finish.** The test process ended partway, so this is not a full run. Every turn up to then is kept below.", ""]

    lines += ["## Conditions", "",
              f"- Model {conditions['model']}, effort {conditions['effort']}.",
              f"- Key held {conditions['holdMS']} ms per turn, {conditions['gapMS']} ms between turns.",
              f"- {plural(conditions['rounds'], 'round')}; conversations in the first {plural(conditions['conversationRounds'], 'round')}. "
              "Round 0 warmed each setup and is left out.",
              f"- Setups: {', '.join(conditions['setups'])}. Tasks: {', '.join(conditions['tasks'])}.",
              f"- {conditions['hardware']}, {conditions['os']}. Codex {runner.get('codexVersion', 'unknown')}. "
              f"Commit {runner.get('commit', 'unknown')}{' with local changes' if runner.get('dirty') else ''}.",
              f"- Started {results['startedAt']}, finished {results.get('finishedAt') or 'not recorded'}.", ""]

    if results.get("comparison"):
        labels = results["comparison"]["labels"]
        lines += ["## Dated comparison columns", "", "| Measure | " + " | ".join(labels.get(s, s) for s in setups) + " |",
                  "|---|" + "---:|" * len(setups)]
        for kind, label in KINDS.items():
            groups = [[r for r in rows if r["kind"] == kind and r["setup"] == s] for s in setups]
            measures = [("Passed", lambda g: f"{sum(r.get('check', {}).get('passed', False) for r in g)}/{len(g)}"),
                        ("First word, median", lambda g: ms(median([timing(r, "firstWordMS") for r in g]))),
                        ("Finished, median", lambda g: ms(median([timing(r, "finishedMS") for r in g]))),
                        ("Input tokens, median", lambda g: count(median([tokens(r).get("input") for r in g])))]
            for name, show in measures:
                lines.append(f"| {label}: {name} | " + " | ".join(show(g) for g in groups) + " |")
        lines += [""]

    lines += ["## Speed and cost by kind of task", "",
              "Times run from the key release and cover completed turns only. Tokens are per turn, as OpenAI reported them.", "",
              "| Kind | Setup | Turns | Passed | First word, median (p90) | Finished, median | Model calls | Input tokens | Cached | Written | Output | Reasoning |",
              "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for kind, label in KINDS.items():
        for setup in setups:
            group = [row for row in rows if row["kind"] == kind and row["setup"] == setup]
            if not group:
                continue
            passed = sum(row.get("check", {}).get("passed", False) for row in group)
            first = [timing(row, "firstWordMS") for row in group]
            done = [timing(row, "finishedMS") for row in group]
            calls = [model_calls(row) for row in group]
            inputs = sum(tokens(row).get("input", 0) for row in group)
            cached = sum(tokens(row).get("cachedInput", 0) for row in group)
            lines.append(f"| {label} | {setup} | {len(group)} | {passed} | {ms(median(first))} ({ms(p90(first))}) | {ms(median(done))} | "
                         f"{count(median(calls))} | {count(median([tokens(r).get('input') for r in group]))} | {share(cached, inputs)} | "
                         f"{count(median([tokens(r).get('cacheWriteInput') for r in group]))} | {count(median([tokens(r).get('output') for r in group]))} | {count(median([tokens(r).get('reasoningOutput') for r in group]))} |")

    if "codex" in setups and len(setups) > 1:
        lines += ["", "## Compared with Codex", "", "Change in the median against Codex for the same kind of task. Negative is faster or cheaper.", "",
                  "| Kind | Setup | First word | Finished | Input tokens per turn |", "|---|---|---:|---:|---:|"]
        for kind, label in KINDS.items():
            base = [row for row in rows if row["kind"] == kind and row["setup"] == "codex"]
            if not base:
                continue
            for setup in setups[1:]:
                group = [row for row in rows if row["kind"] == kind and row["setup"] == setup]
                if not group:
                    continue
                def mid(values_of):
                    return median([values_of(r) for r in group]), median([values_of(r) for r in base])
                first, first_base = mid(lambda r: timing(r, "firstWordMS"))
                done, done_base = mid(lambda r: timing(r, "finishedMS"))
                spent, spent_base = mid(lambda r: tokens(r).get("input"))
                lines.append(f"| {label} | {setup} | {change(first, first_base)} | {change(done, done_base)} | {change(spent, spent_base)} |")

    lines += ["", "## Totals by setup", "",
              "| Setup | Turns | Passed | Input tokens | Cached | Written | Output | Reasoning | Uploaded | Images sent |",
              "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for setup in setups:
        group = [row for row in rows if row["setup"] == setup]
        total = defaultdict(int)
        for row in group:
            for key, value in tokens(row).items():
                if isinstance(value, (int, float)):
                    total[key] += value
        writes = [tokens(row).get("cacheWriteInput") for row in group]
        written = sum(writes) if writes and all(v is not None for v in writes) else None
        calls = [call["call"] for row in group for call in row.get("calls") or []]
        upload = f"{sum(c.get('requestBytes', 0) for c in calls) / 1e6:.1f} MB" if calls else "not seen"
        images = count(sum(c.get("images", 0) for c in calls)) if calls else "not seen"
        lines.append(f"| {setup} | {len(group)} | {sum(r.get('check', {}).get('passed', False) for r in group)} | {count(total['input'])} | "
                     f"{share(total['cachedInput'], total['input'])} | {count(written)} | {count(total['output'])} | {count(total['reasoningOutput'])} | {upload} | {images} |")
    lines += ["", "Codex sends its requests itself, so its upload size and images are not visible to Oko."]

    harness = [setup for setup in setups if setup.startswith("harness")]
    if harness:
        lines += ["", "## Harness model calls", "",
                  "Each model request, timed from the moment Oko handed it over.", "",
                  "| Setup | Calls | Over the socket | Reused socket | Fell back to HTTP | Connected | OpenAI started | First text | Finished | Request size |",
                  "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
        for setup in harness:
            calls = [call["call"] for row in rows if row["setup"] == setup for call in row.get("calls") or []]
            if not calls:
                continue
            connections = [c.get("connection") or {} for c in calls]
            socket = sum(c.get("transport") == "socket" for c in connections)
            reused = sum(c.get("reused") is True for c in connections)
            fallbacks = defaultdict(int)
            for c in connections:
                if c.get("fallback"):
                    fallbacks[c["fallback"]] += 1
            fell = ", ".join(f"{name} {n}" for name, n in sorted(fallbacks.items())) or "0"
            lines.append(f"| {setup} | {len(calls)} | {socket} | {reused} | {fell} | {ms(median([c.get('connectedMS') for c in calls]))} | "
                         f"{ms(median([c.get('createdMS') for c in calls]))} | {ms(median([c.get('firstTextMS') for c in calls]))} | "
                         f"{ms(median([c.get('finishedMS') for c in calls]))} | {count((median([c.get('requestBytes') for c in calls]) or 0) / 1024)} KB |")

    lines += ["", "## By task", "", "| Task | Setup | Passed | First word, median | Finished, median | Input tokens, median |", "|---|---|---:|---:|---:|---:|"]
    for task in conditions["tasks"]:
        for setup in setups:
            group = [row for row in rows if row["task"] == task and row["setup"] == setup]
            if group:
                passed = sum(row.get("check", {}).get("passed", False) for row in group)
                lines.append(f"| {task} | {setup} | {passed}/{len(group)} | {ms(median([timing(r, 'firstWordMS') for r in group]))} | "
                             f"{ms(median([timing(r, 'finishedMS') for r in group]))} | {count(median([tokens(r).get('input') for r in group]))} |")

    failed = [row for row in rows if not row.get("check", {}).get("passed", False)]
    lines += ["", "## Turns that did not pass", ""]
    if failed:
        lines += ["| Setup | Task | Turn | Round | Why |", "|---|---|---:|---:|---|"]
        for row in failed:
            why = "; ".join(row.get("check", {}).get("failures", [])) + (f" ({row['error']})" if row.get("error") else "")
            lines.append(f"| {row['setup']} | {row['task']} | {row['turn']} | {row['round']} | {why.replace('|', '/')} |")
    else:
        lines.append("None.")
    lines += ["", "## Not measured", "",
              "- The microphone, transcription and speech. They are the same for every setup.",
              "- OpenAI's own server timing on the socket. It arrives after the answer completes, and the socket does not keep it yet.",
              "- Plan usage. ChatGPT plans have no per-token price, so cost is counted in tokens.",
              "- Other Macs and networks. Every number here comes from one Mac on one network.", ""]
    return "\n".join(lines)


# ---------------------------------------------------------------- dashboard

def dashboard(results, tasks):
    """The run as a page to open in a browser: the template in DASHBOARD with the graded turns filled in."""
    turns = []
    for row in results["turns"]:
        ends = [event for event in row.get("timeline") or [] if event.get("event") == "harnessModelCall"]
        calls = []
        for index, entry in enumerate(row.get("calls") or []):
            call = entry["call"]
            connection = call.get("connection") or {}
            end = ends[index] if index < len(ends) else {}
            # A call times itself from its own start. Its timeline event places its end after the key release.
            known = end.get("ms") is not None and end.get("durationMS") is not None and end.get("durationMS") == entry.get("durationMS")
            calls.append({"outcome": entry.get("outcome"), "startMS": end["ms"] - end["durationMS"] if known else None,
                          "transport": connection.get("transport"), "reused": connection.get("reused"), "fallback": connection.get("fallback"),
                          "tokens": call.get("tokens") or {},
                          **{key: call.get(key) for key in ("connectedMS", "createdMS", "firstTextMS", "finishedMS", "requestBytes",
                                                            "images", "inputItems", "functionCalls", "webSearches")}})
        check = row.get("check") or {}
        turns.append({"setup": row["setup"], "task": row["task"], "kind": row["kind"], "round": row["round"], "turn": row["turn"],
                      "say": row.get("say"), "screen": row.get("screen"), "outcome": row.get("outcome"), "error": row.get("error"),
                      "passed": check.get("passed", False), "failures": check.get("failures", []),
                      "answer": row.get("answer") or "", "blocks": row.get("blocks") or [], "timing": row.get("timing") or {},
                      "tokens": tokens(row), "modelCalls": model_calls(row), "tools": tools_used(row),
                      "retries": ((row.get("summary") or {}).get("turn") or {}).get("retries") or 0, "calls": calls})
    data = {key: results.get(key) for key in ("startedAt", "finishedAt", "stopReason", "conditions", "runner", "comparison")}
    data["tasks"] = {task_id: {"title": task.get("title"), "kind": task.get("kind"), "says": [turn.get("say") for turn in task.get("turns", [])]}
                     for task_id, task in tasks.items()}
    data["turns"] = turns
    # In a script element "<" could end the script early. JSON reads the escaped form back unchanged.
    blob = json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c")
    template = DASHBOARD.read_text(encoding="utf-8")
    if template.count(DATA_SLOT) != 1:
        raise SystemExit(f"{DASHBOARD.name} must contain {DATA_SLOT} exactly once.")
    return template.replace(DATA_SLOT, blob)


# ---------------------------------------------------------------- running

def require_oko_stopped():
    result = subprocess.run(["/usr/bin/pgrep", "-x", "Oko"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode == 0:
        raise SystemExit("Quit Oko before a live run: the benchmark uses Oko's sign-ins, and Oko holds them while it runs.")


def codex_version():
    candidates = [shutil.which("codex")] + [str(Path.home() / p) for p in (".npm-global/bin/codex", ".local/bin/codex")] + ["/opt/homebrew/bin/codex"]
    for candidate in filter(None, candidates):
        if Path(candidate).exists():
            try:
                return subprocess.run([candidate, "--version"], capture_output=True, text=True, timeout=20).stdout.strip() or "unknown"
            except (OSError, subprocess.SubprocessError):
                return "unknown"
    return "not installed"


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True).stdout.strip()


def run(args):
    mode = "live" if args.live else "fixture"
    stamp = datetime.datetime.now().strftime("%Y-%m-%d-%H%M")
    output = args.output or (BENCHMARK / "results" / f"{stamp}-{mode}" if args.live else Path(tempfile.mkdtemp(prefix="oko-task-benchmark-")))
    output.mkdir(parents=True, exist_ok=False if args.output else True)
    if args.live:
        require_oko_stopped()
    build = args.derived_data or output / "Build"
    options = ["-project", "Oko.xcodeproj", "-scheme", "Oko", "-configuration", "Debug", "-destination", "platform=macOS,arch=arm64",
               "-derivedDataPath", str(build), "-parallel-testing-enabled", "NO"]
    print(f"{mode} run; output {output}", flush=True)
    with (output / "build.log").open("w") as log:
        subprocess.run(["xcodegen", "generate", "--spec", "project.yml"], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
        subprocess.run(["xcodebuild", "build-for-testing", *options, "CODE_SIGNING_ALLOWED=NO"], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
    plans = list((build / "Build/Products").glob("Oko*.xctestrun"))
    if len(plans) != 1:
        raise SystemExit("Expected one Oko test plan. See build.log.")
    plan = plistlib.loads(plans[0].read_bytes())
    environment = {"OKO_TASK_BENCHMARK": mode, "OKO_TASK_BENCHMARK_OUTPUT": str(output), "OKO_TASK_BENCHMARK_TASKS": str(TASKS),
                   "OKO_TASK_BENCHMARK_SETUPS": args.setups, "OKO_TASK_BENCHMARK_ROUNDS": str(args.rounds),
                   "OKO_TASK_BENCHMARK_CONVERSATION_ROUNDS": str(args.conversation_rounds), "OKO_TASK_BENCHMARK_HOLD_MS": str(args.hold_ms),
                   "OKO_TASK_BENCHMARK_GAP_MS": str(args.gap_ms), "OKO_TASK_BENCHMARK_MODEL": args.model, "OKO_TASK_BENCHMARK_EFFORT": args.effort}
    if args.tasks:
        environment["OKO_TASK_BENCHMARK_ONLY"] = args.tasks
    for configuration in plan["TestConfigurations"]:
        for target in configuration["TestTargets"]:
            for key in ("EnvironmentVariables", "TestingEnvironmentVariables"):
                target.setdefault(key, {}).update(environment)
    selected = plans[0].with_name(".task-benchmark.xctestrun")
    selected.write_bytes(plistlib.dumps(plan))
    allowance = "14400" if args.live else "600"
    try:
        with (output / "test.log").open("w") as log:
            result = subprocess.run(["xcodebuild", "test-without-building", "-xctestrun", str(selected), "-destination", "platform=macOS,arch=arm64",
                                     "-parallel-testing-enabled", "NO", "-test-timeouts-enabled", "YES",
                                     "-default-test-execution-time-allowance", allowance, "-maximum-test-execution-time-allowance", allowance,
                                     "-only-testing:OkoTests/HarnessTaskBenchmarkTests/testTaskBenchmark"],
                                    cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
    finally:
        selected.unlink(missing_ok=True)
    results_file = output / "results.json"
    if not results_file.exists():
        raise SystemExit(f"No results were written. See {output / 'test.log'}.")
    results = json.loads(results_file.read_text())
    results["runner"] = {"codexVersion": codex_version(), "commit": git("rev-parse", "--short", "HEAD"),
                         "dirty": bool(git("status", "--porcelain")), "xcodebuildExit": result.returncode}
    finish(results, results_file)
    if args.compare_with:
        write_comparison(args.compare_with, results_file)
    if not args.derived_data:
        shutil.rmtree(build, ignore_errors=True)
    return result.returncode


def finish(results, results_file):
    tasks = load_tasks()
    grade_results(results, tasks)
    results_file.write_text(json.dumps(results, indent=2, sort_keys=True) + "\n")
    (results_file.parent / "REPORT.md").write_text(report(results))
    (results_file.parent / "dashboard.html").write_text(dashboard(results, tasks), encoding="utf-8")
    print(f"report: {results_file.parent / 'REPORT.md'}", flush=True)
    print(f"dashboard: {results_file.parent / 'dashboard.html'}", flush=True)


def write_comparison(baseline_file, current_file):
    combined = historical_comparison(json.loads(baseline_file.read_text()), json.loads(current_file.read_text()))
    folder = current_file.parent / "comparison"
    folder.mkdir(exist_ok=True)
    # The source files stay unchanged; all derived artifacts live under this run.
    combined["comparison"]["sourceFiles"] = {"baseline": str(baseline_file), "current": str(current_file)}
    finish(combined, folder / "results.json")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("--live", action="store_true")
    modes.add_argument("--fixture", action="store_true")
    modes.add_argument("--report-from", type=Path, metavar="RESULTS_JSON")
    parser.add_argument("--setups", default=",".join(SETUP_ORDER))
    parser.add_argument("--tasks", help="Comma-separated task IDs, for a short run.")
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--conversation-rounds", type=int, default=3)
    parser.add_argument("--hold-ms", type=int, default=2100)
    parser.add_argument("--gap-ms", type=int, default=1500)
    parser.add_argument("--model", default="gpt-6-luna")
    parser.add_argument("--effort", default="low")
    parser.add_argument("--output", type=Path, help="A new folder for results. Live runs default to docs/oko-harness/benchmark/results.")
    parser.add_argument("--derived-data", type=Path, help="Reuse a build folder instead of building from scratch.")
    parser.add_argument("--compare-with", type=Path, help="Add an archived live baseline as separate, dated comparison columns. Does not run Codex.")
    args = parser.parse_args()
    if args.report_from:
        finish(json.loads(args.report_from.read_text()), args.report_from)
        if args.compare_with:
            write_comparison(args.compare_with, args.report_from)
        return 0
    return run(args)


if __name__ == "__main__":
    raise SystemExit(main())
