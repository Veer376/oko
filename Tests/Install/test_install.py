"""Every case of scripts/install.sh, on a pretend Mac.

The script runs unchanged. Around it, small stand-ins answer for GitHub, codesign, the running Oko, `open` and
`tccutil`, and note what they were asked. So nothing is downloaded, no real app is closed and no permission is
forgotten. A real installation is tried by .github/workflows/install.yml.

    pretend Mac/  bin/ the stand-ins   github/ what can be downloaded   Applications/   home/   asked.txt
"""

import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/install.sh"

STAND_INS = {
    # The page of the newest release, or a file of one release.
    "curl": """
        for last; do :; done
        out=""; while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
        [ ! -e "$MAC/offline" ] || exit 6
        case "$last" in
          */latest) printf 'https://example.test/releases/tag/v%s' "$(cat "$MAC/newest")" ;;
          *) echo "download $last" >> "$MAC/asked.txt"; cp "$MAC/github/$(basename "$last")" "$out" ;;
        esac""",
    # An app is "signed by the release key" when it holds the file `release-signature`.
    "codesign": 'for last; do :; done; [ -e "$last/Contents/release-signature" ]',
    # One Oko is open until it is asked to quit; a stubborn one stays.
    "osascript": """
        [ -e "$MAC/oko-is-open" ] || { echo 0; exit; }
        echo quit >> "$MAC/asked.txt"
        [ -e "$MAC/stubborn" ] || rm "$MAC/oko-is-open"
        echo 1""",
    "open": 'echo "open $1" >> "$MAC/asked.txt"',
    "tccutil": 'echo "tccutil $*" >> "$MAC/asked.txt"',
    "sleep": ":",
    "sw_vers": 'cat "$MAC/macos"',
    "sysctl": 'cat "$MAC/arm64"',
    "id": "echo 501",
}


def make_app(folder, version, bundle_id="com.withoko.oko", signed=True):
    contents = folder / "Oko.app/Contents"
    contents.mkdir(parents=True)
    info = {"CFBundleIdentifier": bundle_id}
    if version:
        info["CFBundleShortVersionString"] = version
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    if signed:
        (contents / "release-signature").touch()


class InstallTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.mac = Path(temporary.name)
        for folder in ("bin", "github", "Applications", "home/.Trash", "home/.oko", "tmp"):
            (self.mac / folder).mkdir(parents=True)
        for name, body in STAND_INS.items():
            path = self.mac / "bin" / name
            path.write_text(f"#!/bin/sh\n{body}\n")
            path.chmod(0o755)
        (self.mac / "home/.oko/chat").write_text("mine")
        (self.mac / "macos").write_text("15.6\n")
        (self.mac / "arm64").write_text("1\n")
        self.release("0.3.0")

    def release(self, version, **app):
        (self.mac / "newest").write_text(version)
        with tempfile.TemporaryDirectory() as folder:
            make_app(Path(folder), version, **app)
            archive = self.mac / "github/Oko.zip"
            subprocess.run(["ditto", "-c", "-k", "--keepParent", f"{folder}/Oko.app", archive], check=True)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        (self.mac / "github/Oko.zip.sha256").write_text(f"{digest}  Oko.zip\n")

    def install(self, **environment):
        result = subprocess.run(
            ["/bin/bash"], input=SCRIPT.read_text(), capture_output=True, text=True,   # As `curl … | bash` runs it.
            env={
                "PATH": f"{self.mac}/bin:/usr/bin:/bin:/usr/sbin:/sbin", "HOME": f"{self.mac}/home",
                "TMPDIR": f"{self.mac}/tmp", "MAC": str(self.mac),
                "OKO_APPLICATIONS": f"{self.mac}/Applications", **environment,
            },
        )
        self.assertEqual((self.mac / "home/.oko/chat").read_text(), "mine")
        self.assertEqual(os.listdir(self.mac / "tmp"), [], "Nothing is left behind")
        return result

    @property
    def asked(self):
        path = self.mac / "asked.txt"
        return path.read_text().splitlines() if path.exists() else []

    def installed_version(self):
        info = self.mac / "Applications/Oko.app/Contents/Info.plist"
        return plistlib.loads(info.read_bytes()).get("CFBundleShortVersionString") if info.exists() else None

    def assert_unchanged(self, result, version, message):
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(message, result.stderr)
        self.assertEqual(self.installed_version(), version)
        self.assertFalse([line for line in self.asked if line.startswith(("open", "tccutil"))])

    def test_a_mac_without_oko_gets_it(self):
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.installed_version(), "0.3.0")
        self.assertEqual(self.asked[-1], f"open {self.mac}/Applications/Oko.app")
        self.assertIn("/v0.3.0/Oko.zip", self.asked[0])

    def test_what_oko_sends_and_runs_is_said_before_anything_changes(self):
        for before in (None, "0.2.0"):
            with self.subTest(before):
                if before:
                    subprocess.run(["rm", "-r", self.mac / "Applications/Oko.app"], check=True)
                    make_app(self.mac / "Applications", before)
                said = self.install().stdout
                downloaded = said.index("Downloaded and checked")
                self.assertLess(said.index("a picture of your whole screen"), downloaded)
                self.assertLess(said.index("run commands on your Mac without asking first"), downloaded)

    def test_an_older_oko_is_closed_and_replaced_and_keeps_its_permissions(self):
        make_app(self.mac / "Applications", "0.2.0")
        (self.mac / "oko-is-open").touch()
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.installed_version(), "0.3.0")
        self.assertIn("quit", self.asked)
        self.assertFalse([line for line in self.asked if line.startswith("tccutil")])
        self.assertIn("Updated from 0.2.0 to 0.3.0", result.stdout)
        self.assertEqual(os.listdir(self.mac / "home/.Trash"), [])

    def test_the_newest_oko_only_opens(self):
        for version in ("0.3.0", "0.10.0"):
            with self.subTest(version):
                make_app(self.mac / "Applications", version)
                (self.mac / "asked.txt").unlink(missing_ok=True)
                self.assertEqual(self.install().returncode, 0)
                self.assertEqual(self.asked, [f"open {self.mac}/Applications/Oko.app"])
                self.assertEqual(self.installed_version(), version)
                subprocess.run(["rm", "-r", self.mac / "Applications/Oko.app"], check=True)

    def test_an_oko_with_another_signature_goes_to_the_trash_and_its_permissions_are_forgotten(self):
        for version in ("0.9.0", None):   # A newer number does not make it ours; a self-built one may have none.
            with self.subTest(version):
                (self.mac / "asked.txt").unlink(missing_ok=True)
                make_app(self.mac / "Applications", version, bundle_id="dev.oko.somebody", signed=False)
                result = self.install()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.installed_version(), "0.3.0")
                self.assertIn("tccutil reset All dev.oko.somebody", self.asked)
                self.assertIn("in the Trash", result.stdout)
                subprocess.run(["rm", "-r", self.mac / "Applications/Oko.app"], check=True)
        self.assertEqual(len(os.listdir(self.mac / "home/.Trash")), 2)

    def test_a_chosen_version_also_goes_back(self):
        make_app(self.mac / "Applications", "0.4.0")
        self.assertEqual(self.install(OKO_VERSION="0.3.0").returncode, 0)
        self.assertEqual(self.installed_version(), "0.3.0")

    def test_nothing_changes_when_something_is_wrong(self):
        make_app(self.mac / "Applications", "0.2.0")
        with self.subTest("no connection"):
            (self.mac / "offline").touch()
            self.assert_unchanged(self.install(), "0.2.0", "GitHub does not answer")
            (self.mac / "offline").unlink()
        with self.subTest("a damaged download"):
            (self.mac / "github/Oko.zip.sha256").write_text("0" * 64)
            self.assert_unchanged(self.install(), "0.2.0", "The download is damaged")
        with self.subTest("signed by somebody else"):
            self.release("0.3.0", signed=False)
            self.assert_unchanged(self.install(), "0.2.0", "not signed by Oko")
            self.release("0.3.0")
        with self.subTest("Oko does not close"):
            (self.mac / "oko-is-open").touch()
            (self.mac / "stubborn").touch()
            self.assert_unchanged(self.install(), "0.2.0", "Oko is still open")

    def test_a_mac_that_cannot_run_oko_is_told_why(self):
        (self.mac / "macos").write_text("14.7\n")
        self.assert_unchanged(self.install(), None, "macOS 14.7 is too old")
        (self.mac / "macos").write_text("15.0\n")
        (self.mac / "arm64").write_text("0\n")
        self.assert_unchanged(self.install(), None, "Intel")

    def test_a_download_of_the_script_that_breaks_off_runs_nothing(self):
        lines = SCRIPT.read_text().splitlines(keepends=True)
        for length in (len(lines) - 1, len(lines) // 2):
            subprocess.run(
                ["/bin/bash"], input="".join(lines[:length]), capture_output=True, text=True,
                env={"PATH": f"{self.mac}/bin:/usr/bin:/bin", "HOME": f"{self.mac}/home", "MAC": str(self.mac)},
            )
        self.assertEqual(self.asked, [])
        self.assertIsNone(self.installed_version())


if __name__ == "__main__":
    unittest.main()
