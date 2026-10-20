#!/usr/bin/env python3
from pathlib import Path
import subprocess,json,time,traceback,shutil,argparse,hashlib,os
from uuid import uuid4
import desktop_test_gate
ROOT=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser(description='Opt-in sequential candidate-only signed native regression. No reference parity claim.')
parser.add_argument('--run',action='store_true');parser.add_argument('--plan',action='store_true');parser.add_argument('--config',type=Path,default=ROOT/'build/fixture-runtime.json')
parser.add_argument('--host-controlled',action='store_true',help='Run eleven signed Stop/recovery scenarios through the inherited host pipe')
args=parser.parse_args()
if not args.run and not args.plan:parser.error('--run is required to launch only the owned helper and disposable fixture')
os.chdir(ROOT);config_path=args.config.resolve();config=json.loads(config_path.read_text())
stages=[('foreground',['scripts/native-foreground-acceptance.mjs','--run'],'native-foreground-acceptance.json'),('lifecycle',['scripts/native-target-lifecycle.mjs','--run'],'native-target-lifecycle.json'),('input',['scripts/native-input-acceptance.mjs','--run'],'native-input-acceptance.json'),('clients',['scripts/native-multi-client-acceptance.mjs','--run'],'native-multi-client-acceptance.json'),('gesture',['scripts/native-gesture-acceptance.mjs','--run'],'native-gesture-acceptance.json')]
names={'set_value':'native-stop','paste':'native-paste-stop','type_text':'native-typing-stop','select_text':'native-selection-stop','press_key':'native-key-stop','hotkey':'native-hotkey-stop','click':'native-click-stop','secondary':'native-secondary-stop','drag':'native-drag-stop','scroll':'native-scroll-stop','scroll_indexed':'native-indexed-scroll-stop'}
stages += [('stop-'+op,['scripts/native-stop-acceptance.mjs','--run','--operation',op],name+'-acceptance.json') for op,name in names.items()]
if args.host_controlled:
 stages=[(name,command+['--host-controlled'],'host-'+report) for name,command,report in stages if name.startswith('stop-')]
for _,stage_args,_ in stages:stage_args.extend(['--config',str(config_path)])
if args.plan:
 print(json.dumps({'candidateOnly':True,'hostControlled':args.host_controlled,'config':str(config_path),'stages':stages},indent=2));raise SystemExit(0)
report_name='native-host-regression' if args.host_controlled else 'native-regression'
OUT=ROOT/'research/evidence'/report_name/f'{time.strftime("%Y-%m-%dT%H-%M-%SZ",time.gmtime())}-{uuid4()}'
OUT.mkdir(parents=True);ORACLE=ROOT/'research/evidence/native-fixture';ORACLE.mkdir(exist_ok=True)
fixture=ROOT/'build/Companion Native Fixture.app';binary=str(fixture/'Contents/MacOS/fixture');owner=None;fixture_started=False;failure=None;records=[]
lock=ROOT/'build/native-comparison.lock';lock.mkdir();run_id=str(uuid4());(lock/'owner.json').write_text(json.dumps({'runID':run_id,'pid':os.getpid(),'scope':'signed regression only'}))
inputs=[ROOT/'package-lock.json',ROOT/'patches/native-identity.patch',Path(config['binaryPath']),Path(binary)]
inputs += [p for folder in ['src','dist','scripts','tests','vendor/opensky/dist'] for p in (ROOT/folder).rglob('*') if p.is_file() and p.suffix in ['.ts','.js','.mjs','.py','.swift'] and '__pycache__' not in p.parts]
def hashes():return {str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(set(inputs))}
before=None
gate_owned=False;helper_launched=False;helper_retired=False;fixture_retired=False

def comm(pid):return subprocess.check_output(['ps','-p',str(pid),'-o','comm='],text=True).strip()
def read():return json.loads((ORACLE/'state.json').read_text())
def wait(test,timeout=12):
 end=time.monotonic()+timeout
 while time.monotonic()<end:
  try:
   v=test()
   if v:return v
  except (FileNotFoundError,json.JSONDecodeError,subprocess.CalledProcessError):pass
  time.sleep(.05)
 raise RuntimeError('Precondition timed out')
def current_fixture():
 s=read();pid=s['pid'];assert comm(pid)==binary;assert str(ORACLE) in subprocess.check_output(['ps','-p',str(pid),'-o','command='],text=True);return pid
try:
 desktop_test_gate.acquire(run_id,config);gate_owned=True
 running=[p.strip() for p in subprocess.check_output(['ps','-axo','comm='],text=True).splitlines()];assert not Path(config['socket']).exists() and binary not in running
 before=hashes();(OUT/'inputs-before.json').write_text(json.dumps(before,indent=2)+'\n')
 for item in ['src','scripts','tests','dist']:
  shutil.copytree(ROOT/item,OUT/'sources'/item,ignore=shutil.ignore_patterns('__pycache__'))
 helper_launched=True
 subprocess.run(['open','-n','-g',config['appPath'],'--env','CUA_HOME='+config['homeDir'],'--args','serve','--no-overlay','--socket',config['socket'],'--pid-file',config['homeDir']+'/driver.pid','--permission-mode','bounded','--capability-manifest',str(ROOT/'build/native-fixture-manifest.json'),'--approve-capability-manifest'],check=True)
 def helper_ready():
  pid=int(Path(config['homeDir'],'driver.pid').read_text());return pid if comm(pid)==config['binaryPath'] and config['socket'] in subprocess.check_output(['lsof','-n','-a','-U','-p',str(pid)],text=True) else None
 owner=wait(helper_ready)
 subprocess.run(['open','-n',str(fixture),'--args',str(ORACLE)],check=True);fixture_started=True;wait(current_fixture)

 for name,stage_args,report in stages:
  subprocess.run(['open','-a',str(fixture)],check=True);current_fixture();started=time.time();result=subprocess.run(['node',*stage_args],capture_output=True,text=True)
  (OUT/(name+'-command.json')).write_text(json.dumps({'args':stage_args,'startedWall':started,'finishedWall':time.time(),'exit':result.returncode,'stdout':result.stdout,'stderr':result.stderr},indent=2)+'\n')
  src=ROOT/'research'/report
  assert src.exists() and src.stat().st_mtime>=started, 'Missing fresh stage report; old results cannot count'
  d=json.loads(src.read_text())
  if d:shutil.copyfile(src,OUT/report)
  record={'stage':name,'exit':result.returncode,'report':report,'checks':len((d or {}).get('checks',[])),'failure':(d or {}).get('failure',(d or {}).get('failures'))};records.append(record);print(json.dumps(record),flush=True)
  if result.returncode or not d or not record['checks'] or record['failure']:raise RuntimeError(name+' failed; retained and no replay')
except BaseException:failure=traceback.format_exc()
finally:
 if fixture_started:
  try:shutil.copyfile(ORACLE/'state.json',OUT/'final-fixture-state.json')
  except BaseException:failure=(failure or '')+'\nfinal state: '+traceback.format_exc()
 if fixture_started:
  try:
   pid=current_fixture();p=ORACLE/'quit.tmp';p.write_text(json.dumps({'id':str(uuid4()),'action':'quit'}));p.replace(ORACLE/'command.json');wait(lambda:subprocess.run(['kill','-0',str(pid)],capture_output=True).returncode!=0);fixture_retired=True
  except BaseException:failure=(failure or '')+'\ncleanup fixture: '+traceback.format_exc()
 if owner:
  try:
   assert comm(owner)==config['binaryPath'];assert config['socket'] in subprocess.check_output(['lsof','-n','-a','-U','-p',str(owner)],text=True)
   subprocess.run([config['binaryPath'],'stop','--socket',config['socket'],'--expected-pid',str(owner)],check=True);wait(lambda:subprocess.run(['kill','-0',str(owner)],capture_output=True).returncode!=0);helper_retired=True
  except BaseException:failure=(failure or '')+'\ncleanup helper: '+traceback.format_exc()
 if gate_owned and (not helper_launched or helper_retired) and (not fixture_started or fixture_retired):desktop_test_gate.release(run_id)
 try:
  after=hashes();(OUT/'inputs-after.json').write_text(json.dumps(after,indent=2)+'\n')
  if before is not None and after!=before:failure=(failure or '')+'\nFrozen input identities changed during regression'
 except BaseException:failure=(failure or '')+'\ninput verification: '+traceback.format_exc()
 (OUT/'runner.py').write_bytes(Path(__file__).read_bytes());(OUT/'report.json').write_text(json.dumps({'records':records,'failure':failure,'helperPid':owner,'fixtureStarted':fixture_started},indent=2)+'\n');assert json.loads((lock/'owner.json').read_text())['runID']==run_id;(lock/'owner.json').unlink();lock.rmdir();print(json.dumps({'out':str(OUT),'failure':failure}),flush=True)
 (ROOT/'research'/(report_name+'.json')).write_text(json.dumps({'evidence':str(OUT),'records':records,'failure':failure,'candidateOnly':True,'hostControlled':args.host_controlled,'checks':sum(r['checks'] for r in records)},indent=2)+'\n')
 manifest={str(p.relative_to(OUT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in OUT.rglob('*') if p.is_file()}
 (OUT/'artifact-manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
 if failure:raise SystemExit(1)
