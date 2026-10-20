import importlib.util
import unittest
import json
import tempfile
from pathlib import Path
import sys

SCRIPTS=Path(__file__).resolve().parents[1]/'scripts';sys.path.insert(0,str(SCRIPTS))
from cohort_authority import selected_candidate
from cohort_evidence_helpers import cohort,write
s=importlib.util.spec_from_file_location('status',SCRIPTS/'native-milestone-status.py');m=importlib.util.module_from_spec(s);s.loader.exec_module(m)

class MilestoneStatusTests(unittest.TestCase):
 def test_diagnostic_session_does_not_displace_frozen_acceptance(self):
  with tempfile.TemporaryDirectory() as tmp:
   root=Path(tmp);(root/'build').mkdir();campaign=root/'acceptance';diagnostic=root/'diagnostic'
   write(root/'build/native-campaign-current.json',{'exploratory':str(campaign/'exploratory.json'),'final':str(campaign/'final.json')})
   write(root/'build/native-milestone-current.json',{'directory':str(diagnostic)})
   self.assertEqual(m.acceptance_session(root),campaign);self.assertEqual(m.acceptance_session(root,diagnostic),diagnostic)
   write(root/'build/native-campaign-current.json',{'exploratory':str(campaign/'exploratory.json'),'final':str(diagnostic/'final.json')})
   with self.assertRaisesRegex(ValueError,'different sessions'):m.acceptance_session(root)
 def test_no_trials_or_unavailable_hardware_never_accept(self):
  c={'experiments':[{'stage':'native','id':'native.geometry','variants':['retina','secondary_display']}]}
  r=m.ledger(c,[]);self.assertFalse(r['stageAccepted']);self.assertEqual(r['counts']['unresolved'],2);self.assertEqual(r['rows'][1]['blocker']['kind'],'environment')
 def test_saved_pass_strings_cannot_supply_authority(self):
  c={'baseline_id':'ref','experiments':[{'stage':'native','id':'native.value','variants':['normal']}]}
  results=[dict(experiment_id='native.value',variant='normal',phase=phase,status='meets_declared_scenario_gate',candidate_id='a',reference_id='ref') for phase in ['exploratory','final']]
  context=[dict(evidence='summary.json',results=results)]
  self.assertFalse(m.ledger(c,context)['stageAccepted'])
  self.assertFalse(m.ledger(c,context,{'candidateId':'a'})['stageAccepted'])
 def test_explicit_selected_candidate_and_reference_filter_verified_results(self):
  c={'baseline_id':'ref','experiments':[{'stage':'native','id':'native.value','variants':['normal']}]}
  def result(phase,build):return dict(experiment_id='native.value',variant='normal',phase=phase,status='meets_declared_scenario_gate',candidate_id=build,reference_id='ref')
  a=[dict(authority='verified_retained_corpus',evidence='immutable',results=[result('exploratory','a'),result('final','a')])]
  self.assertFalse(m.ledger(c,a,{'candidateId':'b'})['stageAccepted']);self.assertTrue(m.ledger(c,a,{'candidateId':'a'})['stageAccepted'])
  a[0]['results'][1]['reference_id']='old';self.assertFalse(m.ledger(c,a,{'candidateId':'a'})['stageAccepted'])
 def test_actual_collector_recomputes_and_excludes_legacy_without_modification(self):
  with tempfile.TemporaryDirectory() as tmp:
   root=Path(tmp);folder=cohort(root/'valid',phase='exploratory')
   write(folder/'analysis/summary.json',{'results':[{'status':'failed_critical_invariant'}]})
   legacy=root/'legacy';legacy.mkdir();write(legacy/'current-analysis.json',{'analysis':str(legacy/'old-analysis')});write(legacy/'context.json',{'candidateId':'old'});write(legacy/'candidate-identity.json',{'schemaVersion':1})
   before=(legacy/'candidate-identity.json').read_bytes()
   contexts,excluded=m.collect_evidence(root,selected_candidate(folder/'candidate-identity.json'),'reference')
   self.assertEqual(len(contexts),1);self.assertEqual(contexts[0]['results'][0]['status'],'meets_declared_scenario_gate')
   self.assertEqual(len(excluded),1);self.assertIn('Historical',excluded[0]['reason']);self.assertEqual((legacy/'candidate-identity.json').read_bytes(),before)
   # Losing an independently captured effect cannot be disguised by a saved pass.
   write(folder/'candidate/trace.json',[])
   contexts,excluded=m.collect_evidence(root,selected_candidate(folder/'candidate-identity.json'),'reference')
   self.assertFalse(contexts);self.assertEqual(len(excluded),2)
 def test_public_catalog_preserves_all_native_variants(self):
  catalog=json.loads((SCRIPTS.parent/'resources/reference-experiments.json').read_text())
  self.assertEqual(catalog['schema_version'],2);self.assertTrue(catalog['catalog_version'])
  self.assertEqual(sum(len(e['variants']) for e in catalog['experiments'] if e['stage']=='native'),85)
