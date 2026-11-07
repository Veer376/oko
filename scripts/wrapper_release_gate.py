#!/usr/bin/env python3
"""Read-only qualification check for a Companion Computer Use runtime profile.

This checks *provenance*, not whether a GUI action succeeded. A successful
release gate is meaningful only when --expected-release comes from a separately
verified acceptance run. No profiles, active processes or permissions change.
Only bounded, non-sensitive result fields are emitted.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path


RELEASE = re.compile(r"^[a-f0-9]{20}$")
SHA256 = re.compile(r"^[a-f0-9]{64}$")
MAX_PROFILE_BYTES = 2_000_000


def check_profile(profile_file: Path, expected_release: str) -> dict[str, object]:
    """Fail closed if the installed backend differs from the qualified release."""
    result: dict[str, object] = {
        "status": "invalid",
        "releaseMatches": False,
        "runtimeManifestMatches": False,
        "checks": [],
    }
    checks: list[str] = []
    result["checks"] = checks
    if not RELEASE.fullmatch(expected_release):
        checks.append("invalid_expected_release")
        return result
    try:
        if profile_file.stat().st_size > MAX_PROFILE_BYTES:
            checks.append("profile_too_large")
            return result
        profile = json.loads(profile_file.read_text(encoding="utf-8"))
        if not isinstance(profile, dict) or profile.get("version") != 1 or profile.get("provider") != "upstream":
            checks.append("invalid_profile_contract")
            return result
        actual = profile.get("release")
        if not isinstance(actual, str) or not RELEASE.fullmatch(actual):
            checks.append("invalid_release_identity")
            return result
        files = profile.get("files")
        if not isinstance(files, dict) or not isinstance(files.get("dist/server.js"), str):
            checks.append("missing_runtime_manifest")
            return result
        expected_runtime_sha = files["dist/server.js"]
        if not SHA256.fullmatch(expected_runtime_sha):
            checks.append("invalid_runtime_digest")
            return result
        # Resolve every component before accepting the release boundary.
        releases_root = (profile_file.parent / "releases").resolve(strict=True)
        release_dir = (releases_root / actual).resolve(strict=True)
        runtime = Path(profile["runtime"]).resolve(strict=True)
        if not runtime.is_dir() or runtime != release_dir or release_dir.parent != releases_root:
            checks.append("invalid_runtime_location")
            return result
        entrypoint = (runtime / "dist" / "server.js").resolve(strict=True)
        if not entrypoint.is_file() or not entrypoint.is_relative_to(runtime):
            checks.append("invalid_runtime_entrypoint")
            return result
        digest = hashlib.sha256(entrypoint.read_bytes()).hexdigest()
        if digest != expected_runtime_sha:
            checks.append("runtime_digest_mismatch")
            return result
        result["runtimeManifestMatches"] = True
        result["releaseMatches"] = actual == expected_release
        result["status"] = "matched" if actual == expected_release else "mismatch"
        if actual != expected_release:
            checks.append("installed_release_not_qualified_release")
        return result
    except (OSError, ValueError, TypeError, json.JSONDecodeError):
        checks.append("invalid_or_missing_runtime_profile")
        return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", type=Path, default=(
        Path.home() / "Library/Application Support/CompanionComputerUse/installed/upstream/connection.json"
    ))
    parser.add_argument("--expected-release", required=True,
                        help="Exact 20-character release ID from an independently verified acceptance run")
    args = parser.parse_args()
    result = check_profile(args.profile, args.expected_release)
    print(json.dumps(result, sort_keys=True))
    return {"matched": 0, "mismatch": 2, "invalid": 3}[str(result["status"])]


if __name__ == "__main__":
    raise SystemExit(main())
