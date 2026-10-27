"""Exercise shared framing/backpressure without importing any speech model."""
import base64
import importlib.util
import pathlib
import sys
import types
import unittest
from unittest.mock import patch
try:
    import numpy as np
except ImportError:
    np = None

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'Resources/Voice'))
import local_speech_protocol as worker

path = pathlib.Path(__file__).resolve().parents[1] / 'Resources/Voice/Kokoro/kokoro_worker.py'
spec = importlib.util.spec_from_file_location('kokoro_worker_tests', path)
kokoro = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kokoro)


class OfflineFrontendTests(unittest.TestCase):
    def test_kokoro_sentence_budget_rejects_before_any_inference_or_truncation(self):
        class Pipeline:
            def __init__(self, spans):
                self.spans = spans
            def g2p(self, text):
                return '', ['all tokens']
            def en_tokenize(self, tokens):
                self.asserted_tokens = tokens
                return iter(self.spans)
        for length in (216, 510):
            pipeline = Pipeline([('whole sentence', 'p' * length, ['all tokens'])])
            self.assertEqual(kokoro.sentence_phonemes(pipeline, 'intact sentence'), 'p' * length)
            self.assertEqual(pipeline.asserted_tokens, ['all tokens'])
        for spans in [[('whole', 'p' * 511, [])], [('half', 'p' * 300, []), ('tail', 'p' * 300, [])], []]:
            with self.assertRaises(worker.SentenceTooLongError):
                kokoro.sentence_phonemes(Pipeline(spans), 'intact sentence')

    def test_kokoro_accepts_long_text_without_inventing_punctuation_but_legacy_keeps_120(self):
        text = "Keep developer and research indexes together " * 5
        self.assertEqual(worker.prepare_text(text, 'sentence', lambda x: x, maximum=6000, sentence_only=True), text.strip())
        self.assertEqual(worker.prepare_text('No added comma', 'final', lambda x: x, maximum=6000, sentence_only=True), 'No added comma')
        for boundary in ('clause', 'continuation'):
            with self.assertRaises(ValueError):
                worker.prepare_text(text, boundary, lambda x: x, maximum=6000, sentence_only=True)
        with self.assertRaises(worker.SentenceTooLongError):
            worker.prepare_text('x' * 6001, 'sentence', lambda x: x, maximum=6000, sentence_only=True)
        with self.assertRaises(ValueError):
            worker.prepare_text(text, 'sentence', lambda x: x)

    def test_capacity_failure_emits_only_classification_and_never_generic_failure(self):
        with patch.object(worker, 'run', side_effect=worker.SentenceTooLongError('private text must not be emitted')), patch.object(worker, 'emit') as emit:
            with self.assertRaises(SystemExit):
                worker.main(None)
            emit.assert_called_once_with('input_too_long')

    def test_missing_spacy_model_fails_before_misaki_can_download(self):
        spacy = types.ModuleType('spacy')
        spacy.util = types.ModuleType('spacy.util')
        spacy.util.is_package = lambda name: False
        with patch.dict(sys.modules, {'spacy': spacy, 'spacy.util': spacy.util}), patch(
                'importlib.metadata.version', side_effect=lambda name: {'misaki': '0.9.4', 'en-core-web-sm': '3.8.0'}[name]):
            with self.assertRaisesRegex(ValueError, 'frontend not installed'):
                kokoro.validate_frontend()


class Backend:
    normalize = staticmethod(lambda text: text)
    def __init__(self, chunks):
        self.chunks = chunks
        self.texts = []
        self.finished = False

    def generate(self, text):
        self.texts.append(text)
        yield from self.chunks

    def completed(self):
        self.finished = True


@unittest.skipIf(np is None, 'Optional NumPy required for PCM protocol checks')
class LocalSpeechWorkerTests(unittest.TestCase):
    def test_completed_phrase_is_packetized_and_each_packet_requires_ack(self):
        backend = Backend([np.ones(5001, dtype=np.float32) * .25])
        events = []
        commands = [dict(type='synthesize', id='one', text='A complete phrase.', boundary='sentence')]
        def receive():
            if commands:
                return commands.pop(0)
            packets = [e for e in events if e['type'] == 'audio']
            if len(packets) > receive.acks:
                receive.acks += 1
                return dict(type='ack', id='one')
            raise EOFError()
        receive.acks = 0
        with patch.object(worker, 'receive', receive), patch.object(worker, 'emit', lambda kind, **kw: events.append(dict(type=kind, **kw))):
            with self.assertRaises(EOFError):
                worker.serve(backend)
        self.assertEqual([e['type'] for e in events], ['ready', 'audio', 'audio', 'audio', 'done'])
        self.assertEqual([len(base64.b64decode(e['pcm'])) for e in events if e['type'] == 'audio'], [4800, 4800, 402])
        self.assertEqual(receive.acks, 3)
        self.assertTrue(backend.finished)

    def test_wrong_ack_prevents_next_chunk_and_done(self):
        backend = Backend([np.ones(2400), np.ones(2400)])
        events = []
        commands = iter([dict(type='synthesize', id='one', text='Hello.', boundary='sentence'),
                         dict(type='ack', id='old')])
        with patch.object(worker, 'receive', lambda: next(commands)), patch.object(worker, 'emit', lambda kind, **kw: events.append(dict(type=kind, **kw))):
            with self.assertRaisesRegex(ValueError, 'acknowledgement'):
                worker.serve(backend)
        self.assertEqual([e['type'] for e in events], ['ready', 'audio'])
        self.assertFalse(backend.finished)

    def test_nonfinite_and_empty_generation_never_succeed(self):
        for chunks in [[np.array([float('nan')])], [np.array([])], []]:
            backend = Backend(chunks)
            events = []
            with patch.object(worker, 'receive', lambda: dict(type='synthesize', id='one', text='Hello.', boundary='final')), patch.object(worker, 'emit', lambda kind, **kw: events.append(dict(type=kind, **kw))):
                with self.assertRaises(ValueError):
                    worker.serve(backend)
            self.assertEqual([e['type'] for e in events], ['ready'])
            self.assertFalse(backend.finished)

    def test_oversized_or_empty_input_never_reaches_backend(self):
        for text in ['', ' ', 'a' * 121, 'नमस्ते' * 30]:
            backend = Backend([np.ones(10)])
            with patch.object(worker, 'receive', lambda: dict(type='synthesize', id='one', text=text, boundary='final')), patch.object(worker, 'emit'):
                with self.assertRaises(ValueError):
                    worker.serve(backend)
            self.assertEqual(backend.texts, [])
