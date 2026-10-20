#!/usr/bin/env python3
"""Freeze one completed foreground value-effect discovery pair; never promotes compatibility."""
from pathlib import Path
from hashlib import sha256
import json,re,subprocess
ROOT=Path(__file__).resolve().parents[1]
context=json.loads((ROOT/'build/delayed-discovery-current.json').read_text());out=Path(context['out'])
def digest(p):return sha256(p.read_bytes()).hexdigest()
def write(p,v):
    with p.open('x') as f:json.dump(v,f,indent=2);f.write('\n')
assert context['closed'] and not (ROOT/'build/native-comparison.lock').exists()
reports={s:json.loads((Path(context['trials'][s]['dir'])/'report.json').read_text()) for s in ['reference','candidate']}
ops=[Path(context['trials'][s]['dir'],'operation.js').read_text() for s in reports]
normalized=[re.sub(r'trial:"[^"]+"','trial:"CORRELATION"',v) for v in ops];assert normalized[0]==normalized[1]
rows=[]
for side,r in reports.items():
    assert r['validDiscoveryTrial'] and r['timingHealth']['valid'] and r['captureHealthy'] and r['oracleHealthy']
    assert r['actionCount']==r['effectCount']==1 and r['origins']==['button_action'] and r['temporal']=='effect_after_return'
    trial=context['trials'][side];final=json.loads((Path(trial['dir'])/'final.json').read_text());before=trial['before']
    assert before['active'] and before['delayedEffect']['key'] and before['pid']==final['pid']
    assert final['clicks']==before['clicks']==0 and [w['text'] for w in final['windows']]==[w['text'] for w in before['windows']]
    assert trial['captures']['setup']['dimensions']==trial['captures']['post']['dimensions']==[1040,624]
    trace=json.loads((Path(trial['dir'])/'observer.json').read_text())['trace'];origin=trace['samples'][0]['pointer']
    pointer_distance=max(((s['pointer'][0]-origin[0])**2+(s['pointer'][1]-origin[1])**2)**.5 for s in trace['samples'])
    rows.append(dict(backend=side,clickReturnMs=r['sample']['elapsedMs'],actions=r['actionCount'],effects=r['effectCount'],
        effectAfterReturnIntervalMs=[r['effectEvent']['uptimeMs']-r['returnUptimeInterval'][1],r['effectEvent']['uptimeMs']-r['returnUptimeInterval'][0]],
        mainMaxGapMs=r['timingHealth']['maxSampleGapMs'],heartbeatMaxGapMs=r['timingHealth']['maxHeartbeatGapMs'],
        clockOffsetSpreadMs=r['clockOffsetSpreadMs'],observedForegroundPids=r['observedPids'],pointerMaxExcursion=pointer_distance))
for artifact in context['artifacts']:
    assert digest(Path(artifact['snapshot']))==artifact['sha256']
    assert digest(ROOT/artifact['source'])==artifact['sha256'],'Producer changed after freeze'
selftest=json.loads((ROOT/'research/native-delayed-effect-selftest.json').read_text());assert selftest['status']=='passed' and selftest['cases_passed']==12
(out/'oracle-selftest.json').write_bytes(Path(selftest['report']).read_bytes())
(out/'summary-source.py').write_bytes(Path(__file__).read_bytes())
for name,cmd in [('timing-tests',['node','--test','tests/delayed-trial-validation.test.mjs']),('capture-tests',['python3','-m','unittest','discover','-s','tests','-p','test_delayed_capture_check.py'])]:
    result=subprocess.run(cmd,cwd=ROOT,capture_output=True,text=True);assert result.returncode==0
    write(out/(name+'.json'),{'command':cmd,'exit':result.returncode,'stdout':result.stdout,'stderr':result.stderr})
for source in ['tests/delayed-trial-validation.test.mjs','tests/test_delayed_capture_check.py','scripts/observation_artifacts.py','scripts/native-delayed-effect-selftest.py']:
    (out/('validation-source-'+Path(source).name)).write_bytes((ROOT/source).read_bytes())
baseline=json.loads((ROOT/'research/reference-baseline.json').read_text());manifest_path=Path(baseline['manifest']);assert digest(manifest_path)==baseline['manifest_sha256']
manifest=json.loads(manifest_path.read_text());n=0
for component in manifest['components']:
    if component.get('status')!='frozen':continue
    for f in component.get('files',[]):
        if 'sha256' not in f:continue
        for location in ['snapshot','source']:
            p=Path(component[location]);p=p if f['path']=='.' else p/f['path'];assert digest(p)==f['sha256'],str(p)
        n+=1
helper=json.loads((ROOT/'build/delayed-helper-owner.json').read_text())
for pid in [o['pid'] for o in context['owned']]+[helper['pid']]:assert subprocess.run(['ps','-p',str(pid)],stdout=subprocess.DEVNULL).returncode!=0
helper_sha=digest(Path(helper['binary']));assert helper_sha=='f497a4f9cebd837cf2d0e3b3db006a629d1c1c8856ecb3fbb09ad516a12769e4'
report=dict(status='one_valid_foreground_discovery_pair; acceptance_not_run',evidenceDirectory=str(out),pairs=1,results=rows,
    scenario='Foreground indexed button; value-only effect scheduled 750ms after delivery; cooperative activation yield only in setup',
    normalization='Operations differ only in correlation label; generations differ by one reset and are checked per trial',
    thresholdsFrozenBeforeInput={'maxSampleGapMsExclusive':100,'clockOffsetSpreadMsMaximum':5,'wallVsMonotonicDeltaMsMaximum':5,'postReturnObservationMsMinimum':1500},
    referenceEntriesVerifiedFrozenAndInstalled=n,helperSha256=helper_sha,ownedProcessesStopped=True,
    checks={'timingTests':12,'captureTests':4,'signedOracleChecks':12},
    limitations=['One pair cannot establish task success rate or median/p95 performance.','No background-protection or contextual native-capture contract was tested.','Sampling may miss transitions shorter than its measured gaps; own-input counters are not a global event tap.','MCP coordinator lock is cooperative and does not control unrelated applications or scripts.','Strict timer mode is bounded observer instrumentation with possible energy cost.'],
    earlierRetainedPreInputFailures=['2026-10-19T12-13-13.091Z-bedb0a09-4863-493f-ae67-6f440d066f14: JPEG incorrectly rejected by PNG-only checker','2026-10-19T12-14-35.211Z-8c79b1a7-be19-44d1-ac44-e10447f27002: coordinator helper lexical scope error'],
    next=['Compare yielded and unyielded background activation conditions separately with independently verified positive controls.','Resolve reference sender-context capture selection before changing reporting/protection timing.','Extend to ten exploratory and thirty final frozen trials only after deterministic scenarios and failure classifications stabilize.'],compatibilityPromotions=0)
write(out/'context-closed.json',context);write(out/'summary.json',report)
artifacts={str(p.relative_to(out)):digest(p) for p in out.rglob('*') if p.is_file()};write(out/'artifact-manifest.json',artifacts)
report['artifactCount']=len(artifacts)
(ROOT/'research/native-delayed-validated-pair.json').write_text(json.dumps(report,indent=2)+'\n')
for p in out.rglob('*'):
    if p.is_file():p.chmod(0o400)
print(json.dumps({'results':rows,'artifactCount':len(artifacts),'referenceEntries':n,'noAcceptancePromotion':True},indent=2))
