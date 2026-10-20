import hashlib,importlib.util,json,socket,tempfile,unittest,subprocess,os,threading
from pathlib import Path
from unittest.mock import patch
SPEC=importlib.util.spec_from_file_location('installed_bootstrap',Path(__file__).resolve().parents[1]/'scripts/installed-bootstrap.py')
BOOT=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(BOOT)
class InstalledBootstrapTests(unittest.TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name);self.home=self.root/'personal';self.home.mkdir();self.runtime=self.root/'runtime';self.runtime.mkdir();self.app=self.root/'helper.app';self.binary=self.app/'Contents/MacOS/opensky-driver';self.binary.parent.mkdir(parents=True);self.binary.write_bytes(b'fixture helper')
  (self.runtime/'native-manifest.json').write_text(json.dumps({'version':3,'resources':{'apps':[]}}))
  self.profile={'helperApp':str(self.app),'helperSHA256':BOOT.digest(self.binary),'home':str(self.home),'runtime':str(self.runtime),'selectedApps':['fixture.app']}
  source={'version':3,'resources':{'apps':[{'bundle_id':'fixture.app','launch':True,'windows':'all','terminate':'deny'}],'files':{'write':[{'dir':str(self.home/'clients'),'recursive':True}]}}}
  policy=json.dumps(source,sort_keys=True,indent=2)+'\n';(self.home/'selected-apps.json').write_text(policy)
  self.receipt={'pid':123,'policySHA256':hashlib.sha256(policy.encode()).hexdigest(),'helperSHA256':self.profile['helperSHA256']};self.write_receipt()
  self.endpoint=self.home/'driver.sock';self.bind()
  self.meta={'pid':123,'embedded':False,'contract_version':'0.8.0-opensky.1','tools_list_schema_version':'1'}
  self.auth={'companion_lifecycle_version':2,'daemon_pid':123,'authorization_suspended':False,'permission_mode_valid':True,'user_policy_valid':True,'managed_policy_valid':True,'capability_manifest_valid':True,'capability_manifest_approved_at_startup':True,'capability_manifest':{'sha256':BOOT.policy_identity(self.home/'selected-apps.json'),'lifetime_state':'valid','deny_count':0}}
  self.inventory={'lifecycle_version':1,'count':0,'sessions':[],'unresolved_cleanup':0};self.permissions={'accessibility':True,'screen_recording':True};self.stops=0
 def bind(self):
  sock=socket.socket(socket.AF_UNIX);sock.bind(str(self.endpoint));self.addCleanup(sock.close)
 def write_receipt(self):
  p=self.home/'launch.json';p.write_text(json.dumps(self.receipt));p.chmod(0o600)
 def exchange(self,path,message):
  self.auth['macos_permissions']=self.permissions
  return {'metadata':self.meta,'authorization_status':self.auth,'sessions_list':self.inventory,'retire_if_quiescent':{'retired':True,'cleanup':'confirmed','daemon_pid':self.meta['pid'],'lifecycle_version':1}}[message['method']]
 def subprocess_run(self,args,**kwargs):
  if args[1]=='stop':
   self.stops+=1;self.endpoint.unlink()
  if args[0]=='/usr/bin/open':
   self.bind();self.meta['pid']+=1;self.auth['daemon_pid']=self.meta['pid'];self.auth['capability_manifest'].update(sha256=BOOT.policy_identity(self.home/'selected-apps.json'),lifetime_state='valid')
  return subprocess.CompletedProcess(args,0,stdout=json.dumps(self.permissions),stderr='')
 def launch(self,pid=None):
  with patch.object(BOOT,'exchange',side_effect=self.exchange),patch.object(BOOT.subprocess,'run',side_effect=self.subprocess_run),patch.object(BOOT.subprocess,'check_output',return_value=str(self.binary)+'\n'):
   return BOOT.launch(self.profile,pid)
 def assert_code(self,code):return self.assertRaisesRegex(BOOT.BootstrapFailure,'.*') # code checked explicitly below
 def test_current_endpoint_reuse_verifies_live_identity_without_restart(self):
  self.assertEqual(self.launch()[0],self.binary);self.assertEqual(self.stops,0)
  self.receipt['pid']=999;self.write_receipt()
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertEqual(self.stops,0)
 def test_idle_and_absolute_expiry_renew_same_saved_grants(self):
  for state in ['idle_expired','absolute_expired']:
   before=list(self.profile['selectedApps']);self.auth['capability_manifest']['lifetime_state']=state
   self.launch();self.assertEqual(self.auth['capability_manifest']['lifetime_state'],'valid');self.assertEqual(self.profile['selectedApps'],before)
  self.assertEqual(self.stops,2)
 def test_other_connection_and_unproven_crash_reservations_block_restart(self):
  connections=self.home/'connections';connections.mkdir();(connections/'9999999.json').write_text('{}')
  self.auth['capability_manifest']['lifetime_state']='idle_expired'
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'competing_client');self.assertEqual(self.stops,0)
  self.endpoint.unlink()
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertTrue((connections/'9999999.json').exists())
 def test_current_connection_can_renew_only_after_native_retirement(self):
  connections=self.home/'connections';connections.mkdir();(connections/'1234.json').write_text('{}');self.auth['capability_manifest']['lifetime_state']='idle_expired'
  for inventory in [dict(lifecycle_version=1,count=1,sessions=[{}],unresolved_cleanup=0),dict(lifecycle_version=1,count=0,sessions=[],unresolved_cleanup=1)]:
   self.inventory=inventory
   with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch(1234)
   self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertEqual(self.stops,0)
  self.inventory=dict(lifecycle_version=1,count=0,sessions=[],unresolved_cleanup=0);self.launch(1234);self.assertEqual(self.stops,1)
 def test_denial_revocation_malformed_and_missing_tcc_never_renew(self):
  for mutate,code in [(lambda:self.auth.update(authorization_suspended=True),'authorization_revoked'),(lambda:self.auth.update(capability_manifest_valid=False),'invalid_policy'),(lambda:self.auth['capability_manifest'].update(deny_count=1),'authorization_denied'),(lambda:self.permissions.update(accessibility=False),'missing_macos_permission')]:
   original=json.loads(json.dumps(self.auth));self.auth['capability_manifest']['lifetime_state']='idle_expired';mutate()
   with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
   self.assertEqual(error.exception.issue['code'],code);self.assertEqual(self.stops,0)
   self.auth=original;self.permissions={'accessibility':True,'screen_recording':True}
 def test_incompatible_helper_requires_update(self):
  self.auth.pop('companion_lifecycle_version')
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'helper_update_required');self.assertEqual(self.stops,0)
 def test_scope_change_does_not_restart_a_connected_clients_helper(self):
  connections=self.home/'connections';connections.mkdir();(connections/'1.json').write_text('{}');self.profile['selectedApps']=['different.app']
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'competing_client');self.assertEqual(self.stops,0)
 def test_changed_helper_refuses_before_launch_or_probe(self):
  self.binary.write_bytes(b'changed')
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'helper_update_required');self.assertEqual(self.stops,0)
 def test_profile_refuses_public_modes_and_symlink(self):
  p=self.root/'profile';p.write_text('{}');p.chmod(0o644)
  with self.assertRaises(RuntimeError):BOOT.private(p)
  p.chmod(0o600);self.assertEqual(BOOT.private(p),{})
  link=self.root/'alias';link.symlink_to(p)
  with self.assertRaises(RuntimeError):BOOT.private(link)
 def test_partial_response_eof_is_terminal_not_a_spin(self):
  listener=socket.socket(socket.AF_UNIX);path=self.root/'eof.sock';listener.bind(str(path));listener.listen()
  def serve():
   connection,_=listener.accept()
   with connection:connection.recv(1024);connection.sendall(b'{"ok":')
   listener.close()
  thread=threading.Thread(target=serve);thread.start()
  with self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.exchange(path,{'method':'metadata'})
  thread.join();self.assertEqual(error.exception.issue['code'],'transport_failure')

class DesktopCampaignGateTests(unittest.TestCase):
 def test_busy_owner_is_never_reaped_and_foreign_release_refuses(self):
  spec=importlib.util.spec_from_file_location('desktop_test_gate',Path(__file__).resolve().parents[1]/'scripts/desktop_test_gate.py');gate=importlib.util.module_from_spec(spec);spec.loader.exec_module(gate)
  with tempfile.TemporaryDirectory() as tmp,patch.object(gate,'path',return_value=Path(tmp)/'gate'):
   config={'homeDir':tmp+'/lab','socket':tmp+'/lab.sock'}
   gate.acquire('a',config)
   with self.assertRaises(RuntimeError):gate.acquire('b',config)
   with self.assertRaises(RuntimeError):gate.release('b')
   gate.release('a');gate.acquire('b',config);gate.release('b')
if __name__=='__main__':unittest.main()
