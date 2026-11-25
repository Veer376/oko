#!/usr/bin/env python3
"""Renders Oko's six E-major-pentatonic sound cues as 48 kHz mono 16-bit PCM WAV files
into Resources/Sounds/, matching the recipes in docs/oko-alive/canvas-look.md and
Design/present/canvas/studies/sound/sound.js."""

from __future__ import annotations

import json
import math
import struct
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOUNDS_DIR = ROOT / "Resources" / "Sounds"
SAMPLE_RATE = 48000
H2_GAIN = 10 ** (-14.0 / 20.0)
H3_GAIN = 10 ** (-22.0 / 20.0)


def db_to_gain(db: float) -> float:
    return 10.0 ** (db / 20.0)


def biquad_filter(samples: list[float], kind: str, freq: float, q: float = 0.70710678) -> list[float]:
    w0 = 2.0 * math.pi * freq / SAMPLE_RATE
    cos_w0 = math.cos(w0)
    sin_w0 = math.sin(w0)
    alpha = sin_w0 / (2.0 * q)
    if kind == "lowpass":
        b0 = (1.0 - cos_w0) / 2.0
        b1 = 1.0 - cos_w0
        b2 = (1.0 - cos_w0) / 2.0
        a0 = 1.0 + alpha
        a1 = -2.0 * cos_w0
        a2 = 1.0 - alpha
    elif kind == "bandpass":
        b0 = alpha
        b1 = 0.0
        b2 = -alpha
        a0 = 1.0 + alpha
        a1 = -2.0 * cos_w0
        a2 = 1.0 - alpha
    else:
        raise ValueError(kind)
    b0 /= a0; b1 /= a0; b2 /= a0; a1 /= a0; a2 /= a0
    out = [0.0] * len(samples)
    x1 = x2 = y1 = y2 = 0.0
    for i, x0 in enumerate(samples):
        y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        out[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return out


def make_noise(n: int, seed: int) -> list[float]:
    s = seed & 0xFFFFFFFF
    out = [0.0] * n
    for i in range(n):
        s = (1664525 * s + 1013904223) & 0xFFFFFFFF
        out[i] = (s / 2147483648.0) - 1.0
    return out


def add_tone(
    buf: list[float],
    freq: float,
    start_s: float,
    attack_s: float,
    tau_s: float,
    dur_s: float,
    end_freq: float | None = None,
    glide_s: float = 0.0,
) -> None:
    n_total = len(buf)
    i_start = int(round(start_s * SAMPLE_RATE))
    i_end = min(n_total, int(round((start_s + dur_s) * SAMPLE_RATE)))
    fade_s = 0.008
    phase = [0.0, 0.0, 0.0]
    harmonics = ((1.0, 1.0), (2.0, H2_GAIN), (3.0, H3_GAIN))
    for i in range(i_start, i_end):
        t = (i - i_start) / SAMPLE_RATE
        if t < attack_s:
            env = t / max(attack_s, 1e-6)
        else:
            env = math.exp(-(t - attack_s) / tau_s)
        rem = dur_s - t
        if rem < fade_s:
            env *= max(0.0, rem / fade_s)
        if end_freq is not None and glide_s > 0.0:
            frac = min(1.0, t / glide_s)
            f_now = freq * ((end_freq / freq) ** frac)
        else:
            f_now = freq
        val = 0.0
        for idx, (mult, amp) in enumerate(harmonics):
            phase[idx] += 2.0 * math.pi * (f_now * mult) / SAMPLE_RATE
            val += amp * math.sin(phase[idx])
        buf[i] += val * env


def render_cue(name: str, length_ms: int, target_peak_db: float) -> dict:
    n = int(round((length_ms / 1000.0) * SAMPLE_RATE))
    dur = length_ms / 1000.0
    tones = [0.0] * n
    extra = [0.0] * n

    if name == "canvasOpen":
        add_tone(tones, 659.3, 0.0, 0.006, 0.090, dur)
        add_tone(tones, 987.8, 0.045, 0.006, 0.090, dur - 0.045)
        tones = biquad_filter(tones, "lowpass", 6000.0)
        breath = biquad_filter(make_noise(n, 101), "bandpass", 2500.0, q=0.8)
        breath_gain = db_to_gain(-8.0)  # -30 dBFS when cue peaks at -22 dBFS
        for i in range(n):
            t = i / SAMPLE_RATE
            if t <= 0.080:
                g = (t / 0.080) * breath_gain
            elif t <= 0.200:
                g = breath_gain * math.exp(-((t - 0.080) / 0.040))
            else:
                g = 0.0
            extra[i] = breath[i] * g
    elif name == "canvasClose":
        add_tone(tones, 987.8, 0.0, 0.006, 0.070, dur)
        add_tone(tones, 659.3, 0.040, 0.006, 0.070, dur - 0.040)
        tones = biquad_filter(tones, "lowpass", 6000.0)
    elif name == "markLand":
        add_tone(tones, 1661.0, 0.0, 0.002, 0.045, dur, end_freq=1661.0 * 0.96, glide_s=0.030)
        tones = biquad_filter(tones, "lowpass", 6000.0)
        click_n = int(round(0.005 * SAMPLE_RATE))
        click = make_noise(click_n, 202)
        click_gain = db_to_gain(-12.0)  # -36 dBFS when cue peaks at -24 dBFS
        for i in range(click_n):
            extra[i] = click[i] * click_gain * (1.0 - i / max(1, click_n))
    elif name == "listenStart":
        add_tone(tones, 659.3, 0.0, 0.006, 0.080, dur, end_freq=830.6, glide_s=0.070)
        tones = biquad_filter(tones, "lowpass", 6000.0)
    elif name == "listenEnd":
        add_tone(tones, 830.6, 0.0, 0.006, 0.080, dur, end_freq=659.3, glide_s=0.070)
        tones = biquad_filter(tones, "lowpass", 6000.0)
    elif name == "listenCancel":
        add_tone(tones, 493.88, 0.0, 0.006, 0.060, dur)
        add_tone(tones, 415.30, 0.050, 0.006, 0.060, dur - 0.050)
        tones = biquad_filter(tones, "lowpass", 2000.0)
    else:
        raise ValueError(name)

    samples = [tones[i] + extra[i] for i in range(n)]
    peak = max((abs(x) for x in samples), default=0.0)
    scale = db_to_gain(target_peak_db) / peak if peak > 0 else 1.0
    pcm = []
    q_peak = 0.0
    for x in samples:
        v = max(-1.0, min(1.0, x * scale))
        iv = int(round(v * 32767.0))
        pcm.append(iv)
        q_peak = max(q_peak, abs(iv) / 32768.0)

    SOUNDS_DIR.mkdir(parents=True, exist_ok=True)
    out_path = SOUNDS_DIR / f"{name}.wav"
    with wave.open(str(out_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        wf.writeframes(struct.pack(f"<{len(pcm)}h", *pcm))

    measured_db = 20.0 * math.log10(q_peak) if q_peak > 0 else -120.0
    measured_ms = len(pcm) / SAMPLE_RATE * 1000.0
    size_bytes = out_path.stat().st_size
    return {
        "cue": name,
        "file": f"Resources/Sounds/{name}.wav",
        "targetPeakDb": target_peak_db,
        "measuredPeakDb": round(measured_db, 2),
        "peakDiffDb": round(abs(measured_db - target_peak_db), 2),
        "targetMs": length_ms,
        "measuredMs": round(measured_ms, 1),
        "lengthDiffMs": round(abs(measured_ms - length_ms), 1),
        "bytes": size_bytes,
        "under30KB": size_bytes < 30720,
    }


def main() -> None:
    specs = [
        ("canvasOpen", 300, -22.0),
        ("canvasClose", 220, -26.0),
        ("markLand", 140, -24.0),
        ("listenStart", 180, -24.0),
        ("listenEnd", 180, -24.0),
        ("listenCancel", 200, -26.0),
    ]
    results = [render_cue(name, ms, peak) for name, ms, peak in specs]
    out_dir = ROOT / "evaluations" / "2026-11-25-canvas-look" / "slice3"
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "exported-cues.json").write_text(json.dumps(results, indent=2) + "\n")
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
