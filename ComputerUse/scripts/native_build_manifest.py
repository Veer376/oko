#!/usr/bin/env python3
"""Bind the packaged binary to the exact reviewed native source diff."""

import hashlib
import json
import argparse
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent.parent


def source_identity():
    source = ROOT / "vendor/veer376-cua"
    untracked = subprocess.check_output(
        ["git", "-C", str(source), "ls-files", "--others", "--exclude-standard"]
    )
    if untracked:
        raise SystemExit(
            "Untracked native source is not represented by the recorded patch; preserve and record it before building."
        )
    lock = json.loads((ROOT / "sources.lock.json").read_text())["sources"][
        "native_driver"
    ]
    if (
        lock["repository"] != "https://github.com/Veer376/cua"
        or lock.get("patch") is not None
    ):
        raise SystemExit(
            "Native source lock is not the single authoritative Veer376/cua fork"
        )
    origin = subprocess.check_output(
        ["git", "-C", str(source), "remote", "get-url", "origin"], text=True
    ).strip()
    if origin.removesuffix(".git").rstrip("/") != lock["repository"]:
        raise SystemExit("Native source origin differs from the fork lock")
    head = subprocess.check_output(
        ["git", "-C", str(source), "rev-parse", "HEAD"], text=True
    ).strip()
    if head != lock["commit"]:
        raise SystemExit("Native source commit differs from the fork lock")
    diff = subprocess.check_output(
        [
            "git",
            "-C",
            str(source),
            "diff",
            "--binary",
            "--no-ext-diff",
            "--no-textconv",
            "HEAD",
        ]
    )
    if diff:
        raise SystemExit(
            "Native source has uncommitted changes; commit them in Veer376/cua"
        )
    return {
        "repository": lock["repository"],
        "commit": head,
        "diff_sha256": hashlib.sha256(diff).hexdigest(),
        "rust": "1.99.1",
        "macos_deployment_target": "14.0",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    phase = parser.add_mutually_exclusive_group(required=True)
    phase.add_argument("--begin", action="store_true")
    phase.add_argument("--finish", action="store_true")
    args = parser.parse_args()
    output = ROOT / "build/native"
    output.mkdir(parents=True, exist_ok=True)
    baseline = output / "source-at-build-start.json"
    manifest_path = output / "manifest.json"
    if args.begin:
        manifest_path.unlink(missing_ok=True)
        baseline.write_text(json.dumps(source_identity(), indent=2) + "\n")
        return
    if not baseline.is_file():
        raise SystemExit("No native build source baseline; run build-native.sh.")
    expected = json.loads(baseline.read_text())
    if source_identity() != expected:
        manifest_path.unlink(missing_ok=True)
        raise SystemExit(
            "Native source changed during build; no installable manifest was written. Rebuild from frozen sources."
        )
    binary = ROOT / "build/native/release/cua-driver"
    # /usr/bin/python3 on supported macOS installations may be Python 3.9,
    # which has no hashlib.file_digest. Hash the complete built executable.
    binary_hash = hashlib.sha256()
    with binary.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            binary_hash.update(chunk)
    manifest = {
        "source": expected,
        "binary_sha256": binary_hash.hexdigest(),
    }
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")


if __name__ == "__main__":
    main()
