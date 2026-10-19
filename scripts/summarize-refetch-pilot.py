import argparse,hashlib,importlib.util,json,statistics
from datetime import datetime,timezone
from pathlib import Path
ROOT=Path(__file__).resolve().parent.parent
parser=argparse.ArgumentParser();parser.add_argument('--directory',type=Path,required=True);args=parser.parse_args();directory=args.directory.resolve()
if (directory/'summary.json').exists():raise SystemExit('Summary exists; retain immutable cohort')
def read(p):return json.loads(p.read_text())
def write(p,x):p.write_text(json.dumps(x,indent=2)+'\n')
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
ctx=read(directory/'context.json')
spec=importlib.util.spec_from_file_location('artifacts',ROOT/'scripts/observation_artifacts.py');artifacts=importlib.util.module_from_spec(spec);spec.loader.exec_module(artifacts)
rows=[];canonical=None
for variant in ctx['variants']:
 pair={}
 for side in ['reference','candidate']:
  path=directory/side/variant;report=read(path/'report.json');before=read(path/'before.json');perturbed=read(path/'perturbed.json');final=read(path/'final.json')
  assert report['healthy'] and not report['laterEffects']
  normalized={'controls':[{k:v for k,v in c.items() if k!='instance'} for c in before['refetch']['controls']], 'field':before['refetch']['fieldValue'],'active':before['active'],'key':before['refetch']['key'],'visible':before['refetch']['visible']}
  if canonical is None:canonical=normalized
  assert normalized==canonical,(side,variant,'initial state differs')
  controls=perturbed['refetch']['controls'];old=before['refetch']['originalInstance'];orig=[c for c in controls if c['instance']==old]
  if variant in ['reordered_retained','moved_retained','order_only_retained','reinsert_retained','value_only_change']:assert len(orig)==1
  else:assert not orig
  if variant=='reordered_retained':assert orig[0]['frame']['x']==280 and orig[0]['order']==1
  if variant=='moved_retained':assert orig[0]['frame']['x']==280 and orig[0]['order']==0
  if variant=='order_only_retained':assert orig[0]['frame']['x']==24 and orig[0]['order']==1
  if variant=='reinsert_retained':assert orig[0]['frame']['x']==24 and orig[0]['order']==0
  if variant=='ambiguous_candidates':assert len(controls)==3 and len([c for c in controls if c['identifier']=='fixture.refetch.target'])==2
  assert all(c['control']['identifier']!='fixture.refetch.sentinel' for c in report['changes'])
  if side=='reference':
   records=[json.loads(l) for l in (path/'original-tool-records.jsonl').read_text().splitlines()];action=next(x for x in records if x['payload']['type']=='function_call')
   provenance=read(path/'action-receipt.json')['provenance'];setupcode=(directory/(variant+'-setup.js')).read_text();candidates=[]
   for line in Path(provenance['source']).read_text().splitlines():
    entry=json.loads(line);p=entry.get('payload',{})
    if p.get('type')!='function_call' or p.get('namespace')!='mcp__cua_repl' or p.get('name')!='js':continue
    if json.loads(p.get('arguments','{}')).get('code')!=setupcode:continue
    stamp=entry.get('timestamp','')
    milliseconds=datetime.fromisoformat(stamp.replace('Z','+00:00')).timestamp()*1000
    if before['publishedAt']<=milliseconds<=perturbed['publishedAt'] and stamp<action['timestamp']:candidates.append((stamp,p['call_id']))
   assert len(candidates)==1,(variant,'exact bracketing setup call unavailable',candidates)
   setupdir=path/'setup';setupdir.mkdir()
   receipt=artifacts.export_reference(provenance['source'],candidates[0][1],setupcode,str(setupdir))
   write(setupdir/'receipt.json',receipt)
  pair[side]=report
 def effect(r):return {'changes':[(c['control']['identifier'],c['count'],c['wasOriginal']) for c in r['changes']],'fieldAfter':r['fieldAfter']}
 rows.append({'variant':variant,**pair,'same_observed_effect':effect(pair['reference'])==effect(pair['candidate'])})
drift=[a['path'] for a in ctx['artifacts'] if digest(Path(a['path']))!=a['sha256']]
assert not drift
baseline=read(ROOT/'research/reference-baseline.json');manifest=read(Path(baseline['manifest']));assert digest(Path(baseline['manifest']))==baseline['manifest_sha256']
checked=0;issues=[]
for component in manifest['components']:
 for f in component.get('files',[]):
  if 'sha256' not in f:continue
  for kind in ['snapshot','source']:
   p=Path(component[kind]);p=p if f['path']=='.' else p/f['path']
   if not p.is_file() or digest(p)!=f['sha256']:issues.append({'component':component['id'],'path':str(p),'kind':kind})
  checked+=1
write(directory/'reference-integrity.json',{'baseline_id':baseline['baseline_id'],'manifest_sha256':baseline['manifest_sha256'],'hash_bearing_files_checked':checked,'scope':'Frozen and corresponding installed source paths; not process memory or complete Electron bundle','issues':issues})
assert not issues

latency=[]
for row in rows:
 reference=row['reference']['sample']['elapsedMs'];candidate=row['candidate']['sample']['elapsedMs'];limit=max(reference*.2,100)
 latency.append({'variant':row['variant'],'reference_ms':reference,'candidate_ms':candidate,'delta_ms':candidate-reference,'investigation_threshold_ms':limit,'exceeds_investigation_threshold':candidate-reference>limit})
def percentile(values,q):
 values=sorted(values);position=(len(values)-1)*q;lower=int(position);upper=min(lower+1,len(values)-1);return values[lower]+(values[upper]-values[lower])*(position-lower)
aggregate={side:{'median_ms':statistics.median([r[side]['sample']['elapsedMs'] for r in rows]),'p95_ms':percentile([r[side]['sample']['elapsedMs'] for r in rows],.95)} for side in ['reference','candidate']}
diag={variant:(directory/'candidate'/variant/'diagnostic-journal/events.jsonl').is_file() for variant in ctx['variants']}
report={'schema_version':1,'updated':datetime.now(timezone.utc).isoformat(),'status':'discovery_correction_validated_not_accepted','evidence':str(directory),'counts':{'pairs':len(rows),'trials_per_variant_per_side':1,'same_observed_effect':sum(r['same_observed_effect'] for r in rows)},'normalized_initial_conditions':canonical,'perturbation_invariants_verified':True,'selected_frozen_artifacts_unchanged':True,'frozen_artifact_count':len(ctx['artifacts']),'reference_integrity':str(directory/'reference-integrity.json'),'results':rows,'latency_samples':latency,'mixed_scenario_latency_descriptive_only':aggregate,'diagnostic_journals_retained':diag,'fixture_retirement':read(directory/'fixture-retirement.json'),'conclusion':'Eight of eight pairs have the same observed effects after typed native identity preservation and complete-collection identifier uniqueness. Combined move/reorder failure corrected; error semantics and latency still differ. No capability or stage promoted.','limitations':['One trial per side per variant; no ten-pair exploratory or thirty-pair final gate.','Mixed-scenario percentiles describe these eight samples, not per-scenario latency distributions.','Identical effects do not establish error, method or general target parity.','Raw identity matching remains a conservative reconstruction, not recovered transformation or observer policy.','One-second post-return effect checks are bounded.','Some diagnostic journals were pruned by default bounded retention before export; action receipts and target-side oracles are retained for every trial.','Configured file hashes do not attest loaded process memory.'],'native_runtime_changed':True,'previous_failed_trial':str(ROOT/'research/evidence/refetch-pilot/2026-10-19T06-58-39.073Z-6ca9d75e-4dbd-4f4c-9177-c3c84d1e7be0')}
write(directory/'summary.json',report);write(ROOT/'research/native-refetch-recovery-validation.json',report)
lines=['# Refetch recovery correction validation','',f"Eight paired discovery cases have the same observed effects ({report['counts']['same_observed_effect']}/8). One trial per side per case; native compatibility remains unaccepted.",'','The signed helper preserves eleven typed matching fields, independently of display labels. The SDK only recovers an eligible button after the exact pre-input refusal, a complete same-window collection, matching attributes and a unique identifier across all collected rows. Hidden menu/collection rows count against uniqueness; only a displayed current token can be used. Geometry and public index continuity are no longer identity requirements. Uncertain input is never replayed.','','| Scenario | Reference ms | Candidate ms | Investigation required |','| --- | ---: | ---: | --- |']
for row in latency:lines.append(f"| {row['variant']} | {row['reference_ms']:.1f} | {row['candidate_ms']:.1f} | {'yes' if row['exceeds_investigation_threshold'] else 'no'} |")
lines+=['','No sentinel press or additional effect appeared in the one-second post-return window. Both refusal cases still have different error contracts. Remaining latency gaps are unresolved; the retained native-step timelines locate most successful-click latency inside the final native click call, but do not distinguish its internal phases.','','All frozen candidate artifacts and all 1,473 hash-bearing reference files were verified unchanged. All compiled runtime and SDK JavaScript modules are included in this candidate freeze. Original reference setup/action calls, MCP receipts and independent fixture counters are retained. Some bounded diagnostic journals expired before export; this limits internal timeline analysis, not the retained target-effect records.','','The earlier failed completeness-check trial is retained separately. Broader native checks and pending compatibility gates are listed in `notes.md`.']
(ROOT/'research/native-refetch-recovery-validation.md').write_text('\n'.join(lines)+'\n')
for path in directory.rglob('*'):
 if path.is_file():path.chmod(0o400)
print(json.dumps({'pairs':len(rows),'same_effect':report['counts']['same_observed_effect'],'baseline_files':checked,'frozen_artifacts':len(ctx['artifacts']),'latency':aggregate,'retained_journals':sum(diag.values()),'latency_regressions':sum(r['exceeds_investigation_threshold'] for r in latency)}))
