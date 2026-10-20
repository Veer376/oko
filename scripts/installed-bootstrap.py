#!/usr/bin/env python3
"""Private installed runtime launcher. stdout is reserved for MCP."""
import argparse, hashlib, json, os, socket, stat, subprocess, sys, time, shutil, uuid
from pathlib import Path

class BootstrapFailure(RuntimeError):
 def __init__(self, code, message, recovery='repair_configuration', phase='readiness'):
  super().__init__(message)
  self.issue=dict(code=code,phase=phase,delivery='not_dispatched',cleanup='not_required',recovery=recovery,correlationID=str(uuid.uuid4()))

def refuse(code,message,recovery='repair_configuration'):raise BootstrapFailure(code,message,recovery)
def digest(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def policy_identity(path):
 data=Path(path).read_bytes();version=json.loads(data)['version']
 domain='cua-driver-capability-manifest' if version==3 else 'cua-driver-session-policy'
 return hashlib.sha256((domain+'-v'+str(version)+'\0').encode()+data).hexdigest()
def private(path):
 st=path.lstat()
 if not stat.S_ISREG(st.st_mode) or st.st_uid!=os.getuid() or st.st_mode&0o077:refuse('invalid_configuration','Connection profile must be an owned private regular file')
 return json.loads(path.read_text())
def exchange(path,message):
 with socket.socket(socket.AF_UNIX) as sock:
  sock.settimeout(3);sock.connect(str(path));sock.sendall((json.dumps(message)+'\n').encode());data=b''
  while b'\n' not in data:
   chunk=sock.recv(65536)
   if not chunk:refuse('transport_failure','Helper disconnected before its acknowledgement','inspect_native_retirement')
   data+=chunk
   if len(data)>1048576:refuse('transport_failure','Invalid helper response','inspect_native_retirement')
  value=json.loads(data.split(b'\n')[0])
  if not value.get('ok'):refuse('transport_failure','Helper refused readiness','inspect_native_retirement')
  return value['result']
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

def quiescent(home,endpoint,connection_pid=None):
 # Reservations survive failed shutdown. Never reap one merely because its PID
 # disappeared. A current connection may retire its own sessions, then renew.
 reservations=list((home/'connections').glob('*.json'))
 if any(p.name!=str(connection_pid)+'.json' for p in reservations):refuse('competing_client','Retire all connected MCP clients before renewing the helper','wait_for_owner')
 inventory=exchange(endpoint,{'method':'sessions_list'})
 if inventory.get('lifecycle_version')!=1:refuse('helper_update_required','Native lifecycle proof is unavailable','update_helper')
 if inventory.get('count')!=0 or inventory.get('sessions')!=[] or inventory.get('unresolved_cleanup')!=0:refuse('cleanup_unconfirmed','Native sessions or cleanup hooks remain unresolved','inspect_native_retirement')

def launch(profile,connection_pid=None):
 app=Path(profile['helperApp']);binary=app/'Contents/MacOS/opensky-driver'
 if digest(binary)!=profile['helperSHA256']:refuse('helper_update_required','Installed helper differs from approved release','update_helper')
 subprocess.run(['/usr/bin/codesign','--verify','--strict',str(app)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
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
  if approved['policySHA256']!=policy_hash or lifetime!='valid':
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
   receipt.write_text(json.dumps({'pid':meta['pid'],'policySHA256':policy_hash,'helperSHA256':profile['helperSHA256']}));receipt.chmod(0o600)
  finally:lock.rmdir()
 st=endpoint.lstat()
 if not stat.S_ISSOCK(st.st_mode) or st.st_uid!=os.getuid():refuse('transport_failure','Helper endpoint ownership mismatch','inspect_native_retirement')
 meta=exchange(endpoint,{'method':'metadata'});approved=private(receipt)
 if meta.get('embedded') is not False or meta.get('contract_version')!='0.8.0-opensky.1' or meta.get('tools_list_schema_version')!='1':refuse('helper_update_required','Incompatible standalone helper protocol','update_helper')
 if approved!={'pid':meta['pid'],'policySHA256':policy_hash,'helperSHA256':profile['helperSHA256']} or digest(manifest)!=policy_hash:refuse('invalid_policy','Selected apps/release changed; helper identity differs')
 if subprocess.check_output(['/bin/ps','-p',str(meta['pid']),'-o','comm='],text=True).strip()!=str(binary):refuse('transport_failure','Endpoint does not match signed helper','inspect_native_retirement')
 if authorization(endpoint,meta['pid'],policy_identity(manifest))!='valid':refuse('policy_expired','Helper policy expired during readiness; no cell evaluated','reconnect')
 permissions(binary,endpoint)
 return binary,home,endpoint

def main():
 p=argparse.ArgumentParser();p.add_argument('--profile',required=True);p.add_argument('--check',action='store_true');p.add_argument('--renew',action='store_true');a=p.parse_args()
 profile=private(Path(a.profile));runtime=Path(profile['runtime'])
 for relative,expected in profile['files'].items():
  if digest(runtime/relative)!=expected:refuse('invalid_configuration','Installed runtime integrity mismatch')
 gate=Path(profile['desktopLease']);delegated=a.renew;token=str(uuid.uuid4());marker=None
 if delegated:
  owner=private(gate/'owner.json')
  if owner.get('pid')!=os.getppid() or owner.get('token')!=os.environ.get('COMPANION_CUA_ADMISSION_TOKEN'):refuse('competing_client','Renewal requires the current desktop admission owner','wait_for_owner')
 else:
  try:gate.mkdir(mode=0o700)
  except FileExistsError:refuse('competing_client','Desktop busy or cleanup unconfirmed; no work replayed','wait_for_owner')
  (gate/'owner.json').write_text(json.dumps({'version':1,'pid':os.getpid(),'token':token,'kind':'bootstrap'}));(gate/'owner.json').chmod(0o600)
 try:
  binary,home,endpoint=launch(profile,os.getppid() if delegated else None)
  if not a.check and not delegated:
   connections=home/'connections';connections.mkdir(mode=0o700,exist_ok=True)
   marker=connections/(str(os.getpid())+'.json');marker.write_text(json.dumps({'pid':os.getpid(),'release':profile['release']}));marker.chmod(0o600)
 finally:
  if not delegated:
   if private(gate/'owner.json').get('token')!=token:refuse('cleanup_unconfirmed','Bootstrap admission owner changed','inspect_native_retirement')
   shutil.rmtree(gate)
 if a.check or delegated:print(json.dumps({'server':'companion-computer-use','release':profile['release'],'readiness':'ready','selectedApps':profile['selectedApps'],'permissions':'granted','browser':'not_probed'}));return
 env=dict(os.environ)
 env.update({'COMPANION_CUA_BINARY':str(binary),'COMPANION_CUA_APP':profile['helperApp'],'COMPANION_CUA_HOME':str(home),'COMPANION_CUA_SOCKET':str(endpoint),'COMPANION_CUA_NATIVE_TRANSPORT':'daemon','COMPANION_CUA_RELEASE':profile['release'],'COMPANION_CUA_PROFILE':str(Path(a.profile).resolve()),'COMPANION_CUA_BOOTSTRAP':str(runtime/'bootstrap.py'),'COMPANION_CUA_SELECTED_APPS':json.dumps(profile['selectedApps']),'COMPANION_CUA_DESKTOP_LEASE':profile['desktopLease'],'COMPANION_CUA_BROWSER_MODE':'existing','COMPANION_CUA_BROWSER_EXECUTABLE':profile['chromeExecutable'],'COMPANION_CUA_EXTENSION_TOKEN_FILE':profile['chromeTokenFile']})
 env['COMPANION_CUA_CONNECTION_MARKER']=str(marker)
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
