#!/usr/bin/env python3
"""Combine explicit distinct verified batches without replacing prior evidence."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
from uuid import uuid4

from comparison import load_trial, summarize
from cohort_authority import selected_candidate, validate_analysis, digest


def combine(cohorts, output, selected=None):
    cohorts = [Path(p).resolve() for p in cohorts]
    if not cohorts:
        raise ValueError('Explicit retained cohorts required')
    selected = selected or selected_candidate(cohorts[0]/'candidate-identity.json')
    verified = []
    for cohort in cohorts:
        analysis = Path(json.loads((cohort/'current-analysis.json').read_text())['analysis'])
        context, _ = validate_analysis(cohort, analysis, selected)
        verified.append((cohort, analysis, context))
    identity = lambda c: tuple(c[k] for k in ['caseId','phase','referenceBaseline','candidateId','operationSha256','setupSha256','nativeTransport'])
    if len({identity(c) for _,_,c in verified}) != 1:
        raise ValueError('Cohorts differ in operation, phase or frozen build')
    if len({c['batch'] for _,_,c in verified}) != len(verified):
        raise ValueError('Duplicate batch: preserve both attempts without combining')
    output = Path(output)
    output.mkdir(parents=True, exist_ok=False)
    corpus = output/'paired-trials'
    corpus.mkdir()
    provenance = []
    for cohort, analysis, context in verified:
        for path in sorted((analysis/'paired-trials').glob('trial-*/trial.json')):
            shutil.copytree(path.parent, corpus/('trial-'+uuid4().hex))
        provenance.append({'cohort':str(cohort),'analysis':str(analysis.resolve()),
                           'contextSha256':digest(cohort/'context.json'),
                           'authoritySha256':digest(analysis/'cohort-authority.json')})
    result = summarize(corpus)
    (output/'summary.json').write_text(json.dumps(result,indent=2)+'\n')
    (output/'provenance.json').write_text(json.dumps({'schemaVersion':2,'candidateId':selected['candidateId'],'sources':provenance},indent=2)+'\n')
    return result


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--cohort',type=Path,action='append',required=True)
    p.add_argument('--output',type=Path,required=True)
    p.add_argument('--candidate-identity',type=Path,required=True)
    a = p.parse_args()
    print(json.dumps(combine(a.cohort,a.output,selected_candidate(a.candidate_identity))))
