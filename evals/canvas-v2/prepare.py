#!/usr/bin/env python3
"""Writes a run of the canvas v2 tasks for the visual formats runner and viewer.

    python3 evals/canvas-v2/prepare.py --name canvas-v2-sol --model gpt-6.2-sol --effort low
    python3 evals/visual-formats/run.py run evals/visual-formats/runs/<date>-<name>     (quit your Oko first)

The run folder goes under evals/visual-formats/runs/, because that runner and its viewer read runs
from there. What is sent is what the app sends, with nothing swapped:

    developer prompt = Sources/Agent/prompts.md + the skills prompt + the bundled skill catalog
    host actions     = the app's own list (the run names none, so the runner uses the app's)
    user turn        = the task's `say`, then its `given` lines as "Context data"
    screen           = the task's `screen`, or the plain desktop when it names none

A task that `follows` another is sent as a conversation: the earlier task's turn first, then this
task's words as the follow-up. Its answer file holds both turns, split by a `followUp` event.

    02 follows 01   →   job 02: userMessage = task 01, followUps = [task 02's words]

`--format bare|say|page` sends the same tasks in another format instead (page-format/README.md):
the prompt and the canvas skill are rebuilt from the app's own by page-format/page.mjs, and the run
reads its skills from a copy inside the run folder.

    Resources/Skills/  ──copy──►  <run>/skills/   with canvas/SKILL.md rewritten for that format

`--prompt-from` and `--skills-from` send another copy of the app's prompt and skills, such as an
installed Oko's, under the name given by `--arm`. The skills are copied into the run folder, so the
run still reads what it was sent after that Oko is replaced.
"""
from __future__ import annotations

import argparse
import datetime
import json
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
RUNNER = ROOT / "evals" / "visual-formats"
sys.path.insert(0, str(RUNNER))
import run as runner  # noqa: E402  (the visual formats runner owns prompt assembly)

DEFAULT_SCREEN = "desktop"
PAGE = HERE / "page-format" / "page.mjs"


def page_version(fmt: str, kind: str, source: Path) -> str:
    """The app's prompt or canvas skill rewritten for another format; stops when the app's wording has moved."""
    built = subprocess.run(["node", str(PAGE), kind, str(source), "--format", fmt], capture_output=True, text=True)
    if built.returncode != 0:
        sys.exit(f"Couldn't build the {fmt}-format {kind}:\n{built.stderr}")
    return built.stdout


def message(task: dict) -> str:
    text = task["say"]
    if task.get("given"):
        text += "\n\nContext data:\n" + "\n".join(f"- {line}" for line in task["given"])
    return text


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--name", required=True, help="folder name after the date")
    parser.add_argument("--model", default="gpt-6.2-sol")
    parser.add_argument("--effort", default="low")
    parser.add_argument("--repeats", type=int, default=1)
    parser.add_argument("--tasks", nargs="+", help="task ids such as 01 21; default: all")
    parser.add_argument("--format", choices=["app", "bare", "say", "page"], default="app",
                        help="app: what the app sends. bare, say, page: the same prompt and skill rewritten for that format")
    parser.add_argument("--arm", help="name of the run's one arm; default: the format's name")
    parser.add_argument("--prompt-from", type=Path, help="a prompts.md to send in place of the repository's")
    parser.add_argument("--skills-from", type=Path, help="a Skills folder to send in place of the repository's")
    args = parser.parse_args()
    arm = args.arm or args.format
    source_prompt = args.prompt_from or runner.MAIN_PROMPT
    source_skills = args.skills_from or runner.BUNDLED_SKILLS_ROOT

    tasks = {t["id"]: t for t in (json.loads(p.read_text(encoding="utf-8")) for p in sorted((HERE / "tasks").glob("*.json")))}
    wanted = args.tasks or list(tasks)
    if missing := set(wanted) - set(tasks):
        sys.exit(f"No such task: {', '.join(sorted(missing))}")
    screens = json.loads((RUNNER / "screens" / "screens.json").read_text(encoding="utf-8"))

    today = datetime.date.today().isoformat()
    run_dir = RUNNER / "runs" / f"{today}-{args.name}"
    if (run_dir / "run.json").exists():
        sys.exit(f"{run_dir.relative_to(ROOT)} exists. A reviewed run is never rewritten; pick another --name.")
    (run_dir / "prompts").mkdir(parents=True)
    (run_dir / "answers").mkdir()

    skills_root = source_skills
    main_prompt = source_prompt.read_text(encoding="utf-8")
    if args.format != "app" or args.skills_from:
        skills_root = run_dir / "skills"
        shutil.copytree(source_skills, skills_root)
    if args.format != "app":
        main_prompt = page_version(args.format, "prompt", source_prompt)
        (skills_root / "canvas" / "SKILL.md").write_text(
            page_version(args.format, "skill", source_skills / "canvas" / "SKILL.md"), encoding="utf-8")
    prompt = (runner.render(main_prompt) + "\n\n"
              + runner.render(runner.SKILLS_PROMPT.read_text(encoding="utf-8")) + "\n\n"
              + runner.bundled_skill_catalog(skills_root))
    prompt_path = run_dir / "prompts" / f"{arm}.md"
    prompt_path.write_text(prompt + "\n", encoding="utf-8")

    jobs, meta = [], {}
    for task_id in wanted:
        task = tasks[task_id]
        first = tasks[task["follows"]] if task.get("follows") else task
        screen_name = first.get("screen") or DEFAULT_SCREEN
        screen = screens.get(screen_name, {})
        # The viewer's task panel reads the visual formats field names.
        meta[task_id] = {**task, "screen": screen_name, "needs": task.get("tests", []), "followUps": [message(task)] if first is not task else []}
        for repeat in range(1, args.repeats + 1):
            jobs.append({
                "taskId": task_id,
                "format": arm,
                "baseFormat": "html" if args.format == "app" else args.format,
                "withSkill": True,
                "repeat": repeat,
                "promptPath": str(prompt_path),
                "userMessage": message(first),
                "followUps": [message(task)] if first is not task else [],
                "screenPath": str(RUNNER / "screens" / f"{screen_name}.png"),
                "screenApp": screen.get("app", "Finder"),
                "screenTitle": screen.get("window", {}).get("title", screen_name),
                "outputPath": str(run_dir / "answers" / f"{task_id}-{arm}-{repeat}.json"),
            })

    manifest = {
        "runName": run_dir.name,
        "date": today,
        "about": ("The canvas v2 tasks (evals/canvas-v2/tasks), sent with the app's own prompt: prompts.md, the skills prompt and the bundled skill catalog."
                  if args.format == "app" and not args.prompt_from else
                  f"The canvas v2 tasks (evals/canvas-v2/tasks), sent with the prompt at {args.prompt_from} and the skills at {args.skills_from}."
                  if args.format == "app" else
                  "The canvas v2 tasks (evals/canvas-v2/tasks), sent in the page format: the app's prompt and canvas skill rewritten by evals/canvas-v2/page-format/page.mjs. The app cannot draw these answers."),
        "spec": json.loads(runner.SPEC.read_text(encoding="utf-8"))["version"],
        "model": args.model,
        "effort": args.effort,
        "formats": [arm],
        "skillMode": "with",
        "repeats": args.repeats,
        "tasks": wanted,
        "taskMeta": meta,
        "screens": screens,
        "bundledSkillsRoot": str(skills_root.resolve()),
        "hostActions": {},
        "jobs": jobs,
    }
    (run_dir / "run.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    (run_dir / "key.json").write_text(json.dumps({"A": arm}, indent=2) + "\n", encoding="utf-8")
    print(f"Prepared {len(jobs)} jobs in {run_dir.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
