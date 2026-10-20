#!/usr/bin/env python3
"""Freeze fresh-process background discovery, preserving an incomplete candidate trial."""
from pathlib import Path
from hashlib import sha256
import json,re,subprocess
ROOT=Path(__file__).resolve().parents[1]
def digest(p):return sha256(p.read_bytes()).hexdigest()
def write_new(p,v):
    with p.open('x') as f:json.dump(v,f,indent=2);f.write('\n')
contexts={s:json.loads((ROOT/('build/background-'+s+'-context.json')).read_text()) for s in ['reference','candidate']}
assert all(c['closed'] for c in contexts.values()) and not (ROOT/'build/native-comparison.lock').exists()
assert contexts['reference']['owned'][0]['pid']!=contexts['candidate']['owned'][0]['pid']
rows=[];signatures=[];ops=[];count=0
for side,c in contexts.items():
    out=Path(c['out']);trial=c['trials'][side];r=json.loads((Path(trial['dir'])/'report.json').read_text())
    assert r['timingHealth']['valid'] and r['oracleHealthy'] and r['sample']['error'] is None and trial['captures']['setup']['valid']
    assert r['condition']=='background-yielded' and r['effect']=='activation' and r['delayMs']==1250
    controls={}
    for cond in ['background-unyielded','background-yielded']:
        control=json.loads((out/('control-'+cond+'.json')).read_text());assert control['valid']
        assert control['outcome']['targetObservedForeground']==(cond=='background-yielded')
        controls[cond]={'targetObservedForeground':control['outcome']['targetObservedForeground'],'timingHealth':control['timingHealth']}
    final=json.loads((Path(trial['dir'])/'final.json').read_text());events=final['delayedEffect']['events']
    action=next(e for e in events if e['kind']=='action');requested=next(e for e in events if e['kind']=='activation_requested')
    assert final['delayedEffect']['effectVisible'] and final['clicks']==trial['before']['clicks']==0
    trace=json.loads((Path(trial['dir'])/'observer.json').read_text())['trace'];transitions=r['activationOutcome']['transitions']
    target_transition=next((e for e in transitions if e['pid']==trial['before']['pid']),None)
    rows.append(dict(backend=side,evidenceDirectory=str(out),freshFixturePid=trial['before']['pid'],controls=controls,
        clickReturnMs=r['sample']['elapsedMs'],activationRequestAfterReturnMs=[requested['uptimeMs']-r['returnUptimeInterval'][1],requested['uptimeMs']-r['returnUptimeInterval'][0]],
        targetObservedForeground=r['activationOutcome']['targetObservedForeground'],targetTransition=target_transition,
        appKitActiveAtAction=action['appActive'],appKitActiveAtActivationRequest=requested['appActive'],
        postCaptureValid=trial.get('captures',{}).get('post',{}).get('valid',False),postCaptureRestoration=r.get('postCaptureRestoration',False),
        completeDiscoveryTrial=r['validDiscoveryTrial'],timingHealth=r['timingHealth'],ownSentinelInput=trace['ownInputCounts']))
    signature={}
    for a in c['artifacts']:
        assert digest(Path(a['snapshot']))==a['sha256'];assert digest(ROOT/a['source'])==a['sha256'];signature[a['source']]=a['sha256']
    signatures.append(signature)
    ops.append(re.sub(r'trial:"[^"]+"','trial:"CORRELATION"',Path(trial['dir'],'operation.js').read_text()))
    write_new(out/'context-closed.json',c)
    (out/'background-summary-source.py').write_bytes(Path(__file__).read_bytes())
    for source in ['vendor/cua/libs/cua-driver/rust/crates/platform-macos/src/tools/click.rs','vendor/cua/libs/cua-driver/rust/crates/platform-macos/src/focus_guard.rs','vendor/cua/libs/cua-driver/rust/crates/platform-macos/src/window_change_detector.rs','tests/delayed-trial-validation.test.mjs']:
        (out/('investigation-'+Path(source).name)).write_bytes((ROOT/source).read_bytes())
    manifest={str(p.relative_to(out)):digest(p) for p in out.rglob('*') if p.is_file() and p.name!='artifact-manifest.json'}
    write_new(out/'artifact-manifest.json',manifest);count+=len(manifest)
    for p in out.rglob('*'):
        if p.is_file():p.chmod(0o400)
assert signatures[0]==signatures[1] and ops[0]==ops[1]
assert rows[0]['targetObservedForeground'] and not rows[1]['targetObservedForeground']
owner=json.loads((ROOT/'build/background-helper-owner.json').read_text());pids=[o['pid'] for c in contexts.values() for o in c['owned']]+[owner['pid']]
for pid in pids:assert subprocess.run(['ps','-p',str(pid)],stdout=subprocess.DEVNULL).returncode!=0
assert digest(Path(owner['binary']))=='f497a4f9cebd837cf2d0e3b3db006a629d1c1c8856ecb3fbb09ad516a12769e4'
baseline=json.loads((ROOT/'research/reference-baseline.json').read_text());mp=Path(baseline['manifest']);assert digest(mp)==baseline['manifest_sha256'];n=0
for comp in json.loads(mp.read_text())['components']:
    if comp.get('status')!='frozen':continue
    for f in comp.get('files',[]):
        if 'sha256' not in f:continue
        for place in ['snapshot','source']:
            p=Path(comp[place]);p=p if f['path']=='.' else p/f['path'];assert digest(p)==f['sha256']
        n+=1
report=dict(status='background_difference_observed; candidate_post_capture_restoration_failed; no_acceptance_promotion',results=rows,
    sameFrozenProducers=True,sameNormalizedOperation=True,separateFixtureProcesses=True,successfulRunArtifactHashes=count,referenceEntriesVerifiedFrozenAndInstalled=n,
    setup='Only the disposable sentinel opted into NSWindow.canJoinAllApplications, allowing a full background target capture. Global Stage Manager settings unchanged.',
    capturedOutcome='Both delivered one button action and activation request. Reference target became foreground; candidate target was not observed foreground during its healthy trace.',
    candidateFailure='Post-measurement lab-window restoration timed out; no validated post capture. Healthy action evidence is retained separately from this incomplete trial.',
    sourceHypothesis='Background native AXPress primes the target using activate_without_raise_with, then has no corresponding synthetic AppKit-state restoration in that helper. Candidate target reports AppKit-active at action; reference does not. Causality is not yet established.',
    competingExplanations=['Synthetic activation leaves AppKit active, making a later NSApp.activate request ineffective.','Key priming consumes the cooperative activation grant.','A remaining suppression/key-focus owner interferes with later activation or key-window restoration.'],
    nextExperiments=['Counterfactual: isolate the background AXPress key-priming step or its cleanup on a separately frozen diagnostic build; preserve responder-dependent controls as regression cases.','Alternatively renew the yielded activation grant after delivery under timed observer control to distinguish grant consumption from stale local AppKit state.','Measure both NSApp activation and system foreground/key-window state; do not infer success from the AppKit flag.','After the cause is established, correct the owning native lifecycle and repeat fresh-process controls, normal/cancelled/recovery checks and paired trials.'],
    checks={'timingTests':16,'captureTests':4,'signedOracleChecks':12},helperRebuilt=False,mainCompanionChanged=False,compatibilityPromotions=0)
(ROOT/'research/native-background-activation-discovery.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps({'results':rows,'artifactCount':count,'referenceEntries':n},indent=2))
