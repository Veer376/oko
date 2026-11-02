"""Native-only frozen installer: no browser or retired SDK dependencies."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


BOOT = load("native_bootstrap_test", "scripts/upstream-bootstrap.py")
INSTALL = load("native_install_test", "scripts/install-upstream-runtime.py")


class UpstreamInstallTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root / "source"
        for folder in ("dist", "node_modules/acorn", "scripts", "vendor/cua"):
            (self.source / folder).mkdir(parents=True, exist_ok=True)
        (self.source / "dist/server.js").write_text("export {};\n")
        (self.source / "node_modules/acorn/index.js").write_text("export {};\n")
        (self.source / "package.json").write_text('{"name":"fixture"}\n')
        (self.source / "vendor/cua/LICENSE.md").write_text("upstream license\n")
        (self.source / "scripts/upstream-bootstrap.py").write_text(
            (ROOT / "scripts/upstream-bootstrap.py").read_text()
        )
        self.node = self.root / "node"
        self.driver = self.root / "driver"
        for exe in (self.node, self.driver):
            exe.write_text("#!/bin/sh\nexit 0\n")
            exe.chmod(0o700)

    def test_frozen_bundle_contains_only_native_runtime_dependencies(self):
        stage = self.root / "stage"
        stage.mkdir()
        INSTALL.freeze(self.source, stage)
        self.assertTrue((stage / "dist/server.js").exists())
        self.assertTrue((stage / "node_modules/acorn/index.js").exists())
        self.assertTrue((stage / "cua-LICENSE.md").exists())
        self.assertFalse((stage / "vendor/opensky").exists())
        self.assertFalse((stage / "node_modules/opensky-cua").exists())
        self.assertFalse((stage / "browser-extension-provenance").exists())

    def test_installed_profile_keeps_native_scope_but_no_browser_configuration(self):
        base = self.root / "private"
        result = INSTALL.install(
            base,
            self.node,
            self.driver,
            selected=["com.apple.TextEdit"],
            source=self.source,
        )
        profile = json.loads(Path(result["profile"]).read_text())
        self.assertEqual(profile["provider"], "upstream")
        self.assertEqual(profile["selectedApps"], ["com.apple.TextEdit"])
        self.assertFalse(result["browserConfigured"])
        self.assertFalse(
            any(x in profile for x in ("browserMode", "openclaw", "chromeTokenFile"))
        )
        self.assertEqual(BOOT.validate(profile), Path(profile["runtime"]))
        environment = BOOT.environment(
            profile, {"HOME": str(self.root)}, "123e4567-e89b-12d3-a456-426614174000"
        )
        self.assertEqual(environment["COMPANION_CUA_NATIVE_PROVIDER"], "upstream")
        self.assertEqual(environment["COMPANION_CUA_RELEASE"], profile["release"])
        self.assertFalse(
            any(
                k.startswith("COMPANION_CUA_BROWSER") or "OPENCLAW" in k
                for k in environment
            )
        )
        self.assertEqual(environment["COMPANION_CUA_COORDINATES"], "deny")
        # Reinstall must not migrate legacy browser fields even if the old profile contains them.
        profile["browserMode"] = "openclaw-api"
        profile["openclaw"] = {"manifestPath": "/tmp/none", "serviceRoot": "/tmp/none"}
        Path(result["profile"]).write_text(json.dumps(profile))
        second = INSTALL.install(base, self.node, self.driver, source=self.source)
        fresh = json.loads(Path(second["profile"]).read_text())
        self.assertNotIn("browserMode", fresh)
        self.assertNotIn("openclaw", fresh)
        self.assertEqual(fresh["selectedApps"], ["com.apple.TextEdit"])

    def test_bootstrap_rejects_injected_browser_profile(self):
        base = self.root / "private"
        result = INSTALL.install(
            base, self.node, self.driver, selected=[], source=self.source
        )
        profile = json.loads(Path(result["profile"]).read_text())
        for field in ("browserMode", "chromeExecutable", "openclaw"):
            with self.subTest(field=field):
                changed = dict(profile, **{field: "unexpected"})
                with self.assertRaises(BOOT.BootstrapFailure):
                    BOOT.validate(changed)


if __name__ == "__main__":
    unittest.main()
