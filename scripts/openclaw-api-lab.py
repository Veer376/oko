#!/usr/bin/env python3
"""Disposable public-API trials. Installs nothing; never changes the default backend."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

PIN_VERSION = '2026.10.8'
PIN_COMMIT = 'dc2523e5a5c7a309517fd7fa834add938231d526'
REPO = Path(__file__).resolve().parent.parent


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def private_json(path, value):
    with path.open('x') as stream:
        os.chmod(path, 0o600)
        json.dump(value, stream, indent=2)


def ports():
    # Startup still validates binding; a collision fails this trial rather than reusing a server.
    while True:
        with socket.socket() as first:
            first.bind(('127.0.0.1', 0))
            port = first.getsockname()[1]
            if port > 65533:
                continue
            try:
                with socket.socket() as second:
                    second.bind(('127.0.0.1', port + 2))
                    return port, port + 2
            except OSError:
                continue


def stop_owned(process):
    if process.poll() is None:
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=12)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait(timeout=5)
    return process.returncode


def trial(args, parent, scenario, preserved, index):
    root = parent / f'{index:02d}-{scenario}'
    root.mkdir(mode=0o700)
    gateway_port, api_port = ports()
    token = secrets.token_hex(32)
    token_file = root / 'api-token'
    token_file.write_text(token)
    token_file.chmod(0o600)
    config = {
        'gateway': {'mode': 'local', 'bind': 'loopback', 'port': gateway_port,
                    'auth': {'mode': 'token', 'token': token}},
        'browser': {'enabled': True, 'defaultProfile': 'chrome',
                    'profiles': {'chrome': {'driver': 'extension', 'cdpPort': args.relay_port}},
                    'extensionRelay': {'allowLegacyAuth': False},
                    'ssrfPolicy': {'allowedHostnames': ['127.0.0.1', 'localhost']}},
        'discovery': {'mdns': {'mode': 'off'}}, 'cron': {'enabled': False}}
    config_path = root / 'openclaw.json'
    private_json(config_path, config)
    env = dict(os.environ, OPENCLAW_STATE_DIR=str(root / 'state'),
               OPENCLAW_CONFIG_PATH=str(config_path),
               OPENCLAW_OAUTH_DIR=str(args.relay_state / 'credentials'),
               OPENCLAW_EAGER_BROWSER_CONTROL_SERVER='1', OPENCLAW_NO_RESPAWN='1')
    result = {'scenario': scenario, 'root': str(root), 'status': 'not_started'}
    with (root / 'gateway.log').open('x') as log:
        os.chmod(log.name, 0o600)
        gateway = subprocess.Popen([str(args.node), str(args.package_dir / 'openclaw.mjs'),
                                    'gateway', 'run', '--port', str(gateway_port),
                                    '--bind', 'loopback', '--allow-unconfigured'],
                                   env=env, stdout=log, stderr=log, start_new_session=True)
        session = dict(root=str(root), pid=gateway.pid, gatewayPort=gateway_port,
                       apiPort=api_port, baseURL=f'http://127.0.0.1:{api_port}',
                       tokenFile=str(token_file), package=str(args.package_dir), node=str(args.node),
                       version=PIN_VERSION, commit=PIN_COMMIT, preservedSHA256=preserved)
        private_json(root / 'session.json', session)
        worker = None
        try:
            deadline = time.monotonic() + 35
            while True:
                if gateway.poll() is not None:
                    raise RuntimeError('Owned Gateway exited before readiness; inspect private gateway.log')
                request = urllib.request.Request(session['baseURL'] + '/?profile=chrome',
                                                 headers={'Authorization': 'Bearer ' + token})
                try:
                    with urllib.request.urlopen(request, timeout=3) as response:
                        status = json.load(response)
                    if status.get('driver') != 'extension' or status.get('attachOnly') is not True:
                        raise RuntimeError('Expected attach-only extension profile')
                    if status.get('running') and status.get('cdpReady'):
                        break
                except (urllib.error.URLError, TimeoutError):
                    pass
                if time.monotonic() >= deadline:
                    raise RuntimeError('Owned API/paired extension readiness not established')
                time.sleep(0.25)
            with (root / 'acceptance.log').open('x') as output:
                os.chmod(output.name, 0o600)
                worker = subprocess.Popen([str(args.node), 'scripts/openclaw-api-acceptance.mjs', '--run'],
                    cwd=REPO, env=dict(os.environ, COMPANION_OPENCLAW_SESSION=str(root / 'session.json'),
                        COMPANION_OPENCLAW_SCENARIO=scenario, COMPANION_OPENCLAW_OWNED_SERVICE='1'),
                    stdout=output, stderr=output, start_new_session=True)
                result['exitCode'] = worker.wait(timeout=140)
            lines = (root / 'acceptance.log').read_text().splitlines()
            report = next((json.loads(line) for line in reversed(lines) if line.startswith('{"root":')), None)
            if report is None:
                raise RuntimeError('Acceptance report unavailable; inspect private acceptance.log')
            result.update(status='completed', report=report['root'] + '/report.json',
                          checks=len(report['checks']), failure=report.get('failure'),
                          partialFailures=report.get('partialFailures'),
                          fixtureCleanupConfirmed=report.get('fixtureCleanupConfirmed'),
                          hostCleanup=report.get('hostCleanup'))
        except Exception as error:
            result.update(status='failed', failure=str(error))
        finally:
            if worker is not None:
                result['workerExitCode'] = stop_owned(worker)
            result['ownedGatewayExitCode'] = stop_owned(gateway)
            token_file.unlink(missing_ok=True)
            config['gateway']['auth']['token'] = '[RETIRED]'
            config_path.write_text(json.dumps(config, indent=2))
            result['preservedFilesUnchanged'] = all(digest(Path(path)) == value for path, value in preserved.items())
            result['ownedProcessStopped'] = gateway.poll() is not None
            result['ownedListenersClosed'] = []
            for port in (gateway_port, api_port):
                with socket.socket() as probe:
                    probe.settimeout(1)
                    result['ownedListenersClosed'].append(probe.connect_ex(('127.0.0.1', port)) != 0)
            private_json(root / 'result.json', result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', action='store_true', required=True)
    parser.add_argument('--package-dir', type=Path, required=True)
    parser.add_argument('--node', type=Path, required=True)
    parser.add_argument('--relay-state', type=Path, required=True)
    parser.add_argument('--relay-port', type=int, required=True)
    parser.add_argument('--scenario', action='append', choices=['normal', 'dialog', 'download', 'download-api', 'frame', 'stop'])
    args = parser.parse_args()
    if not 1024 <= args.relay_port <= 65535:
        parser.error('An explicit existing loopback relay port is required')
    args.package_dir = args.package_dir.resolve(strict=True)
    args.node = args.node.resolve(strict=True)
    args.relay_state = args.relay_state.resolve(strict=True)
    build = json.loads((args.package_dir / 'dist/build-info.json').read_text())
    if build.get('version') != PIN_VERSION or build.get('commit') != PIN_COMMIT:
        parser.error('This experiment is qualified only for the recorded release/commit')
    preserved = {str(path): digest(path) for path in [args.relay_state / 'openclaw.json',
                 args.relay_state / 'credentials/browser-extension-relay.secret']}
    parent = Path(tempfile.mkdtemp(prefix='companion-openclaw-api-lab-', dir='/private/tmp'))
    results = []
    for index, scenario in enumerate(args.scenario or ['normal', 'dialog', 'download', 'stop']):
        result = trial(args, parent, scenario, preserved, index)
        results.append(result)
        print(json.dumps(result), flush=True)
    private_json(parent / 'summary.json', results)
    print('LAB_SUMMARY ' + str(parent / 'summary.json'), flush=True)
    return int(any(r.get('exitCode') != 0 or not r.get('preservedFilesUnchanged') for r in results))


if __name__ == '__main__':
    raise SystemExit(main())
