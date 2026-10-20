"""Protocol text checks: import the worker without loading MLX or audio hardware."""
import importlib.util
import pathlib
import unittest

path = pathlib.Path(__file__).resolve().parents[1] / 'Resources/Voice/Chatterbox/chatterbox_worker.py'
spec = importlib.util.spec_from_file_location('chatterbox_worker', path)
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)


def normalize(text):
    text = ' '.join(text.replace('…', ', ').replace(':', ',').split())
    if text[0].islower():
        text = text[0].upper() + text[1:]
    return text if text[-1] in '.!?,-' else text + '.'


class ChatterboxWorkerTests(unittest.TestCase):
    def test_continuations_do_not_acquire_full_stops(self):
        for boundary in ('clause', 'continuation'):
            self.assertEqual(worker.prepare_text('keep this connected', boundary, normalize), 'Keep this connected,')
            self.assertEqual(worker.prepare_text('a useful clause;', boundary, normalize), 'A useful clause,')
            self.assertEqual(worker.prepare_text('already punctuated,', boundary, normalize), 'Already punctuated,')

    def test_final_sentence_keeps_terminal_punctuation(self):
        self.assertEqual(worker.prepare_text('the end', 'final', normalize), 'The end.')
        self.assertEqual(worker.prepare_text('a question?', 'sentence', normalize), 'A question?')

    def test_empty_and_invalid_inputs_never_reach_normalizer(self):
        def forbidden(_):
            self.fail('Empty/invalid input reached model normalization')
        for text, boundary in [('', 'final'), (' \n', 'continuation'), (None, 'final'), ('valid', 'unknown')]:
            with self.assertRaises(ValueError):
                worker.prepare_text(text, boundary, forbidden)

    def test_limit_counts_normalized_punctuation_and_unicode(self):
        self.assertEqual(len(worker.prepare_text('a' * 119, 'continuation', normalize)), 120)
        with self.assertRaises(ValueError):
            worker.prepare_text('a' * 120, 'continuation', normalize)
        with self.assertRaises(ValueError):
            worker.prepare_text(('नमस्ते' * 30), 'final', normalize)
        # Normalization expansion is bounded even for direct malformed callers.
        with self.assertRaises(ValueError):
            worker.prepare_text(('a…' * 60), 'final', normalize)
