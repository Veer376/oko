"""Synthetic release/profile fixtures; never inspect the installed Companion."""

from __future__ import annotations

import hashlib
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location(
    "wrapper_release_gate", ROOT / "scripts/wrapper_release_gate.py"
)
assert SPEC and SPEC.loader
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)
QUALIFIED = "a" * 20
OLDER = "b" * 20


class WrapperReleaseGateTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="mvc-release-gate-")
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.profile = self.base / "connection.json"
        self.release = self.base / "releases" / QUALIFIED
        (self.release / "dist").mkdir(parents=True)
        self.server = self.release / "dist/server.js"
        self.server.write_text("// deterministic runtime fixture\n")
        self.data = {
            "version": 1,
            "provider": "upstream",
            "release": QUALIFIED,
            "runtime": str(self.release),
            "files": {"dist/server.js": hashlib.sha256(self.server.read_bytes()).hexdigest()},
        }
        self.save()

    def save(self) -> None:
        self.profile.write_text(json.dumps(self.data))

    def test_qualified_release_with_valid_bytes_is_accepted(self) -> None:
        result = gate.check_profile(self.profile, QUALIFIED)
        self.assertEqual(result["status"], "matched")
        self.assertTrue(result["runtimeManifestMatches"])

    def test_running_older_release_is_held_even_with_valid_manifest(self) -> None:
        result = gate.check_profile(self.profile, OLDER)
        self.assertEqual(result["status"], "mismatch")
        self.assertTrue(result["runtimeManifestMatches"])
        self.assertIn("installed_release_not_qualified_release", result["checks"])

    def test_byte_tamper_cannot_masquerade_as_qualified_release(self) -> None:
        self.server.write_text("// modified bytes\n")
        result = gate.check_profile(self.profile, QUALIFIED)
        self.assertEqual(result["status"], "invalid")
        self.assertIn("runtime_digest_mismatch", result["checks"])

    def test_profile_path_cannot_escape_the_verified_release(self) -> None:
        other = self.base / "another-release"
        other.mkdir()
        self.data["runtime"] = str(other)
        self.save()
        result = gate.check_profile(self.profile, QUALIFIED)
        self.assertEqual(result["status"], "invalid")
        self.assertIn("invalid_runtime_location", result["checks"])

    def test_symlinked_release_directory_cannot_escape_manifest_root(self) -> None:
        other = self.base / "outside-release"
        other.mkdir()
        (other / "dist").mkdir()
        (other / "dist/server.js").write_bytes(self.server.read_bytes())
        import shutil
        shutil.rmtree(self.release)
        self.release.symlink_to(other, target_is_directory=True)
        result = gate.check_profile(self.profile, QUALIFIED)
        self.assertEqual(result["status"], "invalid")
        self.assertIn("invalid_runtime_location", result["checks"])

    def test_corrupted_and_oversized_profiles_refuse(self) -> None:
        self.profile.write_text("{")
        self.assertEqual(gate.check_profile(self.profile, QUALIFIED)["status"], "invalid")
        self.profile.write_text(" " * (gate.MAX_PROFILE_BYTES + 1))
        self.assertIn("profile_too_large", gate.check_profile(self.profile, QUALIFIED)["checks"])

    def test_untrusted_release_identifiers_are_never_accepted(self) -> None:
        for text in ["../good", "not-a-sha", "a" * 21, "\n", "A" * 20]:
            with self.subTest(value=text[:16]):
                self.assertEqual(gate.check_profile(self.profile, text)["status"], "invalid")


if __name__ == "__main__":
    unittest.main()
