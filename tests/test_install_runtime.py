import importlib.util,json,sys,tempfile,time,unittest
from pathlib import Path
from unittest.mock import patch
SPEC=importlib.util.spec_from_file_location('install_runtime',Path(__file__).resolve().parents[1]/'scripts/install-runtime.py')
INSTALL=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(INSTALL)

class InstallationRecoveryTests(unittest.TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name);self.base=self.root/'installed';self.home=self.root/'personal';self.home.mkdir();self.app=self.root/'helper.app';binary=self.app/'Contents/MacOS/opensky-driver';binary.parent.mkdir(parents=True);binary.write_bytes(b'fixture')
  self.boot={'bootSessionUUID':'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee','bootStartedAt':time.time()+60}
 def invoke(self,boot,install):
  with patch.object(sys,'argv',['install','--root',str(self.base),'--app',str(self.app),'--node','/unused/node']),patch.object(INSTALL.BOOT,'verify_helper'),patch.object(INSTALL.BOOT,'boot_identity',return_value=boot),patch.object(INSTALL,'install',side_effect=install):INSTALL.main()
 def test_installation_archives_proven_old_reservations_under_shared_admission(self):
  connections=self.home/'connections';connections.mkdir(mode=0o700);marker=connections/'9999.json';marker.write_text('{"pid":9999}');marker.chmod(0o600);calls=[]
  def build(*args):
   owner=INSTALL.BOOT.private(self.root/'desktop-control.lock/owner.json');self.assertEqual(owner['bootSessionUUID'],self.boot['bootSessionUUID']);self.assertFalse(marker.exists());calls.append(True)
  self.invoke(self.boot,build);self.assertEqual(calls,[True]);self.assertFalse((self.root/'desktop-control.lock').exists());self.assertEqual(len(list((self.root/'checkpoints').glob('boot-recovery-*'))),1)
 def test_installation_refuses_current_boot_reservations_without_build_or_deletion(self):
  connections=self.home/'connections';connections.mkdir(mode=0o700);marker=connections/'9999.json';marker.write_text('{"pid":9999}');marker.chmod(0o600)
  with self.assertRaises(SystemExit):self.invoke({**self.boot,'bootStartedAt':time.time()-60},lambda *args:self.fail('must not build'))
  self.assertTrue(marker.exists());self.assertFalse((self.root/'desktop-control.lock').exists())
 def test_build_failure_releases_admission_and_preserves_existing_profile(self):
  self.base.mkdir();profile=self.base/'connection.json';profile.write_text('{"release":"old"}')
  with self.assertRaisesRegex(RuntimeError,'fixture'):self.invoke(self.boot,lambda *args:(_ for _ in ()).throw(RuntimeError('fixture')))
  self.assertEqual(json.loads(profile.read_text()),{'release':'old'});self.assertFalse((self.root/'desktop-control.lock').exists())

if __name__=='__main__':unittest.main()
