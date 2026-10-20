#!/usr/bin/env python3
"""Strict native acceptance ledger; missing trials and unavailable hardware never pass."""
import argparse,datetime,json,pathlib
from cohort_authority import selected_candidate,validate_analysis,validate_combined,digest
ROOT=pathlib.Path(__file__).resolve().parents[1]
CASE_MAP={'value':('native.value','normal'),'unicode':('native.keys','unicode'),'key-left':('native.keys','key'),'key-select-all':('native.keys','chord'),'selection':('native.selection','text'),'cursor-before':('native.selection','cursor_before'),'cursor-after':('native.selection','cursor_after'),'paste-text':('native.paste','text'),'paste-markdown':('native.paste','markdown'),'paste-html':('native.paste','html'),'paste-newer-writer':('native.paste','newer_writer'),'click':('native.click','indexed'),'secondary-unsupported':('native.secondary','unsupported_action')}
HARDWARE={('native.geometry','negative_display_origin'):'No secondary physical display available',('native.geometry','secondary_display'):'No secondary physical display available',('native.keys','keyboard_layout'):'Alternate active keyboard layout has not been authorized/configured; global settings remain unchanged'}
UNAVAILABLE={('native.click','chord'):'Provider refuses modifier-assisted native clicks before dispatch',('native.click','hold'):'Provider refuses timed native click holds before dispatch',('native.keys','hold'):'Provider refuses timed key holds before dispatch',('native.scroll','indexed_half'):'Indexed fractional scrolling explicitly refuses rather than substitute a whole page'}
def acceptance_session(root,requested=None):
 if requested is not None:return pathlib.Path(requested)
 # Active fixture ownership changes during diagnostics. Matrix authority stays
 # with the frozen acceptance campaign, not the last process launched.
 campaign=root/'build/native-campaign-current.json'
 if campaign.exists():
  pointer=json.loads(campaign.read_text());paths=[pathlib.Path(pointer[phase]) for phase in ['exploratory','final']]
  if paths[0].parent!=paths[1].parent:raise ValueError('Acceptance phases belong to different sessions')
  return paths[0].parent
 return pathlib.Path(json.loads((root/'build/native-milestone-current.json').read_text())['directory'])
def ledger(catalog,contexts,selected=None):
 rows=[]
 for e in catalog['experiments']:
  if e['stage']!='native':continue
  for variant in e['variants']:
   identity=(e['id'],variant);cases=[c for c,pair in CASE_MAP.items() if pair==identity]
   row={'id':e['id']+'.'+variant,'family':e['id'],'variant':variant,'classification':'unresolved','runnerCases':cases,'requiredExploratoryPairs':10,'requiredFinalPairs':30,'phaseResults':[]}
   if identity in HARDWARE:row['blocker']={'kind':'environment','reason':HARDWARE[identity]}
   elif identity in UNAVAILABLE:row.update(classification='unavailable',blocker={'kind':'implementation','reason':UNAVAILABLE[identity]})
   elif not cases:row['blocker']={'kind':'missing_runner','reason':'Catalog specifies this variant; a complete frozen paired runner is not yet implemented'}
   for context in contexts:
    if selected is None or context.get('authority')!='verified_retained_corpus':continue
    for result in context['results']:
     if result['candidate_id']!=selected['candidateId'] or result['reference_id']!=catalog.get('baseline_id'):continue
     if (result['experiment_id'],result['variant'])==identity:row['phaseResults'].append({'evidence':context['evidence'],**result})
   exploratory=[r for r in row['phaseResults'] if r['phase']=='exploratory' and r['status']=='meets_declared_scenario_gate']
   final=[r for r in row['phaseResults'] if r['phase']=='final' and r['status']=='meets_declared_scenario_gate']
   if exploratory and final and any(a['candidate_id']==b['candidate_id'] and a['reference_id']==b['reference_id'] for a in exploratory for b in final):row['classification']='matched';row.pop('blocker',None)
   rows.append(row)
 return {'schema_version':2,'selectedCandidateId':selected['candidateId'] if selected else None,'catalogVersion':catalog.get('catalog_version'),'stageAccepted':all(r['classification']=='matched' for r in rows) and bool(rows),'rows':rows,'counts':{k:sum(r['classification']==k for r in rows) for k in ['matched','intentional_deviation','unavailable','unresolved']},'catalogVariants':len(rows),'limits':['Unavailable capabilities and environment blocks do not waive the original full-stage acceptance requirement.','Only results from this exact frozen helper/fixture campaign are included.','Candidate-only safety assertions remain separate from paired acceptance.']}
def collect_evidence(session,selected,reference):
 analyses=[];excluded=[]
 for pointer in sorted(session.glob('*/current-analysis.json')):
  try:
   analysis=pathlib.Path(json.loads(pointer.read_text())['analysis'])
   _,result=validate_analysis(pointer.parent,analysis,selected,reference)
   analyses.append({'authority':'verified_retained_corpus','evidence':str(analysis),'results':result['results']})
  except (ValueError,KeyError,OSError,TypeError) as error:
   excluded.append({'evidence':str(pointer),'classification':'historical_or_unverified','reason':str(error)})
 for summary in sorted(session.glob('*-combined*/summary.json')):
  try:
   _,result=validate_combined(summary.parent,selected,reference)
   analyses.append({'authority':'verified_retained_corpus','evidence':str(summary.parent),'results':result['results']})
  except (ValueError,KeyError,OSError,TypeError) as error:
   excluded.append({'evidence':str(summary),'classification':'historical_or_unverified','reason':str(error)})
 return analyses,excluded

def main():
 p=argparse.ArgumentParser(description=__doc__)
 p.add_argument('--session',type=pathlib.Path);p.add_argument('--candidate-identity',type=pathlib.Path,required=True);p.add_argument('--output',type=pathlib.Path,required=True)
 a=p.parse_args();session=acceptance_session(ROOT,a.session);selected=selected_candidate(a.candidate_identity)
 catalog=json.loads((ROOT/'resources/reference-experiments.json').read_text())
 if catalog.get('schema_version')!=2 or not catalog.get('catalog_version'):raise ValueError('Versioned public catalog required')
 declared={artifact['path']:artifact['sha256'] for artifact in selected['identity']['artifacts']}
 if declared.get(str(ROOT/'resources/reference-experiments.json'))!=digest(ROOT/'resources/reference-experiments.json'):raise ValueError('Selected candidate does not freeze the current public catalog')
 contexts,excluded=collect_evidence(session,selected,catalog['baseline_id'])
 report=ledger(catalog,contexts,selected)
 report.update(recordedAt=datetime.datetime.now(datetime.timezone.utc).isoformat(),session=str(session),selectedIdentity=str(a.candidate_identity.resolve()),excludedEvidence=excluded)
 # Ledger revisions are separate artifacts; never overwrite historical verdicts.
 with a.output.open('x') as stream:stream.write(json.dumps(report,indent=2)+'\n')
 print(json.dumps({'stageAccepted':report['stageAccepted'],'catalogVariants':report['catalogVariants'],'counts':report['counts'],'excludedEvidence':len(excluded)}))
if __name__=='__main__':main()
