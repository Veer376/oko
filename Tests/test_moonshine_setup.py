import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('moonshine_setup', Path(__file__).parents[1] / 'scripts/voice/setup-moonshine.py')
setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(setup)


class MoonshineSetupTests(unittest.TestCase):
    def test_complete_installation_verifies_without_loading_native_model(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            hashes = {}
            for name in setup.FILES:
                (root / name).write_bytes(name.encode())
                hashes[name] = hashlib.sha256(name.encode()).hexdigest()
            (root / 'installation.json').write_text(json.dumps(dict(
                sdk='0.1.5', revision=setup.REVISION, sha256=hashes)))
            self.assertTrue(setup.verify(root))
            (root / 'encoder.ort').write_bytes(b'changed')
            self.assertFalse(setup.verify(root))

    def test_partial_wrong_revision_and_empty_file_are_not_ready(self):
        with tempfile.TemporaryDirectory() as root:
            root = Path(root)
            self.assertFalse(setup.verify(root))
            (root / 'installation.json').write_text('{')
            self.assertFalse(setup.verify(root))
            for name in setup.FILES:
                (root / name).write_bytes(b'')
            (root / 'installation.json').write_text(json.dumps(dict(
                sdk='0.1.5', revision='different', sha256={})))
            self.assertFalse(setup.verify(root))


if __name__ == '__main__':
    unittest.main()
