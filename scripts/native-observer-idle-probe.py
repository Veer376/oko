#!/usr/bin/env python3
"""Bounded signed-oracle scheduling probe; no computer-use acceptance claim."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import time
import traceback
from uuid import uuid4

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--strict-comparison', action='store_true', help='Compare strict heartbeat flags with activity hint always disabled')
parser.add_argument('--strict-sampling-comparison', action='store_true', help='Compare strict main sampling with strict heartbeat and activity hint disabled')
args = parser.parse_args()
if args.strict_comparison and args.strict_sampling_comparison:
    parser.error('Choose one treatment')
ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'research/evidence/native-observer-idle-probe' / str(uuid4())
OUT.mkdir(parents=True)
owned = []
trials = []
failure = None

def read(directory):
    try:
        return json.loads((directory / 'state.json').read_text())
    except FileNotFoundError:
        return {}

def wait(directory, predicate, seconds=8):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        state = read(directory)
        if predicate(state):
            return state
        time.sleep(.02)
    raise RuntimeError('Oracle timeout: ' + str(directory))

def verify(owner):
    pid, binary, directory = owner
    assert subprocess.check_output(['ps', '-p', str(pid), '-o', 'comm='], text=True).strip() == str(binary)
    assert str(directory) in subprocess.check_output(['ps', '-p', str(pid), '-o', 'command='], text=True)

def command(directory, action, **values):
    previous_sequence = read(directory).get('sequence', 0)
    token = str(uuid4())
    tmp = directory / 'command.tmp'
    tmp.write_text(json.dumps(dict(id=token, action=action, **values)))
    tmp.replace(directory / 'command.json')
    return wait(directory, lambda s: s.get('lastCommand') == token and (directory.name != 'sentinel' or any(
        e['sequence'] > previous_sequence and e['kind'] == 'command:' + action for e in s.get('events', []))))

def percentile(values, q):
    return sorted(values)[min(len(values)-1, int((len(values)-1)*q))] if values else None

try:
    for title, name, source in [('Companion Foreground Sentinel', 'sentinel', 'ForegroundSentinel'), ('Companion Native Fixture', 'fixture', 'NativeFixture')]:
        app = ROOT / ('build/' + title + '.app')
        binary = app / ('Contents/MacOS/' + name)
        assert str(binary) not in [s.strip() for s in subprocess.check_output(['ps', '-axo', 'comm='], text=True).splitlines()], 'Existing process; preserve it'
        subprocess.run(['codesign', '--verify', '--strict', str(app)], check=True)
        stamp = json.loads((app / ('Contents/Resources/' + name + '-build.json')).read_text())
        source_path = ROOT / ('tests/' + source + '.swift')
        assert hashlib.sha256(source_path.read_bytes()).hexdigest() == stamp['source_sha256']
        directory = OUT / name
        directory.mkdir()
        subprocess.run(['open', '-n', '-g', str(app), '--args', str(directory)], check=True)
        state = wait(directory, lambda s: s.get('pid'))
        owner = (state['pid'], binary, directory)
        verify(owner)
        owned.append(owner)
        (OUT / (name + '-source.swift')).write_bytes(source_path.read_bytes())
        (OUT / (name + '-build.json')).write_text(json.dumps(dict(**stamp, signed_binary_sha256=hashlib.sha256(binary.read_bytes()).hexdigest()), indent=2))
    sentinel, fixture = OUT / 'sentinel', OUT / 'fixture'
    command(sentinel, 'focus')
    wait(sentinel, lambda s: s.get('active') and s.get('key'))
    command(sentinel, 'yieldToFixture', pid=owned[1][0])
    command(fixture, 'showDelayedEffect')
    wait(fixture, lambda s: s.get('active'))
    # No helper, reference calls, AX queries or mailbox polling during each idle interval.
    time.sleep(15)
    variants = [(False, strict) for strict in [False, True, True, False]] if args.strict_comparison else [(responsive, False) for responsive in [False, True, True, False]]
    variants = [(r,h,False) for r,h in variants] if not args.strict_sampling_comparison else [(False,True,s) for s in [False,True,True,False]]
    for responsive, strict, strict_sampling in variants:
        for owner in owned:
            verify(owner)
        before = wait(fixture, lambda s: s.get('active'))
        start = command(sentinel, 'beginObservation', keepResponsive=responsive, strictHeartbeat=strict, strictSampling=strict_sampling)
        assert start['observation']['activityActive'] == responsive
        assert start['observation']['strictSamplingActive'] == strict_sampling
        time.sleep(18)
        end = command(sentinel, 'endObservation')
        assert end['observation']['status'] == 'completed' and not end['observation']['activityActive']
        trace_path = sentinel / end['observation']['export']
        trace = json.loads(trace_path.read_text())
        assert trace['id'] == start['observation']['id'] and trace['activityReleased']
        assert trace['reason'] == 'requested' and not trace['samplesDropped'] and not trace['eventsDropped'] and not trace['tickWorkDropped']
        assert trace['heartbeatStopped'] and not trace['heartbeatDropped'] and trace['heartbeatStrict'] == strict
        assert trace['strictSamplingStopped'] and trace['strictSamplingRequested'] == strict_sampling
        samples = trace['samples']
        gaps = [b['uptimeMs'] - a['uptimeMs'] for a, b in zip(samples, samples[1:])]
        beats = trace['heartbeatUptimeMs']
        beat_gaps = [b-a for a, b in zip(beats, beats[1:])]
        long_main = [(a['uptimeMs'], b['uptimeMs']) for a, b in zip(samples, samples[1:]) if b['uptimeMs']-a['uptimeMs'] > 50]
        gap_coverage = [dict(startUptimeMs=a, endUptimeMs=b,
                             heartbeatCount=sum(a<t<b for t in beats),
                             maxHeartbeatGapMs=max([y-x for x,y in zip(beats, beats[1:]) if x<b and y>a], default=None)) for a,b in long_main]
        result = dict(activityRequested=responsive, heartbeatStrict=strict, strictSampling=strict_sampling, trace=str(trace_path.relative_to(OUT)), samples=len(samples),
                      maxGapMs=max(gaps), p95GapMs=percentile(gaps, .95), gapsOver50Ms=sum(g>50 for g in gaps),
                      maxTickWorkMs=max(trace['tickWorkMs']), p95TickWorkMs=percentile(trace['tickWorkMs'], .95),
                      maxSampleWorkMs=max(s['sampleWorkMs'] for s in samples),
                      foregroundPids=sorted(set(s['frontmostPid'] for s in samples)), expectedForegroundPid=before['pid'],
                      ownInputCounts=trace['ownInputCounts'],
                      heartbeatSamples=len(beats), maxHeartbeatGapMs=max(beat_gaps), p95HeartbeatGapMs=percentile(beat_gaps, .95),
                      mainGapsOver50Ms=gap_coverage,
                      visibilityStates=[dict(zip(['appHidden','windowVisible','windowMiniaturized','windowOcclusionVisible'], v)) for v in sorted(set(tuple(s[k] for k in ['appHidden','windowVisible','windowMiniaturized','windowOcclusionVisible']) for s in samples))])
        assert result['foregroundPids'] == [before['pid']] and not trace['ownInputCounts'], 'Idle precondition disturbed; preserve invalid trial'
        trials.append(result)
        print(json.dumps({k:v for k,v in result.items() if k != 'mainGapsOver50Ms'}), flush=True)
except BaseException:
    failure = traceback.format_exc()
finally:
    closed = []
    cleanup_errors = []
    for owner in reversed(owned):
        try:
            verify(owner)
            token = str(uuid4())
            tmp = owner[2] / 'command.tmp'
            tmp.write_text(json.dumps(dict(id=token, action='quit')))
            tmp.replace(owner[2] / 'command.json')
            for _ in range(150):
                if subprocess.run(['kill', '-0', str(owner[0])], capture_output=True).returncode != 0:
                    closed.append(owner[0])
                    break
                time.sleep(.02)
            else:
                raise RuntimeError('Owned process did not exit')
        except BaseException:
            cleanup_errors.append(traceback.format_exc())
    report = dict(trials=trials, failure=failure, cleanupErrors=cleanup_errors, closedPids=closed,
                  computerUseAcceptancePassed=False, design='ABBA 18-second background idle intervals after 15-second warmup; no input delivery',
                  treatment='strict_main_sampling' if args.strict_sampling_comparison else 'strict_heartbeat' if args.strict_comparison else 'process_activity_hint',
                  limitations=['Four discovery intervals, not a reliability or latency acceptance cohort.', 'Activity treatment changes observer scheduling; causal App Nap attribution requires stronger OS evidence.', 'Sub-sample foreground excursions remain possible.'])
    (OUT / 'runner.py').write_bytes(Path(__file__).read_bytes())
    (OUT / 'report.json').write_text(json.dumps(report, indent=2))
    manifest = {str(p.relative_to(OUT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in OUT.rglob('*') if p.is_file()}
    (OUT / 'manifest.json').write_text(json.dumps(manifest, indent=2))
    for p in OUT.rglob('*'):
        if p.is_file():
            p.chmod(0o400)
    print(json.dumps(dict(out=str(OUT), failure=failure, cleanupErrors=cleanup_errors)), flush=True)
    if failure or cleanup_errors:
        raise SystemExit(1)
