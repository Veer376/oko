#!/usr/bin/env python3
"""Launch one frozen upstream REPL runtime. stdout is reserved for MCP."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import uuid


class BootstrapFailure(RuntimeError):
    pass


def digest(path):
    with Path(path).open('rb') as handle:
        value = hashlib.sha256()
        for chunk in iter(lambda: handle.read(1024 * 1024), b''):
            value.update(chunk)
        return value.hexdigest()


def absolute(value):
    if not isinstance(value, str) or not value or '\0' in value or not Path(value).is_absolute():
        raise BootstrapFailure('Expected an absolute path')
    return Path(value)


def private_profile(path, *, with_digest=False):
    path = absolute(str(path))
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd, 'rb') as stream:
            metadata = os.fstat(stream.fileno())
            if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid() or metadata.st_mode & 0o077 or not 0 < metadata.st_size <= 16 * 1024 * 1024:
                raise BootstrapFailure('Expected an owned private profile')
            raw = stream.read(16 * 1024 * 1024 + 1)
            if len(raw) > 16 * 1024 * 1024:
                raise BootstrapFailure('Profile limit exceeded')
    except OSError as error:
        raise BootstrapFailure('Private profile unavailable') from error
    value = json.loads(raw)
    if not isinstance(value, dict) or value.get('version') != 1 or value.get('provider') != 'upstream':
        raise BootstrapFailure('Unsupported profile')
    return (value, hashlib.sha256(raw).hexdigest()) if with_digest else value


def validate(profile):
    runtime = absolute(profile['runtime'])
    metadata = runtime.lstat()
    if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.getuid():
        raise BootstrapFailure('Invalid runtime ownership')
    files = profile['files']
    if not isinstance(files, dict) or not files or 'dist/server.js' not in files:
        raise BootstrapFailure('Missing runtime inventory')
    for relative, expected in files.items():
        child = Path(relative)
        if not relative or child.is_absolute() or '..' in child.parts or not re.fullmatch('[0-9a-f]{64}', expected):
            raise BootstrapFailure('Invalid runtime inventory')
        path = runtime / child
        if path.is_symlink() or not path.is_file() or digest(path) != expected:
            raise BootstrapFailure('Runtime integrity mismatch')
    for key in ('node', 'driver'):
        path = absolute(profile[key])
        if not path.is_file() or not os.access(path, os.X_OK) or digest(path) != profile[key + 'SHA256']:
            raise BootstrapFailure('Executable integrity mismatch')
    for key in ('home', 'desktopLease'):
        absolute(profile[key])
    selected = profile['selectedApps']
    if not isinstance(selected, list) or not all(isinstance(item, str) and re.fullmatch('[A-Za-z0-9_.-]+', item) for item in selected):
        raise BootstrapFailure('Invalid application scope')
    for key in ('chromeExecutable', 'chromeTokenFile', 'upstreamSocket', 'browserPairingRoot'):
        if key in profile:
            absolute(profile[key])
    if profile.get('browserMode') not in (None, 'paired', 'openclaw-api'):
        raise BootstrapFailure('Unsupported installed browser mode')
    if profile.get('browserMode') == 'paired' and 'browserPairingRoot' not in profile:
        raise BootstrapFailure('Paired browser root is required')
    if profile.get('browserMode') == 'paired' and 'chromeExecutable' in profile:
        raise BootstrapFailure('One browser provider must own the connection')
    if profile.get('browserMode') == 'openclaw-api':
        configured = profile.get('openclaw')
        if not isinstance(configured, dict) or set(configured) != {'manifestPath', 'serviceRoot'}:
            raise BootstrapFailure('Incomplete private browser configuration')
        for key in ('manifestPath', 'serviceRoot'):
            absolute(configured[key])
        if 'chromeExecutable' in profile:
            raise BootstrapFailure('One browser provider must own the connection')
    if 'configurationGeneration' in profile:
        try:
            uuid.UUID(profile['configurationGeneration'])
        except (ValueError, TypeError, AttributeError):
            raise BootstrapFailure('Invalid configuration generation')
    if ('chromeExecutable' in profile) != ('chromeTokenFile' in profile):
        raise BootstrapFailure('Incomplete browser configuration')
    if 'chromeProfileDirName' in profile and (not isinstance(profile['chromeProfileDirName'], str) or not profile['chromeProfileDirName'] or '\0' in profile['chromeProfileDirName']):
        raise BootstrapFailure('Invalid browser profile')
    return runtime


def boot_identity():
    return str(uuid.UUID(subprocess.check_output(['/usr/sbin/sysctl', '-n', 'kern.bootsessionuuid'], text=True).strip()))


def environment(profile, inherited, boot):
    # This allowlist excludes every legacy helper credential, authorization and
    # connection variable. Host policy and its inherited FD remain independent.
    env = {key: value for key, value in inherited.items() if key in ('HOME', 'USER', 'LOGNAME', 'PATH', 'TMPDIR', 'LANG')}
    for key, default in (('COMPANION_CUA_FOREGROUND', 'deny'), ('COMPANION_CUA_COORDINATES', 'deny')):
        value = inherited.get(key, default)
        if value not in ('allow', 'deny'):
            raise BootstrapFailure('Invalid host input policy')
        env[key] = value
    if 'COMPANION_CUA_HOST_FD' in inherited:
        fd = inherited['COMPANION_CUA_HOST_FD']
        if not fd.isdecimal() or not 3 <= int(fd) <= 1024:
            raise BootstrapFailure('Invalid host descriptor')
        os.fstat(int(fd))
        os.set_inheritable(int(fd), True)
        env['COMPANION_CUA_HOST_FD'] = fd
    env.update(COMPANION_CUA_NATIVE_PROVIDER='upstream',
               COMPANION_CUA_UPSTREAM_EXECUTABLE=profile['driver'],
               COMPANION_CUA_HOME=profile['home'],
               COMPANION_CUA_DESKTOP_LEASE=profile['desktopLease'],
               COMPANION_CUA_BOOT_SESSION_UUID=str(uuid.UUID(boot)),
               COMPANION_CUA_SELECTED_APPS=json.dumps(profile['selectedApps']),
               DO_NOT_TRACK='1', CUA_DRIVER_RS_TELEMETRY_ENABLED='0', CUA_DRIVER_RS_UPDATE_CHECK='false')
    if 'upstreamSocket' in profile:
        env['COMPANION_CUA_UPSTREAM_SOCKET'] = profile['upstreamSocket']
    if profile.get('browserMode') == 'paired':
        env.update(COMPANION_CUA_BROWSER_MODE='paired', COMPANION_CUA_BROWSER_PAIRING_ROOT=profile['browserPairingRoot'])
    elif profile.get('browserMode') == 'openclaw-api':
        env.update(COMPANION_CUA_BROWSER_MODE='openclaw-api',
                   COMPANION_CUA_OPENCLAW_MANIFEST=profile['openclaw']['manifestPath'],
                   COMPANION_CUA_OPENCLAW_SERVICE_ROOT=profile['openclaw']['serviceRoot'])
    elif 'chromeExecutable' in profile:
        env.update(COMPANION_CUA_BROWSER_MODE='existing', COMPANION_CUA_BROWSER_EXECUTABLE=profile['chromeExecutable'],
                   COMPANION_CUA_EXTENSION_TOKEN_FILE=profile['chromeTokenFile'])
        if 'chromeProfileDirName' in profile:
            env['COMPANION_CUA_CHROME_PROFILE'] = profile['chromeProfileDirName']
    return env


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--profile', required=True)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    profile, profile_hash = private_profile(args.profile, with_digest=True)
    runtime = validate(profile)
    if args.check:
        print(json.dumps({'provider': 'upstream', 'release': profile['release'], 'integrity': 'verified',
                          'selectedApps': profile['selectedApps'], 'browserConfigured': 'chromeExecutable' in profile or profile.get('browserMode') in ('paired', 'openclaw-api')}))
        return
    env = environment(profile, os.environ, boot_identity())
    env.update(COMPANION_CUA_CONNECTION_PROFILE=str(absolute(args.profile)),
               COMPANION_CUA_CONNECTION_PROFILE_SHA256=profile_hash)
    os.execve(profile['node'], [profile['node'], str(runtime / 'dist/server.js')], env)


def report():
    issue = dict(code='bootstrap_failure', phase='bootstrap', delivery='not_dispatched', cleanup='not_required',
                 recovery='repair_configuration', correlationID=str(uuid.uuid4()))
    fd = os.environ.get('COMPANION_CUA_HOST_FD', '')
    if fd.isdecimal() and 3 <= int(fd) <= 1024:
        try:
            os.write(int(fd), (json.dumps({'event': 'startup_failed', 'protocol': 1, 'error': issue}) + '\n').encode())
        except OSError:
            pass
    print(json.dumps({'computerUseError': issue}), file=sys.stderr)


if __name__ == '__main__':
    try:
        main()
    except Exception:
        report()
        sys.exit(1)
