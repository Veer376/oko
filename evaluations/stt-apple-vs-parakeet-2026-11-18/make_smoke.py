"""Synthesize plumbing-check clips with macOS `say`. Too clean to judge accuracy.

usage: python3 make_smoke.py OUT_DIR
Writes <voice>-<id>.wav (16 kHz mono 16-bit, with push-to-talk lead/tail silence)
and references.tsv for every prompt in prompts.tsv.
"""

from pathlib import Path
import subprocess
import sys
import tempfile
import wave

HERE = Path(__file__).resolve().parent
VOICES = {"us": "Samantha (English (US))", "in": "Rishi (English (India))"}
LEAD_FRAMES, TAIL_FRAMES = 4_800, 6_400  # 300 ms before speech, 400 ms after


def prompts():
    rows = (HERE / "prompts.tsv").read_text().splitlines()[1:]
    return [row.split("\t") for row in rows if row.strip()]


def synthesize(text, voice, target):
    with tempfile.TemporaryDirectory() as scratch:
        aiff, raw = Path(scratch) / "say.aiff", Path(scratch) / "say.wav"
        subprocess.run(["/usr/bin/say", "-v", voice, "-o", str(aiff), text], check=True, timeout=30)
        subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", str(aiff), str(raw)],
                       check=True, timeout=30)
        with wave.open(str(raw)) as source:
            assert (source.getframerate(), source.getnchannels(), source.getsampwidth()) == (16000, 1, 2)
            speech = source.readframes(source.getnframes())
    with wave.open(str(target), "wb") as output:
        output.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        output.writeframes(b"\0\0" * LEAD_FRAMES + speech + b"\0\0" * TAIL_FRAMES)


def main(out):
    out.mkdir(parents=True, exist_ok=True)
    references = ["id\ttext\tterms"]
    for key, voice in VOICES.items():
        for clip_id, text, terms in prompts():
            name = f"{key}-{clip_id}"
            synthesize(text, voice, out / f"{name}.wav")
            references.append("\t".join([name, text, terms]))
    (out / "references.tsv").write_text("\n".join(references) + "\n")
    print(f"{len(references) - 1} clips in {out}")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
