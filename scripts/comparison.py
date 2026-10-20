#!/usr/bin/env python3
"""Retain paired trial evidence and compare only explicitly comparable records.

This tool never controls applications. Producers supply real tool/oracle captures;
an experiment-specific scenario fixes the operation and oracle assertions first.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import shutil
import statistics
import uuid


def read(path):
    return json.loads(Path(path).read_text())


def sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def canonical(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def pointer(value, path):
    if path == '':
        return value
    if not isinstance(path, str) or not path.startswith('/'):
        raise ValueError('Expected an explicit JSON pointer')
    for segment in path[1:].split('/'):
        key = segment.replace('~1', '/').replace('~0', '~')
        value = value[int(key)] if isinstance(value, list) else value[key]
    return value


def evaluate(assertion, observations):
    try:
        actual = pointer(observations[assertion['source']], assertion['pointer'])
        expected = assertion.get('expected')
        if 'compare' in assertion:
            other = assertion['compare']
            expected = pointer(observations[other['source']], other['pointer'])
        relation = assertion['relation']
        if relation == 'equals':
            passed = type(actual) is type(expected) and actual == expected
        elif relation == 'greater_than':
            passed = type(actual) in (int, float) and type(expected) in (int, float) and actual > expected
        elif relation == 'less_than':
            passed = type(actual) in (int, float) and type(expected) in (int, float) and actual < expected
        else:
            raise ValueError('Unsupported assertion relation')
        return {'id': assertion['id'], 'phase': assertion['phase'], 'critical': assertion.get('critical', False),
                'passed': passed}
    except (KeyError, IndexError, TypeError, ValueError) as error:
        return {'id': assertion['id'], 'phase': assertion['phase'], 'critical': assertion.get('critical', False),
                'passed': False, 'unavailable': type(error).__name__}


def validate_scenario(scenario):
    for key in ['experiment_id', 'variant', 'operation_code', 'assertions', 'initial_state']:
        if key not in scenario:
            raise ValueError('Scenario missing '+key)
    if not isinstance(scenario['operation_code'], str) or not scenario['operation_code'].strip():
        raise ValueError('Scenario needs an exact operation code string')
    assertions = scenario['assertions']
    if not assertions or len({a['id'] for a in assertions}) != len(assertions):
        raise ValueError('Assertions require unique identifiers')
    phases = {a['phase'] for a in assertions}
    if not {'precondition', 'capture_health', 'effect'} <= phases:
        raise ValueError('Scenario requires precondition, capture-health and independent effect assertions')
    for assertion in assertions:
        if assertion['phase'] not in ['precondition', 'capture_health', 'effect', 'settled']:
            raise ValueError('Unknown assertion phase')
        if assertion['relation'] not in ['equals', 'greater_than', 'less_than']:
            raise ValueError('Unsupported assertion relation')


def record(scenario_path, input_path, corpus):
    scenario, trial = read(scenario_path), read(input_path)
    validate_scenario(scenario)
    for key in ['reference_id', 'candidate_id', 'side', 'phase', 'trial_index', 'capture_authority',
                'timings', 'observations', 'tool_receipt']:
        if key not in trial:
            raise ValueError('Trial missing '+key)
    if trial['side'] not in ['reference', 'candidate'] or trial['phase'] not in ['exploratory', 'final']:
        raise ValueError('Invalid side or phase')
    if type(trial['trial_index']) is not int or trial['trial_index'] < 0:
        raise ValueError('Expected nonnegative trial index')
    timing = trial['timings']
    if timing.get('clock') not in ['monotonic', 'wall'] or type(timing.get('operation_ms')) not in (int, float) or not math.isfinite(timing['operation_ms']) or timing['operation_ms'] < 0:
        raise ValueError('Expected nonnegative finite timing with explicit clock kind')
    if not isinstance(timing.get('scope'), str) or not timing['scope'].strip():
        raise ValueError('Expected explicit nonempty timing scope')
    folder = Path(corpus)/('trial-'+uuid.uuid4().hex)
    folder.mkdir(parents=True, exist_ok=False)
    artifacts, observations = {}, {}
    try:
        files = {**trial['observations'], '_tool_receipt': trial['tool_receipt']}
        for index, (name, filename) in enumerate(files.items()):
            source = Path(filename)
            before = sha(source)
            destination = folder/f'{index}.json'
            shutil.copyfile(source, destination)
            if before != sha(source) or before != sha(destination):
                raise ValueError('Evidence changed during capture')
            destination.chmod(0o400)
            artifacts[name] = {'path': destination.name, 'sha256': before}
            observations[name] = read(destination)
        initial = {key: pointer(observations[value['source']], value['pointer'])
                   for key, value in scenario['initial_state'].items()}
        assertions = [evaluate(a, observations) for a in scenario['assertions']]
        invalid = any(not a['passed'] for a in assertions if a['phase'] in ['precondition', 'capture_health'])
        unknown = any(a.get('unavailable') for a in assertions)
        outcome = 'invalid_experiment' if invalid else 'unknown' if unknown else 'pass' if all(a['passed'] for a in assertions) else 'fail'
        value = {k: trial[k] for k in ['reference_id', 'candidate_id', 'side', 'phase', 'trial_index', 'capture_authority', 'timings']}
        value.update(schema_version=1, experiment_id=scenario['experiment_id'], variant=scenario['variant'],
                     recorded_at=datetime.now(timezone.utc).isoformat(), scenario_sha256=canonical(scenario),
                     operation_sha256=canonical(scenario['operation_code']), initial_state_sha256=canonical(initial),
                     assertions=assertions, outcome=outcome, artifacts=artifacts,
                     limitations=['Producer provenance is retained, not independently authenticated by this recorder.',
                                  'A paired result proves only the declared scenario and recorded assertions.'])
        (folder/'scenario.json').write_text(json.dumps(scenario, indent=2)+'\n')
        (folder/'trial.json').write_text(json.dumps(value, indent=2)+'\n')
        (folder/'scenario.json').chmod(0o400); (folder/'trial.json').chmod(0o400)
        return str(folder/'trial.json')
    except BaseException:
        # Keep partial evidence; never promote it to a successful trial.
        (folder/'capture-failed').write_text('Capture failed; no trial verdict was recorded.\n')
        raise


def load_trial(path):
    trial = read(path)
    folder = Path(path).parent
    scenario = read(folder/'scenario.json')
    validate_scenario(scenario)
    if canonical(scenario) != trial['scenario_sha256'] or canonical(scenario['operation_code']) != trial['operation_sha256']:
        raise ValueError('Scenario identity mismatch')
    observations = {}
    for name, artifact in trial['artifacts'].items():
        artifact_path = Path(artifact['path'])
        if artifact_path.is_absolute() or len(artifact_path.parts) != 1:
            raise ValueError('Artifact must be a direct retained file')
        source = folder/artifact_path
        if sha(source) != artifact['sha256']:
            raise ValueError('Retained evidence digest mismatch')
        observations[name] = read(source)
    assertions = [evaluate(a, observations) for a in scenario['assertions']]
    initial = {key: pointer(observations[value['source']], value['pointer'])
               for key, value in scenario['initial_state'].items()}
    if assertions != trial['assertions'] or canonical(initial) != trial['initial_state_sha256']:
        raise ValueError('Recorded verdict/initial state does not match retained oracle')
    invalid = any(not a['passed'] for a in assertions if a['phase'] in ['precondition', 'capture_health'])
    unknown = any(a.get('unavailable') for a in assertions)
    expected = 'invalid_experiment' if invalid else 'unknown' if unknown else 'pass' if all(a['passed'] for a in assertions) else 'fail'
    if trial['outcome'] != expected:
        raise ValueError('Recorded outcome differs from independent assertions')
    return trial


def percentile(values, quantile):
    return sorted(values)[max(0, math.ceil(quantile*len(values))-1)] if values else None


def success_estimate(successes, count):
    """Descriptive Wilson95% binomial interval, not a general reliability claim."""
    if not count:
        return {'successes': successes, 'trials': count, 'rate': None, 'wilson95': None}
    z = 1.959963984540054
    rate = successes / count
    scale = 1 + z*z/count
    center = (rate + z*z/(2*count)) / scale
    margin = z * math.sqrt(rate*(1-rate)/count + z*z/(4*count*count)) / scale
    return {'successes': successes, 'trials': count, 'rate': rate,
            'wilson95': {'lower': max(0., center-margin), 'upper': min(1., center+margin)}}


def summarize(corpus):
    trials = [load_trial(path) for path in sorted(Path(corpus).glob('trial-*/trial.json'))]
    groups = {}
    for trial in trials:
        key = (trial['reference_id'], trial['candidate_id'], trial['experiment_id'], trial['variant'], trial['phase'])
        sides = groups.setdefault(key, {}).setdefault(trial['trial_index'], {})
        if trial['side'] in sides:
            raise ValueError('Duplicate side/index: uncertain operations must not be silently replaced')
        sides[trial['side']] = trial
    results = []
    for key, indices in sorted(groups.items()):
        pairs, excluded = [], []
        for index, sides in sorted(indices.items()):
            if set(sides) != {'reference', 'candidate'}:
                excluded.append({'index': index, 'reason': 'missing_side'}); continue
            left, right = sides['reference'], sides['candidate']
            if any(left[field] != right[field] for field in ['scenario_sha256', 'operation_sha256', 'initial_state_sha256']):
                excluded.append({'index': index, 'reason': 'incomparable_conditions'}); continue
            if left['capture_authority'] != 'live-tool-receipt' or right['capture_authority'] != 'live-tool-receipt':
                excluded.append({'index': index, 'reason': 'non_live_evidence'}); continue
            if any(t['outcome'] in ['unknown', 'invalid_experiment'] for t in [left, right]):
                excluded.append({'index': index, 'reason': 'invalid_or_unknown', 'outcomes': [left['outcome'], right['outcome']]}); continue
            pairs.append((left, right))
        count = len(pairs); required = 30 if key[4] == 'final' else 10
        critical = any(not assertion['passed'] and assertion['critical'] for sides in indices.values() for trial in sides.values() for assertion in trial['assertions'])
        successes = [sum(pair[side]['outcome'] == 'pass' for pair in pairs) for side in [0, 1]]
        execution_times = [[pair[side]['timings']['operation_ms'] for pair in pairs] for side in [0, 1]]
        execution_distributions = [{'median_ms': statistics.median(values) if values else None,
                                    'p95_ms': percentile(values, .95)} for values in execution_times]
        # A fast refusal or failed insertion is not the latency of completing
        # the same task. Keep those durations, but compare only paired effects
        # that independently succeeded on both implementations.
        latency_pairs = [pair for pair in pairs if all(trial['outcome'] == 'pass' for trial in pair)]
        times = [[pair[side]['timings']['operation_ms'] for pair in latency_pairs] for side in [0, 1]]
        distributions = [{'median_ms': statistics.median(values) if values else None,
                          'p95_ms': percentile(values, .95)} for values in times]
        timing_comparable = bool(latency_pairs) and all(pair[side]['timings']['clock'] == 'monotonic' for pair in latency_pairs for side in [0, 1]) and all(isinstance(pair[0]['timings'].get('scope'), str) and bool(pair[0]['timings']['scope'].strip()) and pair[0]['timings']['scope'] == pair[1]['timings'].get('scope') for pair in latency_pairs)
        latency_checks = {}
        for quantile in ['median_ms', 'p95_ms']:
            reference_ms, candidate_ms = [d[quantile] for d in distributions]
            threshold = max(reference_ms*.2, 100) if reference_ms is not None else None
            latency_checks[quantile] = {
                'reference_ms': reference_ms, 'candidate_ms': candidate_ms,
                'allowed_increase_ms': threshold,
                'regression': candidate_ms > reference_ms + threshold if timing_comparable else None,
            }
        regression = any(check['regression'] is True for check in latency_checks.values())
        discordance = {'both_success': 0, 'reference_only_success': 0,
                       'candidate_only_success': 0, 'both_fail': 0}
        for left, right in pairs:
            key_name = ('both_success' if left['outcome'] == right['outcome'] == 'pass' else
                        'reference_only_success' if left['outcome'] == 'pass' else
                        'candidate_only_success' if right['outcome'] == 'pass' else 'both_fail')
            discordance[key_name] += 1
        if critical:
            status = 'failed_critical_invariant'
        elif count < required or excluded:
            status = 'insufficient_evidence'
        elif successes[1] < successes[0]:
            status = 'failed_success_rate'
        elif max(successes) == 0:
            status = 'insufficient_evidence'
        elif not timing_comparable:
            status = 'insufficient_timing_evidence'
        elif regression:
            status = 'investigate_latency'
        else:
            status = 'meets_declared_scenario_gate'
        results.append({'reference_id': key[0], 'candidate_id': key[1], 'experiment_id': key[2], 'variant': key[3],
                        'phase': key[4], 'status': status, 'paired_trials': count, 'required_pairs': required,
                        'reference_successes': successes[0], 'candidate_successes': successes[1],
                        'reference_latency': distributions[0], 'candidate_latency': distributions[1], 'excluded': excluded})
        results[-1]['latency_comparable'] = timing_comparable
        results[-1]['latency_pair_count'] = len(latency_pairs)
        results[-1]['latency_population'] = 'paired successful effects only'
        results[-1]['execution_latency_all_outcomes'] = dict(zip(['reference', 'candidate'], execution_distributions))
        results[-1]['latency_checks'] = latency_checks
        results[-1]['success_estimates'] = {
            side: success_estimate(successes[index], count)
            for index, side in enumerate(['reference', 'candidate'])}
        results[-1]['paired_success_counts'] = discordance
    return {'schema_version': 1, 'global_equivalence': False, 'recorded_trials': len(trials), 'results': results,
            'limitations': ['No records means no evidence, never a pass.', 'Unknown/precondition failures remain visible and prevent the scenario gate.',
                            'Success intervals describe paired valid-trial marginals under independent Bernoulli assumptions; they do not prove general reliability or a paired superiority claim.',
                            'Excluded trials are reported separately and do not enter success intervals or comparable latency checks.']}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    add = sub.add_parser('record'); add.add_argument('--scenario', required=True); add.add_argument('--input', required=True); add.add_argument('--corpus', required=True)
    report = sub.add_parser('summarize'); report.add_argument('--corpus', required=True); report.add_argument('--output')
    args = parser.parse_args()
    if args.command == 'record':
        print(record(args.scenario, args.input, args.corpus))
    else:
        value = summarize(args.corpus); encoded = json.dumps(value, indent=2)+'\n'
        if args.output:
            output = Path(args.output)
            with output.open('x') as stream:
                stream.write(encoded)
        print(encoded)


if __name__ == '__main__':
    main()
