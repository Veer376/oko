"""scripts/setup.sh with stand-ins for Xcode, the keychain and the tools. Nothing is built or installed."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'scripts/setup.sh'
LOCAL = 'Configuration/Local.xcconfig'
JANE, WORK = 'JANE000001', 'WORK000002'
STAND_INS = {
    'sw_vers': 'echo 27.0.1',
    'sysctl': 'echo 1',
    'id': 'echo Jane.Doe',
    'df': 'printf "Filesystem 1G-blocks Used Available\\ndisk 460 1 ${FREE_GB:-50}\\n"',
    'xcodebuild': '[ "$1" != -version ] || echo "Xcode ${SDK:-27.3}"',
    'xcrun': 'echo "${SDK:-27.3}"',
    'xcodegen': 'if [ "$1" = --version ]; then echo "Version: 2.46.0"; else echo project${SWIFT_DETERMINISTIC_HASHING:+-in-fixed-order} >> steps; echo "${XCODEGEN_SAYS:-}"; fi',
    'node': 'if [ "$1" = --version ]; then echo v24.14.0; else echo /nvm/v24/bin/node; fi',
    'codesign': 'cat "$KEYCHAIN/installed" >&2',
    'security': 'cat "$KEYCHAIN/$1"',
}


def certificate(folder, team, number):
    """What `security` prints for one Apple Development certificate: its identity line and its body."""
    name, digest = f'Apple Development: jane@example.com (CERT00000{number})', str(number) * 40
    body = subprocess.run(['/usr/bin/openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', folder / 'key',
                           '-subj', f'/CN={name}/OU={team}/O=Jane'], check=True, capture_output=True, text=True).stdout
    return f'  {number}) {digest} "{name}"\n', f'SHA-256 hash: {"F" * 64}\nSHA-1 hash: {digest}\n{body}'


class SetupTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        shared = Path(temp.name).resolve()
        cls.certificates = {team: certificate(shared, team, n) for n, team in [(1, JANE), (2, WORK)]}
        # Shared, because macOS inspects every new program before its first run.
        cls.mac, cls.tools = shared / 'mac', shared / 'tools'
        for name, body in STAND_INS.items():
            program = (cls.tools if name in ('xcodegen', 'node') else cls.mac) / name
            program.parent.mkdir(exist_ok=True)
            program.write_text(f'#!/bin/sh\n{body}\n')
            program.chmod(0o755)

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name).resolve()
        self.keychain, self.root = self.temp / 'keychain', self.temp / 'oko'
        self.keychain.mkdir()
        self.checkout(self.root)
        self.keys(JANE)

    def checkout(self, root):
        for folder in ('scripts', 'Configuration', 'ComputerUse/scripts'): (root / folder).mkdir(parents=True, exist_ok=True)
        shutil.copy(SCRIPT, root / 'scripts')
        for name in ('bootstrap-build-tools', 'build-native'):
            (root / f'ComputerUse/scripts/{name}.sh').write_text(f'echo {name} >> steps\n')

    def keys(self, *teams):
        found = [self.certificates[team] for team in teams]
        (self.keychain / 'find-identity').write_text(''.join(line for line, _ in found) + f'     {len(found)} valid identities found\n')
        (self.keychain / 'find-certificate').write_text(''.join(body for _, body in found))

    def install(self, team, bundle_id):
        (self.keychain / 'installed').write_text(f'Identifier={bundle_id}\nAuthority=Apple Development\nTeamIdentifier={team}\n')

    def setup_oko(self, *flags, root=None, tools=True, **values):
        path = [self.mac, *([self.tools] if tools else []), '/usr/bin', '/bin']
        environment = {'PATH': ':'.join(map(str, path)), 'KEYCHAIN': str(self.keychain), 'HOME': str(self.temp), **values}
        return subprocess.run(['/bin/bash', (root or self.root) / 'scripts/setup.sh', *flags], env=environment, capture_output=True, text=True)

    def settings(self, root=None):
        lines = ((root or self.root) / LOCAL).read_text().splitlines()
        return dict(line.split(' = ') for line in lines if not line.startswith('//'))

    def assertStopped(self, result, *messages):
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        for message in messages: self.assertIn(message, result.stdout)
        self.assertIn('Nothing was changed', result.stdout)
        self.assertFalse((self.root / LOCAL).exists())
        self.assertFalse((self.root / 'steps').exists())

    def testOnlyCertificateSignsAndASecondRunKeepsTheFile(self):
        result = self.setup_oko()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.settings(), {'OKO_BUNDLE_ID': 'dev.oko.janedoe', 'DEVELOPMENT_TEAM': JANE, 'OKO_NODE': '/nvm/v24/bin/node'})
        self.assertEqual((self.root / 'steps').read_text().split(), ['project-in-fixed-order', 'bootstrap-build-tools', 'build-native'])
        (self.root / LOCAL).write_text('OKO_BUNDLE_ID = com.example.mine\nOKO_NODE = /mine/node\n')
        self.assertEqual(self.setup_oko('--team', WORK).returncode, 0)
        self.assertEqual(self.settings(), {'OKO_BUNDLE_ID': 'com.example.mine', 'OKO_NODE': '/mine/node'})

    def testSeveralCertificatesAreNeverGuessedBetween(self):
        self.keys(JANE, WORK)
        self.assertStopped(self.setup_oko(), 'Several certificates', JANE, WORK)
        self.assertStopped(self.setup_oko('--team', 'OTHER00003'), 'No Apple Development certificate of team OTHER00003')
        self.assertEqual(self.setup_oko('--team', WORK).returncode, 0)
        self.assertEqual(self.settings()['DEVELOPMENT_TEAM'], WORK)

    def testInstalledOkoKeepsItsIdentity(self):
        self.keys(JANE, WORK)
        self.install(WORK, 'com.example.installed')
        self.assertEqual(self.setup_oko().returncode, 0)
        self.assertEqual((self.settings()['DEVELOPMENT_TEAM'], self.settings()['OKO_BUNDLE_ID']), (WORK, 'com.example.installed'))

    def testInstalledOkoOfSomebodyElseIsIgnored(self):
        self.install(WORK, 'com.example.installed')
        self.assertEqual(self.setup_oko().returncode, 0)
        self.assertEqual((self.settings()['DEVELOPMENT_TEAM'], self.settings()['OKO_BUNDLE_ID']), (JANE, 'dev.oko.janedoe'))

    def testWithoutAnAccountThePersonDecides(self):
        self.keys()
        self.assertStopped(self.setup_oko(), 'No Apple Development certificate', '--no-account')
        self.assertEqual(self.setup_oko('--no-account').returncode, 0)
        self.assertEqual(self.settings(), {'OKO_BUNDLE_ID': 'dev.oko.janedoe', 'CODE_SIGN_IDENTITY': '-', 'OKO_NODE': '/nvm/v24/bin/node'})

    def testWorktreeTakesTheFileOfTheMainCheckout(self):
        def git(*arguments): subprocess.run(['/usr/bin/git', '-C', self.root, '-c', 'user.name=t', '-c', 'user.email=t', *arguments],
                                            check=True, capture_output=True)
        git('init'); git('commit', '--allow-empty', '-m', 'start')
        (self.root / LOCAL).write_text('OKO_BUNDLE_ID = com.example.main\nOKO_NODE = /mine/node\n')
        worktree = self.temp / 'worktree'
        git('worktree', 'add', str(worktree))
        self.checkout(worktree)
        self.assertEqual(self.setup_oko(root=worktree).returncode, 0)
        self.assertEqual((worktree / LOCAL).read_text(), (self.root / LOCAL).read_text())

    def testProjectThatWouldNotBuildIsNotCalledReady(self):
        result = self.setup_oko(XCODEGEN_SAYS='No "base" settings found')
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn('does not find its own settings files', result.stdout)
        self.assertNotIn('Ready', result.stdout)
        self.assertEqual((self.root / 'steps').read_text().split(), ['project-in-fixed-order'])

    def testEveryProblemIsNamedAtOnce(self):
        self.assertStopped(self.setup_oko(tools=False, SDK='26.5', FREE_GB='3'), 'Xcode 26.5 is too old',
                           'XcodeGen is missing', 'Node.js 18 or newer is missing', 'Only 3 GB free')


if __name__ == '__main__':
    unittest.main()
