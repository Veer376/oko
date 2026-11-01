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
SPEC = importlib.util.spec_from_file_location('upstream_bootstrap', ROOT / 'scripts/upstream-bootstrap.py')
BOOT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BOOT)


def hashes(root):
    return {str(path.relative_to(root)): BOOT.digest(path) for path in sorted(root.rglob('*')) if path.is_file()}


def freeze(source, stage):
    shutil.copytree(source / 'dist', stage / 'dist')
    shutil.copytree(source / 'node_modules', stage / 'node_modules', symlinks=False,
                    ignore=shutil.ignore_patterns('.cache', '.git', 'opensky-cua', 'typescript', '@types'))
    # The server statically imports the old provider's SDK. Freeze that dependency
    # too, without pulling its source checkout or native executor into production.
    sdk = stage / 'node_modules/opensky-cua'
    sdk.mkdir()
    shutil.copytree(source / 'vendor/opensky/dist', sdk / 'dist')
    shutil.copytree(source / 'vendor/opensky/dist', stage / 'vendor/opensky/dist')
    (stage / 'vendor/opensky').mkdir(exist_ok=True)
    shutil.copy2(source / 'vendor/opensky/package.json', stage / 'vendor/opensky/package.json')
    for name in ('package.json', 'driver-source.json', 'LICENSE', 'LICENSE.md', 'README.md'):
        if (source / 'vendor/opensky' / name).is_file():
            shutil.copy2(source / 'vendor/opensky' / name, sdk / name)
    shutil.copy2(source / 'package.json', stage / 'package.json')
    shutil.copy2(source / 'vendor/cua/LICENSE.md', stage / 'cua-LICENSE.md')
    shutil.copy2(source / 'scripts/upstream-bootstrap.py', stage / 'bootstrap.py')
    provenance = source / 'browser-extension'
    if provenance.is_dir():
        notices = stage / 'browser-extension-provenance'
        notices.mkdir()
        for original, name in (('source-lock.json', 'source-lock.json'), ('upstream/LICENSE', 'LICENSE'), ('upstream/NOTICE', 'NOTICE')):
            if (provenance / original).is_file():
                shutil.copy2(provenance / original, notices / name)


def install(base, node, driver, selected=None, source=ROOT):
    base = BOOT.absolute(str(base))
    node = BOOT.absolute(str(node)).resolve()
    driver = BOOT.absolute(str(driver)).resolve()
    if not all(path.is_file() and os.access(path, os.X_OK) for path in (node, driver)):
        raise ValueError('Node and Driver must be existing executable files')
    base.mkdir(parents=True, exist_ok=True, mode=0o700)
    if base.is_symlink() or base.stat().st_uid != os.getuid() or base.stat().st_mode & 0o077:
        raise ValueError('Install root must be an owned private directory')
    profile_path = base / 'connection.json'
    old = BOOT.private_profile(profile_path) if profile_path.exists() else {}
    stage = Path(tempfile.mkdtemp(prefix='.stage-', dir=base))
    try:
        freeze(source, stage)
        inventory = hashes(stage)
        release = hashlib.sha256(json.dumps(inventory, sort_keys=True).encode()).hexdigest()[:20]
        destination = base / 'releases' / release
        destination.parent.mkdir(exist_ok=True, mode=0o700)
        if destination.exists():
            if hashes(destination) != inventory:
                raise ValueError('Existing frozen release has been modified')
            shutil.rmtree(stage)
        else:
            stage.rename(destination)
        home = base.parent.parent / 'upstream-native'
        profile = dict(version=1, provider='upstream', release=release, runtime=str(destination), files=inventory,
                       node=str(node), nodeSHA256=BOOT.digest(node), driver=str(driver), driverSHA256=BOOT.digest(driver),
                       home=str(home), desktopLease=str(base.parent.parent / 'desktop-control.lock'),
                       configurationGeneration=str(uuid.uuid4()),
                       selectedApps=old.get('selectedApps', []) if selected is None else sorted(set(selected)))
        # Browser state is independent from the previous OpenSky profile. Only
        # values already explicitly configured in this upstream profile survive.
        for key in ('chromeExecutable', 'chromeTokenFile', 'chromeProfileDirName', 'upstreamSocket', 'browserMode', 'browserPairingRoot', 'openclaw', 'openclawTrial'):
            if key in old:
                profile[key] = old[key]
        BOOT.validate(profile)
        if profile_path.exists():
            checkpoint = base / 'checkpoints' / str(uuid.uuid4())
            checkpoint.mkdir(parents=True, mode=0o700)
            shutil.copy2(profile_path, checkpoint / 'connection.json')
            if (base / 'bootstrap.py').exists():
                shutil.copy2(base / 'bootstrap.py', checkpoint / 'bootstrap.py')
        # The stable launcher stays the same bounded code path; changing a profile
        # affects only subsequent child launches, never an active owner/session.
        temporary = base / ('.bootstrap-' + str(uuid.uuid4()))
        shutil.copy2(destination / 'bootstrap.py', temporary)
        temporary.chmod(0o700)
        temporary.replace(base / 'bootstrap.py')
        temporary = base / ('.connection-' + str(uuid.uuid4()))
        temporary.write_text(json.dumps(profile, indent=2) + '\n')
        temporary.chmod(0o600)
        temporary.replace(profile_path)
        return {'release': release, 'profile': str(profile_path), 'bootstrap': str(base / 'bootstrap.py'),
                'selectedApps': profile['selectedApps'], 'browserConfigured': 'chromeExecutable' in profile or profile.get('browserMode') in ('paired', 'openclaw-api')}
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--root', required=True, help='Private installed/upstream directory')
    parser.add_argument('--node', required=True)
    parser.add_argument('--driver', required=True)
    parser.add_argument('--select-app', action='append', default=None)
    args = parser.parse_args()
    print(json.dumps(install(Path(args.root), Path(args.node), Path(args.driver), args.select_app)))


if __name__ == '__main__':
    main()
