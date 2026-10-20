#!/usr/bin/env python3
"""Retain an exact current-chat reference receipt; optional bounded auto-close."""
import argparse
from datetime import datetime
import importlib.util
import json
from pathlib import Path
import subprocess
import time
ROOT=Path(__file__).resolve().parents[1]

def select_records(rows,source,setup,ready):
    calls=[];setups=[];outputs={};resets=[]
    for position,row in enumerate(rows):
        value=row.get('payload',{})
        if row.get('type')!='response_item':continue
        if value.get('type')=='function_call_output':outputs[value.get('call_id')]=position
        if value.get('namespace')=='mcp__cua_repl' and value.get('name')=='js_reset':resets.append(position)
        if value.get('namespace')!='mcp__cua_repl' or value.get('name')!='js':continue
        code=json.loads(value['arguments'])['code'].strip()
        if code==setup:setups.append((value['call_id'],position))
        if code==source and datetime.fromisoformat(row['timestamp'].replace('Z','+00:00')).timestamp()*1000>=ready:calls.append((value['call_id'],position))
    if len(calls)>1:raise ValueError('Duplicate exact post-arm calls; no inferred receipt or replacement selection')
    if not calls:return None
    call_id,position=calls[0]
    last_reset=max((p for p in resets if p<position),default=-1)
    # A later definition cannot establish an earlier call's bindings. Explicit
    # resets also retire all setup provenance from the previous REPL generation.
    eligible=[sid for sid,p in setups if last_reset<p<position and p<outputs.get(sid,-1)<position]
    if not eligible or outputs.get(call_id,-1)<=position:return None
    return call_id,eligible[-1]

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--rollout',type=Path,required=True);p.add_argument('--watch',action='store_true');p.add_argument('--cohort',type=Path);a=p.parse_args()
    out=a.cohort or Path(json.loads((ROOT/'build/native-cohort-current.json').read_text())['out'])
    ready=json.loads((out/'reference/ready.json').read_text())['startedAt'];source=(out/'operation.js').read_text().strip();setup=(out/'setup.js').read_text().strip()
    deadline=time.monotonic()+(150 if a.watch else 0)
    while True:
        rows=[]
        with a.rollout.open() as stream:
            for line in stream:
                if not line.endswith('\n'):break
                rows.append(json.loads(line))
        chosen=select_records(rows,source,setup,ready)
        if chosen:break
        if time.monotonic()>=deadline:raise SystemExit('Need one complete exact post-arm operation and matching setup; no inferred receipt')
        time.sleep(1)
    call_id,setup_id=chosen
    spec=importlib.util.spec_from_file_location('artifact',ROOT/'scripts/observation_artifacts.py');module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    destination=out/'reference/setup-provenance';destination.mkdir(exist_ok=False)
    receipt=module.export_reference(a.rollout,setup_id,(out/'setup.js').read_text(),destination);(destination/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
    for item in destination.iterdir():item.chmod(0o400)
    subprocess.run(['node',str(ROOT/'scripts/native-cohort.mjs'),'finish','--side','reference','--rollout',str(a.rollout),'--call-id',call_id,'--cohort',str(out)],check=True,cwd=ROOT)
if __name__=='__main__':main()
