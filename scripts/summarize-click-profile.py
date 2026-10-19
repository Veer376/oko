#!/usr/bin/env python3
"""Validate immutable click profiles and compare the same candidate fixture workload."""
import argparse, hashlib, json, math, statistics
from pathlib import Path
PHASES=set('admission_and_binding route_and_geometry overlay_animation selection_preparation window_snapshot ax_action_and_focus_guard window_observation renderer_settle result_assembly'.split())
def read(p):return json.loads(p.read_text())
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def percentile(values,q):
 values=sorted(values);position=(len(values)-1)*q;lo=int(position);hi=min(lo+1,len(values)-1);return values[lo]+(values[hi]-values[lo])*(position-lo)
def describe(values):return {'n':len(values),'median_ms':statistics.median(values),'p95_ms':percentile(values,.95),'min_ms':min(values),'max_ms':max(values)}
def analyze(directory,allow_incomplete=False):
 report=read(directory/'summary.json');assert not report['drift']
 assert report['status']=='profile_complete_not_acceptance' or (allow_incomplete and report['status']=='incomplete_profile')
 completed={r['variant']+'-'+str(r['iteration']) for r in report['results']}
 excluded=[]
 for trial in directory.iterdir():
  if not trial.is_dir() or trial.name=='artifacts' or trial.name in completed:continue
  assert allow_incomplete and (trial/'setup-receipt.json').is_file() and read(trial/'setup-receipt.json').get('isError') is True
  assert not (trial/'action-receipt.json').exists() and not (trial/'action.js').exists(), 'Only a pre-input setup exclusion is admitted'
  excluded.append({'trial':trial.name,'classification':'pre_input_setup_refusal','receipt':str(trial/'setup-receipt.json')})
 for artifact in report['artifacts']:assert digest(Path(artifact['snapshot']))==artifact['sha256']
 groups={}
 seen=set()
 for row in report['results']:
  key=(row['variant'],row['iteration']);assert key not in seen;seen.add(key)
  profile=read(directory/(row['variant']+'-'+str(row['iteration']))/'phases.json')
  assert profile['version']==1 and profile['scope']=='indexed_ax_success' and set(profile['phases_ms'])==PHASES
  assert all(type(v) in (int,float) and math.isfinite(v) and v>=0 for v in [profile['total_ms'],row['elapsedMs'],*profile['phases_ms'].values()])
  assert sum(profile['phases_ms'].values())<=profile['total_ms']+.001
  assert profile['total_ms']<=row['elapsedMs']+1
  assert row['targetEffect']=='original_once' and row['lateEffects'] is False
  groups.setdefault(row['variant'],[]).append((row,profile))
 return {'directory':str(directory),'source_status':report['status'],'pre_input_exclusions':excluded,'workloads':{name:{'operation':describe([r['elapsedMs'] for r,p in rows]),'native_success':describe([p['total_ms'] for r,p in rows]),'phases':{phase:describe([p['phases_ms'][phase] for r,p in rows]) for phase in sorted(PHASES)},'correct_observed_effects':len(rows)} for name,rows in groups.items()},'artifacts':report['artifacts']}
def main():
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--baseline',required=True,type=Path);parser.add_argument('--allow-incomplete-baseline',action='store_true');parser.add_argument('--candidate',required=True,type=Path);parser.add_argument('--output',required=True,type=Path);args=parser.parse_args()
 if args.output.exists():raise SystemExit('Output exists; retain prior report')
 baseline=analyze(args.baseline,args.allow_incomplete_baseline);candidate=analyze(args.candidate);assert set(baseline['workloads'])==set(candidate['workloads'])
 native_artifact=lambda path:'/Companion Computer Use.app/' in path
 original={r['path']:r['sha256'] for r in baseline['artifacts'] if not native_artifact(r['path'])};current={r['path']:r['sha256'] for r in candidate['artifacts'] if not native_artifact(r['path'])};assert original==current,'Non-native workload/runtime artifacts changed'
 comparisons={}
 for name in baseline['workloads']:
  b=baseline['workloads'][name];c=candidate['workloads'][name];assert b['operation']['n']==c['operation']['n']
  comparisons[name]={'baseline':b,'candidate':c,'median_saved_ms':b['operation']['median_ms']-c['operation']['median_ms'],'p95_saved_ms':b['operation']['p95_ms']-c['operation']['p95_ms']}
 result={'status':'scoped_performance_correction_not_reference_acceptance','baseline_evidence':baseline['directory'],'baseline_source_status':baseline['source_status'],'baseline_pre_input_exclusions':baseline['pre_input_exclusions'],'candidate_evidence':candidate['directory'],'non_native_frozen_artifacts_identical':True,'comparisons':comparisons,'limits':['Sequential before/after cohorts, not randomized interleaving; host load and warmup remain confounds.','One foreground AppKit fixture, normal and combined reorder/move clicks only.','Opt-in phase telemetry measures successful indexed AX clicks; request authorization before tool entry is outside its total.','No reference trial or compatibility gate is claimed by this report.','The 300ms synchronous report window and one-second observation deadline remain unchanged.']}
 args.output.write_text(json.dumps(result,indent=2)+'\n');print(json.dumps({name:{'baseline_median_ms':r['baseline']['operation']['median_ms'],'candidate_median_ms':r['candidate']['operation']['median_ms'],'median_saved_ms':r['median_saved_ms']} for name,r in comparisons.items()}))
if __name__=='__main__':main()
