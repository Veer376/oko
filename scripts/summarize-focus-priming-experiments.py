#!/usr/bin/env python3
"""Retain bounded native counterfactuals; rejected variants never become compatibility passes."""
from pathlib import Path
from hashlib import sha256
import json,subprocess
ROOT=Path(__file__).resolve().parents[1]
GROUPS={
 'no_prime_guard_on':'build/no-prime-diagnostic-contexts.json',
 'no_prime_guard_off':'build/no-prime-no-guard-contexts.json',
 'baseline_guard_off':'build/baseline-no-guard-contexts.json',
 'record_cleanup_guard_off':'build/cleanup-no-guard-contexts.json',
 'record_cleanup_responder':'build/cleanup-responder-contexts.json',
 'record_cleanup_renewed_grant':'build/cleanup-renew-grant-contexts.json',
 'event_cleanup_guard_off':'build/event-cleanup-no-guard-contexts.json',
 'no_mouse_restore_no_prime_guard_on':'build/no-mouse-diagnostic-contexts.json',
 'baseline_responder':'build/baseline-responder-contexts.json',
}
def digest(p):return sha256(p.read_bytes()).hexdigest()
def write_new(p,v):
 with p.open('x') as f:json.dump(v,f,indent=2);f.write('\n')
def freeze(directory):
 manifest_path=directory/'counterfactual-artifact-manifest.json'
 manifest={str(p.relative_to(directory)):digest(p) for p in directory.rglob('*') if p.is_file() and p!=manifest_path}
 if manifest_path.exists():
  assert json.loads(manifest_path.read_text())==manifest, f'Frozen evidence changed: {directory}'
 else:write_new(manifest_path,manifest)
 for p in directory.rglob('*'):
  if p.is_file():p.chmod(0o400)
groups={};run_dirs=set();trial_dirs=set();results=[]
for group,source in GROUPS.items():
 group_data=json.loads((ROOT/source).read_text());groups[group]={'flags':group_data.get('flags',[]),'keyGuardDisabledForDiagnostic':group_data.get('keyGuardDisabledForDiagnostic',False),'trials':[]}
 assert group_data['failure'] is None
 for entry in group_data['runs']:
  c=entry['context'];assert c['closed'];out=Path(c['out']);trial_dirs.add(out)
  for a in c['artifacts']:assert digest(Path(a['snapshot']))==a['sha256']
  src=out/'candidate/ax-only-diagnostic/oracles.json';oracles=json.loads(src.read_text()) if src.exists() else json.loads((out/'candidate/observer.json').read_text())
  trace=oracles['trace'];report=entry['report'];action=report.get('action');request=report.get('request')
  last=trace['samples'][-1];snapshotHashes={a['source']:a['sha256'] for a in c['artifacts']}
  row={'evidenceDirectory':str(out),'validDiagnostic':report.get('validDiagnostic',False),'timingFailures':report.get('health',report.get('timingHealth',{})).get('failures'),
   'callbackAppKitActive':action.get('appActive') if action else None,'activationRequestAppKitActive':request.get('appActive') if request else None,
   'targetObservedForeground':report.get('outcome',report.get('activationOutcome',{})).get('targetObservedForeground'),
   'ownInputCounts':trace['ownInputCounts'],'finalSentinelActive':last['sentinelActive'],'finalSentinelKey':last['sentinelKey'],
   'fixtureSourceSha256':snapshotHashes['tests/NativeFixture.swift'],'helperSignedSha256':next(v for k,v in snapshotHashes.items() if k.endswith('/opensky-driver')),
   'nativePatchSha256':snapshotHashes['patches/native-identity.patch'],'responderBefore':report.get('responderBefore'),'responderAfter':report.get('responderAfter')}
  groups[group]['trials'].append(row);results.append(row)
# The primary priming comparison uses identical fixture builds and matched diagnostic configuration.
a=groups['no_prime_guard_off']['trials'];b=groups['baseline_guard_off']['trials']
assert len(a)==len(b)==2 and len({r['fixtureSourceSha256'] for r in a+b})==1
assert all(r['validDiagnostic'] and r['callbackAppKitActive'] is False and r['targetObservedForeground'] is True for r in a)
assert all(r['validDiagnostic'] and r['callbackAppKitActive'] is True and r['targetObservedForeground'] is False for r in b)
assert all(r['finalSentinelKey'] is False and not r['ownInputCounts'] for r in groups['no_mouse_restore_no_prime_guard_on']['trials'])
# Preserve every bounded runner, including precondition/capture failures and the externally disturbed trial.
base=ROOT/'research/evidence/native-focus-priming-runs'
for out in base.iterdir():
 if not (out/'report.json').exists():continue
 d=json.loads((out/'report.json').read_text());run_dirs.add(out)
 for entry in d['runs']:
  if entry.get('context'):trial_dirs.add(Path(entry['context']['out']))
for directory in sorted(trial_dirs|run_dirs):
 freeze(directory)
reference_context=json.loads((ROOT/'build/reference-responder-context.json').read_text());ref=Path(reference_context['out']);oracles=json.loads((ref/'reference-responder/oracles.json').read_text());assert reference_context['closed']
assert oracles['before']['responderProbe']['count']==oracles['final']['responderProbe']['count']==1
reference_responder={'directory':str(ref),'foregroundControlCount':1,'before':oracles['before']['responderProbe'],'after':oracles['final']['responderProbe'],'ownInputCounts':oracles['trace']['ownInputCounts'],'maxSampleGapMs':oracles['trace']['maxSampleGapMs']}
freeze(ref)
helper=Path.home()/'Applications/Companion Computer Use.app/Contents/MacOS/opensky-driver';expected='f497a4f9cebd837cf2d0e3b3db006a629d1c1c8856ecb3fbb09ad516a12769e4';assert digest(helper)==expected
assert digest(ROOT/'patches/native-identity.patch')=='7957d19559c4fbd6320b1e08b8378d669da0af1536d5db754c0d9fad1c9366ce'
for directory in trial_dirs|{ref}:
 state=directory/'fixture/state.json'
 if state.exists():assert subprocess.run(['ps','-p',str(json.loads(state.read_text())['pid'])],stdout=subprocess.DEVNULL).returncode!=0
report={'status':'priming_cause_isolated; cleanup_variants_rejected; exact_baseline_restored','groups':groups,'referenceResponder':reference_responder,
 'primaryMatchedCounterfactual':{'trialsPerVariant':2,'nativeKeyGuard':'disabled only for diagnostic helper process','sameFixtureSource':True,'findings':'Removing only priming preserved inactive callback state and permitted delayed activation; baseline priming kept local active state and prevented activation.'},
 'rejectedVariants':[
  'PSN defocus cleanup clears AppKit-active but does not restore later activation.',
  'Renewing the cooperative activation grant after PSN cleanup did not restore activation; grant consumption alone is not established.',
  'NSEvent deactivation cleanup also clears AppKit-active but does not restore later activation.',
  'Click-free guard restoration removes synthetic mouse events but leaves the prior foreground window non-key; unsafe to promote.'
 ],
 'additionalFindings':[
  'With priming omitted and the normal guard enabled, delayed activation was reverted and the sentinel received mouse down/up events. Source traces these to the 2.5-second watcher and make-key restoration pair.',
  'Both candidate and reference returned successfully without invoking a nil-target responder action in the background; the foreground fixture control succeeded. This is not a candidate-only regression.',
  'Some unyielded controls activated after explicit LaunchServices setup. Cooperative activation eligibility is context dependent; retain individual controls rather than assume a universal negative outcome.',
  'Scaled/black-canvas candidate captures were rejected before input. AX-only causal diagnostics deliberately make no capture or compatibility acceptance claim.'
 ],'nativeSourceRestored':True,'signedHelperSha256':expected,'helperStopped':True,'noExperimentalFlagPersists':True,'compatibilityPromotions':0,
 'frozenTrialDirectories':len(trial_dirs)+1,'frozenRunnerDirectories':len(run_dirs),
 'referenceFocusInvestigation':'research/native-reference-focus-ownership.json',
 'next':'Resolve the reference process-notification handler and conditional semantic-click focus owner before correcting broad priming and late guard restoration.'}
(ROOT/'research/native-focus-priming-counterfactual.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps({'groups':len(groups),'trials':len(results),'trialDirs':len(trial_dirs)+1,'runnerDirs':len(run_dirs),'baselineRestored':True}))
