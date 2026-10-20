#!/usr/bin/env python3
"""Own a disposable signed helper/fixture session for sequential paired trials."""
import argparse,datetime,hashlib,json,pathlib,subprocess,time,uuid
import desktop_test_gate
ROOT=pathlib.Path(__file__).resolve().parents[1]
p=argparse.ArgumentParser(description=__doc__);p.add_argument('mode',choices=['start','stop']);a=p.parse_args()
config=json.loads((ROOT/'build/fixture-runtime.json').read_text());pointer=ROOT/'build/native-milestone-current.json';lock=ROOT/'build/native-comparison.lock'
def read(p):return json.loads(p.read_text())
def write(p,v):p.write_text(json.dumps(v,indent=2)+'\n')
def comm(pid):return subprocess.check_output(['ps','-p',str(pid),'-o','comm='],text=True).strip()
def wait(predicate):
 for _ in range(240):
  try:
   value=predicate()
   if value:return value
  except (FileNotFoundError,json.JSONDecodeError,subprocess.CalledProcessError):pass
  time.sleep(.05)
 raise RuntimeError('Owned session precondition/cleanup timed out')
def gone(pid):return subprocess.run(['kill','-0',str(pid)],capture_output=True).returncode!=0
def cleanup(c):
 out=pathlib.Path(c['directory']);owned=read(out/'owned-processes.json');result={}
 pending=out/'fixture-restart-pending.json'
 if pending.exists():
  transition=read(pending);binary=str(pathlib.Path(c['fixture'])/'Contents/MacOS/fixture')
  assert transition['runID']==c['runID'] and transition['fixtureBinary']==binary and transition['oracle']==c['oracle']
  # LaunchServices may create the next fixture before its PID is recorded.
  # Recover ownership only through this session's exact executable+oracle args.
  matches=[]
  for line in subprocess.check_output(['ps','-axo','pid=,comm='],text=True).splitlines():
   parts=line.strip().split(None,1)
   if len(parts)!=2 or parts[1]!=binary:continue
   pid=int(parts[0]);command=subprocess.check_output(['ps','-p',str(pid),'-o','command='],text=True).strip()
   if command==binary+' '+c['oracle']:matches.append(pid)
  assert len(matches)<=1,'Ambiguous fixture ownership during restart cleanup'
  owned['fixturePid']=matches[0] if matches else None
  write(out/'owned-processes.json',owned);result['restartOwnershipReconciled']=True
 if owned.get('fixturePid'):
  pid=owned['fixturePid'];assert read(pathlib.Path(c['oracle'])/'state.json')['pid']==pid;assert comm(pid)==str(pathlib.Path(c['fixture'])/'Contents/MacOS/fixture')
  assert c['oracle'] in subprocess.check_output(['ps','-p',str(pid),'-o','command='],text=True)
  tmp=pathlib.Path(c['oracle'])/'quit.tmp';write(tmp,{'id':str(uuid.uuid4()),'action':'quit'});tmp.replace(pathlib.Path(c['oracle'])/'command.json');wait(lambda:gone(pid));result['fixtureStopped']=True
 if owned.get('helperPid'):
  pid=owned['helperPid'];assert comm(pid)==config['binaryPath'];assert config['socket'] in subprocess.check_output(['lsof','-n','-a','-U','-p',str(pid)],text=True)
  subprocess.run([config['binaryPath'],'stop','--socket',config['socket'],'--expected-pid',str(pid)],check=True);wait(lambda:gone(pid));result['helperStopped']=True
 write(out/'cleanup.json',result)
 if c.get('helperLaunchAttempted') and result.get('helperStopped'):desktop_test_gate.release(c['runID'])
 assert read(lock/'owner.json')['runID']==c['runID'];(lock/'owner.json').unlink();lock.rmdir();print(json.dumps(result))
if a.mode=='stop':cleanup(read(pointer));raise SystemExit
fixture=ROOT/'build/Companion Native Fixture.app';binary=fixture/'Contents/MacOS/fixture';running={s.strip() for s in subprocess.check_output(['ps','-axo','comm='],text=True).splitlines()}
assert not pathlib.Path(config['socket']).exists() and str(binary) not in running,'Existing endpoint/fixture is not owned by this run'
for app in [fixture,pathlib.Path(config['appPath'])]:subprocess.run(['codesign','--verify','--strict',str(app)],check=True)
stamp=read(fixture/'Contents/Resources/fixture-build.json');assert stamp['source_sha256']==hashlib.sha256((ROOT/'tests/NativeFixture.swift').read_bytes()).hexdigest()
run_id=str(uuid.uuid4());out=ROOT/'research/evidence/native-milestone'/(datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H-%M-%SZ')+'-'+run_id);out.mkdir(parents=True);oracle=out/'fixture';oracle.mkdir();lock.mkdir();write(lock/'owner.json',{'runID':run_id,'scope':'owned milestone session'})
c={'directory':str(out),'oracle':str(oracle),'fixture':str(fixture),'referenceBaseline':'2026-10-18T19-54-54Z-4c176371','helper_sha256':hashlib.sha256(pathlib.Path(config['binaryPath']).read_bytes()).hexdigest(),'fixture_sha256':hashlib.sha256(binary.read_bytes()).hexdigest(),'runID':run_id};write(pointer,c);owned={};write(out/'owned-processes.json',owned)
try:
 desktop_test_gate.acquire(run_id,config)
 c['helperLaunchAttempted']=True;write(pointer,c)
 subprocess.run(['open','-n','-g',config['appPath'],'--env','CUA_HOME='+config['homeDir'],'--args','serve','--no-overlay','--socket',config['socket'],'--pid-file',config['homeDir']+'/driver.pid','--permission-mode','bounded','--capability-manifest',str(ROOT/'build/native-fixture-manifest.json'),'--approve-capability-manifest'],check=True)
 def helper():
  pid=int(pathlib.Path(config['homeDir'],'driver.pid').read_text());return pid if comm(pid)==config['binaryPath'] and config['socket'] in subprocess.check_output(['lsof','-n','-a','-U','-p',str(pid)],text=True) else None
 owned['helperPid']=wait(helper);write(out/'owned-processes.json',owned)
 subprocess.run(['open','-n',str(fixture),'--args',str(oracle)],check=True)
 def target():
  pid=read(oracle/'state.json')['pid'];return pid if comm(pid)==str(binary) and str(oracle) in subprocess.check_output(['ps','-p',str(pid),'-o','command='],text=True) else None
 owned['fixturePid']=wait(target);write(out/'owned-processes.json',owned);write(out/'context.json',c);print(json.dumps(c))
except BaseException:
 cleanup(c);raise
