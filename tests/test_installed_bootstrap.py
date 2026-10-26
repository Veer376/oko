import hashlib,importlib.util,json,socket,tempfile,unittest,subprocess,os,threading,time,uuid,io,contextlib,sys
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
 def reserve_connection(self,pid):
  directory=self.home/'connections';directory.mkdir(mode=0o700,exist_ok=True);path=directory/(str(pid)+'.json');path.write_text(json.dumps({'pid':pid}));path.chmod(0o600)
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
  connections=self.home/'connections';connections.mkdir();self.reserve_connection(9999999)
  self.auth['capability_manifest']['lifetime_state']='idle_expired'
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertEqual(error.exception.issue['blocker'],{'kind':'registered_connection','pid':9999999});self.assertEqual(self.stops,0)
  self.endpoint.unlink()
  with self.assertRaises(BOOT.BootstrapFailure) as error:self.launch()
  self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertTrue((connections/'9999999.json').exists())
 def test_current_connection_can_renew_only_after_native_retirement(self):
  connections=self.home/'connections';connections.mkdir();self.reserve_connection(1234);self.auth['capability_manifest']['lifetime_state']='idle_expired'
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
  connections=self.home/'connections';connections.mkdir();self.reserve_connection(1);self.profile['selectedApps']=['different.app']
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

 def peer(self,pid=None,**extra):
  pid=pid or os.getpid();self.reserve_connection(pid)
  path=self.home/'connections'/(str(pid)+'.json');path.write_text(json.dumps({'pid':pid,'controlProtocol':2,**extra}));return path
 def test_compatible_idle_peers_do_not_block_quiescent_renewal(self):
  marker=self.peer();self.auth['capability_manifest']['lifetime_state']='idle_expired'
  self.launch();self.assertEqual(self.stops,1);self.assertTrue(marker.exists())
 def test_compatible_idle_peer_never_overrides_native_cleanup_proof(self):
  self.peer();self.auth['capability_manifest']['lifetime_state']='absolute_expired';self.inventory['unresolved_cleanup']=1
  with self.assertRaises(BOOT.BootstrapFailure):self.launch()
  self.assertEqual(self.stops,0)
 def test_connection_only_startup_accepts_expiry_without_restart(self):
  marker=self.peer();self.auth['capability_manifest']['lifetime_state']='idle_expired'
  with patch.object(BOOT,'exchange',side_effect=self.exchange),patch.object(BOOT.subprocess,'run',side_effect=self.subprocess_run),patch.object(BOOT.subprocess,'check_output',return_value=str(self.binary)+'\n'):
   BOOT.launch(self.profile,connection_only=True)
  self.assertEqual(self.stops,0);self.assertTrue(marker.exists())
 def test_connection_only_refuses_scope_change(self):
  self.peer();self.profile['selectedApps']=['different.app']
  with patch.object(BOOT,'exchange',side_effect=self.exchange),patch.object(BOOT.subprocess,'run',side_effect=self.subprocess_run),patch.object(BOOT.subprocess,'check_output',return_value=str(self.binary)+'\n'),self.assertRaises(BOOT.BootstrapFailure):
   BOOT.launch(self.profile,connection_only=True)
  self.assertEqual(self.stops,0)
 def test_live_compatible_peers_are_allowed_but_legacy_or_dead_peers_stay_fenced(self):
  p=self.peer();BOOT.require_connection_owner(self.home,allow_idle=True)
  self.reserve_connection(os.getpid()+1)
  with patch.object(BOOT.os,'kill'),self.assertRaises(BOOT.BootstrapFailure):BOOT.require_connection_owner(self.home,allow_idle=True)
  (self.home/'connections'/(str(os.getpid()+1)+'.json')).unlink()
  with patch.object(BOOT.os,'kill',side_effect=ProcessLookupError()),self.assertRaises(BOOT.BootstrapFailure) as e:BOOT.require_connection_owner(self.home,allow_idle=True)
  self.assertEqual(e.exception.issue['cleanup'],'unconfirmed');self.assertTrue(p.exists())
 def test_validation_checks_every_peer_not_only_the_first_compatible_marker(self):
  self.peer();self.peer(os.getpid()+1,controlProtocol=1)
  with patch.object(BOOT.os,'kill'),self.assertRaises(BOOT.BootstrapFailure):BOOT.require_connection_owner(self.home,allow_idle=True)

class InstalledBootRecoveryTests(unittest.TestCase):
 setUp=InstalledBootstrapTests.setUp
 bind=InstalledBootstrapTests.bind
 write_receipt=InstalledBootstrapTests.write_receipt
 subprocess_run=InstalledBootstrapTests.subprocess_run
 exchange=InstalledBootstrapTests.exchange
 def boot(self,old=True):
  # Synthetic next-boot boundary: real socket/files, no Mac reboot or utime
  # trick (ctime cannot be backdated). Kernel parsing is tested independently.
  return {'bootSessionUUID':'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee','bootStartedAt':time.time()+(60 if old else -60)}
 def prepare(self):
  self.profile.update(desktopLease=str(self.root/'desktop.lock'),files={},release='fixture-release',node='/unused/node',chromeExecutable='/unused/chrome',chromeTokenFile='/unused/token')
  (self.home/'driver.pid').write_text('123')
  connections=self.home/'connections';connections.mkdir(mode=0o700)
  p=connections/'999999.json';p.write_text(json.dumps({'pid':999999,'release':'old'}));p.chmod(0o600)
  self.marker=p
  self.profile_file=self.root/'profile.json';self.profile_file.write_text(json.dumps(self.profile));self.profile_file.chmod(0o600)
 def archives(self):return list((self.root/'checkpoints').glob('boot-recovery-*'))
 def main(self,boot=None,check=False):
  args=['bootstrap','--profile',str(self.profile_file)]+(['--check'] if check else [])
  with patch.object(sys,'argv',args),patch.object(BOOT,'boot_identity',return_value=boot or self.boot()),patch.object(BOOT,'exchange',side_effect=self.exchange),patch.object(BOOT.subprocess,'run',side_effect=self.subprocess_run),patch.object(BOOT.subprocess,'check_output',return_value=str(self.binary)+'\n'),patch.object(BOOT.os,'execve') as execute,contextlib.redirect_stdout(io.StringIO()) as output:
   BOOT.main()
   return execute,output.getvalue()
 def test_real_refused_socket_has_typed_error_and_never_starts_replacement(self):
  self.prepare()
  with patch.object(BOOT.subprocess,'run',side_effect=self.subprocess_run),self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.launch(self.profile)
  issue=error.exception.issue
  self.assertEqual((issue['code'],issue['phase'],issue['delivery'],issue['cleanup'],issue['recovery']),('transport_failure','readiness','not_dispatched','unconfirmed','inspect_native_retirement'))
  self.assertTrue(self.marker.exists());self.assertEqual(self.stops,0);self.assertEqual(self.archives(),[])
 def test_legacy_previous_boot_records_are_archived_not_deleted(self):
  self.prepare();old=self.marker.read_bytes();BOOT.recover_previous_boot(self.profile,self.boot())
  archive=self.archives()[0]
  self.assertEqual((archive/'connections/999999.json').read_bytes(),old)
  self.assertTrue((archive/'driver.sock').is_socket());self.assertTrue((archive/'launch.json').exists())
  self.assertFalse(self.endpoint.exists());self.assertFalse(self.marker.exists())
  self.assertEqual(json.loads((archive/'recovery.json').read_text())['reason'],'previous_boot_native_and_connections')
  self.assertTrue((self.home/'selected-apps.json').exists());self.assertEqual(archive.stat().st_mode&0o777,0o700)
 def test_new_previous_boot_uuid_records_recover(self):
  self.prepare();self.receipt['bootSessionUUID']=str(uuid.uuid4());self.write_receipt()
  BOOT.recover_previous_boot(self.profile,self.boot());self.assertEqual(len(self.archives()),1)
 def test_current_boot_uuid_refuses_even_with_old_filesystem_times(self):
  self.prepare();self.receipt['bootSessionUUID']=self.boot()['bootSessionUUID'];self.write_receipt()
  BOOT.recover_previous_boot(self.profile,self.boot());self.assertTrue(self.marker.exists());self.assertTrue(self.endpoint.exists());self.assertEqual(self.archives(),[])
 def test_legacy_same_boot_missing_pid_is_not_recovery_proof(self):
  self.prepare();BOOT.recover_previous_boot(self.profile,self.boot(False))
  self.assertTrue(self.marker.exists());self.assertEqual(self.archives(),[])
 def test_preserved_old_mtime_with_current_ctime_refuses_migration(self):
  self.prepare();path=self.home/'launch.json';boundary=time.time()-10;os.utime(path,(boundary-60,boundary-60))
  self.assertFalse(BOOT.previous_boot(path,{**self.boot(),'bootStartedAt':boundary}))
 def test_mixed_current_connection_uuid_blocks_entire_archive(self):
  self.prepare();self.marker.write_text(json.dumps({'pid':999999,'bootSessionUUID':self.boot()['bootSessionUUID']}))
  BOOT.recover_previous_boot(self.profile,self.boot());self.assertTrue(self.endpoint.exists());self.assertEqual(self.archives(),[])
 def test_live_socket_is_never_archived_even_with_previous_boot_records(self):
  self.prepare();self.endpoint.unlink();listener=socket.socket(socket.AF_UNIX);listener.bind(str(self.endpoint));listener.listen();self.addCleanup(listener.close)
  with self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.recover_previous_boot(self.profile,self.boot())
  self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertTrue(self.marker.exists());self.assertEqual(self.archives(),[])
 def test_malformed_uuid_and_unexpected_records_fail_closed(self):
  self.prepare();self.receipt['bootSessionUUID']='invalid';self.write_receipt()
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.recover_previous_boot(self.profile,self.boot())
  self.receipt.pop('bootSessionUUID');self.write_receipt();(self.home/'connections/unexpected').write_text('evidence')
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.recover_previous_boot(self.profile,self.boot())
  self.assertTrue(self.marker.exists());self.assertEqual(self.archives(),[])
 def test_wrong_lifecycle_types_and_mismatched_connection_identity_fail_closed(self):
  self.prepare();self.endpoint.unlink();self.endpoint.mkdir()
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.recover_previous_boot(self.profile,self.boot())
  self.endpoint.rmdir();self.bind();self.marker.write_text('{"pid":1}')
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.recover_previous_boot(self.profile,self.boot())
  self.assertTrue(self.marker.exists());self.assertEqual(self.archives(),[])
 def test_symlink_and_public_records_are_never_recovered(self):
  self.prepare();self.marker.chmod(0o644)
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.recover_previous_boot(self.profile,self.boot())
  self.marker.chmod(0o600);self.marker.unlink();self.marker.symlink_to(self.home/'launch.json')
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.recover_previous_boot(self.profile,self.boot())
  self.assertEqual(self.archives(),[])
 def test_record_change_after_proof_refuses_archive(self):
  self.prepare();expected={self.marker:BOOT.owned_stat(self.marker)};self.marker.write_text('changed')
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.archive_paths(self.home,[self.marker],self.boot(),'test',expected)
  self.assertEqual(self.marker.read_text(),'changed');self.assertEqual(self.archives(),[])
 def test_incomplete_same_boot_desktop_owner_remains_fenced(self):
  self.prepare();gate=Path(self.profile['desktopLease']);gate.mkdir()
  with self.assertRaises(BOOT.BootstrapFailure):BOOT.recover_desktop_gate(self.profile,self.boot())
  self.assertTrue(gate.exists());self.assertEqual(self.archives(),[])
 def test_previous_boot_desktop_owner_archives_before_fresh_admission(self):
  self.prepare();gate=Path(self.profile['desktopLease']);gate.mkdir();owner=gate/'owner.json';owner.write_text(json.dumps({'pid':999999,'token':'old'}));owner.chmod(0o600)
  with BOOT.state_guard(self.home),BOOT.desktop_admission(self.profile,self.boot()):
   record=BOOT.private(owner);self.assertEqual(record['bootSessionUUID'],self.boot()['bootSessionUUID']);self.assertNotEqual(record['token'],'old')
  self.assertFalse(gate.exists());self.assertTrue((self.archives()[0]/'desktop.lock/owner.json').exists())
 def test_current_boot_desktop_owner_is_never_reaped(self):
  self.prepare();gate=Path(self.profile['desktopLease']);gate.mkdir();owner=gate/'owner.json';owner.write_text(json.dumps({'pid':999999,'token':'old',**self.boot()}));owner.chmod(0o600)
  with self.assertRaises(BOOT.BootstrapFailure) as error:
   with BOOT.desktop_admission(self.profile,self.boot()):self.fail('must refuse')
  self.assertEqual(error.exception.issue['code'],'competing_client');self.assertEqual(BOOT.private(owner)['token'],'old')
 def test_healthy_main_reuses_helper_and_stamps_connection_and_exec_environment(self):
  self.prepare();self.marker.unlink();execute,_=self.main(self.boot(False))
  self.assertEqual(execute.call_count,1);env=execute.call_args.args[2]
  self.assertEqual(env['COMPANION_CUA_BOOT_SESSION_UUID'],self.boot()['bootSessionUUID'])
  marker=BOOT.private(Path(env['COMPANION_CUA_CONNECTION_MARKER']));self.assertEqual(marker['bootSessionUUID'],env['COMPANION_CUA_BOOT_SESSION_UUID']);self.assertEqual(self.stops,0)
  self.assertFalse(Path(self.profile['desktopLease']).exists());self.assertEqual(self.archives(),[])
 def test_previous_boot_main_starts_fresh_helper_without_replaying_js(self):
  self.prepare();execute,_=self.main()
  self.assertEqual(execute.call_count,1);self.assertNotEqual(self.meta['pid'],123)
  self.assertEqual(BOOT.private(self.home/'launch.json')['bootSessionUUID'],self.boot()['bootSessionUUID'])
  self.assertEqual(self.stops,0);self.assertEqual(len(self.archives()),1)
 def test_check_creates_no_connection_marker(self):
  self.prepare();self.marker.unlink();execute,output=self.main(self.boot(False),True)
  execute.assert_not_called();self.assertEqual(list((self.home/'connections').iterdir()),[]);self.assertEqual(json.loads(output)['readiness'],'ready')
 def test_helper_integrity_failure_occurs_before_any_recovery(self):
  self.prepare();self.binary.write_bytes(b'wrong helper')
  with self.assertRaises(BOOT.BootstrapFailure):self.main()
  self.assertTrue(self.marker.exists());self.assertEqual(self.archives(),[]);self.assertFalse(Path(self.profile['desktopLease']).exists())
 def test_main_refusal_releases_own_gate_and_never_executes(self):
  self.prepare();self.marker.unlink();self.auth['capability_manifest_valid']=False
  with self.assertRaises(BOOT.BootstrapFailure):self.main(self.boot(False))
  self.assertFalse(Path(self.profile['desktopLease']).exists());self.assertFalse(self.marker.exists())
 def test_delegated_renewal_requires_exact_pid_token_and_current_boot(self):
  self.prepare();gate=Path(self.profile['desktopLease']);gate.mkdir();owner=gate/'owner.json'
  record={'pid':os.getppid(),'token':'fixture',**self.boot()};owner.write_text(json.dumps(record));owner.chmod(0o600)
  with patch.dict(os.environ,{'COMPANION_CUA_ADMISSION_TOKEN':'fixture'}):
   with BOOT.desktop_admission(self.profile,self.boot(),True):pass
   for changed in [{'pid':999999},{'token':'wrong'},{'bootSessionUUID':str(uuid.uuid4())}]:
    owner.write_text(json.dumps({**record,**changed}))
    with self.assertRaises(BOOT.BootstrapFailure):
     with BOOT.desktop_admission(self.profile,self.boot(),True):self.fail('must refuse')
  self.assertTrue(gate.exists())
 def test_state_guard_releases_after_exception_and_refuses_competitor(self):
  with self.assertRaisesRegex(RuntimeError,'fixture'):
   with BOOT.state_guard(self.home):raise RuntimeError('fixture')
  with BOOT.state_guard(self.home),patch.object(BOOT.time,'monotonic',side_effect=[0,4]):
   with self.assertRaises(BOOT.BootstrapFailure) as error:
    with BOOT.state_guard(self.home):self.fail('must refuse')
   self.assertEqual(error.exception.issue['code'],'competing_client')
  with BOOT.state_guard(self.home):pass
 def test_invalid_kernel_identity_fails_closed(self):
  for values in [['invalid','{ sec = 1, usec = 0 }'],[self.boot()['bootSessionUUID'],'bad time'],[self.boot()['bootSessionUUID'],f'{{ sec = {int(time.time())+999}, usec = 0 }}']]:
   with patch.object(BOOT.subprocess,'check_output',side_effect=values),self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.boot_identity()
   self.assertEqual(error.exception.issue['code'],'invalid_configuration')
 def test_cancelled_admission_releases_gate_and_allows_fresh_owner(self):
  self.prepare()
  with self.assertRaises(KeyboardInterrupt):
   with BOOT.state_guard(self.home),BOOT.desktop_admission(self.profile,self.boot()):raise KeyboardInterrupt()
  self.assertFalse(Path(self.profile['desktopLease']).exists())
  with BOOT.state_guard(self.home),BOOT.desktop_admission(self.profile,self.boot()):pass
 def test_partial_archive_interruption_keeps_evidence_and_can_resume_remaining_old_records(self):
  self.prepare();original=Path.rename;calls=[]
  def interrupted(path,destination):
   calls.append(path)
   if len(calls)==2:raise OSError('fixture archive interruption')
   return original(path,destination)
  with patch.object(Path,'rename',interrupted),self.assertRaises(OSError):BOOT.recover_previous_boot(self.profile,self.boot())
  self.assertTrue(any((p/'driver.sock').is_socket() for p in self.archives()));self.assertTrue(self.marker.exists())
  BOOT.recover_previous_boot(self.profile,self.boot())
  self.assertFalse(self.marker.exists());self.assertTrue(any((p/'connections/999999.json').exists() for p in self.archives()))
 def test_serialization_lock_is_released_by_process_death(self):
  # Disposable Python owner only; this never signals the installed runtime.
  code="import importlib.util,sys,time;from pathlib import Path;s=importlib.util.spec_from_file_location('boot',sys.argv[1]);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);g=m.state_guard(Path(sys.argv[2]));g.__enter__();print('locked',flush=True);time.sleep(30)"
  child=subprocess.Popen([sys.executable,'-c',code,str(Path(BOOT.__file__)),str(self.home)],stdout=subprocess.PIPE,text=True)
  try:self.assertEqual(child.stdout.readline().strip(),'locked');child.kill();child.wait(timeout=5)
  finally:
   if child.poll() is None:child.kill();child.wait(timeout=5)
   child.stdout.close()
  with BOOT.state_guard(self.home):pass
 def test_unavailable_kernel_identity_never_archives_or_executes(self):
  self.prepare()
  with patch.object(BOOT.subprocess,'check_output',side_effect=OSError('unavailable')),self.assertRaises(BOOT.BootstrapFailure):BOOT.boot_identity()
  self.assertTrue(self.marker.exists());self.assertEqual(self.archives(),[])
 def test_kernel_boot_identity_parsed_without_wall_clock_ownership_guess(self):
  with patch.object(BOOT.subprocess,'check_output',side_effect=['AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE','{ sec = 100, usec = 123456 } fixture']):
   self.assertEqual(BOOT.boot_identity(),{'bootSessionUUID':self.boot()['bootSessionUUID'],'bootStartedAt':100.123456})
 def test_structured_startup_error_uses_host_lane_and_omits_sensitive_details(self):
  self.prepare();read_fd,write_fd=os.pipe()
  try:
   with patch.dict(os.environ,{'COMPANION_CUA_HOST_FD':str(write_fd)}),contextlib.redirect_stderr(io.StringIO()) as stderr:
    try:BOOT.exchange(self.endpoint,{'secret':'must not appear'})
    except BOOT.BootstrapFailure as error:BOOT.report(error)
   event=json.loads(os.read(read_fd,8192));printed=json.loads(stderr.getvalue())
   self.assertEqual(event['event'],'startup_failed');self.assertEqual(event['error'],printed['computerUseError']);self.assertEqual(event['error']['code'],'transport_failure')
   self.assertNotIn(str(self.endpoint),stderr.getvalue());self.assertNotIn('secret',stderr.getvalue())
  finally:os.close(read_fd);os.close(write_fd)

 def test_compatible_connection_can_start_while_another_controller_holds_gate(self):
  self.prepare();self.marker.unlink();self.meta['pid']=123
  peer=self.home/'connections'/'12345.json';peer.write_text(json.dumps({'pid':12345,'controlProtocol':2,**self.boot(False)}));peer.chmod(0o600)
  gate=Path(self.profile['desktopLease']);gate.mkdir(mode=0o700)
  owner=gate/'owner.json';owner.write_text(json.dumps({'pid':12345,'token':'peer-controller',**self.boot(False)}));owner.chmod(0o600)
  before=owner.read_bytes()
  with patch.object(BOOT.os,'kill'):execute,_=self.main(self.boot(False))
  self.assertEqual(execute.call_count,1);self.assertEqual(owner.read_bytes(),before);self.assertTrue(peer.exists());self.assertEqual(self.stops,0)
  marker=BOOT.private(Path(execute.call_args.args[2]['COMPANION_CUA_CONNECTION_MARKER']));self.assertEqual(marker['controlProtocol'],2)

class SingleClientPolicyTests(unittest.TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.home=Path(self.tmp.name);self.directory=self.home/'connections';self.directory.mkdir(mode=0o700)
 def marker(self,pid):
  path=self.directory/(str(pid)+'.json');path.write_text(json.dumps({'pid':pid}));path.chmod(0o600);return path
 def test_live_registered_client_has_distinct_owner_refusal(self):
  marker=self.marker(os.getpid())
  with self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.require_connection_owner(self.home)
  self.assertEqual(error.exception.issue['code'],'competing_client');self.assertEqual(error.exception.issue['blocker'],{'kind':'registered_connection','pid':os.getpid()});self.assertEqual(error.exception.issue['recovery'],'wait_for_owner');self.assertTrue(marker.exists())
 def test_missing_process_is_unconfirmed_cleanup_not_active_use_or_auto_reaping(self):
  marker=self.marker(99999999)
  with patch.object(BOOT.os,'kill',side_effect=ProcessLookupError()),self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.require_connection_owner(self.home)
  self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertEqual(error.exception.issue['cleanup'],'unconfirmed');self.assertTrue(marker.exists())
 def test_own_connection_may_renew_but_a_foreign_connection_may_not(self):
  self.marker(os.getpid());BOOT.require_connection_owner(self.home,os.getpid());self.marker(os.getpid()+1)
  with patch.object(BOOT.os,'kill'),self.assertRaises(BOOT.BootstrapFailure):BOOT.require_connection_owner(self.home,os.getpid())
 def test_malformed_identity_is_never_deleted(self):
  marker=self.marker(123);marker.write_text('{"pid":124}')
  with self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.require_connection_owner(self.home)
  self.assertEqual(error.exception.issue['code'],'cleanup_unconfirmed');self.assertTrue(marker.exists())
 def test_single_client_refusal_precedes_helper_launch_even_with_valid_authority(self):
  # Exercise main with its real ordering and a disposable owned profile.
  with tempfile.TemporaryDirectory() as directory:
   root=Path(directory);home=root/'personal';home.mkdir();connections=home/'connections';connections.mkdir();marker=connections/(str(os.getpid())+'.json');marker.write_text(json.dumps({'pid':os.getpid()}));marker.chmod(0o600)
   profile={'runtime':str(root),'files':{},'home':str(home),'desktopLease':str(root/'desktop.lock')};path=root/'profile.json';path.write_text(json.dumps(profile));path.chmod(0o600)
   boot={'bootSessionUUID':'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee','bootStartedAt':time.time()-60}
   with patch.object(sys,'argv',['bootstrap','--profile',str(path),'--check']),patch.object(BOOT,'verify_helper'),patch.object(BOOT,'boot_identity',return_value=boot),patch.object(BOOT,'launch') as launch,self.assertRaises(BOOT.BootstrapFailure) as error:BOOT.main()
   launch.assert_not_called();self.assertEqual(error.exception.issue['blocker']['pid'],os.getpid());self.assertFalse((root/'desktop.lock').exists());self.assertTrue(marker.exists())

class DesktopCampaignGateTests(unittest.TestCase):
 def test_busy_owner_is_never_reaped_and_foreign_release_refuses(self):
  spec=importlib.util.spec_from_file_location('desktop_test_gate',Path(__file__).resolve().parents[1]/'scripts/desktop_test_gate.py');gate=importlib.util.module_from_spec(spec);spec.loader.exec_module(gate)
  with tempfile.TemporaryDirectory() as tmp,patch.object(gate,'path',return_value=Path(tmp)/'gate'):
   config={'homeDir':tmp+'/lab','socket':tmp+'/lab.sock'}
   gate.acquire('a',config)
   with self.assertRaises(RuntimeError):gate.acquire('b',config)
   with self.assertRaises(RuntimeError):gate.release('b')
   gate.release('a');gate.acquire('b',config);gate.release('b')
