#!/usr/bin/env python3
"""Stage the pinned driver inside Oko; never launch it or change an installation."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from native_build_manifest import ROOT, source_identity


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            result.update(chunk)
    return result.hexdigest()


def embed(build, helpers, resources, environment):
    manifest = json.loads((build / "manifest.json").read_text())
    if manifest.get("source") != source_identity():
        raise ValueError("Driver provenance differs from the clean pinned fork")
    binary = build / "release/cua-driver"
    if digest(binary) != manifest.get("binary_sha256"):
        raise ValueError("Driver executable differs from its build provenance")
    signing = environment.get("CODE_SIGNING_ALLOWED", "NO") == "YES"
    # Xcode's own choice for the whole app: a certificate, or "-" for ad hoc.
    identity = environment.get("EXPANDED_CODE_SIGN_IDENTITY")
    if signing and not identity:
        raise ValueError("Xcode resolved no signing identity for Oko")
    helpers.mkdir(parents=True, exist_ok=True)
    resources.mkdir(parents=True, exist_ok=True)
    # Validate before replacing a prior build. Sign only the staged copy; the
    # raw build and its source attestation retain their original hash.
    with tempfile.TemporaryDirectory(prefix=".cua-driver-", dir=helpers) as temporary:
        staged = Path(temporary) / "cua-driver"
        shutil.copyfile(binary, staged)
        staged.chmod(0o755)
        if digest(staged) != manifest["binary_sha256"]:
            raise ValueError("Driver changed while packaging")
        if signing:
            command = ["/usr/bin/codesign", "--force", "--sign", identity]
            if environment.get("ENABLE_HARDENED_RUNTIME") == "YES":
                command.extend(["--options", "runtime"])
            if environment.get("EXPANDED_CODE_SIGN_IDENTITY_NAME", "").startswith(
                "Developer ID Application:"
            ):
                command.append("--timestamp")
            subprocess.run([*command, str(staged)], check=True)
            subprocess.run(
                ["/usr/bin/codesign", "--verify", "--strict", str(staged)], check=True
            )
        manifest["bundled_binary_sha256"] = digest(staged)
        manifest["signed"] = signing
        license_source = ROOT / "vendor/veer376-cua/LICENSE.md"
        license_text = license_source.read_bytes()
        staged.replace(helpers / "cua-driver")
        (resources / "LICENSE.md").write_bytes(license_text)
        (resources / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helpers", type=Path)
    parser.add_argument("resources", type=Path)
    parser.add_argument(
        "--build-dir",
        type=Path,
        default=Path(os.environ.get("OKO_CUA_BUILD_DIR", str(ROOT / "build/native"))),
    )
    args = parser.parse_args()
    try:
        embed(args.build_dir, args.helpers, args.resources, os.environ)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(
            f"Cannot embed the pinned driver: {error}. "
            "Run ComputerUse/scripts/prepare-sources.py and build-native.sh first."
        ) from error


if __name__ == "__main__":
    main()
