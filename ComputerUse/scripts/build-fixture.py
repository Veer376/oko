#!/usr/bin/env python3
"""Build a signed disposable fixture; never launches it."""

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent.parent
p = argparse.ArgumentParser(description=__doc__)
p.add_argument("--identity", required=True)
a = p.parse_args()
destination = ROOT / "build/Companion Native Fixture.app"
if destination.exists():
    info = plistlib.loads((destination / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != "dev.macvoicecompanion.computeruse.fixture":
        raise SystemExit("Existing bundle is not the project fixture.")
    processes = subprocess.check_output(["ps", "-axo", "comm="], text=True).splitlines()
    if str(destination / "Contents/MacOS/fixture") in [
        line.strip() for line in processes
    ]:
        raise SystemExit(
            "Stop the disposable fixture before replacing its signed bundle."
        )
bundle = ROOT / "build/fixture-package/Companion Native Fixture.app"
if bundle.exists():
    shutil.rmtree(bundle)
binary = bundle / "Contents/MacOS/fixture"
binary.parent.mkdir(parents=True, exist_ok=True)
source_path = ROOT / "tests/NativeFixture.swift"
source = source_path.read_bytes()
subprocess.run(
    [
        "xcrun",
        "swiftc",
        "-swift-version",
        "6",
        "-framework",
        "AppKit",
        str(source_path),
        "-o",
        str(binary),
    ],
    check=True,
)
if source_path.read_bytes() != source:
    raise SystemExit(
        "Fixture source changed during compilation; no signed fixture installed."
    )
resources = bundle / "Contents/Resources"
resources.mkdir()
(resources / "fixture-source.swift").write_bytes(source)
(resources / "fixture-build.json").write_text(
    json.dumps(
        {
            "source_sha256": hashlib.sha256(source).hexdigest(),
            "unsigned_binary_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "swift_language_version": "6",
        },
        indent=2,
    )
    + "\n"
)
(bundle / "Contents/Info.plist").write_bytes(
    plistlib.dumps(
        {
            "CFBundleExecutable": "fixture",
            "CFBundleIdentifier": "dev.macvoicecompanion.computeruse.fixture",
            "CFBundleName": "Companion Native Fixture",
            "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1",
            "CFBundleShortVersionString": "0.1.0",
            "LSUIElement": False,
        }
    )
)
subprocess.run(
    ["codesign", "--force", "--timestamp=none", "--sign", a.identity, str(bundle)],
    check=True,
)
subprocess.run(["codesign", "--verify", "--strict", str(bundle)], check=True)
if destination.exists():
    backup = ROOT / "build/fixture-package/previous-fixture.app"
    if backup.exists():
        shutil.rmtree(backup)
    destination.rename(backup)
bundle.rename(destination)
print(destination)
