#!/usr/bin/env python3
"""Prepare one reference cohort; the actual reference input stays in the CUA tool."""
import argparse,json,pathlib,subprocess,time
ROOT=pathlib.Path(__file__).resolve().parents[1]
p=argparse.ArgumentParser(description=__doc__);p.add_argument('--manifest',type=pathlib.Path);p.add_argument('--phase',choices=['exploratory','final'],default='exploratory');p.add_argument('--rollout');a=p.parse_args();a.rollout=a.rollout or json.loads((ROOT/'build/native-reference-source.json').read_text())['rollout'];manifest=(a.manifest or pathlib.Path(json.loads((ROOT/'build/native-campaign-current.json').read_text())[a.phase])).resolve();entries=json.loads(manifest.read_text());state_file=pathlib.Path(str(manifest)+'.reference-queue.json');state=json.loads(state_file.read_text()) if state_file.exists() else {'index':0}
if state.get('pending'):
 previous=pathlib.Path(state['pending']);report=previous/'reference/report.json'
 for _ in range(100):
  if report.exists():break
  time.sleep(.1)
 if not report.exists():raise SystemExit('Pending reference cohort has no completed receipt; do not dispatch or replay')
 r=json.loads(report.read_text())
 if r['returned']!=r['expected'] or not r['inputsUnchanged'] or r['capture']['timedOut'] or r['capture']['readErrors']:raise SystemExit('Pending cohort is incomplete; retained without replay or skipping')
 state={'index':state['index']+1};state_file.write_text(json.dumps(state,indent=2)+'\n')
if state['index']>=len(entries):print(json.dumps({'complete':True,'cohorts':len(entries)}));raise SystemExit
cohort=pathlib.Path(entries[state['index']]);c=json.loads((cohort/'context.json').read_text());log=(cohort/'reference-capture-command.log').open('w')
recorder=subprocess.Popen(['node','scripts/native-cohort.mjs','capture','--side','reference','--cohort',str(cohort)],cwd=ROOT,stdout=log,stderr=subprocess.STDOUT)
ready=cohort/'reference/ready.json'
for _ in range(200):
 if ready.exists():break
 if recorder.poll() is not None:raise SystemExit('Reference preparation failed; inspect '+str(cohort))
 time.sleep(.05)
if not ready.exists():recorder.terminate();raise SystemExit('Reference recorder never acknowledged readiness')
watchlog=(cohort/'reference-finish-command.log').open('w');watcher=subprocess.Popen(['python3','scripts/finish-native-reference.py','--watch','--cohort',str(cohort),'--rollout',a.rollout],cwd=ROOT,stdout=watchlog,stderr=subprocess.STDOUT)
state.update(pending=str(cohort),recorderPid=recorder.pid,watcherPid=watcher.pid);state_file.write_text(json.dumps(state,indent=2)+'\n');print(json.dumps({'index':state['index'],'cohorts':len(entries),'cohort':str(cohort),'code':(cohort/'operation.js').read_text()}),flush=True)
# The tool executor reaps descendants when their launcher exits. Keep this
# owner alive until its recorder and exact-receipt watcher have both finished.
watch_code=watcher.wait();record_code=recorder.wait()
if watch_code or record_code:raise SystemExit('Owned reference recorder/watcher failed; preserve this attempt')
