import hashlib,importlib.util,json,socket,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
SPEC=importlib.util.spec_from_file_location('installed_bootstrap',Path(__file__).resolve().parents[1]/'scripts/installed-bootstrap.py')
BOOT=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(BOOT)
class InstalledBootstrapTests(unittest.TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name);self.home=self.root/'personal';self.home.mkdir();self.runtime=self.root/'runtime';self.runtime.mkdir();self.app=self.root/'helper.app';self.binary=self.app/'Contents/MacOS/opensky-driver';self.binary.parent.mkdir(parents=True);self.binary.write_bytes(b'fixture helper')
  (self.runtime/'native-manifest.json').write_text(json.dumps({'resources':{'apps':[]}}))
  self.profile={'helperApp':str(self.app),'helperSHA256':BOOT.digest(self.binary),'home':str(self.home),'runtime':str(self.runtime),'selectedApps':['fixture.app']}
  source={'resources':{'apps':[{'bundle_id':'fixture.app','launch':True,'windows':'all','terminate':'deny'}],'files':{'write':[{'dir':str(self.home/'clients'),'recursive':True}]}}}
  policy=json.dumps(source,sort_keys=True,indent=2)+'\n';(self.home/'selected-apps.json').write_text(policy)
  self.receipt={'pid':123,'policySHA256':hashlib.sha256(policy.encode()).hexdigest(),'helperSHA256':self.profile['helperSHA256']};self.write_receipt()
  self.sock=socket.socket(socket.AF_UNIX);self.sock.bind(str(self.home/'driver.sock'));self.addCleanup(self.sock.close)
  self.meta={'pid':123,'embedded':False,'contract_version':'0.8.0-opensky.1','tools_list_schema_version':'1'}
 def write_receipt(self):
  p=self.home/'launch.json';p.write_text(json.dumps(self.receipt));p.chmod(0o600)
 def test_current_endpoint_requires_matching_approved_pid_and_policy(self):
  with patch.object(BOOT,'exchange',return_value=self.meta),patch.object(BOOT.subprocess,'run') as run,patch.object(BOOT.subprocess,'check_output',return_value=str(self.binary)+'\n'):
   self.assertEqual(BOOT.launch(self.profile)[0],self.binary)
   self.assertEqual(len(run.call_args_list),1) # signature verification only
   self.receipt['pid']=999;self.write_receipt()
   with self.assertRaises(RuntimeError):BOOT.launch(self.profile)
 def test_scope_change_never_stops_a_connected_clients_helper(self):
  connections=self.home/'connections';connections.mkdir();(connections/'1.json').write_text('{}');self.profile['selectedApps']=['different.app']
  with patch.object(BOOT,'exchange',return_value=self.meta),patch.object(BOOT.subprocess,'run') as run:
   with self.assertRaisesRegex(RuntimeError,'retire all connected'):BOOT.launch(self.profile)
   self.assertEqual(len(run.call_args_list),1)
 def test_changed_helper_refuses_before_launch_or_probe(self):
  self.binary.write_bytes(b'changed')
  with patch.object(BOOT.subprocess,'run') as run,patch.object(BOOT,'exchange') as exchange:
   with self.assertRaisesRegex(RuntimeError,'approved release'):BOOT.launch(self.profile)
   run.assert_not_called();exchange.assert_not_called()
 def test_profile_refuses_public_modes_and_symlink(self):
  p=self.root/'profile';p.write_text('{}');p.chmod(0o644)
  with self.assertRaises(RuntimeError):BOOT.private(p)
  p.chmod(0o600);self.assertEqual(BOOT.private(p),{})
  link=self.root/'alias';link.symlink_to(p)
  with self.assertRaises(RuntimeError):BOOT.private(link)
if __name__=='__main__':unittest.main()

class DesktopCampaignGateTests(unittest.TestCase):
 def test_busy_owner_is_never_reaped_and_foreign_release_refuses(self):
  spec=importlib.util.spec_from_file_location('desktop_test_gate',Path(__file__).resolve().parents[1]/'scripts/desktop_test_gate.py');gate=importlib.util.module_from_spec(spec);spec.loader.exec_module(gate)
  with tempfile.TemporaryDirectory() as tmp,patch.object(gate,'path',return_value=Path(tmp)/'gate'):
   config={'homeDir':tmp+'/lab','socket':tmp+'/lab.sock'}
   gate.acquire('a',config)
   with self.assertRaises(RuntimeError):gate.acquire('b',config)
   with self.assertRaises(RuntimeError):gate.release('b')
   gate.release('a');gate.acquire('b',config);gate.release('b')
