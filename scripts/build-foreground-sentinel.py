#!/usr/bin/env python3
"""Build/sign the separate disposable foreground oracle; never launches it."""
import argparse
from pathlib import Path
import plistlib
import subprocess
ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--identity', required=True)
args = parser.parse_args()
bundle = ROOT/'build/Companion Foreground Sentinel.app'
binary = bundle/'Contents/MacOS/sentinel'
binary.parent.mkdir(parents=True, exist_ok=True)
subprocess.run(['xcrun','swiftc','-swift-version','6','-framework','AppKit',str(ROOT/'tests/ForegroundSentinel.swift'),'-o',str(binary)],check=True)
(bundle/'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable':'sentinel',
    'CFBundleIdentifier':'dev.macvoicecompanion.computeruse.sentinel','CFBundleName':'Companion Foreground Sentinel',
    'CFBundlePackageType':'APPL','CFBundleVersion':'1','CFBundleShortVersionString':'0.1.0','LSUIElement':False}))
subprocess.run(['codesign','--force','--timestamp=none','--sign',args.identity,str(bundle)],check=True)
subprocess.run(['codesign','--verify','--strict',str(bundle)],check=True)
print(bundle)
