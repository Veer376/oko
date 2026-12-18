"""End-of-turn decisions at real pause points in the recordings: audio model vs text.

For each utterance clip, decision points 0.3 s into a silence:
  mid-pause point  (person will go on)   -> right answer WAIT
  end point        (person has finished) -> right answer SEND

  audio up to the point ─▶ Smart Turn v3.2 (8 MB ONNX, CPU) ─▶ P(finished) > 0.5 ?
  live transcript at the point (Apple or Parakeet, as it stood then) ─▶ turn-points.json
                                                  └▶ judged by the Apple on-device model (judge.swift)

Usage: python3 turn_points.py   (from the evaluation folder)
Writes results/smart-turn.md and turn-detection/points-{apple,parakeet}.json.
"""

import json
import pathlib
import re
import time

import numpy as np
import onnxruntime as ort
import soundfile as sf
from transformers import WhisperFeatureExtractor

ROOT = pathlib.Path(__file__).resolve().parent.parent
RATE = 16000
fx = WhisperFeatureExtractor(chunk_length=8)
so = ort.SessionOptions()
so.inter_op_num_threads = 1
so.intra_op_num_threads = 1
session = ort.InferenceSession(str(ROOT / "models/smart-turn-v3/smart-turn-v3.2-cpu.onnx"), sess_options=so)


def smart_turn(audio):
    audio = audio[-8 * RATE:]
    audio = np.pad(audio, (8 * RATE - len(audio), 0))
    feats = fx(audio, sampling_rate=RATE, return_tensors="np", padding="max_length",
               max_length=8 * RATE, truncation=True, do_normalize=True).input_features.astype(np.float32)
    t0 = time.perf_counter()
    p = session.run(None, {"input_features": feats})[0][0].item()
    return p, (time.perf_counter() - t0) * 1000


def pauses(audio, start, end, min_gap=0.8):
    """Silences of at least min_gap seconds strictly inside the speech."""
    frame = 160  # 10 ms
    loud = np.abs(audio[: len(audio) // frame * frame]).reshape(-1, frame).max(axis=1) > 0.01
    gaps, run_start = [], None
    for i, l in enumerate(loud):
        t = i * frame / RATE
        if not l and run_start is None:
            run_start = t
        elif l and run_start is not None:
            if t - run_start >= min_gap and start < run_start < end:
                gaps.append(run_start)
            run_start = None
    return gaps


def transcript_at(events, t, engine):
    text, finals = "", ""
    for e in events:
        if e["t"] > t:
            break
        if engine == "apple":
            if e["kind"] == "final":
                finals += e["text"]; text = finals
            else:
                text = finals + e["text"]
        elif e["kind"] == "partial":
            text = e["text"]
    return text.strip()


manifest = [c for c in json.load(open(ROOT / "audio/manifest.json")) if c["set"] == "utterance"]
stt = {name: {r["clip"]["file"]: r["events"] for r in json.load(open(ROOT / f"results/{file}"))}
       for name, file in (("apple", "apple-stt-utterances.json"), ("parakeet", "parakeet-eou-utterances-lead.json"))}

points, rows, ms_all = {"apple": [], "parakeet": []}, [], []
for c in manifest:
    audio, _ = sf.read(ROOT / "audio" / c["file"], dtype="float32")
    checks = [(g + 0.3, "WAIT") for g in pauses(audio, c["speech_start"], c["speech_end"])]
    checks.append((c["speech_end"] + 0.3, "SEND"))
    for t, want in checks:
        p, ms = smart_turn(audio[: int(t * RATE)])
        ms_all.append(ms)
        got = "SEND" if p > 0.5 else "WAIT"
        rows.append((c["file"].split("/")[-1], t, want, got, p))
        for engine in points:
            text = transcript_at(stt[engine][c["file"]], t, engine)
            n = len(text.split())
            points[engine].append({"id": f"{c['file'].split('/')[-1]}@{t:.2f}", "text": text, "label": want,
                                   "kind": "tough", "size": "small" if n <= 8 else "medium" if n <= 30 else "long",
                                   "style": engine, "words": n})

ok = sum(r[2] == r[3] for r in rows)
cut = sum(r[2] == "WAIT" and r[3] == "SEND" for r in rows)
late = sum(r[2] == "SEND" and r[3] == "WAIT" for r in rows)
out = ["### Smart Turn v3.2 (audio only) at real pause points", "",
       f"- Correct: **{ok}/{len(rows)}**; cut the person off: {cut}; made them wait: {late}",
       f"- Inference: median **{sorted(ms_all)[len(ms_all)//2]:.1f} ms** per check on 1 CPU thread (feature extraction not counted)",
       "", "| Clip | Point | Right answer | Smart Turn | P(finished) |", "|---|---:|---|---|---:|"]
out += [f"| {f} | {t:.2f} s | {w} | {g} | {p:.2f} |" for f, t, w, g, p in rows]
(ROOT / "results/smart-turn.md").write_text("\n".join(out) + "\n")
for engine, pts in points.items():
    (ROOT / f"turn-detection/points-{engine}.json").write_text(json.dumps(pts, indent=1))
print("\n".join(out[:5]))
