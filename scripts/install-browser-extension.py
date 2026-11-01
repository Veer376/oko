#!/usr/bin/env python3
"""Prepare a reviewed unpacked extension and Chrome native-messaging manifest.

Does not install/enable an extension in Chrome, start a host, or change a Chrome
profile. The user loads the returned extension directory and pairs explicitly.
"""
import argparse
import base64
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shlex
import shutil
import stat
import sys
import time
import uuid

SOURCE = Path(__file__).resolve().with_name('browser-native-host.py')
SPEC = importlib.util.spec_from_file_location('browser_native_host', SOURCE)
HOST = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(HOST)


def extension_identity(directory):
    directory = HOST.absolute(str(directory))
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError('extension_directory_required')
    manifest_path = directory / 'manifest.json'
    if manifest_path.is_symlink() or not manifest_path.is_file():
        raise ValueError('extension_manifest_required')
    manifest = json.loads(manifest_path.read_text())
    if manifest.get('manifest_version') != 3 or not isinstance(manifest.get('key'), str):
        raise ValueError('stable_extension_key_required')
    key = base64.b64decode(manifest['key'], validate=True)
    if len(key) < 64 or len(key) > 16384:
        raise ValueError('invalid_extension_key')
    value = hashlib.sha256(key).digest()[:16].hex()
    identifier = ''.join(chr(ord('a') + int(char, 16)) for char in value)
    return directory.resolve(), identifier


def private_directory(path):
    path = HOST.absolute(str(path))
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return HOST.directory(path)


def build_plan(extension_dir, root, chrome_host_dir, enable_pairing=False, now=None):
    extension_dir, identifier = extension_identity(extension_dir)
    root = HOST.absolute(str(root))
    chrome_host_dir = HOST.absolute(str(chrome_host_dir))
    script = SOURCE.read_bytes()
    release = hashlib.sha256(script).hexdigest()[:20]
    return {'version': 1, 'host': HOST.HOST_NAME, 'extensionId': identifier,
            'extensionDirectory': str(extension_dir), 'root': str(root),
            'config': str(root / 'config.json'), 'hostScript': str(root / 'releases' / release / 'browser-native-host.py'),
            'launcher': str(root / 'native-host'),
            'manifest': str(chrome_host_dir / (HOST.HOST_NAME + '.json')),
            'pairingUntil': int((time.time() if now is None else now) + 600) if enable_pairing else 0,
            'sourceSHA256': hashlib.sha256(script).hexdigest()}


def install(extension_dir, root, chrome_host_dir, enable_pairing=False, now=None, dry_run=False):
    plan = build_plan(extension_dir, root, chrome_host_dir, enable_pairing, now)
    if dry_run:
        return {**plan, 'dryRun': True, 'installed': False}
    root = private_directory(Path(plan['root']))
    private_directory(root / 'connections')
    # Chrome's standard manifest directory may legitimately have wider read
    # permissions; require ownership, a real directory, and no other writer.
    host_dir = Path(chrome_host_dir)
    host_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    metadata = host_dir.lstat()
    if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.getuid() or metadata.st_mode & 0o022:
        raise ValueError('owned_manifest_directory_required')
    config_path = root / 'config.json'
    manifest_path = Path(plan['manifest'])
    launcher = Path(plan['launcher'])
    with HOST.configuration_lock(root):
        previous = HOST.config(config_path) if config_path.exists() or config_path.is_symlink() else None
        if previous is not None and previous['extensionId'] != plan['extensionId']:
            raise ValueError('extension_identity_changed')
        if manifest_path.exists() or manifest_path.is_symlink():
            original = HOST.read_private(manifest_path)
            if original.get('name') != HOST.HOST_NAME or original.get('allowed_origins') != ['chrome-extension://' + plan['extensionId'] + '/'] or original.get('path') != str(launcher):
                raise ValueError('foreign_manifest_refused')
        if launcher.exists() or launcher.is_symlink():
            metadata = launcher.lstat()
            if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid() or metadata.st_mode & 0o077:
                raise ValueError('foreign_launcher_refused')
        checkpoint = None
        if previous is not None or manifest_path.exists() or launcher.exists():
            checkpoint = root / 'checkpoints' / str(uuid.uuid4())
            checkpoint.mkdir(parents=True, mode=0o700)
            for source, name in ((config_path, 'config.json'), (manifest_path, 'native-manifest.json'), (launcher, 'native-host')):
                if source.exists():
                    shutil.copy2(source, checkpoint / name)
        script_path = Path(plan['hostScript'])
        script_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        if script_path.exists() and (script_path.is_symlink() or hashlib.sha256(script_path.read_bytes()).hexdigest() != plan['sourceSHA256']):
            raise ValueError('frozen_host_tampered')
        script_path.write_bytes(SOURCE.read_bytes())
        script_path.chmod(0o600)
        paired = previous['pairedProfileId'] if previous else None
        value = dict(version=1, extensionId=plan['extensionId'], pairedProfileId=paired,
                     pairingUntil=plan['pairingUntil'] if enable_pairing else (previous['pairingUntil'] if previous else 0),
                     root=str(root.resolve()))
        # Shell quoting is independent for both paths; no secrets or user text
        # enter the launcher. Chrome appends its extension origin as argv.
        shell = '#!/bin/sh\nexec /usr/bin/python3 ' + shlex.quote(str(script_path)) + ' --config ' + shlex.quote(str(config_path)) + ' "$@"\n'
        targets = (launcher, config_path, manifest_path)
        before = {path: (path.read_bytes(), stat.S_IMODE(path.stat().st_mode)) if path.exists() else None for path in targets}
        temporary = root / ('.launcher-' + str(uuid.uuid4()))
        try:
            temporary.write_text(shell)
            temporary.chmod(0o700)
            temporary.replace(launcher)
            HOST.replace_private(config_path, value)
            HOST.replace_private(manifest_path, {'name': HOST.HOST_NAME, 'description': 'Companion browser connection', 'path': str(launcher),
                                                'type': 'stdio', 'allowed_origins': ['chrome-extension://' + plan['extensionId'] + '/']})
        except Exception:
            # Restore exact prior bytes and modes. The checkpoint remains even
            # if an external I/O failure prevents rollback from completing.
            for target in reversed(targets):
                prior = before[target]
                if prior is None:
                    target.unlink(missing_ok=True)
                    continue
                restore = target.parent / ('.rollback-' + str(uuid.uuid4()))
                try:
                    restore.write_bytes(prior[0])
                    restore.chmod(prior[1])
                    restore.replace(target)
                finally:
                    restore.unlink(missing_ok=True)
            raise
        finally:
            temporary.unlink(missing_ok=True)
    return {**plan, 'installed': True, 'paired': paired is not None, 'checkpoint': str(checkpoint) if checkpoint else None}


def check(extension_dir, root, chrome_host_dir):
    plan = build_plan(extension_dir, root, chrome_host_dir)
    value = HOST.config(Path(plan['config']))
    HOST.check_sender(value, 'chrome-extension://' + plan['extensionId'] + '/')
    manifest = HOST.read_private(Path(plan['manifest']))
    if manifest.get('name') != HOST.HOST_NAME or manifest.get('path') != plan['launcher'] or manifest.get('allowed_origins') != ['chrome-extension://' + plan['extensionId'] + '/']:
        raise ValueError('manifest_mismatch')
    if hashlib.sha256(Path(plan['hostScript']).read_bytes()).hexdigest() != plan['sourceSHA256']:
        raise ValueError('host_integrity_mismatch')
    return {'installed': True, 'extensionId': plan['extensionId'], 'paired': value['pairedProfileId'] is not None,
            'pairingOpen': value['pairingUntil'] > time.time(), 'host': HOST.HOST_NAME, 'root': value['root']}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--extension-dir', type=Path, required=True)
    parser.add_argument('--root', type=Path, default=Path.home() / 'Library/Application Support/CompanionComputerUse/browser-pairing')
    parser.add_argument('--chrome-host-dir', type=Path, default=Path.home() / 'Library/Application Support/Google/Chrome/NativeMessagingHosts')
    parser.add_argument('--enable-pairing', action='store_true', help='Open one explicit ten-minute profile pairing interval')
    parser.add_argument('--dry-run', action='store_true')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    if args.check and (args.enable_pairing or args.dry_run):
        parser.error('--check is read-only')
    result = check(args.extension_dir, args.root, args.chrome_host_dir) if args.check else install(args.extension_dir, args.root, args.chrome_host_dir, args.enable_pairing, dry_run=args.dry_run)
    print(json.dumps(result, sort_keys=True))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError):
        print('Browser extension setup refused; inspect the owned configuration and paths.', file=sys.stderr)
        sys.exit(1)
