#!/usr/bin/env python3
"""Private installed runtime launcher. stdout is reserved for MCP."""
import argparse, hashlib, json, os, socket, stat, subprocess, sys, time, shutil, uuid, re, errno, fcntl, contextlib
from pathlib import Path

class BootstrapFailure(RuntimeError):
 def __init__(self, code, message, recovery='repair_configuration', phase='readiness', cleanup='not_required', blocker=None):
  super().__init__(message)
  self.issue=dict(code=code,phase=phase,delivery='not_dispatched',cleanup=cleanup,recovery=recovery,correlationID=str(uuid.uuid4()))
  if blocker is not None:self.issue['blocker']=blocker

def refuse(code,message,recovery='repair_configuration'):raise BootstrapFailure(code,message,recovery)
def digest(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def policy_identity(path):
 data=Path(path).read_bytes();version=json.loads(data)['version']
 domain='cua-driver-capability-manifest' if version==3 else 'cua-driver-session-policy'
 return hashlib.sha256((domain+'-v'+str(version)+'\0').encode()+data).hexdigest()
def private(path):
 try:
  st=path.lstat()
  if not stat.S_ISREG(st.st_mode) or st.st_uid!=os.getuid() or st.st_mode&0o077:raise ValueError()
  return json.loads(path.read_text())
 except (OSError,ValueError,UnicodeError):
  raise BootstrapFailure('invalid_configuration','Expected an owned private JSON record','inspect_native_retirement','bootstrap') from None
def exchange(path,message):
 try:
  with socket.socket(socket.AF_UNIX) as sock:
   sock.settimeout(3);sock.connect(str(path));sock.sendall((json.dumps(message)+'\n').encode());data=b''
   while b'\n' not in data:
    chunk=sock.recv(65536)
    if not chunk:raise BootstrapFailure('transport_failure','Helper disconnected before acknowledgement','inspect_native_retirement',cleanup='unconfirmed')
    data+=chunk
    if len(data)>1048576:raise ValueError()
   value=json.loads(data.split(b'\n')[0])
   if not isinstance(value,dict) or value.get('ok') is not True or not isinstance(value.get('result'),dict):raise ValueError()
   return value['result']
 except BootstrapFailure:raise
 except (OSError,ValueError,UnicodeError):
  # Deliberately omit paths, payloads and exception text from both output lanes.
  raise BootstrapFailure('transport_failure','Helper endpoint is unavailable or its acknowledgement is invalid','inspect_native_retirement',cleanup='unconfirmed') from None


def boot_identity():
 try:
  identity=str(uuid.UUID(subprocess.check_output(['/usr/sbin/sysctl','-n','kern.bootsessionuuid'],text=True).strip()))
  value=subprocess.check_output(['/usr/sbin/sysctl','-n','kern.boottime'],text=True)
  match=re.search(r'sec = (\d+), usec = (\d+)',value)
  if not match:raise ValueError()
  if not 0<=int(match[2])<1000000:raise ValueError()
  started=int(match[1])+int(match[2])/1000000
  if not 0<started<time.time():raise ValueError()
  return {'bootSessionUUID':identity,'bootStartedAt':started}
 except (OSError,ValueError,subprocess.SubprocessError):
  raise BootstrapFailure('invalid_configuration','Kernel boot identity is unavailable; ownership cannot be recovered','inspect_native_retirement','bootstrap',cleanup='unconfirmed') from None


def owned_stat(path,directory=False):
 st=path.lstat()
 if st.st_uid!=os.getuid() or stat.S_ISLNK(st.st_mode) or (directory and not stat.S_ISDIR(st.st_mode)):
  raise BootstrapFailure('cleanup_unconfirmed','Invalid lifecycle record ownership','inspect_native_retirement',cleanup='unconfirmed')
 return st


def previous_boot(path,boot,record=None):
 st=owned_stat(path)
 # ctime prevents a record copied or rewritten this boot from passing migration
 # using a preserved mtime. Legacy records have no UUID; kernel time plus both
 # unchanged filesystem timestamps is the migration proof, not PID absence.
 if max(st.st_mtime,st.st_ctime)>=boot['bootStartedAt']-1:return False
 if record is not None and 'bootSessionUUID' in record:
  try:return str(uuid.UUID(record['bootSessionUUID']))!=boot['bootSessionUUID']
  except (ValueError,TypeError,AttributeError):
   raise BootstrapFailure('cleanup_unconfirmed','Malformed boot ownership record','inspect_native_retirement',cleanup='unconfirmed') from None
 return True


@contextlib.contextmanager
def state_guard(home):
 # flock is released by the kernel on exit/crash. Never unlink this inode.
 path=home.parent/'bootstrap-state.lock';path.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
 try:fd=os.open(path,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
 except OSError:raise BootstrapFailure('invalid_configuration','Cannot open bootstrap serialization file','inspect_native_retirement','bootstrap') from None
 try:
  st=os.fstat(fd)
  if st.st_uid!=os.getuid() or not stat.S_ISREG(st.st_mode) or st.st_mode&0o077:refuse('invalid_configuration','Invalid bootstrap serialization file')
  deadline=time.monotonic()+3
  while True:
   try:fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB);break
   except BlockingIOError:
    if time.monotonic()>=deadline:raise BootstrapFailure('competing_client','Another bootstrap owns lifecycle recovery','wait_for_owner',blocker={'kind':'bootstrap'})
    time.sleep(.02)
  yield
 finally:os.close(fd)


def archive_paths(home,paths,boot,reason,expected=None):
 if not paths:return
 # Same-filesystem renames preserve evidence, including the orphan socket.
 # Verify all inode identities immediately before each rename.
 snapshots=expected or {p:owned_stat(p) for p in paths}
 for p,st in snapshots.items():
  now=owned_stat(p)
  if (now.st_dev,now.st_ino,now.st_mtime_ns,now.st_ctime_ns)!=(st.st_dev,st.st_ino,st.st_mtime_ns,st.st_ctime_ns):
   raise BootstrapFailure('cleanup_unconfirmed','Lifecycle records changed during recovery','inspect_native_retirement',cleanup='unconfirmed')
 archive=home.parent/'checkpoints'/('boot-recovery-'+str(uuid.uuid4()))
 archive.mkdir(parents=True,mode=0o700)
 for p in paths:
  st=snapshots[p];now=owned_stat(p)
  if (now.st_dev,now.st_ino,now.st_mtime_ns,now.st_ctime_ns)!=(st.st_dev,st.st_ino,st.st_mtime_ns,st.st_ctime_ns):
   raise BootstrapFailure('cleanup_unconfirmed','Lifecycle records changed during recovery','inspect_native_retirement',cleanup='unconfirmed')
  p.rename(archive/p.name)
 receipt=archive/'recovery.json'
 receipt.write_text(json.dumps({'version':1,**boot,'reason':reason,'records':[p.name for p in paths]},indent=2)+'\n');receipt.chmod(0o600)


def recover_desktop_gate(profile,boot):
 gate=Path(profile['desktopLease'])
 if not gate.exists() and not gate.is_symlink():return
 snapshots={gate:owned_stat(gate,True)}
 children=list(gate.iterdir())
 if {p.name for p in children}!={'owner.json'}:raise BootstrapFailure('cleanup_unconfirmed','Desktop ownership is incomplete','inspect_native_retirement',cleanup='unconfirmed')
 snapshots[gate/'owner.json']=owned_stat(gate/'owner.json')
 owner=private(gate/'owner.json')
 if not isinstance(owner,dict) or not isinstance(owner.get('pid'),int) or not isinstance(owner.get('token'),str):refuse('invalid_configuration','Malformed desktop ownership')
 if previous_boot(gate,boot) and previous_boot(gate/'owner.json',boot,owner):
  archive_paths(Path(profile['home']),[gate],boot,'previous_boot_desktop_owner',snapshots)
 # Current/unknown owners are never reaped, even if their PID is absent.


def recover_previous_boot(profile,boot):
 home=Path(profile['home'])
 if not home.exists():return
 owned_stat(home,True)
 paths=[p for name in ['driver.sock','driver.pid','launch.json','connections','bootstrap.lock'] if (p:=home/name).exists() or p.is_symlink()]
 if not paths:return
 records=[];snapshots={}
 for path in paths:
  st=owned_stat(path);snapshots[path]=st
  if stat.S_ISDIR(st.st_mode):
   if path.name not in ['connections','bootstrap.lock']:refuse('invalid_configuration','Invalid lifecycle directory')
   allowed=(path.name=='connections')
   for child in path.iterdir():
    if not (allowed and re.fullmatch(r'[0-9]+\.json',child.name)) and not (path.name=='bootstrap.lock' and child.name=='owner.json'):
     raise BootstrapFailure('cleanup_unconfirmed','Unexpected lifecycle record','inspect_native_retirement',cleanup='unconfirmed')
    snapshots[child]=owned_stat(child)
    value=private(child)
    if not isinstance(value,dict) or type(value.get('pid')) is not int or value['pid']<=0:refuse('invalid_configuration','Malformed lifecycle record')
    if allowed and child.name!=str(value['pid'])+'.json':refuse('invalid_configuration','Connection ownership filename mismatch')
    if not allowed and not isinstance(value.get('token'),str):refuse('invalid_configuration','Malformed bootstrap ownership')
    records.append((child,value))
  elif path.name=='launch.json':
   value=private(path)
   if not isinstance(value,dict) or not isinstance(value.get('pid'),int):refuse('invalid_configuration','Malformed helper ownership')
   records.append((path,value))
  elif path.name=='driver.sock':
   if not stat.S_ISSOCK(st.st_mode):refuse('invalid_configuration','Invalid native endpoint')
  elif path.name=='driver.pid':
   if not stat.S_ISREG(st.st_mode):refuse('invalid_configuration','Invalid native PID record')
  else:refuse('invalid_configuration','Invalid lifecycle directory')
 if not all(previous_boot(p,boot) for p in paths) or not all(previous_boot(p,boot,v) for p,v in records):return
 endpoint=home/'driver.sock'
 if endpoint.exists():
  # Only a positively unavailable endpoint can be archived. A listener or a
  # timeout is not reboot evidence and must not be disconnected by recovery.
  try:
   with socket.socket(socket.AF_UNIX) as probe:
    probe.settimeout(1);probe.connect(str(endpoint))
  except OSError as error:
   if error.errno not in [errno.ECONNREFUSED,errno.ENOENT]:raise BootstrapFailure('transport_failure','Old endpoint liveness is uncertain','inspect_native_retirement',cleanup='unconfirmed') from None
  else:raise BootstrapFailure('cleanup_unconfirmed','An endpoint is live despite old ownership records','inspect_native_retirement',cleanup='unconfirmed')
 archive_paths(home,paths,boot,'previous_boot_native_and_connections',snapshots)


def authorization(endpoint,pid,policy_hash):
 status=exchange(endpoint,{'method':'authorization_status'})
 if status.get('companion_lifecycle_version')!=2:refuse('helper_update_required','Helper update required: install the matching native/runtime pair after retirement','update_helper')
 if status.get('daemon_pid')!=pid:refuse('transport_failure','Serving helper identity changed','inspect_native_retirement')
 if status.get('authorization_suspended'):refuse('authorization_revoked','Native authorization was explicitly revoked; expiry renewal is unavailable')
 if not all(status.get(key) is True for key in ['permission_mode_valid','user_policy_valid','managed_policy_valid','capability_manifest_valid','capability_manifest_approved_at_startup']):refuse('invalid_policy','Native policy is malformed, unapproved or invalid')
 manifest=status.get('capability_manifest') or {}
 if manifest.get('sha256')!=policy_hash:refuse('invalid_policy','Serving helper policy identity differs from the saved approval')
 lifetime=manifest.get('lifetime_state')
 if lifetime not in ['valid','idle_expired','absolute_expired']:refuse('invalid_policy','Native lifetime state unavailable')
 if lifetime!='valid' and (manifest.get('deny_count',0)>0 or status.get('user_policy_active') or status.get('managed_policy_active')):refuse('authorization_denied','An explicit policy requires review; it cannot be renewed as ordinary expiry')
 return lifetime

def permissions(binary,endpoint):
 status=exchange(endpoint,{'method':'authorization_status'})
 if status.get('companion_lifecycle_version')!=2:refuse('helper_update_required','Helper lacks policy-independent permission status','update_helper')
 value=status.get('macos_permissions')
 if not isinstance(value,dict) or not all(isinstance(value.get(key),bool) for key in ['accessibility','screen_recording']):refuse('transport_failure','Helper permission preflight is unavailable','reconnect')
 if value['accessibility'] is not True or value['screen_recording'] is not True:refuse('missing_macos_permission','Helper requires Accessibility and Screen Recording permission','grant_macos_permission')

def connection_owner(home,connection_pid=None,allow_idle=False):
 directory=home/'connections'
 if not directory.exists() and not directory.is_symlink():return None
 owned_stat(directory,True)
 for path in sorted(directory.iterdir()):
  if not re.fullmatch(r'[0-9]+\.json',path.name):
   raise BootstrapFailure('cleanup_unconfirmed','Unexpected connection ownership record','inspect_native_retirement',cleanup='unconfirmed',blocker={'kind':'registered_connection'})
  record=private(path);pid=record.get('pid') if isinstance(record,dict) else None
  if type(pid) is not int or pid<=0 or path.name!=str(pid)+'.json':
   raise BootstrapFailure('cleanup_unconfirmed','Malformed connection ownership record','inspect_native_retirement',cleanup='unconfirmed',blocker={'kind':'registered_connection'})
  if pid==connection_pid:continue
  if allow_idle and record.get('controlProtocol')==2:
   try:os.kill(pid,0)
   except ProcessLookupError:
    raise BootstrapFailure('cleanup_unconfirmed','Disconnected peer ownership is unconfirmed','inspect_native_retirement',cleanup='unconfirmed',blocker={'kind':'registered_connection','pid':pid}) from None
   except PermissionError:pass
   continue
  return pid
 return None


def require_connection_owner(home,connection_pid=None,allow_idle=False):
 # Protocol 2 peers retain native/browser authority only while holding the
 # shared controller gate. Legacy or uncertain peers still fence admission.
 pid=connection_owner(home,connection_pid,allow_idle)
 if pid is None:return
 blocker={'kind':'registered_connection','pid':pid}
 try:os.kill(pid,0)
 except ProcessLookupError:
  raise BootstrapFailure('cleanup_unconfirmed','Disconnected client ownership is unconfirmed; retirement evidence is required','inspect_native_retirement',cleanup='unconfirmed',blocker=blocker) from None
 except PermissionError:pass # Presence is not evidence of resource retirement.
 raise BootstrapFailure('competing_client','Another MCP client remains registered; disconnect it normally before transferring ownership','wait_for_owner',blocker=blocker)


def quiescent(home,endpoint,connection_pid=None):
 require_connection_owner(home,connection_pid,allow_idle=True)
 inventory=exchange(endpoint,{'method':'sessions_list'})
 if inventory.get('lifecycle_version')!=1:refuse('helper_update_required','Native lifecycle proof is unavailable','update_helper')
 if inventory.get('count')!=0 or inventory.get('sessions')!=[] or inventory.get('unresolved_cleanup')!=0:
  raise BootstrapFailure('cleanup_unconfirmed','Native sessions or cleanup hooks remain unresolved','inspect_native_retirement',cleanup='unconfirmed')

def verify_helper(profile):
 app=Path(profile['helperApp']);binary=app/'Contents/MacOS/opensky-driver'
 try:actual=digest(binary)
 except OSError:raise BootstrapFailure('helper_update_required','Installed helper is unavailable','update_helper','bootstrap') from None
 if actual!=profile['helperSHA256']:refuse('helper_update_required','Installed helper differs from approved release','update_helper')
 try:subprocess.run(['/usr/bin/codesign','--verify','--strict',str(app)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
 except subprocess.SubprocessError:raise BootstrapFailure('helper_update_required','Helper signature verification failed','update_helper','bootstrap') from None
 return binary


@contextlib.contextmanager
def desktop_admission(profile,boot,delegated=False):
 gate=Path(profile['desktopLease']);token=str(uuid.uuid4())
 if delegated:
  owner=private(gate/'owner.json')
  if owner.get('pid')!=os.getppid() or owner.get('token')!=os.environ.get('COMPANION_CUA_ADMISSION_TOKEN') or owner.get('bootSessionUUID')!=boot['bootSessionUUID']:refuse('competing_client','Renewal requires the current-boot desktop admission owner','wait_for_owner')
 else:
  recover_desktop_gate(profile,boot)
  try:gate.mkdir(mode=0o700)
  except FileExistsError:
   existing=private(gate/'owner.json');pid=existing.get('pid') if isinstance(existing,dict) else None
   raise BootstrapFailure('competing_client','Desktop ownership remains held; no work replayed','wait_for_owner',blocker={'kind':'desktop_owner',**({'pid':pid} if type(pid) is int and pid>0 else {})})
  (gate/'owner.json').write_text(json.dumps({'version':1,'pid':os.getpid(),'token':token,'kind':'bootstrap',**boot}));(gate/'owner.json').chmod(0o600)
 try:yield
 finally:
  if not delegated:
   if private(gate/'owner.json').get('token')!=token:refuse('cleanup_unconfirmed','Bootstrap admission owner changed','inspect_native_retirement')
   shutil.rmtree(gate)


def launch(profile,connection_pid=None,boot=None,connection_only=False):
 binary=verify_helper(profile);app=Path(profile['helperApp'])
 home=Path(profile['home']);home.mkdir(parents=True,exist_ok=True,mode=0o700)
 endpoint=home/'driver.sock';manifest=home/'selected-apps.json'
 source=json.loads((Path(profile['runtime'])/'native-manifest.json').read_text())
 source['resources']['apps']=[{'bundle_id':x,'launch':True,'windows':'all','terminate':'deny'} for x in profile['selectedApps']]
 source['resources']['files']={'write':[{'dir':str(home/'clients'),'recursive':True}]}
 policy=json.dumps(source,sort_keys=True,indent=2)+'\n';policy_hash=hashlib.sha256(policy.encode()).hexdigest();receipt=home/'launch.json'
 if endpoint.exists():
  st=endpoint.lstat()
  if not stat.S_ISSOCK(st.st_mode) or st.st_uid!=os.getuid():refuse('transport_failure','Helper endpoint ownership mismatch','inspect_native_retirement')
  meta=exchange(endpoint,{'method':'metadata'});approved=private(receipt)
  if approved.get('pid')!=meta.get('pid') or approved.get('helperSHA256')!=profile['helperSHA256']:refuse('cleanup_unconfirmed','Helper ownership is unconfirmed; refusing restart','inspect_native_retirement')
  if subprocess.check_output(['/bin/ps','-p',str(meta['pid']),'-o','comm='],text=True).strip()!=str(binary):refuse('cleanup_unconfirmed','Helper executable changed','inspect_native_retirement')
  if digest(manifest)!=approved['policySHA256']:refuse('invalid_policy','Saved manifest changed outside the approved launch')
  lifetime=authorization(endpoint,meta['pid'],policy_identity(manifest))
  if connection_only and approved['policySHA256']!=policy_hash:refuse('invalid_policy','Saved scope changed while peers are connected; reconnect after coordinated retirement')
  if not connection_only and (approved['policySHA256']!=policy_hash or lifetime!='valid'):
   permissions(binary,endpoint) # Missing TCC is not a renewal request.
   quiescent(home,endpoint,connection_pid)
   proof=exchange(endpoint,{'method':'retire_if_quiescent','args':{'expected_pid':meta['pid']}})
   if proof!={'retired':True,'cleanup':'confirmed','daemon_pid':meta['pid'],'lifecycle_version':1}:refuse('cleanup_unconfirmed','Native retirement proof is incomplete','inspect_native_retirement')
   subprocess.run([str(binary),'stop','--socket',str(endpoint),'--expected-pid',str(meta['pid'])],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
   deadline=time.monotonic()+5
   while endpoint.exists() and time.monotonic()<deadline:time.sleep(.05)
   if endpoint.exists():refuse('cleanup_unconfirmed','Old helper did not retire; no replacement started','inspect_native_retirement')
 else:
  # Missing endpoint/PID is not cleanup proof for a prior connection.
  if any((home/'connections').glob('*.json')):refuse('cleanup_unconfirmed','Lost helper with retained connection ownership; native retirement evidence required','inspect_native_retirement')
 if not endpoint.exists():
  lock=home/'bootstrap.lock'
  try:lock.mkdir(mode=0o700)
  except FileExistsError:refuse('competing_client','Helper bootstrap is busy or uncertain','wait_for_owner')
  try:
   if endpoint.exists():refuse('competing_client','Helper appeared during bootstrap; reconnect','wait_for_owner')
   manifest.write_text(policy);manifest.chmod(0o600)
   subprocess.run(['/usr/bin/open','-n','-g',str(app),'--env','CUA_HOME='+str(home),'--args','serve','--no-overlay','--socket',str(endpoint),'--pid-file',str(home/'driver.pid'),'--permission-mode','bounded','--capability-manifest',str(manifest),'--approve-capability-manifest'],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
   deadline=time.monotonic()+12
   while not endpoint.exists() and time.monotonic()<deadline:time.sleep(.1)
   if not endpoint.exists():refuse('transport_failure','Signed helper did not publish its endpoint','reconnect')
   meta=exchange(endpoint,{'method':'metadata'})
   receipt.write_text(json.dumps({'pid':meta['pid'],'policySHA256':policy_hash,'helperSHA256':profile['helperSHA256'],**(boot or {})}));receipt.chmod(0o600)
  finally:lock.rmdir()
 st=endpoint.lstat()
 if not stat.S_ISSOCK(st.st_mode) or st.st_uid!=os.getuid():refuse('transport_failure','Helper endpoint ownership mismatch','inspect_native_retirement')
 meta=exchange(endpoint,{'method':'metadata'});approved=private(receipt)
 if meta.get('embedded') is not False or meta.get('contract_version')!='0.8.0-opensky.1' or meta.get('tools_list_schema_version')!='1':refuse('helper_update_required','Incompatible standalone helper protocol','update_helper')
 if any(approved.get(k)!=v for k,v in {'pid':meta['pid'],'policySHA256':policy_hash,'helperSHA256':profile['helperSHA256']}.items()) or (boot and approved.get('bootSessionUUID',boot['bootSessionUUID'])!=boot['bootSessionUUID']) or digest(manifest)!=policy_hash:refuse('invalid_policy','Selected apps/release changed; helper identity differs')
 if subprocess.check_output(['/bin/ps','-p',str(meta['pid']),'-o','comm='],text=True).strip()!=str(binary):refuse('transport_failure','Endpoint does not match signed helper','inspect_native_retirement')
 if authorization(endpoint,meta['pid'],policy_identity(manifest))!='valid' and not connection_only:refuse('policy_expired','Helper policy expired during readiness; no cell evaluated','reconnect')
 permissions(binary,endpoint)
 return binary,home,endpoint

def main():
 p=argparse.ArgumentParser();p.add_argument('--profile',required=True);p.add_argument('--check',action='store_true');p.add_argument('--renew',action='store_true');a=p.parse_args()
 profile=private(Path(a.profile));runtime=Path(profile['runtime'])
 for relative,expected in profile['files'].items():
  if digest(runtime/relative)!=expected:refuse('invalid_configuration','Installed runtime integrity mismatch')
 verify_helper(profile) # Before any recovery mutates lifecycle files.
 boot=boot_identity();delegated=a.renew;marker=None
 with state_guard(Path(profile['home'])):
  home=Path(profile['home'])
  if not delegated:
   recover_desktop_gate(profile,boot)
   recover_previous_boot(profile,boot)
  require_connection_owner(home,os.getppid() if delegated else None,allow_idle=True)
  # Connecting to a live compatible helper only observes readiness. It neither
  # acquires control nor renews/restarts a helper used by another controller.
  if not delegated and (home/'driver.sock').exists():
   binary,home,endpoint=launch(profile,boot=boot,connection_only=True)
  else:
   with desktop_admission(profile,boot,delegated):
    binary,home,endpoint=launch(profile,os.getppid() if delegated else None,boot)
  if not a.check and not delegated:
   connections=home/'connections';connections.mkdir(mode=0o700,exist_ok=True)
   marker=connections/(str(os.getpid())+'.json');marker.write_text(json.dumps({'pid':os.getpid(),'release':profile['release'],'controlProtocol':2,**boot}));marker.chmod(0o600)
 if a.check or delegated:print(json.dumps({'server':'companion-computer-use','release':profile['release'],'readiness':'ready','selectedApps':profile['selectedApps'],'permissions':'granted','browser':'not_probed'}));return
 env=dict(os.environ)
 env.update({'COMPANION_CUA_BINARY':str(binary),'COMPANION_CUA_APP':profile['helperApp'],'COMPANION_CUA_HOME':str(home),'COMPANION_CUA_SOCKET':str(endpoint),'COMPANION_CUA_NATIVE_TRANSPORT':'daemon','COMPANION_CUA_RELEASE':profile['release'],'COMPANION_CUA_PROFILE':str(Path(a.profile).resolve()),'COMPANION_CUA_BOOTSTRAP':str(runtime/'bootstrap.py'),'COMPANION_CUA_SELECTED_APPS':json.dumps(profile['selectedApps']),'COMPANION_CUA_DESKTOP_LEASE':profile['desktopLease'],'COMPANION_CUA_BROWSER_MODE':'existing','COMPANION_CUA_BROWSER_EXECUTABLE':profile['chromeExecutable'],'COMPANION_CUA_EXTENSION_TOKEN_FILE':profile['chromeTokenFile']})
 env['COMPANION_CUA_CONNECTION_MARKER']=str(marker)
 env['COMPANION_CUA_BOOT_SESSION_UUID']=boot['bootSessionUUID']
 env.setdefault('COMPANION_CUA_FOREGROUND','allow');env.setdefault('COMPANION_CUA_COORDINATES','deny')
 os.execve(profile['node'],[profile['node'],str(runtime/'dist/server.js')],env)

def report(error):
 issue=error.issue if isinstance(error,BootstrapFailure) else BootstrapFailure('bootstrap_failure','Bootstrap failed','repair_configuration','bootstrap').issue
 # No exception strings, config contents or subprocess stderr cross this lane.
 fd=os.environ.get('COMPANION_CUA_HOST_FD')
 if fd and fd.isdigit() and 3<=int(fd)<=1024:
  try:os.write(int(fd),(json.dumps({'event':'startup_failed','protocol':1,'error':issue})+'\n').encode())
  except OSError:pass
 print(json.dumps({'computerUseError':issue}),file=sys.stderr)
if __name__=='__main__':
 try:main()
 except Exception as error:report(error);sys.exit(1)
