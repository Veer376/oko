"""Native source-build attestation must work with macOS system Python 3.9."""

import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location(
    "native_manifest_test", ROOT / "scripts/native_build_manifest.py"
)
MANIFEST = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MANIFEST)


class NativeBuildManifestTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root / "vendor/veer376-cua"
        self.source.mkdir(parents=True)

        def git(*args):
            return subprocess.check_output(
                ["git", "-C", str(self.source), *args], text=True
            ).strip()

        git("init", "-q")
        git("config", "user.name", "Fixture")
        git("config", "user.email", "fixture@example.invalid")
        git("remote", "add", "origin", "https://github.com/Veer376/cua.git")
        (self.source / "source.rs").write_text("fixed source\n")
        git("add", "source.rs")
        git("commit", "-qm", "baseline")
        self.commit = git("rev-parse", "HEAD")
        (self.root / "sources.lock.json").write_text(
            json.dumps(
                {
                    "sources": {
                        "native_driver": {
                            "repository": "https://github.com/Veer376/cua",
                            "commit": self.commit,
                            "patch": None,
                        }
                    }
                }
            )
        )
        self.binary = self.root / "build/native/release/cua-driver"
        self.binary.parent.mkdir(parents=True)
        self.binary.write_bytes(b"signed later; this is the raw executable" * 1024)
        root_patch = patch.object(MANIFEST, "ROOT", self.root)
        root_patch.start()
        self.addCleanup(root_patch.stop)

    def run_phase(self, phase):
        with patch.object(sys, "argv", ["native_build_manifest.py", phase]):
            MANIFEST.main()

    def test_begin_and_finish_attest_exact_source_and_binary(self):
        self.run_phase("--begin")
        self.run_phase("--finish")
        record = json.loads((self.root / "build/native/manifest.json").read_text())
        self.assertEqual(record["source"]["commit"], self.commit)
        self.assertEqual(
            record["binary_sha256"],
            hashlib.sha256(self.binary.read_bytes()).hexdigest(),
        )

    def test_modified_source_during_build_refuses_attestation(self):
        self.run_phase("--begin")
        (self.source / "source.rs").write_text("unreviewed edit\n")
        with self.assertRaises(SystemExit):
            self.run_phase("--finish")
        self.assertFalse((self.root / "build/native/manifest.json").exists())


if __name__ == "__main__":
    unittest.main()
