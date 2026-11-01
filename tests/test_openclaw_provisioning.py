import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('openclaw_provision', ROOT / 'scripts/provision-openclaw.py')
P = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(P)


class OpenClawProvisioningTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.base = self.root / 'private-browser'
        self.installed = self.root / 'original-install'
        self.package = self.installed / 'node_modules/openclaw'
        extension = self.package / 'extensions/browser/chrome-extension'
        for path in [self.package / 'dist', extension / 'modules']:
            path.mkdir(parents=True)
        (self.package / 'dist/build-info.json').write_text(json.dumps({'version': P.PIN_VERSION, 'commit': P.PIN_COMMIT}))
        (self.package / 'openclaw.mjs').write_text('fixture CLI')
        (self.installed / 'package-lock.json').write_text('{"fixture":true}')
        (extension / 'manifest.json').write_text('{"manifest_version":3,"name":"Upstream","version":"2.3.0"}')
        (extension / 'modules/runtime-config.js').write_text('export const fixture=true;')
        (extension / 'runtime-config.json').write_text('{"nativeBootstrapEnabled":true}')
        self.node = self.root / 'node'
        self.node.write_text('fixture node')
        self.node.chmod(0o700)
        self.desktop = self.root / 'desktop-control.lock'
        self.identity = patch.object(P, 'extension_identity', return_value={'publicKey': 'fixture-public-key', 'id': 'a' * 32})
        self.identity.start()
        self.addCleanup(self.identity.stop)

    def provision(self):
        return P.provision(self.base, self.installed, self.node, self.desktop)

    def test_freezes_matching_private_runtime_and_distinct_manual_only_extension_without_selection(self):
        original = P.inventory(self.installed)
        result = self.provision()
        manifest = json.loads(Path(result['manifestPath']).read_text())
        self.assertFalse(result['qualified'])
        self.assertEqual(manifest['upstreamCommit'], P.PIN_COMMIT)
        self.assertEqual(P.inventory(self.installed), original)
        extension = Path(result['extensionPath'])
        self.assertEqual(json.loads((extension / 'runtime-config.json').read_text()), {'nativeBootstrapEnabled': False})
        self.assertEqual(json.loads((extension / 'manifest.json').read_text())['key'], 'fixture-public-key')
        self.assertEqual(extension.stat().st_mode & 0o777, 0o700)
        self.assertEqual(Path(result['manifestPath']).stat().st_mode & 0o777, 0o600)
        self.assertFalse(Path(result['manifestPath'] + '.qualification.json').exists())
        self.assertFalse((self.base / 'connection.json').exists())
        self.assertFalse((Path(result['serviceRoot']) / 'owner').exists())
        self.assertEqual(P.inventory(Path(manifest['runtimeRoot'])), json.loads(Path(manifest['inventory']['path']).read_text()))
        self.assertEqual(P.sha(Path(manifest['inventory']['path'])), manifest['inventory']['sha256'])

    def test_reprovision_preserves_ports_extension_identity_and_immutable_release(self):
        first = self.provision()
        a = json.loads(Path(first['manifestPath']).read_text())
        second = self.provision()
        b = json.loads(Path(second['manifestPath']).read_text())
        self.assertEqual(first['manifestPath'], second['manifestPath'])
        self.assertEqual(a, b)
        self.assertEqual(first['extensionId'], second['extensionId'])

    def test_busy_desktop_or_service_is_never_replaced(self):
        self.desktop.mkdir()
        with self.assertRaisesRegex(ValueError, 'Retire active'):
            self.provision()
        self.desktop.rmdir()
        (self.base / 'service/owner').mkdir()
        with self.assertRaisesRegex(ValueError, 'Retire active'):
            self.provision()

    def test_publication_holds_exact_desktop_admission_through_copy_and_releases(self):
        copy = P.shutil.copytree
        observed = []

        def copying(*args, **kwargs):
            owner = json.loads((self.desktop / 'owner.json').read_text())
            self.assertEqual(owner['kind'], 'browser-provisioning')
            self.assertEqual((self.desktop / 'owner.json').stat().st_mode & 0o777, 0o600)
            with self.assertRaises(FileExistsError):
                self.desktop.mkdir()
            observed.append(owner['token'])
            return copy(*args, **kwargs)

        with patch.object(P.shutil, 'copytree', side_effect=copying):
            self.provision()
        self.assertTrue(observed)
        self.assertEqual(len(set(observed)), 1)
        self.assertFalse(self.desktop.exists())

    def test_failed_copy_releases_only_its_exact_admission(self):
        with patch.object(P.shutil, 'copytree', side_effect=OSError('fixture copy failed')):
            with self.assertRaisesRegex(OSError, 'fixture copy failed'):
                self.provision()
        self.assertFalse(self.desktop.exists())

    def test_failed_stable_copy_preserves_the_complete_previous_installation(self):
        first = self.provision()
        old_descriptor = (self.base / 'descriptor.json').read_bytes()
        old_extension = P.inventory(Path(first['extensionPath']))
        (self.package / 'openclaw.mjs').write_text('new candidate')
        copy = P.shutil.copytree

        def copying(source, target, *args, **kwargs):
            if Path(target).name.startswith('.extension-next-'):
                raise OSError('stable preparation failed')
            return copy(source, target, *args, **kwargs)

        with patch.object(P.shutil, 'copytree', side_effect=copying):
            with self.assertRaisesRegex(OSError, 'stable preparation failed'):
                self.provision()
        self.assertEqual((self.base / 'descriptor.json').read_bytes(), old_descriptor)
        self.assertEqual(P.inventory(Path(first['extensionPath'])), old_extension)
        self.assertFalse(self.desktop.exists())

    def test_failed_descriptor_publication_rolls_back_exact_extension_and_bytes(self):
        first = self.provision()
        old_descriptor = (self.base / 'descriptor.json').read_bytes()
        old_extension = P.inventory(Path(first['extensionPath']))
        (self.package / 'openclaw.mjs').write_text('new candidate')
        (self.package / 'extensions/browser/chrome-extension/modules/runtime-config.js').write_text('new extension')
        publish = P.private_json

        def publishing(path, value):
            if path == self.base / 'descriptor.json':
                publish(path, value)
                raise OSError('descriptor acknowledgement lost')
            return publish(path, value)

        with patch.object(P, 'private_json', side_effect=publishing):
            with self.assertRaisesRegex(OSError, 'descriptor acknowledgement lost'):
                self.provision()
        self.assertEqual((self.base / 'descriptor.json').read_bytes(), old_descriptor)
        self.assertEqual(P.inventory(Path(first['extensionPath'])), old_extension)
        self.assertFalse(self.desktop.exists())
        self.assertEqual(list(self.base.glob('.extension-next-*')), [])

    def test_failed_rollback_retains_its_desktop_fence(self):
        self.provision()
        (self.package / 'openclaw.mjs').write_text('new candidate')
        publish = P.private_json
        write = P.private_write

        def publishing(path, value):
            if path == self.base / 'descriptor.json':
                publish(path, value)
                raise OSError('publication acknowledgement lost')
            return publish(path, value)

        def writing(path, contents):
            if path == self.base / 'descriptor.json':
                # The first descriptor publication also calls this helper; count exact writes.
                writing.count += 1
                if writing.count == 2:
                    raise OSError('restoration unavailable')
            return write(path, contents)

        writing.count = 0
        with patch.object(P, 'private_json', side_effect=publishing), patch.object(P, 'private_write', side_effect=writing):
            with self.assertRaisesRegex(P.PublicationRollbackUnconfirmed, 'remains fenced'):
                self.provision()
        self.assertTrue(self.desktop.exists())
        owner = json.loads((self.desktop / 'owner.json').read_text())
        self.assertEqual(owner['kind'], 'browser-provisioning')

    def test_packaged_dist_uses_npm_members_and_rejects_dependency_links(self):
        source = self.root / 'source'
        (source / 'dist').mkdir(parents=True)
        (source / 'dist/entry.js').write_text('runtime')
        (source / 'dist/build-info.json').write_text('{}')
        (source / 'dist/extra-development-file').write_text('not distributed')
        packlist = self.root / 'packlist.json'
        members = [{'path': 'dist/entry.js', 'size': 7}, {'path': 'dist/build-info.json', 'size': 2}]
        packlist.write_text(json.dumps([{'name': 'openclaw', 'version': P.PIN_VERSION, 'files': members}]))
        target = self.root / 'packaged-dist'
        digest = P.copy_packaged_dist(source, target, packlist)
        self.assertEqual(set(P.inventory(target)), {'entry.js', 'build-info.json'})
        self.assertEqual(digest, P.sha(packlist))
        for unsafe in ['dist/../outside', 'dist/node_modules/duplicate.js', 'dist/entry.js']:
            packlist.write_text(json.dumps([{'name': 'openclaw', 'version': P.PIN_VERSION, 'files': members + [{'path': unsafe, 'size': 0}]}]))
            with self.assertRaisesRegex(ValueError, 'Unsafe or duplicate'):
                P.copy_packaged_dist(source, self.root / 'other', packlist)
        (source / 'dist/entry.js').unlink()
        (source / 'dist/entry.js').symlink_to(source / 'dist/build-info.json')
        packlist.write_text(json.dumps([{'name': 'openclaw', 'version': P.PIN_VERSION, 'files': members}]))
        with self.assertRaisesRegex(ValueError, 'dependency links'):
            P.copy_packaged_dist(source, self.root / 'linked', packlist)

    def test_unmatched_version_or_missing_manual_capability_refuses(self):
        (self.package / 'dist/build-info.json').write_text('{"version":"different"}')
        with self.assertRaisesRegex(ValueError, 'tested upstream'):
            self.provision()
        (self.package / 'dist/build-info.json').write_text(json.dumps({'version': P.PIN_VERSION, 'commit': P.PIN_COMMIT}))
        (self.package / 'extensions/browser/chrome-extension/modules/runtime-config.js').unlink()
        with self.assertRaisesRegex(ValueError, 'manual-only'):
            self.provision()

    def test_modified_existing_release_is_not_silently_reused(self):
        first = self.provision()
        manifest = json.loads(Path(first['manifestPath']).read_text())
        (Path(manifest['packageRoot']) / 'openclaw.mjs').write_text('changed')
        with self.assertRaisesRegex(ValueError, 'immutable release'):
            self.provision()


if __name__ == '__main__':
    unittest.main()
