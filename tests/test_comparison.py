"""Research gate regressions: missing or incomparable evidence must not pass."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('comparison', Path(__file__).resolve().parents[1]/'scripts/comparison.py')
comparison = importlib.util.module_from_spec(spec)
spec.loader.exec_module(comparison)


class ComparisonTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.corpus = self.root/'corpus'
        self.scenario = {'experiment_id': 'test.fixture', 'variant': 'normal',
                         'operation_code': 'await fixture.click();',
                         'initial_state': {'count': {'source': 'before', 'pointer': '/count'}},
                         'assertions': [
                             {'id': 'ready', 'phase': 'precondition', 'source': 'before', 'pointer': '/count', 'relation': 'equals', 'expected': 0},
                             {'id': 'healthy', 'phase': 'capture_health', 'source': 'after', 'pointer': '/dropped', 'relation': 'equals', 'expected': 0},
                             {'id': 'one-effect', 'phase': 'effect', 'source': 'after', 'pointer': '/count', 'relation': 'equals', 'expected': 1},
                             {'id': 'correct-target', 'phase': 'effect', 'source': 'after', 'pointer': '/sibling', 'relation': 'equals', 'expected': 0, 'critical': True}]}

    def add(self, side='reference', index=0, authority='live-tool-receipt', scenario=None, before=None, after=None, timings=None):
        scenario = scenario or self.scenario
        (self.root/'scenario.json').write_text(json.dumps(scenario))
        (self.root/'before.json').write_text(json.dumps(before or {'count': 0}))
        (self.root/'after.json').write_text(json.dumps(after or {'count': 1, 'sibling': 0, 'dropped': 0}))
        (self.root/'receipt.json').write_text(json.dumps({'raw': 'test fixture; no real application input'}))
        value = {'reference_id': 'ref', 'candidate_id': 'cand', 'side': side, 'phase': 'exploratory', 'trial_index': index,
                 'capture_authority': authority, 'timings': timings or {'clock': 'monotonic', 'operation_ms': 10, 'scope': 'fixture.click'},
                 'observations': {'before': str(self.root/'before.json'), 'after': str(self.root/'after.json')},
                 'tool_receipt': str(self.root/'receipt.json')}
        (self.root/'input.json').write_text(json.dumps(value))
        return Path(comparison.record(self.root/'scenario.json', self.root/'input.json', self.corpus))

    def test_empty_is_not_global_equivalence(self):
        report = comparison.summarize(self.corpus)
        self.assertEqual(report['recorded_trials'], 0)
        self.assertFalse(report['global_equivalence'])

    def test_one_side_cannot_pass(self):
        self.add()
        self.assertEqual(comparison.summarize(self.corpus)['results'][0]['status'], 'insufficient_evidence')

    def test_missing_timing_scope_is_refused(self):
        self.add()
        value = json.loads((self.root/'input.json').read_text())
        del value['timings']['scope']
        (self.root/'input.json').write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, 'timing scope'):
            comparison.record(self.root/'scenario.json', self.root/'input.json', self.corpus)

    def test_changed_operation_cannot_pair(self):
        self.add()
        self.add('candidate', scenario={**self.scenario, 'operation_code': 'await fixture.clickTwice();'})
        result = comparison.summarize(self.corpus)['results'][0]
        self.assertEqual(result['paired_trials'], 0)
        self.assertEqual(result['excluded'][0]['reason'], 'incomparable_conditions')

    def test_non_live_evidence_cannot_pass(self):
        self.add(authority='synthetic-test'); self.add('candidate', authority='synthetic-test')
        self.assertEqual(comparison.summarize(self.corpus)['results'][0]['excluded'][0]['reason'], 'non_live_evidence')

    def test_missing_oracle_does_not_become_pass(self):
        self.add(after={'count': 1, 'sibling': 0})
        self.add('candidate')
        self.assertEqual(comparison.summarize(self.corpus)['results'][0]['paired_trials'], 0)

    def test_critical_failure_is_not_diluted(self):
        self.add(); self.add('candidate', after={'count': 1, 'sibling': 1, 'dropped': 0})
        self.assertEqual(comparison.summarize(self.corpus)['results'][0]['status'], 'failed_critical_invariant')

    def test_duplicate_side_is_not_silent_retry(self):
        self.add(); self.add()
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            comparison.summarize(self.corpus)

    def test_retained_corruption_is_detected(self):
        trial = self.add(); artifact = trial.parent/'1.json'; artifact.chmod(0o600); artifact.write_text('{}')
        with self.assertRaisesRegex(ValueError, 'digest'):
            comparison.summarize(self.corpus)

    def test_only_full_declared_count_meets_scenario_gate(self):
        for i in range(10):
            self.add(index=i); self.add('candidate', index=i)
        result = comparison.summarize(self.corpus)['results'][0]
        self.assertEqual(result['paired_trials'], 10)
        self.assertEqual(result['status'], 'meets_declared_scenario_gate')
        self.assertFalse(comparison.summarize(self.corpus)['global_equivalence'])

    def test_median_regression_is_detected_when_p95_is_unchanged(self):
        for i in range(10):
            for side in ['reference', 'candidate']:
                duration = 1000 if i == 9 else 10 if side == 'reference' else 200
                self.add(side, index=i, timings={'clock': 'monotonic', 'operation_ms': duration, 'scope': 'fixture.click'})
        result = comparison.summarize(self.corpus)['results'][0]
        self.assertEqual(result['status'], 'investigate_latency')
        self.assertTrue(result['latency_checks']['median_ms']['regression'])
        self.assertFalse(result['latency_checks']['p95_ms']['regression'])

    def test_latency_threshold_boundary_and_incomparable_scope(self):
        for i in range(10):
            self.add(index=i, timings={'clock': 'monotonic', 'operation_ms': 10, 'scope': 'fixture.click'})
            self.add('candidate', index=i, timings={'clock': 'monotonic', 'operation_ms': 110, 'scope': 'fixture.click'})
        self.assertEqual(comparison.summarize(self.corpus)['results'][0]['status'], 'meets_declared_scenario_gate')
        other = self.root/'other'
        self.corpus = other
        self.add(timings={'clock': 'monotonic', 'operation_ms': 10, 'scope': 'fixture.click'})
        self.add('candidate', timings={'clock': 'monotonic', 'operation_ms': 10000, 'scope': 'whole-turn'})
        result = comparison.summarize(other)['results'][0]
        self.assertFalse(result['latency_comparable'])
        self.assertIsNone(result['latency_checks']['median_ms']['regression'])

    def test_success_uncertainty_and_paired_discordance(self):
        for i in range(10):
            self.add(index=i)
            self.add('candidate', index=i, after={'count': 0 if i == 9 else 1, 'sibling': 0, 'dropped': 0})
        result = comparison.summarize(self.corpus)['results'][0]
        self.assertEqual(result['status'], 'failed_success_rate')
        self.assertEqual(result['paired_success_counts'], {'both_success': 9, 'reference_only_success': 1, 'candidate_only_success': 0, 'both_fail': 0})
        reference = result['success_estimates']['reference']
        self.assertEqual(reference['rate'], 1.)
        self.assertAlmostEqual(reference['wilson95']['lower'], .7224672001371107)
        self.assertAlmostEqual(reference['wilson95']['upper'], 1.)
        self.assertEqual(result['success_estimates']['candidate']['rate'], .9)
        self.assertAlmostEqual(result['success_estimates']['candidate']['wilson95']['lower'], .5958499732047615)

    def test_missing_pair_has_no_inferred_success_or_latency(self):
        self.add()
        result = comparison.summarize(self.corpus)['results'][0]
        self.assertEqual(result['success_estimates']['reference']['trials'], 0)
        self.assertIsNone(result['success_estimates']['reference']['rate'])
        self.assertIsNone(result['success_estimates']['reference']['wilson95'])
        self.assertIsNone(result['latency_checks']['p95_ms']['regression'])

    def test_zero_success_counts_do_not_hide_failure_or_reference_improvement(self):
        for ref_pass, cand_pass, expected in [(True, False, 'failed_success_rate'),
                                               (False, True, 'insufficient_timing_evidence'),
                                               (False, False, 'insufficient_evidence')]:
            with self.subTest(reference_pass=ref_pass, candidate_pass=cand_pass):
                self.corpus = self.root / ('counts-' + str(ref_pass) + '-' + str(cand_pass))
                for i in range(10):
                    for side, passed in [('reference', ref_pass), ('candidate', cand_pass)]:
                        self.add(side, index=i, after={'count': int(passed), 'sibling': 0, 'dropped': 0})
                result = comparison.summarize(self.corpus)['results'][0]
                self.assertEqual(result['status'], expected)
                self.assertEqual(result['reference_successes'], 10*ref_pass)
                self.assertEqual(result['candidate_successes'], 10*cand_pass)

    def test_failed_reference_duration_is_not_successful_task_latency(self):
        for i in range(10):
            self.add(index=i, after={'count': 0, 'sibling': 0, 'dropped': 0},
                     timings={'clock': 'monotonic', 'operation_ms': 1, 'scope': 'fixture.click'})
            self.add('candidate', index=i, timings={'clock': 'monotonic', 'operation_ms': 1000, 'scope': 'fixture.click'})
        result = comparison.summarize(self.corpus)['results'][0]
        self.assertEqual(result['status'], 'insufficient_timing_evidence')
        self.assertEqual(result['latency_pair_count'], 0)
        self.assertIsNone(result['reference_latency']['median_ms'])
        self.assertIsNone(result['latency_checks']['median_ms']['regression'])
        self.assertEqual(result['execution_latency_all_outcomes']['reference']['median_ms'], 1)
        self.assertEqual(result['execution_latency_all_outcomes']['candidate']['median_ms'], 1000)
        self.assertEqual(result['paired_success_counts']['candidate_only_success'], 10)

    def test_failed_pair_does_not_distort_matched_success_latency(self):
        for i in range(10):
            for side in ['reference', 'candidate']:
                self.add(side, index=i, after={'count': int(i != 9), 'sibling': 0, 'dropped': 0},
                         timings={'clock': 'monotonic', 'operation_ms': 10000 if i == 9 and side == 'candidate' else 10, 'scope': 'fixture.click'})
        result = comparison.summarize(self.corpus)['results'][0]
        self.assertEqual(result['latency_pair_count'], 9)
        self.assertEqual(result['candidate_latency']['p95_ms'], 10)
        self.assertEqual(result['execution_latency_all_outcomes']['candidate']['p95_ms'], 10000)
        self.assertFalse(result['latency_checks']['p95_ms']['regression'])


if __name__ == '__main__':
    unittest.main()
