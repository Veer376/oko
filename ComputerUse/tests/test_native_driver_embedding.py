"""Packaging contract tests; no signing, native process or desktop input."""

import hashlib
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
SPEC = importlib.util.spec_from_file_location(
    "driver_embedding", ROOT / "scripts/embed-native-driver.py"
)
EMBED = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(EMBED)


class NativeDriverEmbeddingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.build = self.root / "build/native"
        self.binary = self.build / "release/cua-driver"
        self.binary.parent.mkdir(parents=True)
        self.binary.write_bytes(b"fixture raw driver")
        self.source = {
            "repository": "https://github.com/Veer376/cua",
            "commit": "pinned",
        }
        self.manifest = {
            "source": self.source,
            "binary_sha256": hashlib.sha256(self.binary.read_bytes()).hexdigest(),
        }
        (self.build / "manifest.json").write_text(json.dumps(self.manifest))
        license_path = self.root / "vendor/veer376-cua/LICENSE.md"
        license_path.parent.mkdir(parents=True)
        license_path.write_text("Fixture license\n")
        self.helpers = self.root / "Oko.app/Contents/Helpers"
        self.resources = self.root / "Oko.app/Contents/Resources/CuaDriver"
        for name, value in [
            ("ROOT", self.root),
            ("source_identity", lambda: self.source),
        ]:
            context = patch.object(EMBED, name, value)
            context.start()
            self.addCleanup(context.stop)

    def embed(self, environment=None):
        EMBED.embed(self.build, self.helpers, self.resources, environment or {})

    def test_unsigned_packaging_preserves_raw_attestation_and_license(self):
        self.embed()
        record = json.loads((self.resources / "manifest.json").read_text())
        self.assertEqual(record["source"], self.source)
        self.assertEqual(
            record["bundled_binary_sha256"], self.manifest["binary_sha256"]
        )
        self.assertFalse(record["signed"])
        self.assertEqual(
            (self.helpers / "cua-driver").read_bytes(), self.binary.read_bytes()
        )
        self.assertEqual(
            (self.resources / "LICENSE.md").read_text(), "Fixture license\n"
        )
        self.assertEqual(
            json.loads((self.build / "manifest.json").read_text()), self.manifest
        )

    def test_changed_binary_and_wrong_source_do_not_replace_prior_build(self):
        self.embed()
        previous = (self.helpers / "cua-driver").read_bytes()
        self.binary.write_bytes(b"unattested")
        with self.assertRaises(ValueError):
            self.embed()
        self.assertEqual((self.helpers / "cua-driver").read_bytes(), previous)
        self.binary.write_bytes(previous)
        self.manifest["source"] = {"repository": "unreviewed", "commit": "wrong"}
        (self.build / "manifest.json").write_text(json.dumps(self.manifest))
        with self.assertRaises(ValueError):
            self.embed()
        self.assertEqual((self.helpers / "cua-driver").read_bytes(), previous)

    def test_signing_requires_resolved_identity(self):
        with self.assertRaises(ValueError):
            self.embed({"CODE_SIGNING_ALLOWED": "YES"})
        self.assertFalse(self.helpers.exists())

    def test_signing_changes_only_staged_binary_and_records_its_hash(self):
        # "-" is an ad hoc signature, for a builder with no Apple account.
        for identity in ["resolved-identity", "-"]:
            with self.subTest(identity=identity):
                self.check_signing(identity)

    def check_signing(self, identity):
        def signer(command, check):
            self.assertTrue(check)
            if "--sign" in command:
                self.assertEqual(command[command.index("--sign") + 1], identity)
                Path(command[-1]).write_bytes(b"fixture signed driver")

        with patch.object(EMBED.subprocess, "run", side_effect=signer) as run:
            self.embed(
                {
                    "CODE_SIGNING_ALLOWED": "YES",
                    "EXPANDED_CODE_SIGN_IDENTITY": identity,
                }
            )
        self.assertEqual(run.call_count, 2)
        record = json.loads((self.resources / "manifest.json").read_text())
        self.assertTrue(record["signed"])
        self.assertEqual(
            record["bundled_binary_sha256"],
            hashlib.sha256(b"fixture signed driver").hexdigest(),
        )
        self.assertEqual(
            record["binary_sha256"],
            hashlib.sha256(self.binary.read_bytes()).hexdigest(),
        )


if __name__ == "__main__":
    unittest.main()
