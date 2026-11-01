#!/usr/bin/env python3
"""Restore exact source pins and reviewed local patches without discarding edits."""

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
    for name, key, patch in [("cua", "native_driver", "native-identity.patch")]:
        spec = sources[key]
        path = ROOT / "vendor" / name
        if not (path / ".git").exists():
            run(
                "git",
                "clone",
                "--filter=blob:none",
                "--no-checkout",
                spec["repository"],
                str(path),
            )
            if name == "cua":
                run("git", "sparse-checkout", "init", "--cone", cwd=path)
                run("git", "sparse-checkout", "set", *SPARSE, cwd=path)
            run("git", "checkout", spec["commit"], cwd=path)
        head = run("git", "rev-parse", "HEAD", cwd=path, capture=True).stdout.strip()
        if head != spec["commit"]:
            raise SystemExit(
                f"{name}: unexpected revision {head}; preserve and resolve it explicitly."
            )
        if run(
            "git", "ls-files", "--others", "--exclude-standard", cwd=path, capture=True
        ).stdout:
            raise SystemExit(
                f"{name}: untracked sources are not represented by the recorded patch."
            )
        patch_path = ROOT / "patches" / patch
        # An already-applied patch is acceptable; arbitrary local changes are not replaced.
        dirty = run(
            "git",
            "diff",
            "--binary",
            "--no-ext-diff",
            "--no-textconv",
            "HEAD",
            cwd=path,
            capture=True,
        ).stdout
        if dirty:
            if dirty != patch_path.read_text():
                raise SystemExit(f"{name}: changes differ from the recorded patch.")
        else:
            run("git", "apply", str(patch_path), cwd=path)
        print(f"{name}: verified {head} + {patch}")


if __name__ == "__main__":
    main()
