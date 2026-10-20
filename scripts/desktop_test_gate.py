"""Shared desktop admission for an explicitly owned disposable live campaign."""
import json,os
from pathlib import Path

def path():return Path.home()/'Library/Application Support/CompanionComputerUse/desktop-control.lock'
def acquire(run_id,config):
 personal=Path.home()/'Library/Application Support/CompanionComputerUse/personal'
 if Path(config['homeDir']).resolve()==personal.resolve() or Path(config['socket']).resolve()==(personal/'driver.sock').resolve():raise RuntimeError('A live campaign cannot use the personal endpoint')
 gate=path();gate.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
 try:gate.mkdir(mode=0o700)
 except FileExistsError:raise RuntimeError('Desktop busy or cleanup unconfirmed; live campaign refused')
 (gate/'owner.json').write_text(json.dumps({'version':1,'pid':os.getpid(),'token':run_id,'runID':run_id,'kind':'live-campaign'}))
def release(run_id):
 gate=path();owner=json.loads((gate/'owner.json').read_text())
 if owner.get('runID')!=run_id or owner.get('kind')!='live-campaign':raise RuntimeError('Live campaign owner changed; admission remains fenced')
 (gate/'owner.json').unlink();gate.rmdir()
