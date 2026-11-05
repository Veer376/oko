#!/usr/bin/env python3
"""Read an explicit local JSONL file of evaluation evidence, without replaying actions."""

import argparse
import json
import os
from pathlib import Path
import stat
import subprocess
import sys

from reliability_evaluation import scorecard
from reliability_integration import canonical_id, integrated_scorecard


def read_timeline_file(directory, interaction):
    """Read only owner-controlled, bounded snapshots named by interaction UUID."""
    path = directory / (interaction + ".json")
    try:
        info = path.lstat()
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                or info.st_size > 65536 or info.st_size == 0):
            return None
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, "rb") as handle:
            data = handle.read(65537)
        return json.loads(data) if len(data) <= 65536 else None
    except (OSError, ValueError, TypeError):
        return None


def read_live_timeline(interaction, backend_directory, app_root, backend_run=None):
    """Re-use the production read-only joiner; no driver or capture is started."""
    command = [sys.executable, str(Path(__file__).with_name("computer-use-timeline.py")),
               "--interaction", interaction, "--backend-directory", str(backend_directory),
               "--evaluation-view"]
    if app_root:
        command += ["--app-root", str(app_root)]
    if backend_run:
        command += ["--backend-run", backend_run]
    try:
        result = subprocess.run(command, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=30, check=False)
        if result.returncode or len(result.stdout) > 65536:
            return None
        return json.loads(result.stdout)
    except (OSError, subprocess.TimeoutExpired, ValueError, TypeError):
        return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, type=Path)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--timeline-directory", type=Path,
                        help="Read existing UUID.json snapshots from the timeline joiner")
    source.add_argument("--backend-directory", type=Path,
                        help="Join current bounded app/backend metadata read-only for each interaction")
    parser.add_argument("--app-root", type=Path, help="App diagnostics root for live join")
    args = parser.parse_args()
    try:
        if args.app_root and not args.backend_directory:
            raise ValueError("app root requires live join")
        if (
            args.input.is_symlink()
            or not args.input.is_file()
            or args.input.stat().st_size > 512 * 1024
        ):
            raise ValueError("refused input file")
        with args.input.open(encoding="utf-8") as stream:
            rows = [json.loads(line) for line in stream if line.strip()]
        if args.timeline_directory or args.backend_directory:
            # Fail fast on malformed scorecards before invoking external readers.
            scorecard(rows)
            ids = {canonical_id(row.get("interactionID")) for row in rows}
            if len(ids - {None}) > 50:
                raise ValueError("maximum 50 joined interactions per evaluation")
            if args.timeline_directory:
                loader = lambda ident: read_timeline_file(args.timeline_directory, ident)
            else:
                # Explicit source-owned backend run identity prevents an old,
                # unrelated open diagnostic journal from invalidating a newly
                # authenticated run. Never guess the owner from timestamps.
                run_by_interaction = {}
                for row in rows:
                    if "backendRunID" not in row:
                        continue
                    ident = canonical_id(row.get("interactionID"))
                    run = canonical_id(row["backendRunID"])
                    if not ident or not run or (ident in run_by_interaction and
                                                  run_by_interaction[ident] != run):
                        raise ValueError("invalid or conflicting backend run selector")
                    run_by_interaction[ident] = run
                loader = lambda ident: read_live_timeline(
                    ident, args.backend_directory, args.app_root,
                    run_by_interaction.get(ident))
            output = integrated_scorecard(rows, loader)
        else:
            output = scorecard(rows)
        print(json.dumps(output, separators=(",", ":")))
    except (OSError, ValueError, TypeError):
        parser.exit(2, "Evaluation evidence unavailable or invalid.\n")


if __name__ == "__main__":
    main()
