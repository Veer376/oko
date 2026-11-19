#!/usr/bin/env python3
"""Opt-in offline A/B with cached Kokoro; file output, never audio devices.

Usage: python3 compare.py REPO BASELINE_WORKER OUTPUT
plans.json in this evidence directory was exported from the actual Swift
segmenter in boundedClauses/sentences modes, with character-streamed input.
The baseline worker must have its original local_speech_protocol.py one folder
above it. No dependency/model provisioning is performed.
"""
import base64
import ctypes
import importlib.util
import json
import os
from pathlib import Path
import select
import statistics
import subprocess
import sys
import threading
import time
import uuid
import wave


class Usage(ctypes.Structure):
    _fields_ = [('uuid', ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in
        ('user', 'system', 'idle', 'interrupt', 'pageins', 'wired', 'resident', 'footprint', 'start', 'exit')]


def main():
    repo, baseline, output = map(Path, sys.argv[1:])
    output.mkdir(parents=True, exist_ok=True)
    evidence = Path(__file__).resolve().parent
    plans = json.loads((evidence / 'plans.json').read_text())
    assert len(plans['after-stream']) == 3
    assert plans['after-final'] == plans['after-stream']
    assert all(row['boundary'] == 'sentence' for row in plans['after-stream'])
    root = Path.home() / 'Library/Application Support/Companion/Speech/kokoro'
    spec = importlib.util.spec_from_file_location('existing_benchmark', repo / 'scripts/benchmark-tts-mlx.py')
    metrics = importlib.util.module_from_spec(spec); spec.loader.exec_module(metrics)
    start = time.monotonic()
    result = dict(configuration=json.loads((root / 'installation.json').read_text()), voice='af_heart',
                  pressure=[metrics.pressure('baseline', start)], variants=[],
                  limits=['Completed input; no actual Codex cadence', 'PCM concatenation excludes app/device scheduling',
                          'Three warm repetitions in fixed variant order; caches not isolated',
                          'Sampled footprint and RSS are separate, overlapping counters'])
    libproc = ctypes.CDLL('/usr/lib/libproc.dylib')
    for variant, worker in [('before', baseline), ('after', repo / 'Resources/Voice/Kokoro/kokoro_worker.py')]:
        log = (output / (variant + '.stderr')).open('w')
        launched = time.monotonic()
        child = subprocess.Popen([str(root / 'python/bin/python'), '-B', '-u', str(worker), str(root / 'model'), 'af_heart'],
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log,
                                 env=dict(os.environ, PYTHONDONTWRITEBYTECODE='1'))
        stop = threading.Event(); memory = []
        def sample():
            while not stop.is_set():
                usage = Usage()
                if libproc.proc_pid_rusage(child.pid, 0, ctypes.byref(usage)) == 0:
                    memory.append(dict(seconds=time.monotonic() - launched, footprint=usage.footprint, rss=usage.resident))
                stop.wait(.01)
        thread = threading.Thread(target=sample); thread.start()
        row = dict(variant=variant, worker=str(worker), runs=[])
        def send(value):
            child.stdin.write((json.dumps(value, ensure_ascii=False) + '\n').encode()); child.stdin.flush()
        def receive():
            if not select.select([child.stdout], [], [], 60)[0]:
                raise TimeoutError('worker progress deadline')
            line = child.stdout.readline()
            if not line:
                raise RuntimeError('worker exited')
            return json.loads(line)
        def synthesize(plan, wav=None):
            began = time.monotonic(); requests = []; total_frames = 0; first_pcm = None
            for phrase in plan:
                ident = str(uuid.uuid4()); dispatched = time.monotonic(); first = None; frames = 0
                send(dict(type='synthesize', id=ident, text=phrase['input'], boundary=phrase['boundary']))
                while True:
                    event = receive()
                    if event['type'] in ('input_too_long', 'failed', 'unavailable'):
                        raise RuntimeError(event['type'])
                    assert event.get('id') == ident
                    if event['type'] == 'done':
                        break
                    assert event['type'] == 'audio'
                    if first is None:
                        first = time.monotonic()
                        if first_pcm is None: first_pcm = first
                    pcm = base64.b64decode(event['pcm'], validate=True)
                    assert pcm and len(pcm) <= 4800 and len(pcm) % 2 == 0
                    if wav: wav.writeframesraw(pcm)
                    frames += len(pcm) // 2
                    send(dict(type='ack', id=ident))
                assert first is not None
                total_frames += frames
                requests.append(dict(scalars=len(phrase['input']), boundary=phrase['boundary'],
                                     firstPCMSeconds=first - dispatched, totalSeconds=time.monotonic() - dispatched,
                                     audioSeconds=frames / 24000))
            return dict(firstPCMSeconds=first_pcm - began, totalSeconds=time.monotonic() - began,
                        audioSeconds=total_frames / 24000, requests=requests)
        try:
            assert receive()['type'] == 'ready'
            row['readySeconds'] = time.monotonic() - launched
            synthesize([dict(input='The voice is ready.', boundary='sentence')])
            for repeat in range(3):
                if repeat == 0:
                    with wave.open(str(output / (variant + '.wav')), 'wb') as wav:
                        wav.setnchannels(1); wav.setsampwidth(2); wav.setframerate(24000)
                        take = synthesize(plans[variant + '-stream'], wav)
                else:
                    take = synthesize(plans[variant + '-stream'])
                row['runs'].append(take)
                print(variant, repeat, take['firstPCMSeconds'], take['totalSeconds'], flush=True)
            if variant == 'after':
                # Real frontend context rejection must precede any packet.
                send(dict(type='synthesize', id='oversized', text='This sentence remains unbroken ' * 50 + '.', boundary='sentence'))
                row['oversizedResult'] = receive()
                assert row['oversizedResult'] == dict(type='input_too_long')
        finally:
            child.terminate()
            try: child.wait(timeout=5)
            except subprocess.TimeoutExpired: child.kill(); child.wait(timeout=5)
            stop.set(); thread.join(); log.close()
        assert memory
        row['exited'] = True
        row['peakSampledFootprint'] = max(s['footprint'] for s in memory)
        row['peakSampledRSS'] = max(s['rss'] for s in memory)
        row['memory'] = memory
        row['median'] = {key: statistics.median(take[key] for take in row['runs'])
                         for key in ['firstPCMSeconds', 'totalSeconds', 'audioSeconds']}
        result['variants'].append(row)
        result['pressure'].append(metrics.pressure(variant + '-post-exit', start))
        (output / 'results.json').write_text(json.dumps(result, indent=2))
    print(json.dumps([{k: row[k] for k in ['variant', 'readySeconds', 'median', 'peakSampledFootprint', 'peakSampledRSS']}
                      for row in result['variants']], indent=2), flush=True)


if __name__ == '__main__':
    main()
