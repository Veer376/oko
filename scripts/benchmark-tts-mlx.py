#!/usr/bin/env python3
"""Opt-in, file-only TTS experiment. Never imports or controls the running app.

The manifest supplies isolated Python executables, pinned local model paths and
phrases exported from the actual Swift planner. Inference is strictly offline.
Run --help for the controller; --worker is its private subprocess entry point.
"""
import argparse
import ctypes
from collections import Counter
import json
import math
import os
from pathlib import Path
import re
import signal
import statistics
import struct
import subprocess
import sys
import threading
import time
import traceback


class Usage(ctypes.Structure):
    _fields_ = [('uuid', ctypes.c_uint8 * 16)] + [
        (name, ctypes.c_uint64) for name in
        ('user', 'system', 'idle', 'interrupt', 'pageins', 'wired',
         'resident', 'footprint', 'start', 'exit')]


def process_memory():
    usage = Usage()
    if ctypes.CDLL('/usr/lib/libproc.dylib').proc_pid_rusage(
            os.getpid(), 0, ctypes.byref(usage)) != 0:
        raise OSError('proc_pid_rusage failed')
    return dict(resident=usage.resident, footprint=usage.footprint)


def pressure(stage, start):
    result = dict(stage=stage, monotonicSeconds=time.monotonic(),
                  elapsedSeconds=time.monotonic() - start)
    try:
        raw = subprocess.check_output(
            ['/usr/sbin/sysctl', 'kern.memorystatus_vm_pressure_level', 'vm.swapusage'],
            text=True, timeout=3)
        result['pressureLevel'] = int(re.search(r'pressure_level:\s*(\d+)', raw)[1])
        result['swapUsedMiB'] = float(re.search(r'used\s*=\s*([\d.]+)M', raw)[1])
        raw = subprocess.check_output(['/usr/bin/vm_stat'], text=True, timeout=3)
        result['pageSize'] = int(re.search(r'page size of (\d+)', raw)[1])
        for label, key in [('Pages occupied by compressor', 'compressorPages'),
                           ('Compressions', 'compressions'), ('Decompressions', 'decompressions'),
                           ('Swapins', 'swapins'), ('Swapouts', 'swapouts'), ('Pageouts', 'pageouts')]:
            match = re.search(re.escape(label) + r':\s*(\d+)', raw)
            if match:
                result[key] = int(match[1])
    except Exception as exc:
        result['error'] = type(exc).__name__
    return result


class FloatWave:
    """Incremental IEEE float WAV; no clipping, inserted gaps or normalization."""
    def __init__(self, path, rate):
        self.file = open(path, 'w+b')
        self.frames = 0
        self.file.write(b'RIFF\0\0\0\0WAVE')
        self.file.write(struct.pack('<4sIHHIIHH', b'fmt ', 16, 3, 1, rate, rate * 4, 4, 32))
        self.file.write(struct.pack('<4sII', b'fact', 4, 0))
        self.file.write(b'data\0\0\0\0')

    def append(self, audio):
        self.file.write(audio.astype('<f4', copy=False).tobytes())
        self.frames += audio.size

    def close(self):
        self.file.seek(4)
        self.file.write(struct.pack('<I', 48 + self.frames * 4))
        self.file.seek(44)
        self.file.write(struct.pack('<I', self.frames))
        self.file.seek(52)
        self.file.write(struct.pack('<I', self.frames * 4))
        self.file.close()


def chunk_timeline(chunks):
    """Production timing only; this is not a measurement of device playback."""
    end = None
    gaps = []
    waits = []
    previous = None
    for chunk in chunks:
        received = chunk['receivedSeconds']
        if previous is not None:
            waits.append(received - previous)
        if end is not None and received > end:
            gaps.append(received - end)
        end = max(received, end or received) + chunk['audioSeconds']
        previous = received
    return dict(interArrivalSeconds=waits, immediatePlaybackPredictedGapsSeconds=gaps)


def distribution(values):
    values = sorted(values)
    if not values:
        return None
    return dict(count=len(values), median=statistics.median(values),
                p95NearestRank=values[math.ceil(.95 * len(values)) - 1],
                minimum=values[0], maximum=values[-1])


def summarize(output):
    groups = {}
    for path in sorted(output.glob('*.json')):
        if path.name.endswith(('-memory.json', '-pressure.json')) or path.name in (
                'summary.json', 'controller-result.json'):
            continue
        data = json.loads(path.read_text())
        if 'candidate' not in data:
            continue
        group = groups.setdefault(data['candidate'], dict(processes=[], warm={}, cold={},
                                                        supplemental=[]))
        record = dict(file=path.name, mode=data['mode'], status=data['status'],
                      error=data.get('error'), peakSampledBytes=data.get('peakSampledBytes'),
                      versions=data.get('versions'))
        pressure_path = path.with_name(path.stem + '-pressure.json')
        if pressure_path.exists():
            p = json.loads(pressure_path.read_text())
            valid = [s for s in p['samples'] if 'pressureLevel' in s]
            record.update(childReaped=p['childReaped'], returncode=p['returncode'],
                          pressureReadErrors=sum('error' in s for s in p['samples']),
                          pressureLevels=sorted({s['pressureLevel'] for s in valid}))
            if valid:
                record.update(swapChangeMiB=valid[-1]['swapUsedMiB'] - valid[0]['swapUsedMiB'],
                    swapoutsChange=valid[-1]['swapouts'] - valid[0]['swapouts'],
                    compressorBeforeMiB=valid[0]['compressorPages'] * valid[0]['pageSize'] / 2**20,
                    compressorPeakMiB=max(s['compressorPages'] * s['pageSize'] / 2**20 for s in valid))
            record['processLaunchToWorkerBootSeconds'] = data['workerBootMonotonic'] - p['launchMonotonic']
        group['processes'].append(record)
        if data['status'] != 'passed':
            continue
        if data['mode'] == 'cold':
            row = group['cold']
            metrics = dict(importSeconds=data['importSeconds'], readinessSeconds=data['readinessSeconds'],
                           workerReadySeconds=data['workerReadySeconds'])
            if data['runs'] and 'processLaunchToWorkerBootSeconds' in record:
                metrics['launchToFirstAudioSeconds'] = (data['runs'][0]['startMonotonic'] +
                    data['runs'][0]['firstAudioSeconds'] - p['launchMonotonic'])
            for key, value in metrics.items():
                row.setdefault(key, []).append(value)
        elif data['mode'] == 'warm':
            for run in data['runs']:
                if run['priming']:
                    continue
                row = group['warm'].setdefault(run['paragraph'], {})
                for key in ['firstAudioSeconds', 'generationSeconds', 'audioSeconds', 'rtf']:
                    row.setdefault(key, []).append(run[key])
        else:
            group['supplemental'].append(path.name)
    for group in groups.values():
        group['cold'] = {k: distribution(v) for k, v in group['cold'].items()}
        group['warm'] = {p: {k: distribution(v) for k, v in row.items()}
                         for p, row in group['warm'].items()}
    (output / 'summary.json').write_text(json.dumps(groups, indent=2))
    return groups


def load_backend(candidate):
    """Separate import from weights/frontend readiness; no hidden downloads."""
    import importlib.metadata
    import numpy as np
    backend = candidate['backend']
    model_path = Path(candidate['model'])
    mx = None
    if backend.startswith('mlx-'):
        import mlx.core as mx
        if 'cacheLimitBytes' in candidate:
            mx.set_cache_limit(candidate['cacheLimitBytes'])
        from mlx_audio.tts.utils import load_model
        if backend == 'mlx-kokoro':
            from mlx_audio.tts.models.kokoro.pipeline import KokoroPipeline
        else:
            from mlx_audio.tts.models.chatterbox_turbo.chatterbox_turbo import punc_norm
        imported = time.monotonic()
        model = load_model(model_path, lazy=False)
        if 'parameterDtype' in candidate:
            model.set_dtype(getattr(mx, candidate['parameterDtype']))
            mx.eval(model.parameters())
        from mlx.utils import tree_flatten
        parameter_dtypes = dict(Counter(str(value.dtype) for _, value in tree_flatten(model.parameters())))
        if backend == 'mlx-kokoro':
            pipeline = KokoroPipeline(lang_code='a', model=model, repo_id=str(model_path))
            voice = str(model_path / 'voices/af_heart.safetensors')
            pipeline.load_voice(voice)
            if 'parameterDtype' in candidate:
                pipeline.voices[voice] = pipeline.voices[voice].astype(getattr(mx, candidate['parameterDtype']))
            def generate(text, stream=False):
                for result in pipeline(text, voice=voice, speed=1.0, split_pattern=None):
                    mx.eval(result.audio)
                    mx.synchronize()
                    yield np.asarray(result.audio, dtype=np.float32).reshape(-1)
            normalize = lambda text: text
        else:
            normalize = punc_norm
            def generate(text, stream=False):
                for result in model.generate(text=text, stream=stream,
                                              streaming_interval=0.5, split_pattern=None):
                    mx.eval(result.audio)
                    mx.synchronize()
                    yield np.asarray(result.audio, dtype=np.float32).reshape(-1)
        mx.synchronize()
        rate = model.sample_rate
    else:
        import torch
        torch.set_num_threads(4)
        torch.set_num_interop_threads(1)
        if backend == 'cpu-kokoro':
            from kokoro import KModel, KPipeline
            imported = time.monotonic()
            model = KModel(config=str(model_path / 'config.json'),
                           model=str(model_path / 'kokoro-v1_0.pth')).eval().to('cpu')
            pipeline = KPipeline(lang_code='a', model=model, device='cpu')
            voice = pipeline.load_voice(str(model_path / 'voices/af_heart.pt'))
            def generate(text, stream=False):
                with torch.inference_mode():
                    for result in pipeline(text, voice=voice, speed=1.0, split_pattern=None):
                        yield result.audio.detach().cpu().float().numpy().reshape(-1)
            normalize = lambda text: text
            rate = 24000
        elif backend == 'cpu-nano':
            from chatterbox.tts_turbo import ChatterboxTurboTTS, punc_norm
            imported = time.monotonic()
            model = ChatterboxTurboTTS.from_local(model_path, device='cpu', nano=True)
            def generate(text, stream=False):
                with torch.inference_mode():
                    yield model.generate(text).detach().cpu().float().numpy().reshape(-1)
            normalize = punc_norm
            rate = model.sr
        else:
            raise ValueError('unsupported backend: ' + backend)
        modules = [model] if hasattr(model, 'parameters') else [model.t3, model.s3gen, model.ve]
        parameter_dtypes = dict(Counter(str(value.dtype) for module in modules for value in module.parameters()))
    versions = {}
    for name in ['mlx-audio', 'mlx', 'mlx-metal', 'torch', 'kokoro', 'misaki',
                 'spacy', 'en-core-web-sm', 'numpy', 'chatterbox-tts', 'transformers']:
        try:
            versions[name] = importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError:
            pass
    return generate, normalize, rate, mx, imported, versions, parameter_dtypes


def worker(args):
    boot = time.monotonic()
    manifest = json.loads(args.manifest.read_text())
    candidate = manifest['candidates'][args.candidate]
    os.environ.update(HF_HUB_OFFLINE='1', TRANSFORMERS_OFFLINE='1',
                      TOKENIZERS_PARALLELISM='false', OMP_NUM_THREADS='4',
                      MKL_NUM_THREADS='4', PYTHONDONTWRITEBYTECODE='1')
    result = dict(candidate=args.candidate, mode=args.mode, pid=os.getpid(),
                  workerBootMonotonic=boot, runs=[], status='running')
    result_path = args.output / (args.label + '.json')
    peak = dict(resident=0, footprint=0)
    readings = []
    stop = threading.Event()
    def sample():
        while not stop.is_set():
            try:
                current = process_memory()
                for key, value in current.items():
                    peak[key] = max(peak[key], value)
                readings.append(dict(monotonicSeconds=time.monotonic(), **current))
            except Exception as exc:
                readings.append(dict(error=type(exc).__name__))
            stop.wait(.01)
    thread = threading.Thread(target=sample, daemon=True)
    thread.start()
    try:
        # Library progress must not pollute the machine-readable result.
        sys.stdout = sys.stderr
        generate, normalize, rate, mx, imported, versions, parameter_dtypes = load_backend(candidate)
        ready = time.monotonic()
        result.update(importSeconds=imported - boot, readinessSeconds=ready - imported,
                      workerReadySeconds=ready - boot, readyMonotonic=ready,
                      loadedMemoryBytes=process_memory(), versions=versions,
                      sampleRate=rate)
        result['modelParameterDtypes'] = parameter_dtypes
        result['parameterDtypeRequested'] = candidate.get('parameterDtype')
        result['cacheLimitBytes'] = candidate.get('cacheLimitBytes')
        result_path.write_text(json.dumps(result, indent=2))
        import numpy as np
        sequence = ([('plain', False)] if args.mode == 'cold' else
                    [(p, True) for p in ['plain', 'expressive']] +
                    [(p, False) for _ in range(5) for p in ['plain', 'expressive']])
        if args.mode == 'stream':
            sequence = [(p, i == 0) for i in range(2) for p in ['plain', 'expressive']]
        if args.mode == 'tags':
            sequence = [('tags', False)]
        for index, (paragraph, priming) in enumerate(sequence):
            seed = 123 + index
            np.random.seed(seed)
            if mx:
                mx.random.seed(seed)
                mx.reset_peak_memory()
            else:
                import torch
                torch.manual_seed(seed)
            start = time.monotonic()
            run = dict(paragraph=paragraph, priming=priming, seed=seed,
                       startMonotonic=start, chunks=[], phrases=[])
            result['runs'].append(run)
            filename = f'{args.label}-{index:02d}-{paragraph}.wav'
            wav = FloatWave(args.output / filename, rate)
            max_abs = 0.0
            outside = 0
            previous_end_sample = None
            try:
                for phrase_index, phrase in enumerate(manifest['phrases'][paragraph]):
                    text = normalize(phrase['inferenceText'])
                    if not text or len(text) > 120:
                        raise ValueError('normalized model input exceeds 120 scalars')
                    phrase_start = time.monotonic()
                    phrase_log = dict(index=phrase_index, startSeconds=phrase_start - start,
                                      inputScalars=len(text), chunks=0)
                    run['phrases'].append(phrase_log)
                    iterator = iter(generate(text, stream=args.mode == 'stream'))
                    while True:
                        requested = time.monotonic()
                        try:
                            audio = next(iterator)
                        except StopIteration:
                            break
                        received = time.monotonic()
                        if audio.ndim != 1 or not audio.size or not np.isfinite(audio).all():
                            raise ValueError('invalid or nonfinite audio')
                        jump = (abs(float(audio[0]) - previous_end_sample)
                                if previous_end_sample is not None else None)
                        previous_end_sample = float(audio[-1])
                        max_abs = max(max_abs, float(np.max(np.abs(audio))))
                        outside += int(np.count_nonzero(np.abs(audio) > 1))
                        run['chunks'].append(dict(phrase=phrase_index,
                            receivedSeconds=received - start,
                            generateWaitSeconds=received - requested,
                            audioSeconds=audio.size / rate, frames=int(audio.size),
                            joinAmplitudeJump=jump))
                        phrase_log['chunks'] += 1
                        wav.append(audio)
                    phrase_log['elapsedSeconds'] = time.monotonic() - phrase_start
                    if not phrase_log['chunks']:
                        raise ValueError('phrase produced no audio')
            finally:
                wav.close()
            elapsed = time.monotonic() - start
            run.update(file=filename, generationSeconds=elapsed,
                       firstAudioSeconds=run['chunks'][0]['receivedSeconds'],
                       audioSeconds=wav.frames / rate, rtf=elapsed / (wav.frames / rate),
                       maxAbs=max_abs, samplesOutsideUnitRange=outside,
                       postRunMemoryBytes=process_memory())
            run['productionTimeline'] = chunk_timeline(run['chunks'])
            if mx:
                mx.synchronize()
                run['mlxAllocatorBytes'] = dict(peak=mx.get_peak_memory(),
                    active=mx.get_active_memory(), cache=mx.get_cache_memory())
            result_path.write_text(json.dumps(result, indent=2))
        result['status'] = 'passed'
    except Exception:
        result['status'] = 'failed'
        result['error'] = traceback.format_exc()
        traceback.print_exc()
    finally:
        stop.set()
        thread.join()
        result['peakSampledBytes'] = peak
        result['memorySampleIntervalSeconds'] = .01
        result['memoryReadErrors'] = sum('error' in reading for reading in readings)
        result['exitMonotonic'] = time.monotonic()
        (args.output / (args.label + '-memory.json')).write_text(json.dumps(readings))
        result_path.write_text(json.dumps(result, indent=2))
    return 0 if result['status'] == 'passed' else 1


def run_process(args, candidate, mode, label, config):
    start = time.monotonic()
    samples = [pressure('before', start)]
    stop = threading.Event()
    def monitor():
        while not stop.wait(1):
            samples.append(pressure('running', start))
    thread = threading.Thread(target=monitor, daemon=True)
    thread.start()
    command = [config['python'], str(Path(__file__).resolve()), '--worker',
               '--manifest', str(args.manifest.resolve()), '--output', str(args.output.resolve()),
               '--candidate', candidate, '--mode', mode, '--label', label]
    code = None
    failure = None
    with (args.output / (label + '.log')).open('w') as log:
        launched = time.monotonic()
        process = subprocess.Popen(command, stdout=log, stderr=log, start_new_session=True)
        try:
            code = process.wait(timeout=600)
        except BaseException as exc:
            failure = type(exc).__name__
            os.killpg(process.pid, signal.SIGTERM)
            try:
                code = process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                code = process.wait()
            if isinstance(exc, KeyboardInterrupt):
                raise
        finally:
            stop.set()
            thread.join()
            samples.append(pressure('exited', start))
            try:
                time.sleep(3)
                samples.append(pressure('after3s', start))
            except KeyboardInterrupt:
                failure = failure or 'KeyboardInterruptDuringRecovery'
                raise
            finally:
                record = dict(candidate=candidate, mode=mode, launchMonotonic=launched,
                              childPID=process.pid, returncode=code, failure=failure,
                              childReaped=process.returncode is not None,
                              pressureIntervalSeconds=1, samples=samples)
                (args.output / (label + '-pressure.json')).write_text(json.dumps(record, indent=2))
    print(label, 'exit', code, flush=True)
    return code


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--manifest', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--candidate')
    parser.add_argument('--worker', action='store_true')
    parser.add_argument('--mode', choices=['cold', 'warm', 'stream', 'tags'], default='warm')
    parser.add_argument('--label', default='sample')
    parser.add_argument('--smoke', action='store_true', help='One cold process per candidate only')
    parser.add_argument('--summarize', action='store_true', help='Summarize existing output only')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    if args.summarize:
        summarize(args.output)
        return 0
    if args.worker:
        return worker(args)
    manifest = json.loads(args.manifest.read_text())
    candidates = ([args.candidate] if args.candidate else list(manifest['candidates']))
    failures = []
    for candidate in candidates:
        config = manifest['candidates'][candidate]
        modes = [('cold', f'cold-{i + 1}') for i in range(1 if args.smoke else 3)]
        if not args.smoke:
            modes.append(('warm', 'warm'))
            if config.get('nativeStreaming'):
                modes.append(('stream', 'stream'))
            if config['backend'] == 'cpu-nano':
                modes.append(('tags', 'tags'))
        for mode, suffix in modes:
            label = candidate + '-' + suffix
            if run_process(args, candidate, mode, label, config):
                failures.append(label)
                break  # Keep failed/incomplete samples; do not replay automatically.
    (args.output / 'controller-result.json').write_text(json.dumps(dict(failures=failures), indent=2))
    summarize(args.output)
    return bool(failures)


if __name__ == '__main__':
    raise SystemExit(main())
