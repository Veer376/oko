"""Deterministic artifact/CLI contract tests; no running app or service."""
import base64
import importlib.util
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import uuid

SCRIPT = Path(__file__).resolve().parents[2] / '.agents/skills/.diagnose/scripts/diagnostics.py'
spec = importlib.util.spec_from_file_location('diagnostics', SCRIPT)
diagnostics = importlib.util.module_from_spec(spec)
spec.loader.exec_module(diagnostics)


class DiagnosticsCLI(unittest.TestCase):
    def testQuietVoiceEndIsDiscardedEvenAfterLaterUIUpdates(self):
        for event in ('transcriptionNoAudio', 'transcriptionTooShort', 'transcriptionNoSpeech'):
            self.rows(1)
            raw = json.loads(self.file.read_text())
            raw.update(event=event, subsystem='transcription', details={'outcome': 'discarded', 'frameCount': 11})
            later = dict(raw, event='uiState', subsystem='ui', sequence=1, details={})
            self.file.write_bytes(diagnostics.encode(raw) + b'\n' + diagnostics.encode(later) + b'\n')
            self.assertEqual(self.invoke('interactions')['records'][0]['outcome'], 'discarded')
            self.assertEqual(self.invoke('timeline')['records'][0]['details']['frameCount'], 11)

    def testTurnsListsSummariesNewestFirstWithOnlyAllowlistedFields(self):
        self.rows(1)
        base = json.loads(self.file.read_text())
        def summary(sequence, stamp, outcome, turn):
            return dict(base, event='turnSummary', subsystem='codex', sequence=sequence, timestamp=stamp,
                        details={'outcome': outcome, 'durationMS': 4200,
                                 'codex': {'model': 'openai-native', 'effort': 'medium'}, 'turn': turn})
        first = summary(1, '2026-11-15T10:00:00Z', 'completed', {
            'tokens': {'input': 4600, 'cachedInput': 3500, 'cacheWriteInput': 800, 'output': 100, 'reasoningOutput': 5, 'total': 4700,
                       'prompt': 'private text'},
            'lastRequest': {'input': 2600, 'cachedInput': 2000, 'output': 60, 'reasoningOutput': 5, 'total': 2660},
            'input': {'messages': 1, 'textBytes': 900, 'images': 1, 'imageBytes': 1234, 'skills': 0,
                      'path': '/private/image.png'},
            'tools': {'total': 2, 'command': 1, 'mcp': 1, 'dynamic': 0, 'webSearch': 0, 'fileChange': 0},
            'largestRequestInput': 2600, 'threadTotal': 5800, 'contextWindow': 400000, 'usageUpdates': 2,
            'preparationMS': 120, 'firstAnswerMS': 900, 'errors': 1, 'retries': 1, 'warnings': 1,
            'compactions': 1, 'reroutes': 0, 'model': 'private-model', 'usageUpdatesText': 'x'})
        second = summary(2, '2026-11-15T10:05:00Z', 'failed', {
            'input': {'messages': 1, 'textBytes': 40}, 'errors': 1, 'failure': 'usageLimitExceeded',
            'httpStatus': 429})
        forged = summary(3, '2026-11-15T10:06:00Z', 'failed', {'failure': 'You hit your limit, private text'})
        signal = dict(base, event='codexSignal', subsystem='codex', sequence=4, timestamp='2026-11-15T10:07:00Z',
                      details={'signal': {'kind': 'error', 'failure': 'responseStreamDisconnected',
                                          'httpStatus': 502, 'willRetry': True, 'message': 'private text'}})
        stopped = dict(base, event='playbackStopped', subsystem='playback', sequence=5, timestamp='2026-11-15T10:08:00Z',
                       details={'running': False, 'playback': {'buffers': 30, 'frames': 72000,
                                'peakQueuedFrames': 9600, 'backpressureWaits': 0, 'gaps': 2, 'text': 'private'}})
        self.file.write_bytes(b''.join(diagnostics.encode(v) + b'\n' for v in (base, first, second, forged, signal, stopped)))

        turns = self.invoke('turns')['records']
        self.assertEqual([r['outcome'] for r in turns], ['failed', 'failed', 'completed'])
        self.assertEqual(turns[0]['turn'], {})
        self.assertEqual(turns[1]['turn'], {'input': {'messages': 1, 'textBytes': 40}, 'errors': 1,
                                            'failure': 'usageLimitExceeded', 'httpStatus': 429})
        completed = turns[2]
        self.assertEqual(completed['durationMS'], 4200)
        self.assertEqual(completed['codex'], {'model': 'openai-native', 'effort': 'medium'})
        self.assertEqual(completed['turn']['tokens'],
                         {'input': 4600, 'cachedInput': 3500, 'cacheWriteInput': 800, 'output': 100, 'reasoningOutput': 5, 'total': 4700})
        self.assertEqual(completed['turn']['input']['imageBytes'], 1234)
        self.assertEqual(completed['turn']['tools']['total'], 2)
        self.assertEqual(completed['context']['interactionID'], self.interaction)
        self.assertNotIn('private', json.dumps(turns))

        timeline = self.invoke('timeline', '--subsystem', 'codex')['records']
        self.assertEqual(timeline[-1]['details']['signal'],
                         {'kind': 'error', 'failure': 'responseStreamDisconnected', 'httpStatus': 502, 'willRetry': True})
        playback = self.invoke('timeline', '--subsystem', 'playback')['records'][0]['details']['playback']
        self.assertEqual(playback, {'buffers': 30, 'frames': 72000, 'peakQueuedFrames': 9600,
                                    'backpressureWaits': 0, 'gaps': 2})

        # Many launches make a long file list. A turns page must still hold more than one turn.
        for _ in range(48):
            (self.root / f'events-{str(uuid.uuid4()).upper()}-00000.jsonl').write_bytes(diagnostics.encode(base) + b'\n')
        self.assertEqual(len(self.invoke('turns')['records']), 3)
        page = self.invoke('turns', '--limit', '2')
        self.assertEqual([r['outcome'] for r in page['records']], ['failed', 'failed'])
        self.assertLess(len(page['nextCursor']), 512)
        rest = self.invoke('turns', '--limit', '2', '--cursor', page['nextCursor'])
        self.assertEqual([r['outcome'] for r in rest['records']], ['completed'])
        self.assertFalse(rest['hasMore'])
        self.file.write_bytes(self.file.read_bytes() + diagnostics.encode(dict(second, sequence=6)) + b'\n')
        with self.assertRaisesRegex(diagnostics.EvidenceError, 'snapshot changed'):
            self.invoke('turns', '--limit', '2', '--cursor', page['nextCursor'])

    def testToolCorrelationAndFailureMetadataSurviveInspectionAndBundle(self):
        self.rows(1)
        tool, span, parent, run, failure = [str(uuid.uuid4()).upper() for _ in range(5)]
        raw = json.loads(self.file.read_text())
        raw['context'].update(toolCallID=tool, spanID=span, parentSpanID=parent, runID=run)
        raw.update(event='computerUseResponseReceived', subsystem='control')
        raw['details'] = {'outcome': 'failed', 'computerUse': {'operation': 'js', 'channel': 'mcp',
            'failureCorrelationID': failure, 'delivery': 'unknown', 'cleanup': 'pending',
            'code': 'private JS', 'url': 'private URL', 'token': 'private token'}}
        self.file.write_bytes(diagnostics.encode(raw) + b'\n')
        inspected = self.invoke('inspect', '--tool', tool)['records']
        self.assertEqual(inspected[0]['links']['toolCallID'], [tool])
        self.assertEqual(inspected[1]['context']['parentSpanID'], parent)
        self.assertEqual(inspected[1]['subsystem'], 'control')
        self.assertEqual(inspected[1]['details']['computerUse'], {'operation': 'js', 'channel': 'mcp',
            'failureCorrelationID': failure, 'delivery': 'unknown', 'cleanup': 'pending'})
        self.assertEqual(len(self.invoke('timeline', '--run', run, '--span', span, '--operation', 'js')['records']), 1)
        self.assertEqual(self.invoke('timeline', '--operation', 'reset')['records'], [])
        with self.assertRaises(diagnostics.EvidenceError): self.invoke('timeline', '--tool', 'not-a-local-uuid')
        output = self.root / 'bundle-output'
        self.invoke('bundle', '--interaction', self.interaction, '--output', str(output))
        replay = self.invoke('replay', '--bundle', str(output), '--tool', tool)['records']
        self.assertEqual(replay[0]['details']['computerUse']['failureCorrelationID'], failure)
        self.assertNotIn('private JS', diagnostics.encode(replay).decode())

    def testCodexLatencyMetadataIsAllowlisted(self):
        safe = diagnostics.details({'method': 'model/list', 'codex': {
            'model': 'gpt-6-luna', 'effort': 'low', 'warm': True, 'prompt': 'private'}})
        self.assertEqual(safe, {'method': 'model/list', 'codex': {
            'model': 'gpt-6-luna', 'effort': 'low', 'warm': True}})
        self.assertNotIn('codex', diagnostics.details({'codex': {'model': 'private-model', 'effort': 'low'}}))
        self.assertEqual(diagnostics.details({'codex': {'model': 'ollama-local'}}),
                         {'codex': {'model': 'ollama-local', 'effort': None}})
        self.assertEqual(diagnostics.details({'codex': {'model': 'cliproxyapi', 'effort': 'low'}}),
                         {'codex': {'model': 'cliproxyapi', 'effort': 'low'}})
        for model, effort in [('gpt-6-luna', 'none'), ('gpt-6.2-sol', 'low'), ('cliproxyapi', 'minimal')]:
            self.assertEqual(diagnostics.details({'codex': {'model': model, 'effort': effort}}),
                             {'codex': {'model': model, 'effort': effort}})

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.launch = str(uuid.uuid4()).upper()
        self.interaction = str(uuid.uuid4()).upper()
        self.file = self.root / f'events-{self.launch}-00000.jsonl'
        self.session = str(uuid.uuid4()).upper()

    def rows(self, count=30):
        values = [{'schemaVersion': 2, 'timestamp': '2026-10-12T10:00:00Z', 'sequence': i,
                   'elapsedMilliseconds': i, 'context': {'launchID': self.launch, 'interactionID': self.interaction},
                   'event': 'rpcStarted', 'subsystem': 'rpc', 'details': {'method': 'turn/start', 'pendingCount': 1},
                   'prompt': 'must not appear'} for i in range(count)]
        self.file.write_bytes(b''.join(diagnostics.encode(v) + b'\n' for v in values))

    def invoke(self, *flags):
        args = diagnostics.parser().parse_args([*flags, '--root', str(self.root)])
        return diagnostics.run(args)

    def content(self):
        folder = self.root / 'sessions' / self.session
        folder.mkdir(parents=True)
        text = b'{"text":"private content"}\n'
        (folder / 'text.jsonl').write_bytes(text)
        manifest = {'capture': {'id': self.session, 'state': 'complete', 'startedAt': '2026-10-12T10:00:00Z',
                                'bytes': len(text), 'droppedBytes': 0}, 'artifacts': [
            {'id': 'text', 'file': 'text.jsonl', 'kind': 'text', 'context': {'interactionID': self.interaction},
             'committedBytes': len(text), 'complete': True}]}
        (folder / 'manifest.json').write_bytes(diagnostics.encode(manifest))
        return folder, manifest

    def testDefaultOutputIsBoundedMetadata(self):
        self.rows()
        result = self.invoke('timeline')
        self.assertEqual(len(result['records']), 20)
        self.assertLessEqual(len(diagnostics.encode(result)), 8192)
        self.assertNotIn('must not appear', diagnostics.encode(result).decode())
        self.assertTrue(result['hasMore'])

    def testPinnedPaginationIgnoresAppends(self):
        self.rows()
        first = self.invoke('timeline', '--limit', '7')
        with self.file.open('ab') as handle:
            handle.write(self.file.read_bytes().splitlines()[0] + b'\n')
        second = self.invoke('timeline', '--limit', '7', '--cursor', first['nextCursor'])
        self.assertEqual([v['sequence'] for v in second['records']], list(range(7, 14)))

    def testRotatedCursorIsExplicitlyExpired(self):
        self.rows(); first = self.invoke('timeline', '--limit', '2')
        self.file.unlink()
        with self.assertRaisesRegex(diagnostics.EvidenceError, 'expired'):
            self.invoke('timeline', '--limit', '2', '--cursor', first['nextCursor'])

    def testFiltersAndRPCInspection(self):
        self.rows(1)
        result = self.invoke('inspect', '--interaction', self.interaction)['records']
        self.assertEqual(len(result), 2)
        self.assertIn('links', result[0])
        self.assertEqual(self.invoke('timeline', '--subsystem', 'microphone')['records'], [])
        with self.assertRaises(diagnostics.EvidenceError): self.invoke('inspect')

    def testPartialAndUnknownRecordsAreWarnings(self):
        self.rows(1)
        with self.file.open('ab') as handle: handle.write(b'{"schemaVersion":99}\n{"unfinished":')
        result = self.invoke('timeline')
        self.assertEqual(len(result['records']), 1)
        self.assertEqual(len(result['warnings']), 2)

    def testLegacyReading(self):
        self.file = self.root / 'interactions.jsonl'
        self.file.write_bytes(diagnostics.encode({'timestamp': '2026-10-12T10:00:00Z', 'interactionID': self.interaction,
                                                  'event': 'microphoneFirstFrames', 'sequence': 1}) + b'\n')
        self.assertEqual(self.invoke('timeline')['records'][0]['schemaVersion'], 1)

    def testLegacyFoundationDateEncodingSupportsTimeFilters(self):
        self.file = self.root / 'interactions.jsonl'
        self.file.write_bytes(diagnostics.encode({'timestamp': 0.0, 'interactionID': self.interaction,
                                                  'event': 'microphoneFirstFrames', 'sequence': 1}) + b'\n')
        rows = self.invoke('timeline', '--since', '2000-01-01T00:00:00Z')['records']
        self.assertEqual(rows[0]['timestamp'], '2001-01-01T00:00:00+00:00')
        self.assertEqual(self.invoke('timeline', '--since', '2002-01-01T00:00:00Z')['records'], [])

    def testArtifactsNeedExplicitContent(self):
        self.content()
        plain = self.invoke('artifact', '--session', self.session, '--artifact', 'text')
        self.assertNotIn('private content', diagnostics.encode(plain).decode())
        explicit = self.invoke('artifact', '--session', self.session, '--artifact', 'text', '--include-content')
        self.assertIn('private content', diagnostics.encode(explicit).decode())

    def testAudioInspectionNeverReturnsBytes(self):
        folder, manifest = self.content()
        manifest['artifacts'] = [{'id': 'audio', 'file': 'audio.wav', 'kind': 'audio', 'committedBytes': 684,
                                  'frameCount': 320, 'complete': False, 'frameOffset': 0}]
        (folder / 'manifest.json').write_bytes(diagnostics.encode(manifest))
        (folder / 'audio.wav').write_bytes(b'\0' * 684)
        result = self.invoke('artifact', '--session', self.session, '--artifact', 'audio', '--include-content')
        self.assertEqual(result['records'][0]['durationSeconds'], .02)
        self.assertNotIn('text', result['records'][0])

    def testTraversalAndSymlinkArtifactsRejected(self):
        folder, manifest = self.content()
        outside = self.root / 'outside'; outside.write_text('hidden')
        for value in ('../../outside', '/etc/passwd'):
            manifest['artifacts'][0]['file'] = value
            (folder / 'manifest.json').write_bytes(diagnostics.encode(manifest))
            with self.assertRaises(diagnostics.EvidenceError):
                self.invoke('artifact', '--session', self.session, '--artifact', 'text', '--include-content')
        (folder / 'link').symlink_to(outside)
        manifest['artifacts'][0]['file'] = 'link'; (folder / 'manifest.json').write_bytes(diagnostics.encode(manifest))
        with self.assertRaises(diagnostics.EvidenceError):
            self.invoke('artifact', '--session', self.session, '--artifact', 'text', '--include-content')

    def testForgedCursorCannotReadAnotherFile(self):
        cursor = {'query': diagnostics.query_identity(diagnostics.parser().parse_args(['timeline'])),
                  'files': [{'file': '../secret', 'bytes': 4, 'inode': 1}], 'offset': 0}
        encoded = base64.urlsafe_b64encode(diagnostics.encode(cursor)).decode()
        with self.assertRaises(diagnostics.EvidenceError): self.invoke('timeline', '--cursor', encoded)

    def testMetadataOnlyAndExplicitBundles(self):
        self.rows(1); self.content()
        out = self.root / 'metadata-export'
        self.invoke('bundle', '--output', str(out))
        self.assertFalse((out / 'content').exists())
        out = self.root / 'content-export'
        result = self.invoke('bundle', '--output', str(out), '--session', self.session, '--include-content')
        self.assertTrue(result['records'][0]['contentIncluded'])
        self.assertTrue((out / 'content').exists())
        self.assertEqual(os.stat(out / 'manifest.json').st_mode & 0o777, 0o600)
        self.assertEqual(os.stat(out).st_mode & 0o777, 0o700)

    def testUnselectedContentExportRejected(self):
        self.rows(1)
        with self.assertRaises(diagnostics.EvidenceError):
            self.invoke('bundle', '--output', str(self.root / 'out'), '--include-content')

    def testMissingArtifactMarksBundleIncomplete(self):
        self.rows(1); folder, _ = self.content(); (folder / 'text.jsonl').unlink()
        result = self.invoke('bundle', '--output', str(self.root / 'out'), '--session', self.session, '--include-content')
        self.assertFalse(result['records'][0]['complete'])

    def testReplayIsOfflineMetadataOnly(self):
        self.rows(1)
        out = self.root / 'out'; self.invoke('bundle', '--output', str(out))
        result = self.invoke('replay', '--bundle', str(out))
        self.assertEqual(len(result['records']), 1)

    def testOversizedRecordDoesNotFloodOutput(self):
        self.rows(1)
        value = json.loads(self.file.read_bytes())
        value['payload'] = 'x' * 100_000
        self.file.write_bytes(diagnostics.encode(value) + b'\n')
        result = self.invoke('timeline')
        self.assertLess(len(diagnostics.encode(result)), 8192)

    def testWrapperAndErrorsAreMachineReadable(self):
        self.rows(1)
        result = subprocess.run([sys.executable, str(SCRIPT.parents[4] / 'scripts/diagnostics.py'), 'timeline', '--root', str(self.root)], capture_output=True)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(len(json.loads(result.stdout)['records']), 1)

    def testCancellationIsNotAFailure(self):
        self.rows(1)
        value = json.loads(self.file.read_bytes()); value.update(event='interactionCancelled', failure='userCancelled')
        value['details']['outcome'] = 'failed'
        self.file.write_bytes(diagnostics.encode(value) + b'\n')
        self.assertEqual(self.invoke('interactions')['records'][0]['outcome'], 'cancelled')

    def testEquivalentTimezoneFilters(self):
        self.rows(1)
        self.assertEqual(len(self.invoke('timeline', '--since', '2026-10-12T15:30:00+05:30')['records']), 1)

    def testMalformedCursorReturnsStructuredError(self):
        self.rows(1)
        cursor = base64.urlsafe_b64encode(b'[]').decode()
        result = subprocess.run([sys.executable, str(SCRIPT), 'timeline', '--root', str(self.root), '--cursor', cursor], capture_output=True)
        self.assertEqual(result.returncode, 2)
        self.assertTrue(json.loads(result.stdout)['incomplete'])
        self.assertNotIn('Traceback', result.stderr.decode())

    def testReplayPropagatesIncompleteManifest(self):
        self.rows(1); out = self.root / 'out'; self.invoke('bundle', '--output', str(out))
        data = json.loads((out / 'manifest.json').read_bytes()); data['complete'] = False
        data['files'].append({'file': f'events-{self.launch}-99999.jsonl', 'kind': 'metadata', 'bytes': 10})
        (out / 'manifest.json').write_bytes(diagnostics.encode(data))
        self.assertIn('bundle marked incomplete', self.invoke('replay', '--bundle', str(out))['warnings'])
        self.assertIn('manifest-listed metadata unavailable', self.invoke('replay', '--bundle', str(out))['warnings'])

    def testMissingAudioCannotBeReportedComplete(self):
        folder, data = self.content()
        data['artifacts'] = [{'id': 'audio', 'kind': 'audio', 'file': 'absent.wav', 'complete': True, 'committedBytes': 44, 'frameCount': 0}]
        (folder / 'manifest.json').write_bytes(diagnostics.encode(data))
        value = self.invoke('artifact', '--session', self.session, '--artifact', 'audio')['records'][0]
        self.assertFalse(value['complete']); self.assertFalse(value['available'])

    def testArbitraryManifestObjectsAreRejected(self):
        folder, data = self.content(); data['artifacts'][0]['frameCount'] = {'private': 'secret'}
        (folder / 'manifest.json').write_bytes(diagnostics.encode(data))
        with self.assertRaises(diagnostics.EvidenceError): self.invoke('artifact', '--session', self.session, '--artifact', 'text')

    def testMalformedStatusMappingsReturnStructuredErrors(self):
        for key in ('components', 'health'):
            (self.root / 'status.json').write_bytes(diagnostics.encode({key: []}))
            result = subprocess.run([sys.executable, str(SCRIPT), 'status', '--root', str(self.root)], capture_output=True)
            self.assertEqual(result.returncode, 2)
            self.assertTrue(json.loads(result.stdout)['incomplete'])
            self.assertNotIn('Traceback', result.stderr.decode())

    def testStandaloneRPCFailureIsDiscoverableFromSummary(self):
        self.rows(1)
        rpc = str(uuid.uuid4()).upper()
        value = json.loads(self.file.read_bytes()); value['context'] = {'launchID': self.launch, 'rpcID': rpc}
        value['details'].update(method='initialize', outcome='timedOut'); value['event'] = 'rpcResolved'
        self.file.write_bytes(diagnostics.encode(value) + b'\n')
        issue = self.invoke('summary')['records'][0]['standaloneIssues'][0]
        self.assertEqual(issue['context']['rpcID'], rpc)
        self.assertEqual(self.invoke('inspect', '--rpc', rpc)['records'][1]['details']['method'], 'initialize')

    def testSessionIDMustMatchDirectory(self):
        folder, data = self.content(); data['capture']['id'] = str(uuid.uuid4())
        (folder / 'manifest.json').write_bytes(diagnostics.encode(data))
        result = self.invoke('sessions')
        self.assertEqual(result['records'][0]['state'], 'unavailable')
        self.assertIn('session manifest unavailable', result['warnings'][0])
        with self.assertRaisesRegex(diagnostics.EvidenceError, 'differs'):
            self.invoke('artifact', '--session', self.session, '--artifact', 'text')

    def testCounterAndGapLossRemainIncompleteOnExport(self):
        self.rows(1); folder, data = self.content()
        for key in ('droppedBytes', 'gap'):
            if key == 'gap': data['artifacts'][0]['gap'] = True
            else: data['capture'][key] = 10
            (folder / 'manifest.json').write_bytes(diagnostics.encode(data))
            result = self.invoke('bundle', '--output', str(self.root / key), '--session', self.session, '--include-content')
            self.assertFalse(result['records'][0]['complete'])

    def testReplayChecksEveryListedFileWithoutReturningContent(self):
        self.rows(1); self.content(); out = self.root / 'out'
        self.invoke('bundle', '--output', str(out), '--session', self.session, '--include-content')
        data = json.loads((out / 'manifest.json').read_bytes())
        selected = next(v for v in data['files'] if v['kind'] == 'text')
        (out / selected['file']).unlink()
        result = self.invoke('replay', '--bundle', str(out))
        self.assertIn('manifest-listed evidence unavailable', result['warnings'])
        self.assertNotIn('private content', diagnostics.encode(result).decode())

    def testCrashMetadataOnlyContainsClassificationsAndUUID(self):
        reports = self.root / 'reports'; reports.mkdir()
        current, legacy = (str(uuid.uuid4()).upper() for _ in range(2))
        header = {'timestamp': '2026-10-12T10:00:00Z'}
        for name, date, image in [('MacVoiceCompanion', '2026-10-12', legacy), ('Oko', '2026-11-12', current)]:
            body = {'procName': name, 'usedImages': [{'name': name, 'uuid': image}],
                    'exception': {'type': 'EXC_BAD_ACCESS', 'message': 'private prose'}, 'path': '/private/secret'}
            (reports / f'{name}-{date}.ips').write_bytes(diagnostics.encode(header) + b'\n' + diagnostics.encode(body))
        result = diagnostics.crash_metadata(reports)
        self.assertEqual([row['imageUUID'] for row in result['reports']], [current, legacy])
        self.assertNotIn('private', diagnostics.encode(result).decode())

    def testExplicitSystemReportExportChecksAppIdentity(self):
        reports = self.root / 'Library/Logs/DiagnosticReports'
        reports.mkdir(parents=True)
        app = {'procName': 'Oko', 'bundleInfo': {'CFBundleIdentifier': 'com.example.oko'}}
        other = {'procName': 'Oko', 'bundleInfo': {'CFBundleIdentifier': 'example.other.app'}}
        (reports / 'Oko-2026-11-12.ips').write_bytes(b'{}\n' + diagnostics.encode(app))
        (reports / 'Oko-other.ips').write_bytes(b'{}\n' + diagnostics.encode(other))
        (self.root / 'status.json').write_bytes(diagnostics.encode({'build': {'bundleID': 'com.example.oko'}}))
        self.rows(1)
        output = self.root / 'out'
        with mock.patch.object(diagnostics.Path, 'home', return_value=self.root):
            diagnostics.run(diagnostics.parser().parse_args(
                ['bundle', '--root', str(self.root), '--output', str(output), '--include-system-reports']))
        self.assertEqual([json.loads(path.read_bytes().split(b'\n', 1)[1])
                          for path in output.glob('system-report-*.ips')], [app])

    def testLinkedArtifactsCanBeDiscoveredWithoutTextContent(self):
        self.rows(1); self.content()
        result = self.invoke('inspect', '--interaction', self.interaction)['records'][0]
        self.assertEqual(result['artifactRefs'], [{'sessionID': self.session, 'artifactID': 'text', 'kind': 'text'}])
        self.assertNotIn('private content', diagnostics.encode(result).decode())

    def testUnreadableCrashReportMarksExportIncomplete(self):
        self.rows(1)
        with mock.patch.object(diagnostics, 'crash_metadata', return_value={'scanned': True, 'reports': [{'readable': False}]}):
            result = self.invoke('bundle', '--output', str(self.root / 'out'))['records'][0]
        self.assertFalse(result['complete']); self.assertIn('crash report unreadable', result['warnings'])

    def testBrokenSessionCannotHideRPCMetadataInspection(self):
        self.rows(1); folder, _ = self.content(); (folder / 'manifest.json').write_bytes(b'broken')
        result = self.invoke('inspect', '--interaction', self.interaction)
        self.assertEqual(result['records'][1]['event'], 'rpcStarted')
        self.assertTrue(result['warnings'])

    def testEscapedTextExcerptKeepsBudgetAndContinuation(self):
        folder, data = self.content(); raw = b'\x01' * 10_000
        (folder / 'text.jsonl').write_bytes(raw); data['artifacts'][0]['committedBytes'] = len(raw)
        (folder / 'manifest.json').write_bytes(diagnostics.encode(data))
        result = self.invoke('artifact', '--session', self.session, '--artifact', 'text', '--include-content', '--length', '10000')
        self.assertLessEqual(len(diagnostics.encode(result)), 8192)
        self.assertTrue(result['records'][0]['hasMoreContent'])
        self.assertGreater(result['records'][0]['nextOffset'], 0)

    def testLargeArtifactContextIndexDoesNotFloodSessions(self):
        folder, data = self.content()
        values = [{'launchID': self.launch, 'interactionID': str(uuid.uuid4()).upper(), 'runID': str(uuid.uuid4()).upper()} for _ in range(128)]
        data['artifacts'][0]['contexts'] = values; data['artifacts'][0]['contextsTruncated'] = True
        (folder / 'manifest.json').write_bytes(diagnostics.encode(data))
        result = self.invoke('sessions')
        self.assertLess(len(diagnostics.encode(result)), 8192)
        self.assertEqual(result['records'][1]['artifactID'], 'text')
        self.assertEqual(result['records'][1]['contextCount'], 128)
        self.assertNotIn('contexts', result['records'][1])
        header = self.invoke('inspect', '--interaction', values[-1]['interactionID'])['records'][0]
        self.assertEqual(header['artifactRefs'][0]['artifactID'], 'text')
        self.assertTrue(header['artifactIndexIncomplete'])

    def testMissingSessionManifestRemainsVisibleAsIncomplete(self):
        (self.root / 'sessions' / self.session).mkdir(parents=True)
        result = self.invoke('sessions')
        self.assertEqual(result['records'][0]['id'], self.session)
        self.assertTrue(result['records'][0]['incomplete'])
        self.assertTrue(result['warnings'])


if __name__ == '__main__': unittest.main()
