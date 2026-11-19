"""File-format and timing-accounting checks; no models or hardware required."""
import importlib.util
import json
from pathlib import Path
import struct
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    'benchmark_tts', Path(__file__).resolve().parents[3] / 'evaluations/evidence/tts-mlx-2026-10-20/harness/benchmark-tts-mlx.py')
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class Samples:
    """Minimal float-array interface keeps tests independent of numpy."""
    def __init__(self, values):
        self.values = values
        self.size = len(values)

    def astype(self, dtype, copy):
        assert dtype == '<f4'
        return self

    def tobytes(self):
        return struct.pack('<' + 'f' * self.size, *self.values)


class FloatWaveTests(unittest.TestCase):
    def test_preserves_samples_without_clipping_or_inserting_gaps(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'sample.wav'
            output = benchmark.FloatWave(path, 24000)
            output.append(Samples([0.0, 1.25, -1.5]))
            output.append(Samples([0.125]))
            output.close()
            data = path.read_bytes()
            self.assertEqual(data[:4], b'RIFF')
            self.assertEqual(struct.unpack_from('<I', data, 4)[0], len(data) - 8)
            self.assertEqual(struct.unpack_from('<HH', data, 20), (3, 1))
            self.assertEqual(struct.unpack_from('<I', data, 24)[0], 24000)
            self.assertEqual(struct.unpack_from('<I', data, 44)[0], 4)
            self.assertEqual(struct.unpack_from('<I', data, 52)[0], 16)
            self.assertEqual(struct.unpack_from('<ffff', data, 56), (0.0, 1.25, -1.5, 0.125))

    def test_empty_failed_sample_remains_parseable(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'failed.wav'
            output = benchmark.FloatWave(path, 24000)
            output.close()
            self.assertEqual(path.stat().st_size, 56)
            self.assertEqual(struct.unpack_from('<I', path.read_bytes(), 52)[0], 0)


class TimingTests(unittest.TestCase):
    def test_arrival_gap_is_not_always_playback_starvation(self):
        result = benchmark.chunk_timeline([
            dict(receivedSeconds=.5, audioSeconds=3),
            dict(receivedSeconds=2, audioSeconds=1),
            dict(receivedSeconds=5, audioSeconds=2)])
        self.assertEqual(result['interArrivalSeconds'], [1.5, 3])
        self.assertEqual(result['immediatePlaybackPredictedGapsSeconds'], [.5])

    def test_nearest_rank_p95_and_small_sample_count_are_explicit(self):
        self.assertEqual(benchmark.distribution([5, 1, 2, 4, 3]),
                         dict(count=5, median=3, p95NearestRank=5, minimum=1, maximum=5))
        self.assertIsNone(benchmark.distribution([]))

    def test_summary_excludes_priming_and_failed_measurements(self):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            measured = dict(paragraph='plain', priming=False, firstAudioSeconds=.2,
                            generationSeconds=2, audioSeconds=20, rtf=.1)
            prime = dict(measured, priming=True, firstAudioSeconds=9)
            base = dict(candidate='model', mode='warm', status='passed',
                        runs=[prime, measured])
            (output / 'model-warm.json').write_text(json.dumps(base))
            failed = dict(base, status='failed', runs=[dict(measured, firstAudioSeconds=99)])
            (output / 'model-failed.json').write_text(json.dumps(failed))
            result = benchmark.summarize(output)['model']
            self.assertEqual(result['warm']['plain']['firstAudioSeconds']['count'], 1)
            self.assertEqual(result['warm']['plain']['firstAudioSeconds']['median'], .2)
            self.assertEqual(len(result['processes']), 2)


if __name__ == '__main__':
    unittest.main()
