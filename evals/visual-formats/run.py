#!/usr/bin/env python3
"""Prepares and runs the visual formats eval through Oko's own harness.

    python3 evals/visual-formats/run.py prepare --name smoke --tasks 04 08 31 --repeats 1
    python3 evals/visual-formats/run.py run runs/<date>-<name>      (quit your Oko first)
    python3 evals/visual-formats/run.py status runs/<date>-<name>

prepare writes runs/<date>-<name>/:
    run.json     the jobs (task × format × repeat), task details, model, effort and host actions
    prompts/     the developer prompt each format sends: prompts.md with its "Show, guide, and act
                 on screen" section swapped for formats/canvas.md, plus the skills prompt, as Oko joins them
    key.json     letters for blind review
    answers/     filled by `run`, one JSON file per job
    voice/       filled after `run` by voice.py: each spoken sentence as audio, and index.json

run builds Oko's test bundle and runs Tests/Evals/VisualFormatEvalTests, which sends each job the
way Oko sends a turn and records every event with its time. It skips answers already written.
Then voice.py speaks every answer with Oko's Phonon voice into voice/, so the viewer plays it.
"""
from __future__ import annotations

import argparse
import datetime
import json
import os
import plistlib
import random
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EVAL = Path(__file__).resolve().parent
SPEC = ROOT / "Design" / "present" / "canvas" / "spec.json"
CHECK = ROOT / "Design" / "present" / "canvas" / "check.mjs"
MAIN_PROMPT = ROOT / "Sources" / "Agent" / "prompts.md"
SKILLS_PROMPT = ROOT / "Sources" / "Agent" / "Skills" / "prompts.md"
SECTION_START = "## Show, guide, and act on screen"
SECTION_END = "## Automated wakeups"
SWAP = re.compile(r"^<!-- swap:([\w-]+) -->\n(.*?)^<!-- /swap:\1 -->\n", re.S | re.M)


def render(text: str) -> str:
    """AgentPrompts.render: normalized line ends, trimmed, and the app's name in the identity line."""
    text = text.replace("\r\n", "\n").strip()
    return "You are Oko" + text[len("You are {{app_name}}"):] if text.startswith("You are {{app_name}}") else text


def format_section(name: str) -> str:
    spec = json.loads(SPEC.read_text(encoding="utf-8"))
    entry = spec["formats"].get(name)
    if not entry:
        sys.exit(f"Unknown format {name!r}. Formats: {', '.join(spec['formats'])}")
    text = (EVAL / "formats" / entry["file"]).read_text(encoding="utf-8")
    if "patch" in entry:
        # A patch replaces some of the base's <!-- swap:NAME --> blocks; the rest stay as they are.
        # Several patch files apply in order; a later file's block wins.
        files = entry["patch"] if isinstance(entry["patch"], list) else [entry["patch"]]
        patch = {}
        for f in files:
            blocks = {m.group(1): m.group(2) for m in SWAP.finditer((EVAL / "formats" / f).read_text(encoding="utf-8"))}
            unknown = set(blocks) - {m.group(1) for m in SWAP.finditer(text)}
            if unknown:
                sys.exit(f"{f} swaps blocks {entry['file']} doesn't mark: {sorted(unknown)}")
            patch.update(blocks)
        text = SWAP.sub(lambda m: patch.get(m.group(1), m.group(2)), text)
    else:
        text = SWAP.sub(lambda m: m.group(2), text)
    return text.strip()


BUNDLED_SKILLS_ROOT = ROOT / "Resources" / "Skills"


def _parse_skill_frontmatter(text: str) -> tuple[str, str]:
    """Parse name and description from SKILL.md YAML frontmatter, matching SkillMetadata.header."""
    lines = text.replace("\r\n", "\n").split("\n")
    if not lines or lines[0].strip() != "---":
        raise ValueError("Missing YAML frontmatter opening '---'")
    end = None
    for i in range(1, len(lines)):
        if lines[i].strip() == "---":
            end = i
            break
    if end is None:
        raise ValueError("Missing YAML frontmatter closing '---'")
    fields: dict[str, str] = {}
    i = 1
    while i < end:
        line = lines[i]
        if not line.strip() or line.lstrip().startswith("#"):
            i += 1
            continue
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if not m:
            i += 1
            continue
        key, val = m.group(1), m.group(2).strip()
        if val in (">", ">-", "|", "|-"):
            block: list[str] = []
            i += 1
            while i < end and (lines[i].startswith(" ") or lines[i].startswith("\t") or not lines[i].strip()):
                block.append(lines[i].strip())
                i += 1
            fields[key] = (" " if val.startswith(">") else "\n").join(b for b in block if b)
            continue
        if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
            val = val[1:-1]
        fields[key] = val
        i += 1
    if "name" not in fields or "description" not in fields:
        raise ValueError("SKILL.md frontmatter must include name and description")
    return fields["name"], fields["description"]


def bundled_skill_catalog(skills_root: Path = BUNDLED_SKILLS_ROOT) -> str:
    """Build the exact 'Skill catalog (data):' block that SkillCatalog.Snapshot.prompt produces."""
    root = skills_root.resolve()
    rows: list[dict[str, str]] = []
    if root.is_dir():
        for skill_file in sorted(root.rglob("SKILL.md"), key=lambda p: str(p.resolve())):
            resolved = skill_file.resolve()
            name, description = _parse_skill_frontmatter(resolved.read_text(encoding="utf-8"))
            rows.append({"name": name, "description": description, "path": str(resolved)})
    if not rows:
        sys.exit(f"No bundled skills found under {root}; cannot build with-skill prompt.")
    catalog = json.dumps(rows, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return "Skill catalog (data):\n" + catalog


def assemble_prompt(fmt: str, *, include_skill_catalog: bool = False) -> str:
    main = MAIN_PROMPT.read_text(encoding="utf-8")
    start, end = main.find(SECTION_START), main.find(SECTION_END)
    if start < 0 or end < start:
        sys.exit(f"prompts.md no longer has the {SECTION_START!r} … {SECTION_END!r} section this eval swaps.")
    swapped = main[:start] + format_section(fmt) + "\n\n" + main[end:]
    prompt = render(swapped) + "\n\n" + render(SKILLS_PROMPT.read_text(encoding="utf-8"))
    if include_skill_catalog:
        prompt += "\n\n" + bundled_skill_catalog()
    return prompt


def host_actions(fmt: str) -> list[str]:
    """Every function the format offers, as Oko lists them in Runtime context.host_actions."""
    spec = json.loads(SPEC.read_text(encoding="utf-8"))
    names = [name for name, f in spec["functions"].items() if not f.get("formats") or fmt in f["formats"]]
    return [n for n in names if n != "insert_here"]  # the eval has no focused text field


def load_tasks(ids: list[str] | None) -> list[dict]:
    tasks = [json.loads(p.read_text(encoding="utf-8")) for p in sorted((EVAL / "tasks").glob("*.json"))]
    if ids:
        missing = set(ids) - {t["id"] for t in tasks}
        if missing:
            sys.exit(f"No such task: {', '.join(sorted(missing))}")
        tasks = [t for t in tasks if t["id"] in ids]
    return tasks


def prepare(args: argparse.Namespace) -> Path:
    spec = json.loads(SPEC.read_text(encoding="utf-8"))
    base_formats = args.formats or list(spec["formats"])
    skill_mode = getattr(args, "skill", "none")
    # Build (arm_label, base_format, include_skill_catalog) tuples.
    arms: list[tuple[str, str, bool]] = []
    for fmt in base_formats:
        if skill_mode == "none":
            arms.append((fmt, fmt, False))
        elif skill_mode == "with":
            arms.append((fmt, fmt, True))
        else:  # "both"
            arms.append((fmt, fmt, False))
            arms.append((f"{fmt}+skill", fmt, True))
    formats = [arm for arm, _, _ in arms]

    tasks = load_tasks(args.tasks)
    screens = json.loads((EVAL / "screens" / "screens.json").read_text(encoding="utf-8"))
    today = datetime.date.today().isoformat()
    run_dir = EVAL / "runs" / f"{today}-{args.name}"
    if (run_dir / "run.json").exists() and not args.force:
        sys.exit(f"{run_dir.relative_to(ROOT)} exists. Pick another --name, or --force to rewrite its plan (answers are kept).")
    (run_dir / "prompts").mkdir(parents=True, exist_ok=True)
    (run_dir / "answers").mkdir(exist_ok=True)

    prompt_paths = {}
    arm_meta: dict[str, tuple[str, bool]] = {}
    for arm, base_fmt, with_skill in arms:
        arm_meta[arm] = (base_fmt, with_skill)
        path = run_dir / "prompts" / f"{arm}.md"
        path.write_text(assemble_prompt(base_fmt, include_skill_catalog=with_skill) + "\n", encoding="utf-8")
        prompt_paths[arm] = path
        check = subprocess.run(["node", str(CHECK), "--prompt", f"{path}:{base_fmt}"], capture_output=True, text=True)
        if check.returncode != 0:
            sys.exit(f"The {arm} prompt's examples don't pass the spec:\n{check.stdout}{check.stderr}")

    letters = list(formats)
    random.Random(run_dir.name).shuffle(letters)
    key = {chr(ord("A") + i): fmt for i, fmt in enumerate(letters)}
    (run_dir / "key.json").write_text(json.dumps(key, indent=2) + "\n", encoding="utf-8")

    jobs = []
    for task in tasks:
        message = task["say"]
        if task.get("given"):
            message += "\n\nContext data:\n" + "\n".join(f"- {line}" for line in task["given"])
        screen = screens.get(task["screen"], {})
        for arm, base_fmt, with_skill in arms:
            for repeat in range(1, args.repeats + 1):
                jobs.append({
                    "taskId": task["id"],
                    "format": arm,
                    "baseFormat": base_fmt,
                    "withSkill": with_skill,
                    "repeat": repeat,
                    "promptPath": str(prompt_paths[arm]),
                    "userMessage": message,
                    "screenPath": str(EVAL / "screens" / f"{task['screen']}.png"),
                    "screenApp": screen.get("app", "Finder"),
                    "screenTitle": screen.get("window", {}).get("title", task["screen"]),
                    "outputPath": str(run_dir / "answers" / f"{task['id']}-{arm}-{repeat}.json"),
                })
    manifest = {
        "runName": run_dir.name,
        "date": today,
        "spec": spec["version"],
        "model": args.model,
        "effort": args.effort,
        "formats": formats,
        "skillMode": skill_mode,
        "repeats": args.repeats,
        "tasks": [t["id"] for t in tasks],
        "taskMeta": {t["id"]: t for t in tasks},
        "screens": screens,
        "bundledSkillsRoot": str(BUNDLED_SKILLS_ROOT.resolve()),
        "hostActions": {arm: host_actions(base_fmt) for arm, (base_fmt, _) in arm_meta.items()},
        "jobs": jobs,
    }
    if args.endpoint:
        manifest["endpoint"] = args.endpoint
    (run_dir / "run.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Prepared {len(jobs)} jobs in {run_dir.relative_to(ROOT)}")
    return run_dir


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
    manifest_data = json.loads(manifest.read_text(encoding="utf-8"))
    endpoint = args.endpoint or manifest_data.get("endpoint")
    if not endpoint and oko_is_running():
        sys.exit("Quit Oko before this run: its ChatGPT session must keep sole use of its sign-in. "
                 "The run starts a test copy of Oko of its own; leave that one open until the run ends.")

    derived = Path(os.environ.get("COMPANION_TEST_DERIVED_DATA", "/tmp/oko-visual-eval-derived-data"))
    env = os.environ.copy()
    if not args.skip_build:
        subprocess.run(["xcodegen", "generate", "--spec", "project.yml"], cwd=ROOT, check=True)
        build = ["xcodebuild", "build-for-testing", "-project", "Oko.xcodeproj", "-scheme", "Oko",
                 "-configuration", "Debug", "-destination", "platform=macOS", "-derivedDataPath", str(derived),
                 "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO"]
        print("Building the test bundle…")
        if subprocess.call(build, cwd=ROOT, env=env) != 0:
            return 1

    plans = sorted((derived / "Build" / "Products").glob("Oko*.xctestrun"))
    if not plans:
        sys.exit("xcodebuild didn't produce an .xctestrun file.")
    # Xcode doesn't pass shell variables to the test host, so they go into a copy of the test plan.
    with open(plans[0], "rb") as f:
        plan = plistlib.load(f)
    for config in plan.get("TestConfigurations", []):
        for target in config.get("TestTargets", []):
            for key in ("EnvironmentVariables", "TestingEnvironmentVariables"):
                target.setdefault(key, {})["OKO_VISUAL_FORMAT_EVAL"] = "1"
                target[key]["OKO_VISUAL_FORMAT_EVAL_CONFIG"] = str(manifest)
                if endpoint:
                    target[key]["OKO_VISUAL_FORMAT_EVAL_ENDPOINT"] = endpoint
                if args.api_key:
                    target[key]["OKO_VISUAL_FORMAT_EVAL_API_KEY"] = args.api_key
    with tempfile.NamedTemporaryFile(dir=plans[0].parent, prefix=".oko-visual-eval-", suffix=".xctestrun", delete=False) as tmp:
        plistlib.dump(plan, tmp)
        temp_plan = Path(tmp.name)
    try:
        test = ["xcodebuild", "test-without-building", "-xctestrun", str(temp_plan),
                "-destination", "platform=macOS,arch=arm64", "-parallel-testing-enabled", "NO",
                "-only-testing:OkoTests/VisualFormatEvalTests/testRunVisualFormatEval"]
        print("Running the jobs through Oko's harness…")
        code = subprocess.call(test, cwd=ROOT, env=env)
    finally:
        temp_plan.unlink(missing_ok=True)
    status(argparse.Namespace(run_dir=str(run_dir)))
    if not args.no_voice:
        print("Speaking the answers with Oko's Phonon voice, for the viewer…")
        subprocess.call([sys.executable, str(EVAL / "voice.py"), str(run_dir)], cwd=ROOT)
    return code


def status(args: argparse.Namespace) -> int:
    run_dir = Path(args.run_dir).resolve()
    manifest = json.loads((run_dir / "run.json").read_text(encoding="utf-8"))
    done, errors, ignored = 0, 0, 0
    for job in manifest["jobs"]:
        path = Path(job["outputPath"])
        if not path.is_file():
            continue
        done += 1
        answer = json.loads(path.read_text(encoding="utf-8"))
        errors += 1 if answer.get("error") else 0
        ignored += sum(1 for e in answer.get("events", []) if e.get("type") == "statement" and e.get("source") != "answer")
    print(f"{done} of {len(manifest['jobs'])} answers written, {errors} with an error, "
          f"{ignored} statements in commentary that Oko would ignore.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Visual formats eval")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("prepare", help="write a run folder: jobs, prompts and blind key")
    p.add_argument("--name", required=True, help="folder name after the date, such as full or smoke")
    p.add_argument("--formats", nargs="+", help="default: every format in spec.json")
    p.add_argument("--skill", choices=["none", "with", "both"], default="none",
                   help="include bundled canvas skill catalog: none (without-skill arm), with (with-skill arm), or both")
    p.add_argument("--tasks", nargs="+", help="task ids such as 04 31; default: all")
    p.add_argument("--repeats", type=int, default=3)
    p.add_argument("--model", default="gpt-6-luna")
    p.add_argument("--effort", default="low")
    p.add_argument("--endpoint", default=None,
                   help="optional custom Responses HTTP endpoint (e.g. local CLIProxyAPI); default: none (use Oko sign-in)")
    p.add_argument("--force", action="store_true", help="rewrite run.json and prompts of an existing run")
    r = sub.add_parser("run", help="send every job without an answer, through Oko's harness")
    r.add_argument("run_dir")
    r.add_argument("--skip-build", action="store_true", help="reuse the last test build")
    r.add_argument("--no-voice", action="store_true", help="don't speak the answers afterwards; for runs the viewer won't play")
    r.add_argument("--endpoint", default=None,
                   help="optional custom Responses HTTP endpoint override; default: none (use manifest or Oko sign-in)")
    r.add_argument("--api-key", default=None,
                   help="optional Bearer token for --endpoint; omitted by default")
    s = sub.add_parser("status", help="count answers written")
    s.add_argument("run_dir")
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args)
        return 0
    if args.command == "run":
        return run(args)
    return status(args)


if __name__ == "__main__":
    sys.exit(main())
