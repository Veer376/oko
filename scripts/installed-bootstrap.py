#!/usr/bin/env python3
"""Private installed runtime launcher. stdout is reserved for MCP."""
import argparse,hashlib,json,os,socket,stat,subprocess,sys,time,shutil,uuid
from pathlib import Path

def digest(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def private(path):
 st=path.lstat()
 if not stat.S_ISREG(st.st_mode) or st.st_uid!=os.getuid() or st.st_mode&0o077:raise RuntimeError('Connection profile must be an owned private regular file')
 return json.loads(path.read_text())
def exchange(path,message):
 with socket.socket(socket.AF_UNIX) as sock:
  sock.settimeout(3);sock.connect(str(path));sock.sendall((json.dumps(message)+'\n').encode());data=b''
  while b'\n' not in data:
   data+=sock.recv(65536)
   if not data or len(data)>1048576:raise RuntimeError('Invalid helper response')
  value=json.loads(data.split(b'\n')[0])
  if not value.get('ok'):raise RuntimeError('Helper refused readiness')
  return value['result']
def launch(profile):
 app=Path(profile['helperApp']);binary=app/'Contents/MacOS/opensky-driver'
 if digest(binary)!=profile['helperSHA256']:raise RuntimeError('Installed helper differs from approved release')
 subprocess.run(['/usr/bin/codesign','--verify','--strict',str(app)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
 home=Path(profile['home']);home.mkdir(parents=True,exist_ok=True,mode=0o700)
 endpoint=home/'driver.sock';manifest=home/'selected-apps.json'
 source=json.loads((Path(profile['runtime'])/'native-manifest.json').read_text())
 source['resources']['apps']=[{'bundle_id':x,'launch':True,'windows':'all','terminate':'deny'} for x in profile['selectedApps']]
 source['resources']['files']={'write':[{'dir':str(home/'clients'),'recursive':True}]}
 policy=json.dumps(source,sort_keys=True,indent=2)+'\n';policy_hash=hashlib.sha256(policy.encode()).hexdigest()
 receipt=home/'launch.json'
 if endpoint.exists():
  meta=exchange(endpoint,{'method':'metadata'});approved=private(receipt)
  if approved.get('policySHA256')!=policy_hash:
   # Connection reservations are removed only by confirmed runtime cleanup.
   if any((home/'connections').glob('*.json')):raise RuntimeError('Selected-app change pending: retire all connected MCP clients, then reconnect')
   if approved.get('pid')!=meta.get('pid') or approved.get('helperSHA256')!=profile['helperSHA256']:raise RuntimeError('Helper ownership is unconfirmed; refusing policy restart')
   if subprocess.check_output(['/bin/ps','-p',str(meta['pid']),'-o','comm='],text=True).strip()!=str(binary):raise RuntimeError('Helper executable changed')
   subprocess.run([str(binary),'stop','--socket',str(endpoint),'--expected-pid',str(meta['pid'])],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
   deadline=time.monotonic()+5
   while endpoint.exists() and time.monotonic()<deadline:time.sleep(.05)
   if endpoint.exists():raise RuntimeError('Old helper did not retire; no replacement started')
 if not endpoint.exists():
  lock=home/'bootstrap.lock'
  try:lock.mkdir(mode=0o700)
  except FileExistsError:raise RuntimeError('Helper bootstrap is busy or uncertain; inspect before recovery')
  try:
   if endpoint.exists():raise RuntimeError('Helper appeared during bootstrap; reconnect')
   manifest.write_text(policy);manifest.chmod(0o600)
   subprocess.run(['/usr/bin/open','-n','-g',str(app),'--env','CUA_HOME='+str(home),'--args','serve','--no-overlay','--socket',str(endpoint),'--pid-file',str(home/'driver.pid'),'--permission-mode','bounded','--capability-manifest',str(manifest),'--approve-capability-manifest'],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
   deadline=time.monotonic()+12
   while not endpoint.exists() and time.monotonic()<deadline:time.sleep(.1)
   if not endpoint.exists():raise RuntimeError('Signed helper did not publish its endpoint')
   meta=exchange(endpoint,{'method':'metadata'})
   receipt.write_text(json.dumps({'pid':meta['pid'],'policySHA256':policy_hash,'helperSHA256':profile['helperSHA256']}));receipt.chmod(0o600)
  finally:lock.rmdir()
 st=endpoint.lstat()
 if not stat.S_ISSOCK(st.st_mode) or st.st_uid!=os.getuid():raise RuntimeError('Helper endpoint ownership mismatch')
 meta=exchange(endpoint,{'method':'metadata'});approved=private(receipt)
 if meta.get('embedded') is not False or meta.get('contract_version')!='0.8.0-opensky.1' or meta.get('tools_list_schema_version')!='1':raise RuntimeError('Incompatible standalone helper protocol')
 if approved!={'pid':meta['pid'],'policySHA256':policy_hash,'helperSHA256':profile['helperSHA256']} or digest(manifest)!=policy_hash:raise RuntimeError('Selected apps/release changed; retire the existing helper before reconnecting')
 comm=subprocess.check_output(['/bin/ps','-p',str(meta['pid']),'-o','comm='],text=True).strip()
 if comm!=str(binary):raise RuntimeError('Endpoint process does not match the signed helper')
 return binary,home,endpoint

def main():
 p=argparse.ArgumentParser();p.add_argument('--profile',required=True);p.add_argument('--check',action='store_true');a=p.parse_args()
 profile=private(Path(a.profile));runtime=Path(profile['runtime'])
 # Validate the complete installed snapshot, including dependencies and facade.
 for relative,expected in profile['files'].items():
  if digest(runtime/relative)!=expected:raise RuntimeError('Installed runtime integrity mismatch: '+relative)
 # Bootstrap/config changes share admission with executing cells.
 gate=Path(profile['desktopLease'])
 try:gate.mkdir(mode=0o700)
 except FileExistsError:raise RuntimeError('Desktop busy or cleanup unconfirmed; reconnect did not replay work')
 marker=None
 try:
  (gate/'owner.json').write_text(json.dumps({'version':1,'pid':os.getpid(),'token':str(uuid.uuid4()),'kind':'bootstrap'}))
  binary,home,endpoint=launch(profile)
  if not a.check:
   connections=home/'connections';connections.mkdir(mode=0o700,exist_ok=True)
   marker=connections/(str(os.getpid())+'.json');marker.write_text(json.dumps({'pid':os.getpid(),'release':profile['release']}));marker.chmod(0o600)
 finally:shutil.rmtree(gate)
 if a.check:print(json.dumps({'server':'companion-computer-use','release':profile['release'],'readiness':'ready','selectedApps':profile['selectedApps'],'permissions':'not_probed','browser':'extension_configured'}));return
 env=dict(os.environ)
 env.update({'COMPANION_CUA_BINARY':str(binary),'COMPANION_CUA_APP':profile['helperApp'],'COMPANION_CUA_HOME':str(home),'COMPANION_CUA_SOCKET':str(endpoint),'COMPANION_CUA_NATIVE_TRANSPORT':'daemon','COMPANION_CUA_RELEASE':profile['release'],'COMPANION_CUA_SELECTED_APPS':json.dumps(profile['selectedApps']),'COMPANION_CUA_DESKTOP_LEASE':profile['desktopLease'],'COMPANION_CUA_BROWSER_MODE':'existing','COMPANION_CUA_BROWSER_EXECUTABLE':profile['chromeExecutable'],'COMPANION_CUA_EXTENSION_TOKEN_FILE':profile['chromeTokenFile']})
 env['COMPANION_CUA_CONNECTION_MARKER']=str(marker)
 env.setdefault('COMPANION_CUA_FOREGROUND','allow');env.setdefault('COMPANION_CUA_COORDINATES','deny')
 os.execve(profile['node'],[profile['node'],str(runtime/'dist/server.js')],env)
if __name__=='__main__':
 try:main()
 except Exception as error:print('Companion Computer Use: '+str(error),file=sys.stderr);sys.exit(1)
