import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('upstream_install', ROOT / 'scripts/install-upstream-runtime.py')
INSTALL = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(INSTALL)
BOOT = INSTALL.BOOT


class UpstreamInstallationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.source = self.root / 'source'
        for directory in ('dist', 'node_modules/dependency', 'vendor/opensky/dist', 'vendor/cua', 'scripts'):
            (self.source / directory).mkdir(parents=True, exist_ok=True)
        for relative, content in {'dist/server.js': 'fixture-server', 'node_modules/dependency/index.js': 'dependency',
                                  'vendor/opensky/dist/index.js': 'sdk', 'vendor/opensky/package.json': '{}',
                                  'vendor/opensky/LICENSE': 'SDK license', 'vendor/cua/LICENSE.md': 'Cua license',
                                  'package.json': '{}', 'scripts/upstream-bootstrap.py': (ROOT / 'scripts/upstream-bootstrap.py').read_text()}.items():
            (self.source / relative).write_text(content)
        self.base = self.root / 'installed/upstream'
        self.node, self.driver = self.root / 'node', self.root / 'driver'
        for path in (self.node, self.driver):
            path.write_text('#!/bin/sh\nexit 0\n')
            path.chmod(0o700)

    def install(self, selected=None):
        return INSTALL.install(self.base, self.node, self.driver, selected, source=self.source)

    def profile(self):
        return BOOT.private_profile(self.base / 'connection.json')

    def test_freezes_dependencies_and_defaults_without_old_helper_or_browser_grants(self):
        result = self.install()
        profile = self.profile()
        runtime = BOOT.validate(profile)
        self.assertEqual(profile['selectedApps'], [])
        self.assertFalse(result['browserConfigured'])
        self.assertEqual((runtime / 'node_modules/opensky-cua/LICENSE').read_text(), 'SDK license')
        self.assertEqual((runtime / 'cua-LICENSE.md').read_text(), 'Cua license')
        self.assertEqual(profile['desktopLease'], str(self.root / 'desktop-control.lock'))
        self.assertEqual((self.base / 'connection.json').stat().st_mode & 0o777, 0o600)
        self.assertEqual((self.base / 'bootstrap.py').stat().st_mode & 0o777, 0o700)
        (self.source / 'dist/server.js').write_text('source changed')
        self.assertEqual((runtime / 'dist/server.js').read_text(), 'fixture-server')
        self.assertEqual(BOOT.validate(profile), runtime)

    def test_runtime_or_executable_tampering_fails_before_launch(self):
        self.install()
        profile = self.profile()
        server = Path(profile['runtime']) / 'dist/server.js'
        server.write_text('tampered')
        with self.assertRaises(BOOT.BootstrapFailure):
            BOOT.validate(profile)
        server.write_text('fixture-server')
        self.node.write_text('tampered executable')
        with self.assertRaises(BOOT.BootstrapFailure):
            BOOT.validate(profile)

    def test_private_profile_and_relative_inventory_paths_are_enforced(self):
        self.install()
        (self.base / 'connection.json').chmod(0o644)
        with self.assertRaises(BOOT.BootstrapFailure):
            self.profile()
        (self.base / 'connection.json').chmod(0o600)
        profile = self.profile()
        profile['files']['../outside'] = 'a' * 64
        with self.assertRaises(BOOT.BootstrapFailure):
            BOOT.validate(profile)

    def test_reinstall_preserves_only_explicit_upstream_browser_scope_and_checkpoint(self):
        self.install(['example.app'])
        profile = self.profile()
        profile.update(chromeExecutable='/Applications/Chrome.app/Chrome', chromeTokenFile='/private/browser-token',
                       chromeProfileDirName='Profile 1')
        (self.base / 'connection.json').write_text(json.dumps(profile))
        self.install()
        again = self.profile()
        self.assertEqual(again['selectedApps'], ['example.app'])
        self.assertEqual(again['chromeTokenFile'], '/private/browser-token')
        self.assertEqual(len(list((self.base / 'checkpoints').glob('*/connection.json'))), 1)

    def test_environment_preserves_exact_host_fd_and_policy_but_discards_old_authority(self):
        self.install()
        host, peer = socket.socketpair()
        self.addCleanup(host.close)
        self.addCleanup(peer.close)
        inherited = {'PATH': '/usr/bin:/bin', 'COMPANION_CUA_HOST_FD': str(host.fileno()),
                     'COMPANION_CUA_FOREGROUND': 'allow', 'COMPANION_CUA_COORDINATES': 'deny',
                     'COMPANION_CUA_PROFILE': '/old/profile', 'COMPANION_CUA_BOOTSTRAP': '/old/bootstrap',
                     'COMPANION_CUA_RELEASE': 'old', 'COMPANION_CUA_CONNECTION_MARKER': '/old/marker',
                     'UNRELATED_SECRET': 'never forwarded'}
        env = BOOT.environment(self.profile(), inherited, 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee')
        self.assertEqual(env['COMPANION_CUA_HOST_FD'], str(host.fileno()))
        self.assertTrue(os.get_inheritable(host.fileno()))
        self.assertEqual(env['COMPANION_CUA_FOREGROUND'], 'allow')
        self.assertEqual(env['COMPANION_CUA_COORDINATES'], 'deny')
        self.assertNotIn('COMPANION_CUA_PROFILE', env)
        self.assertNotIn('COMPANION_CUA_RELEASE', env)
        self.assertNotIn('UNRELATED_SECRET', env)
        self.assertNotIn('COMPANION_CUA_BROWSER_EXECUTABLE', env)
        self.assertEqual(env['COMPANION_CUA_NATIVE_PROVIDER'], 'upstream')
        self.assertEqual(env['COMPANION_CUA_SELECTED_APPS'], '[]')

    def test_launch_executes_frozen_server_with_environment_and_unchanged_host_fd(self):
        self.install()
        profile = self.profile()
        with patch.object(sys, 'argv', ['bootstrap', '--profile', str(self.base / 'connection.json')]), \
             patch.object(BOOT, 'boot_identity', return_value='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'), \
             patch.dict(os.environ, {'COMPANION_CUA_COORDINATES': 'allow'}, clear=True), \
             patch.object(BOOT.os, 'execve') as execute:
            BOOT.main()
        command, args, env = execute.call_args.args
        self.assertEqual(command, profile['node'])
        self.assertEqual(args, [profile['node'], str(Path(profile['runtime']) / 'dist/server.js')])
        self.assertEqual(env['COMPANION_CUA_COORDINATES'], 'allow')

    def test_real_bootstrap_reports_tamper_failure_over_inherited_host_channel(self):
        self.install()
        profile = self.profile()
        (Path(profile['runtime']) / 'dist/server.js').write_text('tampered')
        host, child = socket.socketpair()
        self.addCleanup(host.close)
        self.addCleanup(child.close)
        child_fd = child.fileno()
        result = subprocess.run([sys.executable, str(self.base / 'bootstrap.py'), '--profile', str(self.base / 'connection.json')],
                                env={**os.environ, 'COMPANION_CUA_HOST_FD': str(child_fd)}, pass_fds=(child_fd,),
                                capture_output=True, text=True, timeout=5)
        host.settimeout(2)
        issue = json.loads(host.recv(8192))
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, '')
        self.assertEqual(issue['event'], 'startup_failed')
        self.assertEqual(issue['error']['delivery'], 'not_dispatched')
        self.assertNotIn(str(self.base), result.stderr)

    def test_real_exec_keeps_host_channel_and_launch_policies(self):
        # Python acts as the disposable Node executable here; server.js is a
        # Python fixture so the real exec/descriptor boundary remains exercised.
        self.node = Path(sys.executable).resolve()
        (self.source / 'dist/server.js').write_text(
            "import json,os\n"
            "os.write(int(os.environ['COMPANION_CUA_HOST_FD']),json.dumps({"
            "'provider':os.environ['COMPANION_CUA_NATIVE_PROVIDER'],"
            "'coordinates':os.environ['COMPANION_CUA_COORDINATES'],"
            "'legacy':os.environ.get('COMPANION_CUA_PROFILE')}).encode()+b'\\n')\n")
        self.install()
        host, child = socket.socketpair()
        self.addCleanup(host.close)
        self.addCleanup(child.close)
        launcher = str(self.base / 'bootstrap.py')
        wrapper = ("import importlib.util; s=importlib.util.spec_from_file_location('b'," + repr(launcher) + ");"
                   "b=importlib.util.module_from_spec(s);s.loader.exec_module(b);"
                   "b.boot_identity=lambda:'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';b.main()")
        result = subprocess.run([sys.executable, '-c', wrapper, '--profile', str(self.base / 'connection.json')],
                                env={**os.environ, 'COMPANION_CUA_HOST_FD': str(child.fileno()),
                                     'COMPANION_CUA_COORDINATES': 'allow', 'COMPANION_CUA_PROFILE': '/old/profile'},
                                pass_fds=(child.fileno(),), capture_output=True, text=True, timeout=5)
        host.settimeout(2)
        value = json.loads(host.recv(8192))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(value, {'provider': 'upstream', 'coordinates': 'allow', 'legacy': None})


if __name__ == '__main__':
    unittest.main()
