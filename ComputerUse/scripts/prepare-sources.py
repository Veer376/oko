#!/usr/bin/env python3
"""Verify the exact Veer376/cua source without altering other checkouts."""

import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent.parent
SPARSE = [
    "libs/cua-driver",
    "libs/cua/crates/cua-telemetry",
    "libs/images",
    "libs/cua/crates/cua-teleport/src/ux",
]


def run(*args, cwd=ROOT, capture=False):
    return subprocess.run(args, cwd=cwd, check=True, text=True, capture_output=capture)


def main():
    sources = json.loads((ROOT / "sources.lock.json").read_text())["sources"]
    for name, key in [("veer376-cua", "native_driver")]:
        spec = sources[key]
        path = ROOT / "vendor" / name
        if spec["repository"].rstrip("/") != "https://github.com/Veer376/cua":
            raise SystemExit("Only Veer376/cua is permitted for the native driver")
        if spec.get("patch") is not None:
            raise SystemExit(
                "Fork changes belong in Veer376/cua, not an implicit local patch"
            )
        if not (path / ".git").exists():
            run(
                "git",
                "clone",
                "--filter=blob:none",
                "--no-checkout",
                spec["repository"],
                str(path),
            )
            if name == "veer376-cua":
                run("git", "sparse-checkout", "init", "--cone", cwd=path)
                run("git", "sparse-checkout", "set", *SPARSE, cwd=path)
            run("git", "checkout", spec["commit"], cwd=path)
        origin = run(
            "git", "remote", "get-url", "origin", cwd=path, capture=True
        ).stdout.strip()
        if origin.rstrip("/").removesuffix(".git") != "https://github.com/Veer376/cua":
            raise SystemExit(
                f"{name}: wrong origin; expected Veer376/cua, refusing fallback"
            )
        head = run("git", "rev-parse", "HEAD", cwd=path, capture=True).stdout.strip()
        if head != spec["commit"]:
            raise SystemExit(
                f"{name}: unexpected revision {head}; preserve and resolve it explicitly."
            )
        if run(
            "git", "ls-files", "--others", "--exclude-standard", cwd=path, capture=True
        ).stdout:
            raise SystemExit(
                f"{name}: untracked sources are not permitted in a pinned source checkout."
            )
        # No third-party shadow patch: every native fix must be reviewed and
        # committed in the pinned Veer376/cua fork itself.
        dirty = run("git", "status", "--porcelain=v1", cwd=path, capture=True).stdout
        if dirty:
            raise SystemExit(
                f"{name}: dirty native source; preserve edits before building"
            )
        print(f"{name}: verified pinned clean fork {head}")


if __name__ == "__main__":
    main()
