#!/usr/bin/env python3
"""Generate host-specific disposable fixture policy/runtime files under build/."""
import argparse,json
from pathlib import Path
ROOT=Path(__file__).resolve().parent.parent
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--home',default=str(Path.home()/'Library/Application Support/CompanionComputerUse'))
p.add_argument('--helper-app',default=str(Path.home()/'Applications/Companion Computer Use.app'))
a=p.parse_args()
home=Path(a.home).expanduser().resolve();app=Path(a.helper_app).expanduser().resolve()
manifest=json.loads((ROOT/'resources/native-fixture-manifest.json').read_text())
manifest['resources']['files']={'write':[{'dir':str(home/'clients'),'recursive':True}]}
config={'binaryPath':str(app/'Contents/MacOS/opensky-driver'),'appPath':str(app),'homeDir':str(home),'socket':str(home/'driver.sock')}
output=ROOT/'build';output.mkdir(exist_ok=True)
(output/'native-fixture-manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
(output/'fixture-runtime.json').write_text(json.dumps(config,indent=2)+'\n')
print(json.dumps({'manifest':str(output/'native-fixture-manifest.json'),'runtime':str(output/'fixture-runtime.json')}))
