#!/usr/bin/env python3
"""Freeze the built MCP runtime and write its private connection profile."""
import argparse,hashlib,json,os,shutil,subprocess,tempfile,importlib.util
from pathlib import Path
ROOT=Path(__file__).resolve().parent.parent
SPEC=importlib.util.spec_from_file_location('installed_bootstrap',ROOT/'scripts/installed-bootstrap.py')
BOOT=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(BOOT)

def hashes(root):return {str(p.relative_to(root)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(root.rglob('*')) if p.is_file()}
def main():
 p=argparse.ArgumentParser();p.add_argument('--app',default=str(Path.home()/'Applications/Companion Computer Use.app'));p.add_argument('--node',default=shutil.which('node'));p.add_argument('--select-app',action='append',default=[]);p.add_argument('--root',default=str(Path.home()/'Library/Application Support/CompanionComputerUse/installed'));a=p.parse_args()
 base=Path(a.root);base.mkdir(parents=True,exist_ok=True,mode=0o700)
 profile_path=base/'connection.json';old=json.loads(profile_path.read_text()) if profile_path.exists() else {}
 # Installation shares bootstrap serialization; only proven previous-boot
 # records may be archived. Current-boot reservations still block replacement.
 approval={'helperApp':str(Path(a.app).resolve()),'helperSHA256':BOOT.digest(Path(a.app)/'Contents/MacOS/opensky-driver'),'home':str(base.parent/'personal'),'desktopLease':str(base.parent/'desktop-control.lock')}
 BOOT.verify_helper(approval);boot=BOOT.boot_identity()
 with BOOT.state_guard(Path(approval['home'])),BOOT.desktop_admission(approval,boot):
  BOOT.recover_previous_boot(approval,boot)
  connections=Path(approval['home'])/'connections'
  if connections.exists() and any(connections.iterdir()):
   raise SystemExit('Connected or unresolved runtime reservations remain; installation refused')
  install(a,base,profile_path,old)


def install(a,base,profile_path,old):
 subprocess.run(['npm','run','build'],cwd=ROOT,check=True)
 stage=Path(tempfile.mkdtemp(prefix='.stage-',dir=base))
 try:
  shutil.copytree(ROOT/'dist',stage/'dist')
  shutil.copytree(ROOT/'node_modules',stage/'node_modules',symlinks=False,ignore=shutil.ignore_patterns('.cache','.git','opensky-cua','typescript','@types'))
  sdk=stage/'node_modules/opensky-cua';sdk.mkdir()
  shutil.copytree(ROOT/'vendor/opensky/dist',sdk/'dist')
  shutil.copytree(ROOT/'vendor/opensky/dist',stage/'vendor/opensky/dist')
  shutil.copy2(ROOT/'vendor/opensky/package.json',stage/'vendor/opensky/package.json')
  for name in ['package.json','driver-source.json','LICENSE','LICENSE.md','README.md']:
   if (ROOT/'vendor/opensky'/name).is_file():shutil.copy2(ROOT/'vendor/opensky'/name,sdk/name)
  shutil.copy2(ROOT/'package.json',stage/'package.json')
  shutil.copy2(ROOT/'vendor/cua/LICENSE.md',stage/'cua-LICENSE.md')
  # opensky is a local dependency; dereference it into this immutable release.
  shutil.copy2(ROOT/'resources/native-fixture-manifest.json',stage/'native-manifest.json')
  shutil.copy2(ROOT/'scripts/installed-bootstrap.py',stage/'bootstrap.py')
  inventory=hashes(stage);release=hashlib.sha256(json.dumps(inventory,sort_keys=True).encode()).hexdigest()[:20];destination=base/'releases'/release;destination.parent.mkdir(exist_ok=True)
  if destination.exists():shutil.rmtree(stage)
  else:stage.rename(destination)
  selected=old.get('selectedApps',['dev.macvoicecompanion.computeruse.fixture'])+a.select_app
  if not all(isinstance(x,str) and x and all(c.isalnum() or c in '.-_' for c in x) for x in selected):raise ValueError('Invalid application bundle identifier')
  app=Path(a.app).resolve();binary=app/'Contents/MacOS/opensky-driver'
  profile={'version':1,'release':release,'runtime':str(destination),'files':inventory,'node':str(Path(a.node).absolute()),'helperApp':str(app),'helperSHA256':hashlib.sha256(binary.read_bytes()).hexdigest(),'home':str(base.parent/'personal'),'desktopLease':str(base.parent/'desktop-control.lock'),'selectedApps':sorted(set(selected)),'chromeExecutable':old.get('chromeExecutable','/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'),'chromeTokenFile':old.get('chromeTokenFile',str(Path.home()/'.config/playwright-extension/chrome.env'))}
  temporary=base/'connection.new';temporary.write_text(json.dumps(profile,indent=2)+'\n');temporary.chmod(0o600);temporary.replace(profile_path)
  # Stable entry point reads the profile; source checkout is never consulted.
  shutil.copy2(ROOT/'scripts/installed-bootstrap.py',base/'bootstrap.py');(base/'bootstrap.py').chmod(0o700)
  print(json.dumps({'release':release,'profile':str(profile_path),'bootstrap':str(base/'bootstrap.py'),'selectedApps':profile['selectedApps']}))
 finally:
  if stage.exists():shutil.rmtree(stage)
if __name__=='__main__':main()
