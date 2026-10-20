import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class NativeRegressionRunnerTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name)
        (self.root / 'scripts').mkdir()
        (self.root / 'build').mkdir()
        self.runner = self.root / 'scripts/native-regression.py'
        shutil.copyfile(ROOT / 'scripts/native-regression.py', self.runner)
        # Keep the runner's real admission helper, confined to this fixture.
        gate = (ROOT / 'scripts/desktop_test_gate.py').read_text()
        gate = gate.replace('Path.home()', 'Path(' + repr(str(self.root)) + ')')
        (self.root / 'scripts/desktop_test_gate.py').write_text(gate)
        self.config = self.root / 'custom-config.json'
        self.config.write_text(json.dumps({
            'binaryPath': str(self.root / 'missing-helper'),
            'appPath': str(self.root / 'missing.app'),
            'homeDir': str(self.root / 'helper-home'),
            'socket': str(self.root / 'helper.sock'),
        }))

    def run_runner(self, *args):
        return subprocess.run([sys.executable, str(self.runner), '--config', str(self.config), *args], capture_output=True, text=True)

    def test_requires_explicit_run_without_creating_evidence_or_lock(self):
        result = self.run_runner()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / 'research').exists())
        self.assertFalse((self.root / 'build/native-comparison.lock').exists())

    def test_plan_propagates_custom_config_and_does_not_launch_or_create_evidence(self):
        result = self.run_runner('--plan')
        self.assertEqual(result.returncode, 0, result.stderr)
        plan = json.loads(result.stdout)
        self.assertEqual(len(plan['stages']), 16)
        for _, command, _ in plan['stages']:
            self.assertEqual(command[-2:], ['--config', str(self.config.resolve())])
        self.assertFalse((self.root / 'research').exists())
        self.assertFalse((self.root / 'build/native-comparison.lock').exists())

    def test_missing_inputs_fail_before_launch_retain_failure_and_release_owned_lock(self):
        result = self.run_runner('--run')
        self.assertEqual(result.returncode, 1, result.stderr)
        report = json.loads((self.root / 'research/native-regression.json').read_text())
        self.assertEqual(report['checks'], 0)
        self.assertIn('FileNotFoundError', report['failure'])
        self.assertTrue((Path(report['evidence']) / 'artifact-manifest.json').exists())
        self.assertFalse((self.root / 'build/native-comparison.lock').exists())

    def test_host_plan_uses_distinct_reports_and_only_real_host_stop_scenarios(self):
        result = self.run_runner('--plan', '--host-controlled')
        self.assertEqual(result.returncode, 0, result.stderr)
        plan = json.loads(result.stdout)
        self.assertTrue(plan['hostControlled'])
        self.assertEqual(len(plan['stages']), 11)
        for name, command, report in plan['stages']:
            self.assertTrue(name.startswith('stop-'))
            self.assertIn('--host-controlled', command)
            self.assertTrue(report.startswith('host-native-'))
            self.assertEqual(command[-2:], ['--config', str(self.config.resolve())])
        self.assertFalse((self.root / 'research').exists())


if __name__ == '__main__':
    unittest.main()
