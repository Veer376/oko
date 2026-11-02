"""The native driver source can never drift to upstream or an unreviewed checkout."""

import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location(
    "prepare_fork_source", ROOT / "scripts/prepare-sources.py"
)
SOURCE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SOURCE)


class SourcePolicyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.repo = self.root / "vendor/veer376-cua"
        self.repo.mkdir(parents=True)
        self.git("init", "-q")
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        self.git("remote", "add", "origin", "https://github.com/Veer376/cua.git")
        (self.repo / "README.md").write_text("fixture\n")
        self.git("add", "README.md")
        self.git("commit", "-qm", "pinned source fixture")
        self.commit = self.git("rev-parse", "HEAD").strip()
        self.lock = self.root / "sources.lock.json"
        self.write_lock()
        root_patch = patch.object(SOURCE, "ROOT", self.root)
        root_patch.start()
        self.addCleanup(root_patch.stop)

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.repo), *args], text=True)

    def write_lock(self, **overrides):
        spec = {
            "repository": "https://github.com/Veer376/cua",
            "commit": self.commit,
            "ref": "refs/heads/companion/driver-baseline",
            "patch": None,
        }
        spec.update(overrides)
        self.lock.write_text(json.dumps({"sources": {"native_driver": spec}}))

    def test_correct_source_is_accepted_without_mutation(self):
        SOURCE.main()
        self.assertEqual(self.git("status", "--porcelain=v1").strip(), "")

    def test_upstream_repo_in_lock_is_refused(self):
        self.write_lock(repository="https://github.com/trycua/cua")
        with self.assertRaises(SystemExit):
            SOURCE.main()

    def test_other_origin_is_refused(self):
        self.git("remote", "set-url", "origin", "https://github.com/trycua/cua")
        with self.assertRaises(SystemExit):
            SOURCE.main()

    def test_mismatched_commit_is_refused(self):
        self.write_lock(commit="f" * 40)
        with self.assertRaises(SystemExit):
            SOURCE.main()

    def test_dirty_source_is_refused(self):
        (self.repo / "README.md").write_text("changed\n")
        with self.assertRaises(SystemExit):
            SOURCE.main()

    def test_hidden_untracked_source_is_refused(self):
        (self.repo / "extra.rs").write_text("test\n")
        with self.assertRaises(SystemExit):
            SOURCE.main()

    def test_legacy_shadow_patch_is_refused(self):
        self.write_lock(patch="native-identity.patch")
        with self.assertRaises(SystemExit):
            SOURCE.main()


if __name__ == "__main__":
    unittest.main()
