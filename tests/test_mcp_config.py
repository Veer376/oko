import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class MCPConfigTests(unittest.TestCase):
    def generate(self, *args):
        # This Python interpreter is a real executable path sufficient for the renderer.
        return subprocess.run([sys.executable, str(ROOT / 'scripts/render-mcp-config.py'), '--node', sys.executable, *args], text=True, capture_output=True)

    def test_native_default_does_not_enable_personal_browser(self):
        result = self.generate()
        self.assertEqual(result.returncode, 0, result.stderr)
        env = json.loads(result.stdout)['mcpServers']['companion-computer-use']['env']
        self.assertNotIn('COMPANION_CUA_BROWSER_MODE', env)
        self.assertNotIn('COMPANION_CUA_EXTENSION_TOKEN_FILE', env)

    def test_existing_mode_references_token_path_without_reading_or_copying_contents(self):
        with tempfile.TemporaryDirectory() as folder:
            token_file = Path(folder) / 'chrome.env'
            sentinel = 'PRIVATE_TEST_VALUE_MUST_NOT_APPEAR'
            token_file.write_text(sentinel)
            result = self.generate('--browser-mode', 'existing', '--browser-executable', sys.executable, '--extension-token-file', str(token_file), '--chrome-profile', 'Profile 1')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn(sentinel, result.stdout + result.stderr)
            env = json.loads(result.stdout)['mcpServers']['companion-computer-use']['env']
            self.assertEqual(env['COMPANION_CUA_EXTENSION_TOKEN_FILE'], str(token_file.resolve()))
            self.assertEqual(env['COMPANION_CUA_CHROME_PROFILE'], 'Profile 1')
            self.assertEqual(token_file.read_text(), sentinel)

    def test_isolated_mode_omits_personal_authorization_and_ambiguous_modes_refuse(self):
        result = self.generate('--browser-mode', 'isolated', '--browser-executable', sys.executable)
        self.assertEqual(result.returncode, 0, result.stderr)
        env = json.loads(result.stdout)['mcpServers']['companion-computer-use']['env']
        self.assertNotIn('COMPANION_CUA_EXTENSION_TOKEN_FILE', env)
        for args in [('--browser-mode', 'existing'), ('--browser-executable', sys.executable), ('--chrome-profile', 'Default')]:
            self.assertNotEqual(self.generate(*args).returncode, 0)


if __name__ == '__main__':
    unittest.main()
