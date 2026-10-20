"""Validate retained producer evidence before granting selected-build acceptance.

This is a reproducibility boundary, not authentication against malicious local
writers. Historical artifacts remain readable but cannot acquire v2 authority.
"""
import hashlib
import json
import re
import subprocess
import tempfile
from pathlib import Path

from comparison import canonical, evaluate, load_trial, summarize


def read(path):
    return json.loads(Path(path).read_text())


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def selected_candidate(path):
    path = Path(path)
    identity = read(path)
    if identity.get('schemaVersion') != 2:
        raise ValueError('Historical identity lacks v2 configuration authority')
    configuration = identity.get('configuration', {})
    if configuration.get('nativeTransport') not in ['cli', 'daemon']:
        raise ValueError('Candidate identity lacks explicit native transport')
    for key in ['binaryPath', 'appPath', 'homeDir', 'socket', 'fixture']:
        if not isinstance(configuration.get(key), str) or not Path(configuration[key]).is_absolute():
            raise ValueError('Candidate identity lacks absolute '+key)
    artifacts = identity.get('artifacts', [])
    if not artifacts or len({a['path'] for a in artifacts}) != len(artifacts):
        raise ValueError('Candidate identity requires unique source artifacts')
    if any(not Path(a['path']).is_absolute() or not re.fullmatch('[a-f0-9]{64}', a['sha256']) for a in artifacts):
        raise ValueError('Candidate source artifacts require absolute paths and SHA256 digests')
    return {'candidateId': digest(path), 'identity': identity}


def validate_cohort_identity(cohort, selected=None):
    cohort = Path(cohort).resolve()
    context = read(cohort/'context.json')
    frozen = selected_candidate(cohort/'candidate-identity.json')
    if frozen['candidateId'] != context.get('candidateId'):
        raise ValueError('Retained candidate identity differs from cohort')
    if selected is not None and frozen != selected:
        raise ValueError('Cohort is not the selected frozen candidate/configuration')
    identity = frozen['identity']
    config = identity['configuration']
    if config['nativeTransport'] != context.get('nativeTransport') or config['fixture'] != context.get('fixture'):
        raise ValueError('Cohort configuration differs from retained identity')
    artifacts = context.get('artifacts', [])
    declared = {a['path']: a['sha256'] for a in identity['artifacts']}
    if len(artifacts) != len(declared) or {a['path']: a['sha256'] for a in artifacts} != declared:
        raise ValueError('Cohort artifacts differ from retained identity')
    for artifact in artifacts:
        snapshot = Path(artifact['snapshot']).resolve()
        if snapshot.parent != cohort or digest(snapshot) != artifact['sha256']:
            raise ValueError('Retained candidate artifact digest mismatch')
    if declared.get(config['binaryPath']) != context.get('helper_sha256') or declared.get(str(Path(config['fixture'])/'Contents/MacOS/fixture')) != context.get('fixture_sha256'):
        raise ValueError('Cohort helper/fixture differs from retained identity')
    for name, key in [('operation.js','operationSha256'), ('setup.js','setupSha256')]:
        if digest(cohort/name) != context.get(key):
            raise ValueError('Frozen '+name+' digest mismatch')
    if context.get('phase') not in ['exploratory', 'final'] or type(context.get('batch')) is not int or context['batch'] not in (range(3) if context['phase']=='final' else range(1)) or context.get('count') != 10:
        raise ValueError('Invalid cohort phase/batch/count')
    return context, frozen


def recompute_rows(cohort, context):
    """Run the retained JS oracle against raw producer receipt and snapshots.

    No live driver is imported. Restoring only these three pure modules also
    prevents newer checkout code from silently changing historical verdicts.
    """
    artifacts = context['artifacts']
    names = ['cohort-analysis.mjs','native-cohort.mjs','cohort-initial-state.mjs']
    with tempfile.TemporaryDirectory(prefix='cohort-oracle-') as tmp:
        tmp = Path(tmp)
        for name in names:
            matches = [a for a in artifacts if a['path'].endswith('/scripts/lib/'+name)]
            if len(matches) != 1:
                raise ValueError('Frozen cohort lacks analysis source '+name)
            (tmp/name).write_bytes(Path(matches[0]['snapshot']).read_bytes())
        code = """import {readFile} from 'node:fs/promises';
import {cohortRows} from %s;
import {operationSource,setupSource} from %s;
const read=async p=>JSON.parse(await readFile(p,'utf8'));
const dir=process.argv[1],context=await read(dir+'/context.json'),result={};
if(await readFile(dir+'/operation.js','utf8')!==operationSource(context.caseId,context.count)||await readFile(dir+'/setup.js','utf8')!==setupSource(context.fixture))throw new Error('Frozen operation/setup differs from declared producer');
for(const side of ['reference','candidate']){
 const base=dir+'/'+side;
 result[side]=cohortRows(context,await read(base+'/receipt.json'),await read(base+'/trace.json'),
  await read(base+'/clipboard-before.json').catch(()=>undefined),await read(base+'/clipboard-captures.json').catch(()=>[]));
}
process.stdout.write(JSON.stringify(result));
""" % (json.dumps((tmp/'cohort-analysis.mjs').as_uri()),json.dumps((tmp/'native-cohort.mjs').as_uri()))
        result = subprocess.run(['node','--input-type=module','-e',code,str(cohort)], text=True, capture_output=True, timeout=30)
        if result.returncode:
            raise ValueError('Retained oracle cannot verify producer evidence: '+result.stderr[-1000:])
        return json.loads(result.stdout)


def validate_analysis(cohort, analysis, selected=None, reference=None):
    cohort, analysis = Path(cohort).resolve(), Path(analysis).resolve()
    if analysis.parent != cohort:
        raise ValueError('Analysis is outside its retained cohort')
    context, frozen = validate_cohort_identity(cohort, selected)
    if reference is not None and context['referenceBaseline'] != reference:
        raise ValueError('Cohort reference differs from selected baseline')
    authority = read(analysis/'cohort-authority.json')
    if authority.get('schemaVersion') != 2 or authority.get('candidateId') != frozen['candidateId'] or Path(authority.get('cohort', '')).resolve() != cohort:
        raise ValueError('Analysis lacks current cohort authority')
    required = {'context.json','candidate-identity.json','operation.js','setup.js'}
    required |= {f'{side}/{name}' for side in ['reference','candidate'] for name in ['receipt.json','trace.json','report.json','capture.json']}
    # Optional evidence that changes the oracle must also be digest-bound.
    required |= {f'{side}/{name}' for side in ['reference','candidate'] for name in ['clipboard-before.json','clipboard-captures.json'] if (cohort/side/name).exists()}
    files = authority.get('files', [])
    if not required <= {f['path'] for f in files} or len({f['path'] for f in files}) != len(files):
        raise ValueError('Analysis authority omits required producer evidence')
    for source in files:
        relative = Path(source['path'])
        if relative.is_absolute() or '..' in relative.parts or not (cohort/relative).resolve().is_relative_to(cohort) or digest(cohort/relative) != source['sha256']:
            raise ValueError('Retained producer evidence digest mismatch')
    for side in ['reference','candidate']:
        report, capture = read(cohort/side/'report.json'), read(cohort/side/'capture.json')
        if report.get('returned') != context['count'] or report.get('inputsUnchanged') is not True or report.get('capture') != capture or capture.get('readErrors') != 0 or capture.get('timedOut') is not False:
            raise ValueError('Incomplete or changed producer evidence')
    rows = recompute_rows(cohort, context)
    expected = {(side, context['batch']*10+row['index']):row for side in rows for row in rows[side]}
    paths = list((analysis/'paired-trials').glob('trial-*/trial.json'))
    if len(paths) != 2*context['count'] or len(expected) != len(paths):
        raise ValueError('Incomplete retained paired-trial corpus')
    observed = set()
    for path in paths:
        trial = load_trial(path)
        key = (trial['side'], trial['trial_index'])
        if key in observed or key not in expected:
            raise ValueError('Duplicate or out-of-batch retained trial')
        observed.add(key)
        if trial['candidate_id'] != frozen['candidateId'] or trial['reference_id'] != context['referenceBaseline'] or trial['phase'] != context['phase'] or trial['capture_authority'] != 'live-tool-receipt':
            raise ValueError('Trial identity differs from frozen cohort')
        row = expected[key]
        if trial['scenario_sha256'] != canonical(row['scenario']) or trial['timings'] != row['timings']:
            raise ValueError('Trial scenario/timing differs from retained producer')
        actual = read(path.parent/trial['artifacts']['sample']['path'])
        if actual != row['oracle'] or trial['assertions'] != [evaluate(a, {'sample':row['oracle']}) for a in row['scenario']['assertions']]:
            raise ValueError('Trial oracle differs from recomputed producer evidence')
        receipt = trial['artifacts'].get('_tool_receipt', {})
        if receipt.get('sha256') != digest(cohort/trial['side']/'receipt.json'):
            raise ValueError('Trial receipt differs from retained producer')
    return context, summarize(analysis/'paired-trials')


def trial_fingerprint(path):
    """Copying a retained trial may rename its folder, never its contents."""
    path = Path(path)
    load_trial(path/'trial.json')
    return tuple(sorted((p.name,digest(p)) for p in path.iterdir() if p.is_file()))


def validate_combined(output, selected, reference=None):
    from collections import Counter
    output = Path(output).resolve()
    provenance = read(output/'provenance.json')
    if provenance.get('schemaVersion') != 2 or provenance.get('candidateId') != selected['candidateId'] or not provenance.get('sources'):
        raise ValueError('Combined corpus lacks selected v2 provenance')
    fingerprints, contexts = [], []
    for source in provenance['sources']:
        cohort, analysis = Path(source['cohort']).resolve(), Path(source['analysis']).resolve()
        if digest(cohort/'context.json') != source['contextSha256'] or digest(analysis/'cohort-authority.json') != source['authoritySha256']:
            raise ValueError('Combined source authority digest mismatch')
        context, _ = validate_analysis(cohort,analysis,selected,reference)
        contexts.append(context)
        fingerprints.extend(trial_fingerprint(p.parent) for p in (analysis/'paired-trials').glob('trial-*/trial.json'))
    identity = lambda c: tuple(c[k] for k in ['caseId','phase','referenceBaseline','candidateId','operationSha256','setupSha256','nativeTransport'])
    if len({identity(c) for c in contexts}) != 1 or len({c['batch'] for c in contexts}) != len(contexts):
        raise ValueError('Combined corpus has mixed or duplicate batches')
    actual = [trial_fingerprint(p.parent) for p in (output/'paired-trials').glob('trial-*/trial.json')]
    if Counter(actual) != Counter(fingerprints):
        raise ValueError('Combined corpus differs from verified retained sources')
    return contexts, summarize(output/'paired-trials')
