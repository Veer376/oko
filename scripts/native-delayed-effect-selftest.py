#!/usr/bin/env python3
"""Check the disposable oracle itself; never counts as computer-use acceptance."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import time
import traceback
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--run', action='store_true', required=True)
a = p.parse_args()
app = ROOT / 'build/Companion Native Fixture.app'
binary = app / 'Contents/MacOS/fixture'
source = ROOT / 'tests/NativeFixture.swift'
build = json.loads((app / 'Contents/Resources/fixture-build.json').read_text())
if sha256(source.read_bytes()).hexdigest() != build['source_sha256']:
    raise SystemExit('Fixture source/build mismatch; rebuild the signed fixture first')
subprocess.run(['codesign', '--verify', '--strict', str(app)], check=True)
processes = subprocess.check_output(['ps', '-axo', 'comm='], text=True).splitlines()
if str(binary) in [v.strip() for v in processes]:
    raise SystemExit('A fixture is already running; preserve it and do not share its mailbox')
out = ROOT / 'research/evidence/native-delayed-effect-selftest' / (datetime.now(timezone.utc).strftime('%Y-%m-%dT%H-%M-%SZ') + '-' + str(uuid4()))
oracle = out / 'oracle'
oracle.mkdir(parents=True)
sentinel_app = ROOT / 'build/Companion Foreground Sentinel.app'
sentinel_binary = sentinel_app / 'Contents/MacOS/sentinel'
sentinel_source = ROOT / 'tests/ForegroundSentinel.swift'
sentinel_build = json.loads((sentinel_app / 'Contents/Resources/sentinel-build.json').read_text())
assert sha256(sentinel_source.read_bytes()).hexdigest() == sentinel_build['source_sha256']
subprocess.run(['codesign', '--verify', '--strict', str(sentinel_app)], check=True)
if str(sentinel_binary) in [v.strip() for v in processes]:
    raise SystemExit('A sentinel is already running; preserve it')
sentinel_oracle = out / 'sentinel'
sentinel_oracle.mkdir()
receipts, cases = [], []
pid = None
owned = []
closed = False
failure = None

def read(directory=oracle):
    try:
        return json.loads((directory / 'state.json').read_text())
    except FileNotFoundError:
        return None

def wait(predicate, seconds=6, directory=oracle):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        state = read(directory)
        if state is not None and predicate(state):
            return state
        time.sleep(0.02)
    raise AssertionError('Oracle precondition timed out')

def command(action, *, directory=oracle, **values):
    previous_sequence = (read(directory) or {}).get('sequence', 0)
    token = str(uuid4())
    temp = directory / 'command.tmp'
    temp.write_text(json.dumps({'id': token, 'action': action, **values}, allow_nan=False))
    begin = time.monotonic_ns()
    temp.replace(directory / 'command.json')
    state = wait(lambda s: s['lastCommand'] == token and (directory != sentinel_oracle or any(
        e['sequence'] > previous_sequence and e['kind'] == 'command:' + action for e in s.get('events', []))), directory=directory)
    receipts.append({'action': action, 'directory': str(directory), 'args': values, 'beginMonotonicNs': begin,
                     'endMonotonicNs': time.monotonic_ns(), 'state': state})
    return state

def arm(mode, delay):
    state = command('armDelayedEffect', mode=mode, delayMs=delay)
    assert state['delayedCommandStatus'] == 'armed'
    return state['delayedEffect']

def completed():
    return wait(lambda s: s['delayedEffect']['phase'] == 'applied')['delayedEffect']

try:
    subprocess.run(['open', '-n', '-g', str(app), '--args', str(oracle)], check=True)
    initial = wait(lambda s: 'pid' in s)
    pid = initial['pid']
    owner = subprocess.check_output(['ps', '-p', str(pid), '-o', 'comm='], text=True).strip()
    assert owner == str(binary), 'Oracle PID is not our fixture executable'
    arguments = subprocess.check_output(['ps', '-p', str(pid), '-o', 'command='], text=True)
    assert str(oracle) in arguments, 'Fixture process does not own this run directory'
    owned.append((pid, binary, oracle))
    state = command('showDelayedEffect')
    assert state['delayedCommandStatus'] == 'shown'
    for mode in ['quiet', 'value', 'window', 'activation']:
        command('resetDelayedEffect')
        armed = arm(mode, 150)
        command('triggerDelayedEffectSelfTest')
        result = completed()
        assert result['generation'] == armed['generation']
        assert result['actionCount'] == 1 and result['effectCount'] == (0 if mode == 'quiet' else 1)
        assert not result['pendingTimer'] and result['eventsDropped'] == 0
        assert [e['origin'] for e in result['events'] if e['kind'] == 'action'] == ['fixture_self_test']
        if mode != 'quiet':
            scheduled = next(e for e in result['events'] if e['kind'] == 'scheduled')
            fired = next(e for e in result['events'] if e['kind'] == 'timer_fired')
            assert fired['uptimeMs'] >= scheduled['deadlineUptimeMs'] - 2
        if mode in ['window', 'activation']:
            assert result['effectVisible'] and result['effectWindowId'] > 0
        if mode == 'value':
            assert result['value'].endswith(str(result['generation']))
        cases.append({'case': mode, 'passed': True, 'oracle': result})
    command('resetDelayedEffect')
    arm('window', 900)
    state = command('triggerDelayedEffectSelfTest')
    assert state['delayedEffect']['phase'] == 'pending'
    cancelled_generation = state['delayedEffect']['generation']
    command('resetDelayedEffect')
    armed = arm('value', 150)
    command('triggerDelayedEffectSelfTest')
    completed()
    time.sleep(1)
    result = command('snapshot')['delayedEffect']
    assert result['generation'] > cancelled_generation
    assert result['generation'] == armed['generation'] and result['effectCount'] == 1
    assert not result['effectVisible'] and result['effectWindowId'] == 0 and not result['pendingTimer']
    assert all(e['generation'] == result['generation'] for e in result['events'])
    cases.append({'case': 'reset_cancels_old_generation', 'passed': True, 'oracle': result})
    command('resetDelayedEffect')
    arm('value', 700)
    command('triggerDelayedEffectSelfTest')
    state = command('armDelayedEffect', mode='window', delayMs=0)
    assert state['delayedCommandStatus'] == 'refused_variant_or_state'
    command('triggerDelayedEffectSelfTest')
    result = completed()
    assert result['actionCount'] == 2 and result['effectCount'] == 1
    assert sum(e['kind'] == 'scheduled' for e in result['events']) == 1
    cases.append({'case': 'duplicate_delivery_is_visible_no_second_timer', 'passed': True, 'oracle': result})
    command('resetDelayedEffect')
    for mode, delay in [('invalid', 0), ('value', -1), ('value', 2001)]:
        state = command('armDelayedEffect', mode=mode, delayMs=delay)
        assert state['delayedCommandStatus'] == 'refused_variant_or_state'
        assert state['delayedEffect']['phase'] == 'idle'
    cases.append({'case': 'invalid_arm_refused', 'passed': True})
    state = command('snapshot')
    assert [w['text'] for w in state['windows']] == [w['text'] for w in initial['windows']]
    assert state['clicks'] == initial['clicks'] == 0
    assert state['refetch'] == initial['refetch']
    cases.append({'case': 'historical_fixture_controls_preserved', 'passed': True})

    subprocess.run(['open', '-n', '-g', str(sentinel_app), '--args', str(sentinel_oracle)], check=True)
    sentinel_initial = wait(lambda s: 'pid' in s, directory=sentinel_oracle)
    sentinel_pid = sentinel_initial['pid']
    assert subprocess.check_output(['ps', '-p', str(sentinel_pid), '-o', 'comm='], text=True).strip() == str(sentinel_binary)
    assert str(sentinel_oracle) in subprocess.check_output(['ps', '-p', str(sentinel_pid), '-o', 'command='], text=True)
    owned.append((sentinel_pid, sentinel_binary, sentinel_oracle))
    command('resetDelayedEffect')
    arm('activation', 150)
    command('focus', directory=sentinel_oracle)
    wait(lambda s: s['active'] and s['key'], directory=sentinel_oracle)
    yielded = command('yieldToFixture', pid=pid, directory=sentinel_oracle)
    assert any(e['kind'] == 'activationYielded:pid:' + str(pid) for e in yielded['events']), 'Cooperative positive-control yield refused'
    observing = command('beginObservation', directory=sentinel_oracle)
    observation_id = observing['observation']['id']
    assert observation_id and observing['observation']['status'] == 'recording'
    command('triggerDelayedEffectSelfTest')
    completed()
    time.sleep(0.3)
    ended = command('endObservation', directory=sentinel_oracle)
    assert ended['observation']['status'] == 'completed' and ended['observation']['id'] == ''
    trace_path = sentinel_oracle / ended['observation']['export']
    trace = json.loads(trace_path.read_text())
    assert trace['id'] == observation_id and trace['reason'] == 'requested'
    assert trace['samplesDropped'] == trace['eventsDropped'] == 0
    assert len(trace['samples']) >= 20 and trace['maxSampleGapMs'] < 100
    uptimes = [s['uptimeMs'] for s in trace['samples']]
    assert uptimes == sorted(uptimes)
    assert {pid, sentinel_pid} <= {s['frontmostPid'] for s in trace['samples']}, 'Positive-control activation not observed'
    assert any(e['kind'].endswith(':pid:' + str(pid)) and 'DidActivate' in e['kind'] for e in trace['events'])
    assert not trace['ownInputCounts']
    cases.append({'case': 'independent_observer_detects_activation', 'passed': True,
                  'cooperative_fixture_yield': True,
                  'trace': str(trace_path), 'samples': len(trace['samples']), 'maxSampleGapMs': trace['maxSampleGapMs']})
    old_hash = sha256(trace_path.read_bytes()).hexdigest()
    observing = command('beginObservation', directory=sentinel_oracle, keepResponsive=True)
    assert observing['observation']['activityActive']
    assert observing['observation']['id'] != observation_id
    time.sleep(0.15)
    ended = command('endObservation', directory=sentinel_oracle)
    second = json.loads((sentinel_oracle / ended['observation']['export']).read_text())
    assert second['id'] != observation_id and second['samplesDropped'] == second['eventsDropped'] == 0
    assert second['activityRequested'] and second['activityReleased'] and not ended['observation']['activityActive']
    assert second['tickWorkMs'] and second['tickWorkDropped'] == 0
    assert sha256(trace_path.read_bytes()).hexdigest() == old_hash
    assert ended['text'] == sentinel_initial['text'] and ended['inputEvents'] == 0
    cases.append({'case': 'observer_restart_preserves_prior_trace', 'passed': True})
    assert second['heartbeatStopped'] and second['heartbeatDropped'] == 0
    assert len(second['heartbeatUptimeMs']) >= 5
    command('beginObservation', directory=sentinel_oracle, keepResponsive=True, strictHeartbeat=True, strictSampling=True)
    command('stallObservationMainThread', directory=sentinel_oracle)
    time.sleep(0.15)
    ended = command('endObservation', directory=sentinel_oracle)
    stalled = json.loads((sentinel_oracle / ended['observation']['export']).read_text())
    stall_start = next(e['uptimeMs'] for e in stalled['events'] if e['kind'] == 'mainThreadStallStarted')
    stall_end = next(e['uptimeMs'] for e in stalled['events'] if e['kind'] == 'mainThreadStallEnded')
    beats_during_stall = [t for t in stalled['heartbeatUptimeMs'] if stall_start < t < stall_end]
    assert stall_end - stall_start >= 115 and stalled['maxSampleGapMs'] >= 115
    assert len(beats_during_stall) >= 4, 'Background heartbeat did not distinguish controlled main-thread stall'
    assert stalled['heartbeatStopped'] and stalled['heartbeatDropped'] == 0 and stalled['heartbeatStrict']
    assert stalled['strictSamplingRequested'] and stalled['strictSamplingStopped'] and not ended['observation']['strictSamplingActive']
    assert all('windowOcclusionVisible' in s and 'appHidden' in s for s in stalled['samples'])
    assert not stalled['ownInputCounts']
    cases.append({'case': 'heartbeat_distinguishes_controlled_main_thread_stall', 'passed': True,
                  'mainGapMs': stalled['maxSampleGapMs'], 'beatsDuringStall': len(beats_during_stall)})
    terminating = command('beginObservation', directory=sentinel_oracle, strictHeartbeat=True, strictSampling=True)
    terminating_id = terminating['observation']['id']
    time.sleep(0.1)
    quit_temp = sentinel_oracle / 'quit.tmp'
    quit_temp.write_text(json.dumps({'id': str(uuid4()), 'action': 'quit'}))
    quit_temp.replace(sentinel_oracle / 'command.json')
    termination_trace = sentinel_oracle / ('observation-' + terminating_id + '.json')
    deadline = time.monotonic() + 5
    while not termination_trace.exists() and time.monotonic() < deadline:
        time.sleep(0.02)
    terminated = json.loads(termination_trace.read_text())
    assert terminated['id'] == terminating_id and terminated['reason'] == 'terminated'
    assert terminated['heartbeatStopped'] and terminated['heartbeatDropped'] == 0
    assert terminated['strictSamplingRequested'] and terminated['strictSamplingStopped']
    assert terminated['heartbeatUptimeMs'] and not terminated['ownInputCounts']
    cases.append({'case': 'observer_termination_drains_heartbeat', 'passed': True})


except BaseException as error:
    failure = traceback.format_exc()
finally:
    closed_pids = []
    for owned_pid, owned_binary, owned_directory in reversed(owned):
        try:
            owner = subprocess.check_output(['ps', '-p', str(owned_pid), '-o', 'comm='], text=True).strip()
            arguments = subprocess.check_output(['ps', '-p', str(owned_pid), '-o', 'command='], text=True)
            if owner == str(owned_binary) and str(owned_directory) in arguments:
                temp = owned_directory / 'quit.tmp'
                temp.write_text(json.dumps({'id': str(uuid4()), 'action': 'quit'}))
                temp.replace(owned_directory / 'command.json')
                end = time.monotonic() + 5
                while time.monotonic() < end:
                    if subprocess.run(['ps', '-p', str(owned_pid)], stdout=subprocess.DEVNULL).returncode != 0:
                        closed_pids.append(owned_pid)
                        break
                    time.sleep(0.05)
        except subprocess.CalledProcessError:
            closed_pids.append(owned_pid)
    closed = len(owned) == 2 and len(closed_pids) == len(owned)
    report = {'scope': 'Fixture self-test only; no reference/candidate computer-use actions',
              'fixture_source_sha256': sha256(source.read_bytes()).hexdigest(),
              'fixture_binary_sha256': sha256(binary.read_bytes()).hexdigest(),
              'sentinel_source_sha256': sha256(sentinel_source.read_bytes()).hexdigest(),
              'sentinel_binary_sha256': sha256(sentinel_binary.read_bytes()).hexdigest(),
              'owned_pids': [v[0] for v in owned], 'closed_pids': closed_pids,
              'cases': cases, 'failure': failure, 'owned_fixture_pid': pid, 'owned_fixture_closed': closed,
              'computer_use_acceptance_passed': False, 'receipts': receipts}
    report_path = out / 'report.json'
    report_path.write_text(json.dumps(report, indent=2) + '\n')
    report_path.chmod(0o400)
    (ROOT / 'research/native-delayed-effect-selftest.json').write_text(json.dumps({
        'status': 'passed' if failure is None and closed else 'failed',
        'report': str(report_path), 'cases_passed': len(cases), 'failure': failure,
        'owned_fixture_closed': closed, 'computer_use_acceptance_passed': False}, indent=2) + '\n')
    print(json.dumps({'report': str(report_path), 'cases_passed': len(cases), 'failure': failure,
                      'owned_fixture_closed': closed}))
if failure is not None or not closed:
    raise SystemExit(1)
