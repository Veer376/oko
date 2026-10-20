import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest

SCRIPTS=Path(__file__).resolve().parents[1]/'scripts';sys.path.insert(0,str(SCRIPTS))
from cohort_authority import selected_candidate,validate_analysis,validate_combined
from cohort_evidence_helpers import cohort,write
spec=importlib.util.spec_from_file_location('combine_cohorts',SCRIPTS/'combine-native-cohorts.py');module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)

class CombineCohortTests(unittest.TestCase):
 def setUp(self):
  self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=Path(self.temp.name)
 def test_three_distinct_verified_batches_recompute_gate_and_ignore_saved_summary(self):
  folders=[cohort(self.root/str(n),batch=n) for n in range(3)]
  write(folders[0]/'analysis/summary.json',{'results':[{'status':'failed_success_rate'}]})
  result=module.combine(folders,self.root/'combined')
  self.assertEqual(result['recorded_trials'],60);self.assertEqual(result['results'][0]['paired_trials'],30)
  self.assertEqual(result['results'][0]['status'],'meets_declared_scenario_gate');self.assertFalse(result['global_equivalence'])
  selected=selected_candidate(folders[0]/'candidate-identity.json')
  self.assertEqual(validate_combined(self.root/'combined',selected,'reference')[1],result)
  with self.assertRaises(FileExistsError):module.combine(folders,self.root/'combined')
 def test_single_final_batch_is_insufficient(self):
  result=module.combine([cohort(self.root/'one')],self.root/'combined')
  self.assertEqual(result['results'][0]['status'],'insufficient_evidence')
 def test_duplicate_batch_and_changed_transport_are_refused(self):
  first=cohort(self.root/'one')
  with self.assertRaisesRegex(ValueError,'Duplicate batch'):module.combine([first,cohort(self.root/'two')],self.root/'duplicate')
  with self.assertRaisesRegex(ValueError,'selected frozen candidate'):module.combine([first,cohort(self.root/'daemon',batch=1,transport='daemon')],self.root/'changed')
 def test_tampered_raw_producer_is_refused(self):
  folder=cohort(self.root/'one');write(folder/'candidate/trace.json',[])
  with self.assertRaisesRegex(ValueError,'producer evidence digest mismatch'):module.combine([folder],self.root/'corrupt')
 def test_forged_oracle_and_self_consistent_record_still_fail_raw_recomputation(self):
  folder=cohort(self.root/'one');trial=next((folder/'analysis/paired-trials').glob('trial-*/trial.json'))
  value=json.loads(trial.read_text());value['timings']['operation_ms']=1;trial.chmod(0o600);write(trial,value)
  with self.assertRaisesRegex(ValueError,'scenario/timing'):validate_analysis(folder,folder/'analysis')
 def test_combined_cannot_substitute_duplicate_source_trial(self):
  folder=cohort(self.root/'one');module.combine([folder],self.root/'combined')
  paths=list((self.root/'combined/paired-trials').glob('trial-*/trial.json'));value=json.loads(paths[0].read_text());value['timings']['operation_ms']=1;paths[0].chmod(0o600);write(paths[0],value)
  with self.assertRaisesRegex(ValueError,'differs from verified'):validate_combined(self.root/'combined',selected_candidate(folder/'candidate-identity.json'))
 def test_legacy_identity_remains_historical(self):
  folder=cohort(self.root/'one');write(folder/'candidate-identity.json',{'schemaVersion':1})
  with self.assertRaisesRegex(ValueError,'Historical'):module.combine([folder],self.root/'historical')
 def test_missing_observations_record_invalid_corpus_without_acceptance_or_reporting_crash(self):
  folder=cohort(self.root/'missing',trace_transform=lambda trace:[])
  _,result=validate_analysis(folder,folder/'analysis')
  self.assertEqual(result['recorded_trials'],20)
  self.assertEqual(result['results'][0]['paired_trials'],0)
  self.assertEqual(result['results'][0]['status'],'insufficient_evidence')
  self.assertEqual(len(result['results'][0]['excluded']),10)
