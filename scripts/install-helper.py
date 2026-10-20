#!/usr/bin/env python3
"""Package and sign the project-owned native helper without starting it."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
from native_build_manifest import source_identity

ROOT = Path(__file__).resolve().parent.parent
BUNDLE_ID = 'dev.macvoicecompanion.computeruse'
NAME = 'Companion Computer Use'

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--identity', required=True, help='Existing codesigning identity SHA-1')
    parser.add_argument('--team', required=True)
    parser.add_argument('--stage-only', action='store_true', help='Sign a staged candidate without changing the installed helper')
    parser.add_argument('--replace', action='store_true', help='Replace only our verified, stopped helper')
    args = parser.parse_args()
    if len(args.identity) != 40 or any(c not in '0123456789abcdefABCDEF' for c in args.identity):
        parser.error('identity must be an existing signing certificate SHA-1')
    binary = ROOT/'build/native/release/cua-driver'
    if not binary.is_file(): raise SystemExit('Build the native driver first.')
    build = json.loads((ROOT/'build/native/manifest.json').read_text())
    if build['source'] != source_identity() or build['binary_sha256'] != hashlib.file_digest(binary.open('rb'),'sha256').hexdigest():
        raise SystemExit('Native source or binary differs from its completed build manifest; rebuild first.')
    source_patch = (ROOT/'patches/native-identity.patch').read_bytes()
    if hashlib.sha256(source_patch).hexdigest() != build['source']['diff_sha256']:
        raise SystemExit('Recorded native patch does not match the completed build source.')
    destination = Path.home()/'Applications'/f'{NAME}.app'
    if destination.exists() and not args.stage_only:
        if not args.replace: raise SystemExit(f'Refusing to overwrite an installed helper: {destination}')
        old_info = plistlib.loads((destination/'Contents/Info.plist').read_bytes())
        old_signature = subprocess.run(['codesign','--display','--verbose=4',str(destination)],capture_output=True,text=True,check=True).stderr
        if old_info.get('CFBundleIdentifier') != BUNDLE_ID or f'TeamIdentifier={args.team}\n' not in old_signature:
            raise SystemExit('Installed app is not our helper with the selected signing identity.')
        running = subprocess.check_output(['ps','-axo','comm='],text=True).splitlines()
        if str(destination/'Contents/MacOS/opensky-driver') in [x.strip() for x in running]:
            raise SystemExit('The installed helper is running; settle its work before replacing it.')
    stage = ROOT/'build/package'/f'{NAME}.app'
    running = subprocess.check_output(['ps','-axo','comm='],text=True).splitlines()
    if str(stage/'Contents/MacOS/opensky-driver') in [line.strip() for line in running]:
        raise SystemExit('The staged helper is running; settle its work before packaging another candidate.')
    if stage.exists(): shutil.rmtree(stage)
    macos = stage/'Contents/MacOS'
    macos.mkdir(parents=True)
    executable = macos/'opensky-driver'
    shutil.copy2(binary, executable)
    executable.chmod(0o755)
    resources = stage/'Contents/Resources'
    resources.mkdir()
    (resources/'native-build.json').write_text(json.dumps(build,indent=2)+'\n')
    (resources/'native-source.patch').write_bytes(source_patch)
    shutil.copy2(ROOT/'vendor/cua/LICENSE.md', resources/'cua-LICENSE.md')
    info = {
        'CFBundleExecutable': 'opensky-driver', 'CFBundleIdentifier': BUNDLE_ID,
        'CFBundleName': NAME, 'CFBundleDisplayName': NAME, 'CFBundlePackageType': 'APPL',
        'CFBundleShortVersionString': '0.1.0', 'CFBundleVersion': '1',
        'LSMinimumSystemVersion': '14.0', 'LSUIElement': True,
        'NSAppleEventsUsageDescription': 'Operate applications requested by your agent.',
        'NSAccessibilityUsageDescription': 'Read and operate native application controls.',
        'NSScreenCaptureUsageDescription': 'Capture requested application windows for your agent.',
    }
    (stage/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    entitlements = ROOT/'build/package/helper.entitlements'
    entitlements.write_bytes(plistlib.dumps({'com.apple.security.automation.apple-events': True}))
    subprocess.run(['codesign','--force','--options','runtime','--timestamp=none',
                    '--entitlements',str(entitlements),'--sign',args.identity,str(stage)],check=True)
    subprocess.run(['codesign','--verify','--deep','--strict',str(stage)],check=True)
    signature = subprocess.run(['codesign','--display','--verbose=4',str(stage)],
                               capture_output=True,text=True,check=True).stderr
    if f'TeamIdentifier={args.team}\n' not in signature:
        raise SystemExit('Signed helper team differs from the selected team; installation stopped.')
    if args.stage_only:
        print(json.dumps({'bundle':str(stage),'bundle_id':BUNDLE_ID,'team':args.team,'binary_sha256':hashlib.file_digest(executable.open('rb'),'sha256').hexdigest(),'installed':False}))
        return
    destination.parent.mkdir(parents=True,exist_ok=True)
    if destination.exists():
        backup = ROOT/'build/package/previous-helper.app'
        if backup.exists(): shutil.rmtree(backup)
        destination.rename(backup)
    subprocess.run(['/usr/bin/ditto',str(stage),str(destination)],check=True)
    subprocess.run(['codesign','--verify','--deep','--strict',str(destination)],check=True)
    native_binary = destination/'Contents/MacOS/opensky-driver'
    report = {'bundle':str(destination),'bundle_id':BUNDLE_ID,'team':args.team,
              'binary':str(native_binary),'binary_sha256':hashlib.file_digest(native_binary.open('rb'),'sha256').hexdigest(),
              'source':build['source'], 'unsigned_binary_sha256':build['binary_sha256'],
              'source_provenance':str(destination/'Contents/Resources/native-build.json'),
              'source_patch':str(destination/'Contents/Resources/native-source.patch'),
              'started_by_installer':False,'permission_status':'not_probed_by_installer'}
    (ROOT/'research/installed-helper.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report))

if __name__ == '__main__': main()
