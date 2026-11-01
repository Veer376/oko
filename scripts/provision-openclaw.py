#!/usr/bin/env python3
"""Freeze a private browser runtime and unpacked extension. Never changes active backend."""
import argparse
from contextlib import contextmanager
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import stat
import subprocess
import tempfile
import uuid

PIN_VERSION = '2026.10.8'
PIN_COMMIT = 'dc2523e5a5c7a309517fd7fa834add938231d526'


class PublicationRollbackUnconfirmed(RuntimeError):
    """Keep desktop admission when the installed artifact set could be mixed."""


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def private_directory(path):
    if not path.is_absolute() or path.is_symlink():
        raise ValueError('An absolute private directory is required')
    path.mkdir(parents=True, mode=0o700, exist_ok=True)
    info = path.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError('An owned private directory is required')


def private_write(path, contents):
    fd, temporary = tempfile.mkstemp(prefix='.json-', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(contents)
        os.chmod(temporary, 0o600)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def private_json(path, value):
    private_write(path, json.dumps(value, sort_keys=True, indent=2).encode())


def inventory(root):
    result = {}
    for path in sorted(root.rglob('*')):
        if path.is_symlink():
            raise ValueError('Frozen artifacts cannot contain symbolic links')
        if path.is_file():
            result[str(path.relative_to(root))] = sha(path)
    return result


def choose_ports():
    while True:
        with socket.socket() as gateway, socket.socket() as api, socket.socket() as relay:
            gateway.bind(('127.0.0.1', 0))
            port = gateway.getsockname()[1]
            if port > 65533:
                continue
            try:
                api.bind(('127.0.0.1', port + 2))
                relay.bind(('127.0.0.1', 0))
                return port, port + 2, relay.getsockname()[1]
            except OSError:
                continue


def extension_identity(base):
    path = base / 'extension-identity.json'
    if path.exists():
        if path.is_symlink() or path.stat().st_mode & 0o077:
            raise ValueError('Private extension identity required')
        value = json.loads(path.read_text())
        public = base64.b64decode(value['publicKey'], validate=True)
    else:
        # The private key is ephemeral; unpacked Chrome identity uses only the public key.
        secret = subprocess.run(['/usr/bin/openssl', 'genpkey', '-algorithm', 'RSA', '-pkeyopt',
                                 'rsa_keygen_bits:2048'], check=True, capture_output=True).stdout
        public = subprocess.run(['/usr/bin/openssl', 'pkey', '-pubout', '-outform', 'DER'],
                                input=secret, check=True, capture_output=True).stdout
        value = {'version': 1, 'publicKey': base64.b64encode(public).decode()}
    encoded = hashlib.sha256(public).hexdigest()[:32]
    value['id'] = ''.join(chr(ord('a') + int(char, 16)) for char in encoded)
    private_json(path, value)
    return value


def extension_source(package):
    for path in (package / 'extensions/browser/chrome-extension', package / 'assets/chrome-extension'):
        if (path / 'manifest.json').is_file():
            return path
    raise ValueError('Matching packaged extension was not found')


def copy_packaged_dist(source, target, packlist):
    raw = packlist.read_bytes()
    if len(raw) > 16 * 1024 * 1024:
        raise ValueError('Distribution file list exceeds its limit')
    packages = json.loads(raw)
    if not isinstance(packages, list) or len(packages) != 1 or packages[0].get('name') != 'openclaw' or packages[0].get('version') != PIN_VERSION:
        raise ValueError('Matching upstream npm distribution file list required')
    files = packages[0].get('files')
    if not isinstance(files, list) or not 0 < len(files) <= 300000:
        raise ValueError('Invalid distribution file list')
    selected = set()
    for entry in files:
        name = entry.get('path') if isinstance(entry, dict) else None
        if not isinstance(name, str) or not name.startswith('dist/'):
            continue
        relative = Path(name)
        if relative.is_absolute() or '..' in relative.parts or 'node_modules' in relative.parts or name in selected:
            raise ValueError('Unsafe or duplicate distribution member')
        selected.add(name)
        original = source / relative
        if source.is_symlink() or any((source.joinpath(*relative.parts[:index])).is_symlink() for index in range(1, len(relative.parts) + 1)):
            raise ValueError('Distribution source cannot contain dependency links')
        info = original.stat()
        if not stat.S_ISREG(info.st_mode) or info.st_size != entry.get('size'):
            raise ValueError('Distribution source changed after file-list preparation')
        destination = target / relative.relative_to('dist')
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(original, destination)
    if 'dist/build-info.json' not in selected or not any(name in selected for name in ['dist/entry.js', 'dist/entry.mjs']):
        raise ValueError('Distribution omits runtime entrypoint or build identity')
    return hashlib.sha256(raw).hexdigest()


@contextmanager
def desktop_reservation(path):
    # The shared desktop directory is the admission owner for installers as well as MCP.
    # A check-then-copy would allow a new controller to enter during provisioning.
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        path.mkdir(mode=0o700)
    except FileExistsError:
        raise ValueError('Retire active desktop/service ownership before provisioning') from None
    identity = json.dumps({'version': 1, 'pid': os.getpid(), 'token': str(uuid.uuid4()),
                           'kind': 'browser-provisioning'}).encode()
    record = path / 'owner.json'
    fd = os.open(record, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, 'wb') as stream:
        stream.write(identity)
    release_confirmed = True
    try:
        yield
    except PublicationRollbackUnconfirmed:
        release_confirmed = False
        raise
    finally:
        if release_confirmed:
            release_reservation(path, record, identity)


def release_reservation(path, record, identity):
    fd = os.open(record, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, 'rb') as stream:
        if stream.read() != identity:
            raise ValueError('Provisioning owner changed; cleanup remains fenced')
    record.unlink()
    path.rmdir()

def provision(base, installed, node, desktop_lease, source_build=None, source_packlist=None):
    private_directory(base)
    private_directory(base / 'service')
    with desktop_reservation(desktop_lease):
        return provision_owned(base, installed, node, desktop_lease, source_build, source_packlist)


def provision_owned(base, installed, node, desktop_lease, source_build=None, source_packlist=None):
    service_root = base / 'service'
    if (service_root / 'owner').exists():
        raise ValueError('Retire active desktop/service ownership before provisioning')
    package = installed / 'node_modules/openclaw'
    build = json.loads((package / 'dist/build-info.json').read_text())
    if build.get('version') != PIN_VERSION or build.get('commit') != PIN_COMMIT:
        raise ValueError('The tested upstream version/commit is required')
    if source_build:
        if source_packlist is None or not source_packlist.is_absolute():
            raise ValueError('Explicit upstream npm distribution file list required for source builds')
        revision = subprocess.check_output(['git', '-C', str(source_build), 'rev-parse', 'HEAD'], text=True).strip()
        if revision != PIN_COMMIT:
            raise ValueError('Source build must start at the tested upstream commit')
        if not (source_build / 'dist/entry.js').exists() and not (source_build / 'dist/entry.mjs').exists():
            raise ValueError('Build the source checkout before provisioning')
    configured_extension = extension_source(source_build or package)
    if not (configured_extension / 'modules/runtime-config.js').is_file():
        raise ValueError('Build the manual-only extension capability from source before provisioning')
    identity = extension_identity(base)
    previous = base / 'descriptor.json'
    ports = choose_ports()
    if previous.exists():
        old_manifest = json.loads(Path(json.loads(previous.read_text())['manifestPath']).read_text())
        ports = old_manifest['gatewayPort'], old_manifest['apiPort'], old_manifest['relayPort']
    stage = Path(tempfile.mkdtemp(prefix='.stage-', dir=base))
    try:
        runtime = stage / 'runtime'
        runtime.mkdir()
        shutil.copytree(installed / 'node_modules', runtime / 'node_modules', symlinks=False,
                        ignore=shutil.ignore_patterns('.cache', '.git'))
        if (installed / 'package-lock.json').is_file():
            shutil.copy2(installed / 'package-lock.json', runtime / 'package-lock.json')
        frozen_package = runtime / 'node_modules/openclaw'
        packaging_hash = None
        if source_build:
            shutil.rmtree(frozen_package / 'dist')
            packaging_hash = copy_packaged_dist(source_build, frozen_package / 'dist', source_packlist)
            # The extension is plain source assets, not a rewritten generated bundle.
            source_extension = extension_source(source_build)
        else:
            source_extension = extension_source(frozen_package)
        extension = stage / 'extension'
        shutil.copytree(source_extension, extension, symlinks=False)
        manifest = json.loads((extension / 'manifest.json').read_text())
        manifest.update(name='Companion OpenClaw Browser', key=identity['publicKey'])
        (extension / 'manifest.json').write_text(json.dumps(manifest, indent=2))
        (extension / 'runtime-config.json').write_text(json.dumps({'nativeBootstrapEnabled': False}))
        shutil.copy2(node, stage / 'node')
        (stage / 'node').chmod(0o500)
        files, extension_files = inventory(runtime), inventory(extension)
        source_patch = b''
        if source_build:
            source_patch = subprocess.check_output(['git', '-C', str(source_build), 'diff', '--binary', 'HEAD'])
            untracked = subprocess.check_output(['git', '-C', str(source_build), 'ls-files', '--others', '--exclude-standard', '-z']).split(b'\0')
            for name in filter(None, untracked):
                path = source_build / os.fsdecode(name)
                diff = subprocess.run(['git', 'diff', '--no-index', '--binary', '--', '/dev/null', str(path)], capture_output=True)
                if diff.returncode not in (0, 1):
                    raise ValueError('Could not capture source additions')
                source_patch += diff.stdout
        (stage / 'upstream-source.patch').write_bytes(source_patch)
        patch_hash = hashlib.sha256(source_patch).hexdigest()
        inputs = {'sourcePatchSHA256': patch_hash, 'packlistSHA256': packaging_hash, 'version': PIN_VERSION, 'commit': PIN_COMMIT, 'files': files,
                  'extensionFiles': extension_files, 'nodeSHA256': sha(stage / 'node')}
        release = hashlib.sha256(json.dumps(inputs, sort_keys=True).encode()).hexdigest()[:20]
        destination = base / 'releases' / release
        destination.parent.mkdir(mode=0o700, exist_ok=True)
        if destination.exists():
            if inventory(destination / 'runtime') != files or inventory(destination / 'extension') != extension_files:
                raise ValueError('An existing immutable release was modified')
            shutil.rmtree(stage)
        else:
            stage.rename(destination)
        stable_extension = base / 'extension'
        gateway, api, relay = ports
        metadata = {'version': 1, 'release': release, 'profile': 'chrome',
                    'upstreamVersion': PIN_VERSION, 'upstreamCommit': PIN_COMMIT,
                    'sourcePatchSHA256': patch_hash, 'packlistSHA256': packaging_hash,
                    'node': str(destination / 'node'), 'nodeSHA256': sha(destination / 'node'),
                    'runtimeRoot': str(destination / 'runtime'),
                    'packageRoot': str(destination / 'runtime/node_modules/openclaw'),
                    'stateRoot': str(service_root / 'state'), 'desktopLeasePath': str(desktop_lease),
                    'gatewayPort': gateway, 'apiPort': api, 'relayPort': relay, 'files': files,
                    'extension': {'path': str(stable_extension), 'id': identity['id'],
                                  'version': manifest['version'], 'files': extension_files}}
        inventory_path = destination / 'inventory.json'
        private_json(inventory_path, files)
        essential = ['node_modules/openclaw/openclaw.mjs', 'node_modules/openclaw/package.json', 'node_modules/openclaw/dist/build-info.json']
        metadata['files'] = {name: files[name] for name in essential if name in files}
        metadata['inventory'] = {'path': str(inventory_path), 'sha256': sha(inventory_path)}
        manifest_path = destination / 'manifest.json'
        private_json(manifest_path, metadata)
        descriptor = {'manifestPath': str(manifest_path), 'serviceRoot': str(service_root)}
        # Prepare complete bytes before changing the stable extension path.
        prepared = base / ('.extension-next-' + str(uuid.uuid4()))
        backup = base / 'extension.previous'
        old_descriptor = previous.read_bytes() if previous.exists() else None
        replaced = False
        published = False
        try:
            shutil.copytree(destination / 'extension', prepared)
            prepared.chmod(0o700)
            if inventory(prepared) != extension_files:
                raise ValueError('Prepared extension differs from its frozen release')
            if stable_extension.exists():
                if stable_extension.is_symlink() or not stable_extension.is_dir():
                    raise ValueError('Expected an owned extension directory')
                if backup.exists():
                    shutil.rmtree(backup)
                stable_extension.rename(backup)
                replaced = True
            prepared.rename(stable_extension)
            published = True
            private_json(previous, descriptor)
        except BaseException:
            # The desktop reservation excludes readers while exact prior state is restored.
            try:
                if published:
                    stable_extension.rename(prepared)
                if replaced:
                    backup.rename(stable_extension)
                if old_descriptor is not None:
                    private_write(previous, old_descriptor)
                elif previous.exists():
                    previous.unlink()
            except BaseException as error:
                raise PublicationRollbackUnconfirmed('Browser publication rollback unconfirmed; admission remains fenced') from error
            raise
        finally:
            if prepared.exists():
                shutil.rmtree(prepared)
        return dict(descriptor, release=release, extensionPath=str(stable_extension),
                    extensionId=identity['id'], qualified=False)
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base', type=Path, required=True)
    parser.add_argument('--runtime-install', type=Path, required=True)
    parser.add_argument('--node', type=Path, required=True)
    parser.add_argument('--desktop-lease', type=Path, required=True)
    parser.add_argument('--source-build', type=Path)
    parser.add_argument('--source-packlist', type=Path)
    args = parser.parse_args()
    for path in (args.base, args.runtime_install, args.node, args.desktop_lease):
        if not path.is_absolute():
            parser.error('Explicit absolute paths are required')
    if subprocess.check_output([str(args.node), '--version'], text=True).strip() != 'v24.22.1':
        parser.error('Use the recorded Node24.22.1 runtime for this qualification')
    print(json.dumps(provision(args.base, args.runtime_install, args.node, args.desktop_lease, args.source_build, args.source_packlist)))


if __name__ == '__main__':
    main()
