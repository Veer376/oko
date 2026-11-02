#!/usr/bin/env python3
"""Read an explicit local JSONL file of evaluation evidence, without replaying actions."""

import argparse
import json
from pathlib import Path

from reliability_evaluation import scorecard


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, type=Path)
    args = parser.parse_args()
    try:
        if (
            args.input.is_symlink()
            or not args.input.is_file()
            or args.input.stat().st_size > 512 * 1024
        ):
            raise ValueError("refused input file")
        with args.input.open(encoding="utf-8") as stream:
            rows = [json.loads(line) for line in stream if line.strip()]
        print(json.dumps(scorecard(rows), separators=(",", ":")))
    except (OSError, ValueError, TypeError):
        parser.exit(2, "Evaluation evidence unavailable or invalid.\n")


if __name__ == "__main__":
    main()
