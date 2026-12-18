"""'Hey Oko' with sherpa-onnx's open-vocabulary keyword spotter (zipformer, 3.3M params, CPU).

The wake phrase is given as text (BPE tokens), so no training is needed:
  "▁HE Y ▁O K O" and two other spellings of how people say "Oko", all labelled HEY_OKO.

  clip (with 0.5 s silence each side) ─▶ 100 ms chunks ─▶ spotter ─▶ HEY_OKO at time t, or nothing

Positives: 32 "Hey Oko" clips. Negatives: 64 near-misses + 18 ordinary requests.
Sweeps the trigger threshold and boosting score. Also reports CPU time per second of audio.
Usage: python3 wake_kws.py  (run from the evaluation folder) -> results/wake-kws.md
"""

import json
import pathlib
import time

import numpy as np
import sherpa_onnx
import soundfile as sf

ROOT = pathlib.Path(__file__).resolve().parent.parent
M = ROOT / "models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
KEYWORDS = ["▁HE Y ▁O K O @HEY_OKO", "▁HE Y ▁OH ▁K O @HEY_OKO", "▁HE Y ▁OH K O @HEY_OKO"]
manifest = json.load(open(ROOT / "audio/manifest.json"))
clips = [c for c in manifest if c["set"] == "wake"] + [dict(c, wake="request") for c in manifest if c["set"] == "utterance"]
pad = np.zeros(8000, dtype=np.float32)


def spotter(threshold, score):
    kw = ROOT / "results/kws-keywords.txt"
    kw.write_text("\n".join(KEYWORDS) + "\n")
    return sherpa_onnx.KeywordSpotter(
        tokens=str(M / "tokens.txt"),
        encoder=str(M / "encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx"),
        decoder=str(M / "decoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx"),
        joiner=str(M / "joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx"),
        keywords_file=str(kw), num_threads=1, keywords_threshold=threshold, keywords_score=score)


def run(kws, clip):
    audio, rate = sf.read(ROOT / "audio" / clip["file"], dtype="float32")
    audio = np.concatenate([pad, audio, pad])
    s = kws.create_stream()
    hit, cpu = None, 0.0
    for i in range(0, len(audio), 1600):
        t0 = time.perf_counter()
        s.accept_waveform(rate, audio[i:i + 1600])
        while kws.is_ready(s):
            kws.decode_stream(s)
            if kws.get_result(s) and hit is None:
                hit = (i + 1600) / rate - 0.5
                kws.reset_stream(s)
        cpu += time.perf_counter() - t0
    return hit, cpu, len(audio) / rate


lines = ["### 'Hey Oko' with sherpa-onnx keyword spotting (3.3M model, int8, 1 CPU thread)", "",
         "| Threshold | Boost | Caught (of 32) | False wakes on near-misses (of 64) | False wakes on requests (of 18) | CPU per audio second |",
         "|---:|---:|---:|---:|---:|---:|"]
misses = {}
for threshold in (0.1, 0.15, 0.2, 0.25, 0.35):
    for score in (1.0, 2.0):
        kws = spotter(threshold, score)
        tp = fp_near = fp_req = 0
        cpu = audio_s = 0.0
        missed, false = [], []
        for c in clips:
            hit, c_cpu, c_len = run(kws, c)
            cpu += c_cpu
            audio_s += c_len
            if c["wake"] == "positive":
                tp += hit is not None
                if hit is None:
                    missed.append(f"{c['voice']}: {c['text']}")
            elif hit is not None:
                false.append(f"{c['voice']}: {c['text']}")
                fp_near += c["wake"] == "negative"
                fp_req += c["wake"] == "request"
        misses[(threshold, score)] = (missed, false)
        lines.append(f"| {threshold} | {score} | {tp}/32 | {fp_near}/64 | {fp_req}/18 | {1000 * cpu / audio_s:.1f} ms |")
        print(lines[-1], flush=True)

best = max(misses, key=lambda k: (32 - len(misses[k][0])) - 3 * len(misses[k][1]))
lines += ["", f"Best trade-off above (threshold {best[0]}, boost {best[1]}):",
          "- missed: " + ("; ".join(misses[best][0]) or "none"),
          "- false wakes: " + ("; ".join(misses[best][1]) or "none")]
(ROOT / "results/wake-kws.md").write_text("\n".join(lines) + "\n")
print("\n".join(lines[-3:]))
