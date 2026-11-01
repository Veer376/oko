import base64
import importlib.util
import io
import json
import os
from pathlib import Path
import select
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import uuid

ROOT = Path(__file__).resolve().parents[1]

def load(name, file):
    spec = importlib.util.spec_from_file_location(name, ROOT / 'scripts' / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

HOST = load('browser_host', 'browser-native-host.py')
INSTALL = load('browser_install', 'install-browser-extension.py')


class BrowserNativeHostTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='companion-browser-host-')
        self.base = Path(self.temporary.name)
        self.root = self.base / 'pairing'; self.root.mkdir(mode=0o700)
        self.registry = self.root / 'connections'; self.registry.mkdir(mode=0o700)
        self.profile = str(uuid.uuid4())
        self.extension_id = 'a' * 32
        self.origin = 'chrome-extension://' + self.extension_id + '/'
        self.path = self.root / 'config.json'
        self.value = dict(version=1, extensionId=self.extension_id, pairedProfileId=None, pairingUntil=time.time() + 600, root=str(self.root))
        HOST.replace_private(self.path, self.value)

    def tearDown(self):
        self.temporary.cleanup()

    def registration(self, **fields):
        identifier = str(uuid.uuid4())
        value = dict(version=1, id=identifier, endpoint='ws://127.0.0.1:12345/extension/' + 'x' * 43, secret='s' * 43, pid=os.getpid(), extensionId=self.extension_id)
        value.update(fields)
        target = self.registry / (identifier + '.json')
        HOST.replace_private(target, value)
        return target, value

    def paired(self):
        HOST.pair(self.path, self.origin, self.profile)
        return HOST.Host(self.path, self.origin)

    def read_packet(self, process, timeout=4):
        deadline = time.monotonic() + timeout
        def exact(size):
            output = b''
            while len(output) < size:
                remaining = deadline - time.monotonic()
                self.assertGreater(remaining, 0, 'Native host response timed out')
                ready, _, _ = select.select([process.stdout], [], [], remaining)
                self.assertTrue(ready, 'Native host response timed out')
                data = os.read(process.stdout.fileno(), size - len(output))
                self.assertTrue(data, 'Native host exited before framed reply')
                output += data
            return output
        size = struct.unpack('<I', exact(4))[0]
        self.assertLessEqual(size, HOST.MAX_FRAME)
        return json.loads(exact(size))

    def process(self):
        return subprocess.Popen([sys.executable, str(ROOT / 'scripts/browser-native-host.py'), '--config', str(self.path), self.origin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def test_exact_sender_and_private_profile_required(self):
        HOST.Host(self.path, self.origin)
        for origin in ['https://example.test/', 'chrome-extension://' + 'b' * 32 + '/', self.origin + 'extra']:
            with self.assertRaises(HOST.InvalidRecord): HOST.Host(self.path, origin)
        self.path.chmod(0o644)
        with self.assertRaises(HOST.InvalidRecord): HOST.Host(self.path, self.origin)

    def test_symlink_and_public_root_refuse(self):
        link = self.root / 'link.json'; link.symlink_to(self.path)
        with self.assertRaises(OSError): HOST.config(link)
        self.root.chmod(0o755)
        with self.assertRaises(HOST.InvalidRecord): HOST.config(self.path)

    def test_explicit_pairing_window_and_profile_identity(self):
        self.assertEqual(HOST.pair(self.path, self.origin, 'wrong'), 'invalid_request')
        self.assertEqual(HOST.pair(self.path, self.origin, self.profile, now=self.value['pairingUntil'] + 1), 'pairing_closed')
        self.assertEqual(HOST.pair(self.path, self.origin, self.profile), 'paired')
        self.assertEqual(HOST.config(self.path)['pairingUntil'], 0)
        self.assertEqual(HOST.pair(self.path, self.origin, self.profile), 'paired')
        self.assertEqual(HOST.pair(self.path, self.origin, str(uuid.uuid4())), 'profile_mismatch')

    def test_hello_never_pairs_and_tickets_require_paired_profile(self):
        self.registration()
        host = HOST.Host(self.path, self.origin)
        self.assertEqual(host.receive({'type':'hello', 'version':1, 'profileId':self.profile}), [{'type':'status','code':'not_paired'}])
        self.assertIsNone(HOST.config(self.path)['pairedProfileId'])
        self.assertEqual(host.poll(), [])
        reply = host.receive({'type':'pair','profileId':self.profile})
        self.assertEqual(reply[0]['code'], 'paired')
        self.assertEqual(len(reply[1]['connections']), 1)
        self.assertEqual(host.receive({'type':'hello','profileId':str(uuid.uuid4())}), [{'type':'status','code':'profile_mismatch'}])

    def test_registration_validation_and_no_foreign_deletion(self):
        valid, item = self.registration()
        self.registration(endpoint='ws://192.168.0.1:1234/extension/' + 'x' * 43)
        self.registration(endpoint='ws://127.0.0.1:1234/extension/' + 'x' * 43 + '?secret=x')
        self.registration(endpoint='ws://user@127.0.0.1:1234/extension/' + 'x' * 43)
        self.registration(secret='bad')
        self.registration(extensionId='b' * 32)
        self.registration(id=str(uuid.uuid4()))
        self.registration(pid=True)
        self.registration(pid=99999999)
        public, _ = self.registration(); public.chmod(0o644)
        symlink = self.registry / (str(uuid.uuid4()) + '.json'); symlink.symlink_to(valid)
        before = set(self.registry.iterdir())
        self.assertEqual(HOST.connections(self.value), [{'id':item['id'], 'endpoint':item['endpoint'], 'secret':item['secret']}])
        self.assertEqual(set(self.registry.iterdir()), before)

    def test_mutated_registrations_emit_changes_without_repeating_tickets(self):
        host = self.paired()
        first = host.receive({'type':'hello','profileId':self.profile})
        self.assertEqual(first[0]['connections'], [])
        self.assertEqual(host.poll(), [])
        target, _ = self.registration()
        self.assertEqual(len(host.poll()[0]['connections']), 1)
        self.assertEqual(host.poll(), [])
        target.unlink()
        self.assertEqual(host.poll()[0]['connections'], [])

    def test_config_changes_revoke_ticket_delivery(self):
        host = self.paired(); self.registration()
        self.assertEqual(len(host.receive({'type':'hello','profileId':self.profile})[0]['connections']), 1)
        changed = HOST.config(self.path); changed['pairedProfileId'] = str(uuid.uuid4()); HOST.replace_private(self.path, changed)
        self.assertEqual(host.poll(), [{'type':'status','code':'profile_mismatch'}])

    def test_unknown_messages_do_not_expose_connections(self):
        host = self.paired(); self.registration()
        for message in [None, [], {'type':'hello','profileId':self.profile,'extra':'ignored?'}, {'type':'command','profileId':self.profile}, {'type':'hello','profileId':self.profile,'version':2}, {'type':'hello','profileId':self.profile,'version':True}]:
            self.assertEqual(host.receive(message), [{'type':'status','code':'invalid_request'}])

    def test_real_framing_hello_poll_and_eof(self):
        self.paired()
        child = self.process()
        try:
            hello = HOST.packet({'type':'hello','version':1,'profileId':self.profile})
            child.stdin.write(hello[:3]); child.stdin.flush()
            time.sleep(.02)
            self.assertFalse(select.select([child.stdout], [], [], 0)[0])
            child.stdin.write(hello[3:]); child.stdin.flush()
            self.assertEqual(self.read_packet(child)['connections'], [])
            self.registration()
            self.assertEqual(len(self.read_packet(child)['connections']), 1)
            child.stdin.close(); self.assertEqual(child.wait(timeout=3), 0)
            self.assertEqual(child.stderr.read(), b'')
        finally:
            if child.poll() is None: child.kill(); child.wait()
            child.stdout.close(); child.stderr.close()

    def test_invalid_frame_limits_malformed_json_and_truncation(self):
        for payload in [struct.pack('<I', HOST.MAX_FRAME + 1), struct.pack('<I', 0), struct.pack('<I', 5) + b'{bad}', struct.pack('<I', 20) + b'partial']:
            child = self.process()
            try:
                child.stdin.write(payload); child.stdin.flush(); child.stdin.close()
                self.assertEqual(self.read_packet(child)['code'], 'invalid_request')
                self.assertEqual(child.wait(timeout=3), 0)
                self.assertEqual(child.stderr.read(), b'')
            finally:
                if child.poll() is None: child.kill(); child.wait()
                child.stdout.close(); child.stderr.close()

    def notification_process(self, failure=None):
        # A 30-second fallback scan makes these tests discriminate notifications
        # from the ordinary one-second polling path without a tight timing bound.
        self.paired()
        code = 'import runpy,sys; ns=runpy.run_path(sys.argv[1]); '
        if failure == 'setup':
            code += 'ns["serve"].__globals__["RegistryWakeup"]=lambda host: (sys.stderr.write("watcher_test_fault\\n"),(_ for _ in ()).throw(OSError("unavailable"))); '
        elif failure == 'drain':
            code += 'ns["RegistryWakeup"].drain=lambda self: (sys.stderr.write("watcher_test_fault\\n"),(_ for _ in ()).throw(OSError("unavailable"))); '
        code += 'ns["serve"](ns["Host"](sys.argv[2],sys.argv[3]),sys.stdin.buffer,sys.stdout.buffer,interval=' + ('.05' if failure else '30') + ')'
        child = subprocess.Popen([sys.executable, '-c', code, str(ROOT / 'scripts/browser-native-host.py'), str(self.path), self.origin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        child.wakeup_failure = failure
        child.stdin.write(HOST.packet({'type':'hello','profileId':self.profile})); child.stdin.flush()
        self.assertEqual(self.read_packet(child)['connections'], [])
        return child

    def finish_notification_process(self, child):
        try:
            child.stdin.close()
            self.assertEqual(child.wait(timeout=3), 0)
            self.assertEqual(child.stderr.read(), b'watcher_test_fault\n' if child.wakeup_failure else b'')
        finally:
            if child.poll() is None: child.kill(); child.wait()
            child.stdout.close(); child.stderr.close()

    @unittest.skipUnless(hasattr(select, 'kqueue'), 'macOS kqueue required')
    def test_directory_notifications_deliver_complete_ticket_and_removal_before_poll(self):
        child = self.notification_process()
        try:
            target, item = self.registration()
            self.assertEqual(self.read_packet(child)['connections'][0]['id'], item['id'])
            target.unlink()
            self.assertEqual(self.read_packet(child)['connections'], [])
        finally: self.finish_notification_process(child)

    @unittest.skipUnless(hasattr(select, 'kqueue'), 'macOS kqueue required')
    def test_notifications_rearm_when_registry_appears_and_is_replaced(self):
        self.registry.rmdir()
        child = self.notification_process()
        try:
            self.registry.mkdir(mode=0o700)
            _, first = self.registration()
            self.assertEqual(self.read_packet(child)['connections'][0]['id'], first['id'])
            self.registry.rename(self.root / 'old-connections')
            self.registry.mkdir(mode=0o700)
            _, second = self.registration()
            deadline = time.monotonic() + 4
            while True:
                message = self.read_packet(child, timeout=max(.1, deadline-time.monotonic()))
                if message['connections']:
                    self.assertEqual(message['connections'][0]['id'], second['id'])
                    break
        finally: self.finish_notification_process(child)

    @unittest.skipUnless(hasattr(select, 'kqueue'), 'macOS kqueue required')
    def test_configuration_revocation_wakes_and_revalidates_profile(self):
        child = self.notification_process()
        try:
            changed = HOST.config(self.path); changed['pairedProfileId'] = str(uuid.uuid4()); HOST.replace_private(self.path, changed)
            self.assertEqual(self.read_packet(child), {'type':'status','code':'profile_mismatch'})
        finally: self.finish_notification_process(child)

    def test_notification_setup_failure_retains_periodic_scan(self):
        child = self.notification_process(failure='setup')
        try:
            _, item = self.registration()
            self.assertEqual(self.read_packet(child)['connections'][0]['id'], item['id'])
        finally: self.finish_notification_process(child)

    @unittest.skipUnless(hasattr(select, 'kqueue'), 'macOS kqueue required')
    def test_notification_drain_failure_closes_watcher_and_retains_scan(self):
        child = self.notification_process(failure='drain')
        try:
            target, item = self.registration()
            self.assertEqual(self.read_packet(child)['connections'][0]['id'], item['id'])
            target.unlink()
            self.assertEqual(self.read_packet(child)['connections'], [])
        finally: self.finish_notification_process(child)

    def extension(self):
        directory = self.base / 'extension'; directory.mkdir()
        key = base64.b64encode(bytes(range(128))).decode()
        (directory / 'manifest.json').write_text(json.dumps({'manifest_version':3,'key':key}))
        return directory

    def test_installer_dry_run_is_non_mutating_and_derives_stable_identity(self):
        extension = self.extension(); root = self.base / 'installed'; hosts = self.base / 'chrome hosts'
        first = INSTALL.install(extension, root, hosts, dry_run=True)
        second = INSTALL.build_plan(extension, root, hosts)
        self.assertEqual(first['extensionId'], second['extensionId'])
        self.assertRegex(first['extensionId'], '^[a-p]{32}$')
        self.assertFalse(root.exists()); self.assertFalse(hosts.exists())

    def test_installer_uses_frozen_host_exact_origin_and_explicit_pairing(self):
        extension = self.extension(); root = self.base / "installed's path"; hosts = self.base / 'hosts'
        result = INSTALL.install(extension, root, hosts, now=100)
        value = HOST.config(root / 'config.json'); self.assertEqual(value['pairingUntil'], 0)
        result = INSTALL.install(extension, root, hosts, enable_pairing=True, now=100)
        self.assertEqual(HOST.config(root / 'config.json')['pairingUntil'], 700)
        manifest = HOST.read_private(Path(result['manifest']))
        self.assertEqual(manifest['allowed_origins'], ['chrome-extension://' + result['extensionId'] + '/'])
        self.assertEqual(manifest['path'], str(root / 'native-host'))
        self.assertTrue(os.access(manifest['path'], os.X_OK))
        command = [manifest['path'], manifest['allowed_origins'][0]]
        process = subprocess.run(command, input=b'', stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=3)
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertEqual(process.stdout, b'')
        self.assertTrue(Path(result['checkpoint']).joinpath('config.json').exists())
        self.assertTrue(INSTALL.check(extension, root, hosts)['installed'])

    def test_installer_preserves_existing_profile_and_prior_configuration(self):
        extension = self.extension(); root = self.base / 'installed'; hosts = self.base / 'hosts'
        first = INSTALL.install(extension, root, hosts, enable_pairing=True)
        origin = 'chrome-extension://' + first['extensionId'] + '/'
        self.assertEqual(HOST.pair(root / 'config.json', origin, self.profile), 'paired')
        prior = (root / 'config.json').read_bytes()
        second = INSTALL.install(extension, root, hosts)
        self.assertEqual(HOST.config(root / 'config.json')['pairedProfileId'], self.profile)
        self.assertEqual((Path(second['checkpoint'])/'config.json').read_bytes(), prior)

    def test_installer_refuses_foreign_manifest_and_identity_change(self):
        extension = self.extension(); root = self.base / 'installed'; hosts = self.base / 'hosts'
        result = INSTALL.install(extension, root, hosts)
        manifest = Path(result['manifest']); original = HOST.read_private(manifest); original['path'] = '/private/foreign'; HOST.replace_private(manifest, original)
        before = (root / 'config.json').read_bytes()
        with self.assertRaises(ValueError): INSTALL.install(extension, root, hosts)
        self.assertEqual((root/'config.json').read_bytes(), before)
        original['path'] = result['launcher']; HOST.replace_private(manifest, original)
        (extension/'manifest.json').write_text(json.dumps({'manifest_version':3, 'key':base64.b64encode(bytes(range(127))).decode()}))
        with self.assertRaises(ValueError): INSTALL.install(extension, root, hosts)
        self.assertEqual((root/'config.json').read_bytes(), before)

    def test_installer_failure_restores_prior_outputs(self):
        extension = self.extension(); root = self.base / 'installed'; hosts = self.base / 'hosts'
        result = INSTALL.install(extension, root, hosts)
        paths = [root/'config.json', root/'native-host', Path(result['manifest'])]
        prior = {p:(p.read_bytes(), stat.S_IMODE(p.stat().st_mode)) for p in paths}
        original = INSTALL.HOST.replace_private
        def fail_manifest(path, value):
            if path == Path(result['manifest']):
                raise OSError('simulated manifest failure')
            return original(path, value)
        with patch.object(INSTALL.HOST, 'replace_private', side_effect=fail_manifest):
            with self.assertRaises(OSError): INSTALL.install(extension, root, hosts, enable_pairing=True)
        self.assertEqual({p:(p.read_bytes(), stat.S_IMODE(p.stat().st_mode)) for p in paths}, prior)

    def test_installer_refuses_tampered_frozen_host(self):
        extension = self.extension(); root = self.base / 'installed'; hosts = self.base / 'hosts'
        result = INSTALL.install(extension, root, hosts)
        Path(result['hostScript']).write_text('tampered')
        before = (root/'config.json').read_bytes()
        with self.assertRaises(ValueError): INSTALL.install(extension, root, hosts)
        self.assertEqual((root/'config.json').read_bytes(), before)


if __name__ == '__main__':
    unittest.main()
