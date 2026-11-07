"""Native-only frozen installer: no browser or retired SDK dependencies."""

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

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
        # Synthetic fixture tests avoid installed macOS apps; real policy is
        # exercised separately against the actual signed local driver.
        for module in (BOOT, INSTALL.BOOT):
            verifier = patch.object(module, "verify_fork_driver")
            verifier.start()
            self.addCleanup(verifier.stop)
        self.source = self.root / "source"
        for folder in ("dist", "node_modules/acorn", "scripts", "vendor/veer376-cua"):
            (self.source / folder).mkdir(parents=True, exist_ok=True)
        (self.source / "dist/server.js").write_text("export {};\n")
        (self.source / "node_modules/acorn/index.js").write_text("export {};\n")
        (self.source / "package.json").write_text('{"name":"fixture"}\n')
        (self.source / "vendor/veer376-cua/LICENSE.md").write_text("upstream license\n")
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
        self.assertEqual(profile["driverRepository"], "https://github.com/Veer376/cua")
        self.assertEqual(profile["driverBundleID"], "com.trycua.driver.local")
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

    def test_explicit_browser_token_reaches_only_pinned_installed_cli(self):
        # Only this test's synthetic frozen release contains a Playwright CLI.
        # Other tests deliberately retain their native-only fixtures.
        mocked_cli = self.source / "node_modules/@playwright/mcp/cli.js"
        mocked_cli.parent.mkdir(parents=True)
        mocked_cli.write_text("/* test-only browser CLI fixture */\n")
        base = self.root / "browser-opt-in"
        result = INSTALL.install(base, self.node, self.driver, source=self.source)
        profile_path = Path(result["profile"])
        profile = json.loads(profile_path.read_text())
        self.assertNotIn("browserMode", profile)
        self.assertNotIn("chromeTokenFile", profile)
        self.assertIn("node_modules/@playwright/mcp/cli.js", profile["files"])
        token = "SYNTHETIC_ONLY_EXTENSION_TOKEN_0123456789"
        forwarded = BOOT.environment(profile, {
            "HOME": str(self.root),
            "COMPANION_OFFICIAL_PLAYWRIGHT_MODE": "extension",
            "COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME": "Default",
            "COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN": token,
            "COMPANION_OFFICIAL_PLAYWRIGHT_CLI": "/tmp/untrusted/cli.js",
        }, "123e4567-e89b-12d3-a456-426614174000")
        self.assertEqual(forwarded["COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN"], token)
        self.assertEqual(forwarded["COMPANION_OFFICIAL_PLAYWRIGHT_MODE"], "extension")
        self.assertEqual(forwarded["COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME"], "Default")
        self.assertEqual(forwarded["COMPANION_OFFICIAL_PLAYWRIGHT_CLI"],
                         str(Path(profile["runtime"]) / "node_modules/@playwright/mcp/cli.js"))
        self.assertNotIn(token, profile_path.read_text())
        self.assertNotIn(token, json.dumps(profile))
        manual = BOOT.environment(profile, {
            "HOME": str(self.root),
            "COMPANION_OFFICIAL_PLAYWRIGHT_MODE": "extension",
            "COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME": "Default",
        }, "123e4567-e89b-12d3-a456-426614174000")
        self.assertEqual(manual["COMPANION_OFFICIAL_PLAYWRIGHT_MODE"], "extension")
        self.assertEqual(manual["COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME"], "Default")
        self.assertNotIn("COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN", manual)
        self.assertEqual(manual["COMPANION_OFFICIAL_PLAYWRIGHT_CLI"],
                         str(Path(profile["runtime"]) / "node_modules/@playwright/mcp/cli.js"))
        for overrides in (
            {"COMPANION_OFFICIAL_PLAYWRIGHT_MODE": "isolated"},
            {"COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME": "Profile 3"},
            {"COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN": "spaces invalid"},
            {"COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN": ""},
        ):
            with self.subTest(overrides=list(overrides)):
                inherited = {
                    "HOME": str(self.root),
                    "COMPANION_OFFICIAL_PLAYWRIGHT_MODE": "extension",
                    "COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME": "Default",
                    "COMPANION_OFFICIAL_PLAYWRIGHT_EXTENSION_TOKEN": token,
                }
                inherited.update(overrides)
                with self.assertRaises(BOOT.BootstrapFailure):
                    BOOT.environment(profile, inherited, "123e4567-e89b-12d3-a456-426614174000")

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

    def test_diagnostic_checkpoint_requires_explicit_boolean_profile_opt_in(self):
        base = self.root / "private-checkpoint"
        baseline = INSTALL.install(base, self.node, self.driver, source=self.source)
        original = json.loads(Path(baseline["profile"]).read_text())
        self.assertNotIn("diagnosticCheckpoint", original)
        injected = BOOT.environment(original, {"HOME": str(self.root),
            "COMPANION_CUA_DIAGNOSTIC_CHECKPOINT": "1"},
            "123e4567-e89b-12d3-a456-426614174000")
        self.assertNotIn("COMPANION_CUA_DIAGNOSTIC_CHECKPOINT", injected)
        opted = INSTALL.install(base, self.node, self.driver, source=self.source,
                               diagnostic_checkpoint=True)
        profile = json.loads(Path(opted["profile"]).read_text())
        self.assertIs(profile["diagnosticCheckpoint"], True)
        self.assertEqual(BOOT.validate(profile), Path(profile["runtime"]))
        enabled = BOOT.environment(profile, {"HOME": str(self.root)},
            "123e4567-e89b-12d3-a456-426614174000")
        self.assertEqual(enabled["COMPANION_CUA_DIAGNOSTIC_CHECKPOINT"], "1")
        for bad in ("1", 1, None, [], {}):
            with self.subTest(bad=repr(bad)):
                with self.assertRaises(BOOT.BootstrapFailure):
                    BOOT.validate({**profile, "diagnosticCheckpoint": bad})
        restored = INSTALL.install(base, self.node, self.driver, source=self.source)
        self.assertNotIn("diagnosticCheckpoint", json.loads(Path(restored["profile"]).read_text()))


class ForkDriverPolicyTests(unittest.TestCase):
    """Independent production guards; synthetic installer tests mock only macOS binaries."""

    def test_official_driver_is_rejected_before_any_install_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            if not Path(
                "/Applications/CuaDriver.app/Contents/MacOS/cua-driver"
            ).exists():
                self.skipTest(
                    "Official driver not installed; path-rejection test covers policy"
                )
            node = root / "node"
            node.write_text("#!/bin/sh\nexit 0\n")
            node.chmod(0o700)
            base = root / "new-install"
            with self.assertRaises(INSTALL.BOOT.BootstrapFailure):
                INSTALL.install(
                    base,
                    node,
                    Path("/Applications/CuaDriver.app/Contents/MacOS/cua-driver"),
                )
            self.assertFalse(base.exists())

    def test_real_installer_refuses_wrong_source_before_mutating_target(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory) / "unchanged"
            with patch.object(
                INSTALL.SOURCE_IDENTITY,
                "source_identity",
                side_effect=SystemExit("wrong fork"),
            ):
                with patch.object(INSTALL.BOOT, "verify_fork_driver"):
                    with self.assertRaises(SystemExit):
                        INSTALL.install(
                            base,
                            Path("/usr/local/bin/node"),
                            Path(INSTALL.BOOT.FORK_DRIVER),
                        )
            self.assertFalse(base.exists())

    def test_other_driver_paths_are_rejected(self):
        for candidate in (
            "/Applications/CuaDriver.app/Contents/MacOS/cua-driver",
            "/tmp/fake/CuaDriverLocal.app/Contents/MacOS/cua-driver-local",
        ):
            with self.subTest(candidate=candidate):
                with self.assertRaises(BOOT.BootstrapFailure):
                    BOOT.verify_fork_driver(candidate)

    def test_wrong_source_identity_in_profile_is_rejected(self):
        case = UpstreamInstallTests(
            "test_installed_profile_keeps_native_scope_but_no_browser_configuration"
        )
        case.setUp()
        try:
            result = INSTALL.install(
                case.root / "private", case.node, case.driver, source=case.source
            )
            profile = json.loads(Path(result["profile"]).read_text())
            profile["driverRepository"] = "https://github.com/trycua/cua"
            with self.assertRaises(BOOT.BootstrapFailure):
                BOOT.validate(profile)
        finally:
            case.doCleanups()

    def test_installed_signed_local_driver_supports_select_text(self):
        driver = Path(BOOT.FORK_DRIVER)
        if not driver.exists():
            self.skipTest("No provisioned local fork driver on this host")
        BOOT.verify_fork_driver(driver)


if __name__ == "__main__":
    unittest.main()
