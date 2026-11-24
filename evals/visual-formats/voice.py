#!/usr/bin/env python3
"""Speaks every answer of a run with Oko's local Phonon voice, so the viewer plays it at its real pace.

    python3 evals/visual-formats/voice.py runs/<date>-<name>

`run.py run` calls this when the jobs finish; run it yourself for an older run. It skips sentences
already spoken, so it is cheap to run again.

    answers/*.json ──► timeline.js speech ──► unique sentences ──► PhononWorker ──► voice/<hash>.m4a
                       (the sentences the viewer plays:        (one process,     voice/index.json
                        prose and say() text, in order)         24 kHz PCM)       { "<sentence>": { "file", "seconds" } }

The viewer times each sentence by its clip's length instead of the words ÷ 2.5 estimate, and plays
the clip when the sentence starts. The worker and model are the installed Oko's:
/Applications/Oko.app/Contents/Helpers/PhononWorker.app and ~/Library/Application Support/Oko/VoiceModels/phonon/.
OKO_PHONON_WORKER and OKO_PHONON_MODEL override them.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EVAL = Path(__file__).resolve().parent
TIMELINE = ROOT / "Design" / "present" / "canvas" / "timeline.js"
RATE = 24_000

# Prints {answer file: [sentence, …]} for the answers named on the command line.
SENTENCES_JS = """
import { readFileSync } from 'node:fs';
import { basename } from 'node:path';
const { buildTimeline } = await import(process.argv[1]);
const out = {};
for (const f of process.argv.slice(2)) out[basename(f)] = buildTimeline(JSON.parse(readFileSync(f, 'utf8'))).speech.map((s) => s.text);
process.stdout.write(JSON.stringify(out));
"""


def phonon() -> tuple[str, str]:
    worker = os.environ.get("OKO_PHONON_WORKER", "/Applications/Oko.app/Contents/Helpers/PhononWorker.app/Contents/MacOS/PhononWorker")
    model = os.environ.get("OKO_PHONON_MODEL")
    if not model:
        packs = json.loads((ROOT / "Resources" / "VoiceModels.json").read_text(encoding="utf-8"))["packs"]
        pack = next(p for p in packs if p["id"] == "phonon")
        model = str(Path.home() / "Library/Application Support/Oko/VoiceModels/phonon" / f"{pack['revision']}-{pack['voice']}")
    if not os.access(worker, os.X_OK):
        sys.exit(f"No Phonon worker at {worker}. Install Oko, or set OKO_PHONON_WORKER.")
    if not Path(model).is_dir():
        sys.exit(f"No Phonon model at {model}. Turn on Oko's local voice once, or set OKO_PHONON_MODEL.")
    return worker, model


def sentences(answers: list[Path]) -> dict[str, list[str]]:
    out = subprocess.run(["node", "--input-type=module", "-e", SENTENCES_JS, str(TIMELINE), *map(str, answers)],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def speak(run_dir: Path) -> int:
    answers = sorted((run_dir / "answers").glob("*.json"))
    if not answers:
        print(f"{run_dir.name}: no answers to speak.")
        return 0
    voice = run_dir / "voice"
    voice.mkdir(exist_ok=True)
    index_path = voice / "index.json"
    index = json.loads(index_path.read_text(encoding="utf-8")) if index_path.is_file() else {}
    wanted = sorted({t for texts in sentences(answers).values() for t in texts if t.strip()})
    todo = [t for t in wanted if t not in index or not (voice / index[t]["file"]).is_file()]
    print(f"{run_dir.name}: {len(wanted)} sentences, {len(todo)} to speak.")
    if not todo:
        return 0

    worker, model = phonon()
    proc = subprocess.Popen([worker, model, "default"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True, bufsize=1)
    assert proc.stdin and proc.stdout
    if json.loads(proc.stdout.readline() or "{}").get("type") != "ready":
        sys.exit("The Phonon worker didn't start.")
    failed = 0
    try:
        with tempfile.TemporaryDirectory() as tmp:
            for n, text in enumerate(todo, 1):
                proc.stdin.write(json.dumps({"id": str(n), "text": text}) + "\n")
                pcm = bytearray()
                while True:
                    event = json.loads(proc.stdout.readline() or '{"type":"error","reason":"exit"}')
                    if event["type"] == "audio":
                        pcm += base64.b64decode(event["pcm"])
                    elif event["type"] == "done":
                        break
                    else:
                        pcm = None
                        break
                if not pcm:
                    failed += 1
                    continue
                name = hashlib.sha1(text.encode("utf-8")).hexdigest()[:16] + ".m4a"
                wav = Path(tmp) / "s.wav"
                with wave.open(str(wav), "wb") as w:
                    w.setnchannels(1)
                    w.setsampwidth(2)
                    w.setframerate(RATE)
                    w.writeframes(bytes(pcm))
                subprocess.run(["afconvert", str(wav), str(voice / name), "-f", "m4af", "-d", "aac", "-b", "40000"],
                               check=True, capture_output=True)
                index[text] = {"file": name, "seconds": round(len(pcm) / 2 / RATE, 3)}
                if n % 50 == 0:
                    print(f"  {n}/{len(todo)}")
    finally:
        proc.stdin.close()
        proc.wait(timeout=10)
        index_path.write_text(json.dumps(dict(sorted(index.items())), indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"{run_dir.name}: spoke {len(todo) - failed}" + (f", {failed} failed" if failed else "") + f"; voice/ is ready.")
    return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("run_dir", nargs="+", help="runs/<date>-<name>")
    args = parser.parse_args()
    code = 0
    for d in args.run_dir:
        path = Path(d) if Path(d).is_absolute() or Path(d).exists() else EVAL / d
        code |= speak(path.resolve())
    return code


if __name__ == "__main__":
    sys.exit(main())
