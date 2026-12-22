#!/usr/bin/env python3
"""Opt-in harness acceptance using Oko's own ChatGPT authorization owner."""

import argparse
from datetime import datetime
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[1]


def require_oko_stopped():
    """The app or a live test may own the sign-in. An offline test host is also called Oko, but never opens its lock."""
    owners = subprocess.run(["/usr/sbin/lsof", "-t", str(Path.home() / ".oko/harness/session.lock")], capture_output=True, text=True).stdout.split()
    state = subprocess.run(["/usr/bin/pgrep", "-x", "Oko"], capture_output=True, text=True)
    if state.returncode not in (0, 1):
        raise RuntimeError("Could not inspect running Oko processes. No live request was started.")
    paths = [subprocess.run(["/bin/ps", "-o", "comm=", "-p", pid], capture_output=True, text=True).stdout for pid in state.stdout.split()]
    if owners or any("/Build/Products/" not in path for path in paths if path):
        raise RuntimeError("Quit Oko before this run; its active ChatGPT session must keep exclusive ownership of its credentials.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", required=True)
    parser.add_argument("--suite", choices=("commands", "web-search", "review", "field", "screenshot-quality", "screenshot-size"), default="commands")
    parser.add_argument("--derived-data", type=Path)
    parser.add_argument("--jobs", type=Path, help="screenshot-size only: the questions to ask, written by that benchmark's run.py.")
    parser.add_argument("--build-only", action="store_true", help="Build into --derived-data and stop. Oko may stay open.")
    parser.add_argument("--reuse-build", action="store_true", help="Run the tests already built in --derived-data.")
    parser.add_argument("--output", type=Path, required=True, help="New directory for results and logs; an existing run is never overwritten.")
    args = parser.parse_args()
    if (args.build_only or args.reuse_build) and not args.derived_data:
        parser.error("--build-only and --reuse-build need --derived-data")
    if (args.suite == "screenshot-size") != bool(args.jobs) and not args.build_only:
        parser.error("--jobs goes with --suite screenshot-size")
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    output = args.output.resolve()
    build = args.derived_data.resolve() if args.derived_data else Path(tempfile.mkdtemp(prefix="oko-step4-build-"))
    results = output / "results.json"
    try:
        if not args.build_only:
            require_oko_stopped()
        options = ["-project", "Oko.xcodeproj", "-scheme", "Oko", "-configuration", "Debug",
                   "-destination", "platform=macOS,arch=arm64", "-derivedDataPath", str(build), "-parallel-testing-enabled", "NO"]
        if not args.reuse_build:
            with (output / "build.log").open("w") as log:
                subprocess.run(["xcodegen", "generate", "--spec", "project.yml"], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
                subprocess.run(["xcodebuild", "build-for-testing", *options, "CODE_SIGNING_ALLOWED=NO"], cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
        if args.build_only:
            print(f"Built: {build}", flush=True)
            return 0
        plans = list((build / "Build/Products").glob("Oko*.xctestrun"))
        if len(plans) != 1:
            raise RuntimeError("Expected one Oko test plan; see build.log.")
        plan = plistlib.loads(plans[0].read_bytes())
        if args.suite == "web-search":
            flags = {"OKO_HARNESS_WEB_SEARCH_LIVE": "1", "OKO_HARNESS_WEB_SEARCH_OUTPUT": str(output)}
            selector = "HarnessWebSearchTests/testLiveHostedSearchAndCitations"
        elif args.suite == "review":
            flags = {"OKO_COMMAND_REVIEW_LIVE": "1", "OKO_COMMAND_REVIEW_OUTPUT": str(output)}
            selector = "HarnessCommandLiveTests/testLiveCommandReview"
        elif args.suite == "screenshot-quality":
            flags = {"OKO_SCREENSHOT_QUALITY_LIVE": "1", "OKO_SCREENSHOT_QUALITY_OUTPUT": str(output)}
            selector = "ScreenshotQualityEvalTests/testLiveScreenshotQuality"
        elif args.suite == "screenshot-size":
            flags = {"OKO_SCREENSHOT_SIZE_LIVE": "1", "OKO_SCREENSHOT_SIZE_OUTPUT": str(output), "OKO_SCREENSHOT_SIZE_JOBS": str(args.jobs.resolve())}
            selector = "ScreenshotSizeBenchmarkTests/testLiveScreenshotSize"
        elif args.suite == "field":
            flags = {"OKO_FIELD_LIVE": "1", "OKO_FIELD_OUTPUT": str(output)}
            selector = "HarnessRequestLiveTests/testLiveFieldAnswers"
        else:
            flags = {"OKO_HARNESS_STEP4_LIVE": "1", "OKO_HARNESS_STEP4_OUTPUT": str(output)}
            selector = "HarnessCommandLiveTests/testLiveShellWorkflows"
        for configuration in plan["TestConfigurations"]:
            for target in configuration["TestTargets"]:
                for key in ("EnvironmentVariables", "TestingEnvironmentVariables"):
                    target.setdefault(key, {}).update(flags)
        require_oko_stopped()
        # Only opt-in flags and an output path cross this boundary; no account data in the test plan/environment.
        with tempfile.NamedTemporaryFile(dir=plans[0].parent, suffix=".xctestrun") as selected:
            selected.write(plistlib.dumps(plan)); selected.flush()
            with (output / "test.log").open("w") as log:
                run = subprocess.run(["xcodebuild", "test-without-building", "-xctestrun", selected.name,
                    "-destination", "platform=macOS,arch=arm64", "-parallel-testing-enabled", "NO",
                    "-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", "660",
                    "-maximum-test-execution-time-allowance", "660", "-only-testing:OkoTests/" + selector],
                    cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
        if not results.exists():
            raise RuntimeError("Live test produced no results; see test.log. No successful run can be inferred.")
        print(f"Results: {results}", flush=True)
        evidence = json.loads(results.read_text())
        if evidence.get("status") == "running":
            evidence.update(status="failed", message=f"Live test did not finish (xcodebuild exit {run.returncode}); see test.log.")
            results.write_text(json.dumps(evidence, indent=2) + "\n")
        return 0 if run.returncode == 0 and evidence.get("status") in ("passed", "recorded", "recorded-partly") else 1
    except (RuntimeError, subprocess.CalledProcessError) as error:
        if not results.exists():
            results.write_text(json.dumps({"mode": "live-openai-responses", "suite": args.suite, "status": "blocked", "samples": [],
                "startedAt": datetime.now(ZoneInfo("Asia/Kolkata")).isoformat(), "message": str(error)}, indent=2) + "\n")
        print(f"Blocked: {error}\nResults: {results}", flush=True)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
