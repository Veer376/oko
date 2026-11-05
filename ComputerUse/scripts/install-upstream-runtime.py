#!/usr/bin/env python3
"""Freeze built REPL files for upstream Driver; never starts or grants a helper."""

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import tempfile
import uuid

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "upstream_bootstrap", ROOT / "scripts/upstream-bootstrap.py"
)
BOOT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BOOT)

SOURCE_SPEC = importlib.util.spec_from_file_location(
    "fork_source_identity", ROOT / "scripts/native_build_manifest.py"
)
SOURCE_IDENTITY = importlib.util.module_from_spec(SOURCE_SPEC)
SOURCE_SPEC.loader.exec_module(SOURCE_IDENTITY)


def hashes(root):
    return {
        str(path.relative_to(root)): BOOT.digest(path)
        for path in sorted(root.rglob("*"))
        if path.is_file()
    }


def freeze(source, stage):
    shutil.copytree(source / "dist", stage / "dist")
    shutil.copytree(
        source / "node_modules",
        stage / "node_modules",
        symlinks=False,
        ignore=shutil.ignore_patterns(".cache", ".git", "typescript", "@types"),
    )
    shutil.copy2(source / "package.json", stage / "package.json")
    shutil.copy2(source / "vendor/veer376-cua/LICENSE.md", stage / "cua-LICENSE.md")
    shutil.copy2(source / "scripts/upstream-bootstrap.py", stage / "bootstrap.py")


def install(base, node, driver, selected=None, source=ROOT, diagnostic_checkpoint=False):
    base = BOOT.absolute(str(base))
    node = BOOT.absolute(str(node)).resolve()
    driver = BOOT.absolute(str(driver)).resolve()
    if not all(path.is_file() and os.access(path, os.X_OK) for path in (node, driver)):
        raise ValueError("Node and Driver must be existing executable files")
    # Both gates precede any install mutation: no stale/dirty/unreviewed driver
    # sources and no fallback to the official signed product.
    if source.resolve() == ROOT.resolve():
        SOURCE_IDENTITY.source_identity()
    BOOT.verify_fork_driver(driver)
    base.mkdir(parents=True, exist_ok=True, mode=0o700)
    if (
        base.is_symlink()
        or base.stat().st_uid != os.getuid()
        or base.stat().st_mode & 0o077
    ):
        raise ValueError("Install root must be an owned private directory")
    profile_path = base / "connection.json"
    old = BOOT.private_profile(profile_path) if profile_path.exists() else {}
    stage = Path(tempfile.mkdtemp(prefix=".stage-", dir=base))
    try:
        freeze(source, stage)
        inventory = hashes(stage)
        release = hashlib.sha256(
            json.dumps(inventory, sort_keys=True).encode()
        ).hexdigest()[:20]
        destination = base / "releases" / release
        destination.parent.mkdir(exist_ok=True, mode=0o700)
        if destination.exists():
            if hashes(destination) != inventory:
                raise ValueError("Existing frozen release has been modified")
            shutil.rmtree(stage)
        else:
            stage.rename(destination)
        home = base.parent.parent / "upstream-native"
        profile = dict(
            version=1,
            provider="upstream",
            release=release,
            runtime=str(destination),
            files=inventory,
            node=str(node),
            nodeSHA256=BOOT.digest(node),
            driver=str(driver),
            driverRepository=BOOT.FORK_REPOSITORY,
            driverBundleID=BOOT.FORK_BUNDLE_ID,
            driverSHA256=BOOT.digest(driver),
            home=str(home),
            desktopLease=str(base.parent.parent / "desktop-control.lock"),
            configurationGeneration=str(uuid.uuid4()),
            selectedApps=old.get("selectedApps", [])
            if selected is None
            else sorted(set(selected)),
        )
        if diagnostic_checkpoint is True:
            profile["diagnosticCheckpoint"] = True
        # Preserve only the upstream native socket. Browser integrations are research-only.
        if "upstreamSocket" in old:
            profile["upstreamSocket"] = old["upstreamSocket"]
        BOOT.validate(profile)
        if profile_path.exists():
            checkpoint = base / "checkpoints" / str(uuid.uuid4())
            checkpoint.mkdir(parents=True, mode=0o700)
            shutil.copy2(profile_path, checkpoint / "connection.json")
            if (base / "bootstrap.py").exists():
                shutil.copy2(base / "bootstrap.py", checkpoint / "bootstrap.py")
        # The stable launcher stays the same bounded code path; changing a profile
        # affects only subsequent child launches, never an active owner/session.
        temporary = base / (".bootstrap-" + str(uuid.uuid4()))
        shutil.copy2(destination / "bootstrap.py", temporary)
        temporary.chmod(0o700)
        temporary.replace(base / "bootstrap.py")
        temporary = base / (".connection-" + str(uuid.uuid4()))
        temporary.write_text(json.dumps(profile, indent=2) + "\n")
        temporary.chmod(0o600)
        temporary.replace(profile_path)
        return {
            "release": release,
            "profile": str(profile_path),
            "bootstrap": str(base / "bootstrap.py"),
            "selectedApps": profile["selectedApps"],
            "browserConfigured": False,
        }
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--root", required=True, help="Private installed/upstream directory"
    )
    parser.add_argument("--node", required=True)
    parser.add_argument("--driver", required=True)
    parser.add_argument("--select-app", action="append", default=None)
    parser.add_argument("--diagnostic-checkpoint", action="store_true",
                        help="Opt in to bounded P2 diagnostic checkpoints on get_status; disabled by default")
    args = parser.parse_args()
    print(
        json.dumps(
            install(
                Path(args.root), Path(args.node), Path(args.driver), args.select_app,
                diagnostic_checkpoint=args.diagnostic_checkpoint
            )
        )
    )


if __name__ == "__main__":
    main()
