#!/usr/bin/env python3
"""Install the existing local CLIProxyAPI as a per-user launchd service."""
import os, plistlib, subprocess
from pathlib import Path
root = Path.home() / "Library/Application Support/MacVoiceCompanion/CLIProxyAPI"
for name in ("cli-proxy-api", "config.yaml", "connection.json"):
    if not (root / name).is_file(): raise SystemExit("Existing proxy installation required: " + name)
label = "dev.macvoicecompanion.cliproxyapi"
path = Path.home() / "Library/LaunchAgents" / (label + ".plist")
job = {"Label": label, "ProgramArguments": [str(root / "cli-proxy-api"), "-config", str(root / "config.yaml")], "WorkingDirectory": str(root), "RunAtLoad": True, "KeepAlive": True, "ThrottleInterval": 15, "ProcessType": "Background", "StandardOutPath": str(root / "launchd.stdout.log"), "StandardErrorPath": str(root / "launchd.stderr.log")}
path.parent.mkdir(parents=True, exist_ok=True)
for name in ("launchd.stdout.log", "launchd.stderr.log"):
    log = root / name; log.touch(mode=0o600, exist_ok=True); log.chmod(0o600)
if path.exists() and plistlib.loads(path.read_bytes()) != job:
    raise SystemExit("Existing service differs; inspect it before replacement")
path.write_bytes(plistlib.dumps(job)); path.chmod(0o600)
service = "gui/" + str(os.getuid()) + "/" + label
if subprocess.run(["launchctl", "print", service], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
    subprocess.run(["launchctl", "bootstrap", "gui/" + str(os.getuid()), str(path)], check=True)
print("Managed by launchd: " + service)
