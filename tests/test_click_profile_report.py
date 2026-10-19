import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

spec=importlib.util.spec_from_file_location('click_profile',Path(__file__).resolve().parents[1]/'scripts/summarize-click-profile.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)

class ProfileEvidenceTests(unittest.TestCase):
 def fixture(self):
  temporary=tempfile.TemporaryDirectory();self.addCleanup(temporary.cleanup);root=Path(temporary.name)
  row={'variant':'normal','iteration':0,'elapsedMs':10,'targetEffect':'original_once','lateEffects':False}
  trial=root/'normal-0';trial.mkdir()
  phases={'version':1,'scope':'indexed_ax_success','total_ms':9,'phases_ms':{name:1 for name in m.PHASES}}
  (trial/'phases.json').write_text(json.dumps(phases))
  report={'status':'profile_complete_not_acceptance','results':[row],'artifacts':[],'drift':[]};(root/'summary.json').write_text(json.dumps(report))
  return root,row,phases,report
 def test_complete_profile_reports_actual_count(self):
  root,*_=self.fixture();r=m.analyze(root);self.assertEqual(r['workloads']['normal']['correct_observed_effects'],1);self.assertEqual(r['pre_input_exclusions'],[])
 def test_missing_nonfinite_or_out_of_scope_phases_refuse_analysis(self):
  for case in ['missing','nonfinite','scope','total']:
   root,row,phases,report=self.fixture()
   if case=='missing':phases['phases_ms'].pop(next(iter(m.PHASES)))
   if case=='nonfinite':phases['total_ms']=float('inf')
   if case=='scope':phases['scope']='pixel'
   if case=='total':phases['total_ms']=8
   (root/'normal-0/phases.json').write_text(json.dumps(phases))
   with self.assertRaises(AssertionError):m.analyze(root)
 def test_duplicate_samples_or_wrong_target_effect_refuse_analysis(self):
  for case in ['duplicate','recipient','late']:
   root,row,phases,report=self.fixture()
   if case=='duplicate':report['results'].append(row.copy())
   if case=='recipient':row['targetEffect']='sentinel'
   if case=='late':row['lateEffects']=True
   (root/'summary.json').write_text(json.dumps(report))
   with self.assertRaises(AssertionError):m.analyze(root)
 def test_incomplete_baseline_needs_explicit_opt_in_and_preserves_exclusion(self):
  root,row,phases,report=self.fixture();report['status']='incomplete_profile';(root/'summary.json').write_text(json.dumps(report))
  failed=root/'normal-1';failed.mkdir();(failed/'setup-receipt.json').write_text(json.dumps({'isError':True}))
  with self.assertRaises(AssertionError):m.analyze(root)
  r=m.analyze(root,True);self.assertEqual(r['source_status'],'incomplete_profile');self.assertEqual(r['pre_input_exclusions'][0]['trial'],'normal-1');self.assertEqual(r['workloads']['normal']['operation']['n'],1)
 def test_attempted_mutation_cannot_be_excluded_as_a_setup_failure(self):
  root,row,phases,report=self.fixture();report['status']='incomplete_profile';(root/'summary.json').write_text(json.dumps(report))
  failed=root/'normal-1';failed.mkdir();(failed/'setup-receipt.json').write_text(json.dumps({'isError':True}));(failed/'action-receipt.json').write_text('{}')
  with self.assertRaises(AssertionError):m.analyze(root,True)
 def test_changed_frozen_artifact_refuses_analysis(self):
  root,row,phases,report=self.fixture();artifact=root/'artifact';artifact.write_text('changed');report['artifacts']=[{'snapshot':str(artifact),'sha256':'0'*64}];(root/'summary.json').write_text(json.dumps(report))
  with self.assertRaises(AssertionError):m.analyze(root)

if __name__=='__main__':unittest.main()
