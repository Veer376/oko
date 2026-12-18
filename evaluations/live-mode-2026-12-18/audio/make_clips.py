"""Synthesise the test recordings with macOS `say` (16 kHz mono WAV).

  utterances/  requests, some with a mid-sentence pause ([[slnc ms]]), in 3 accents,
               for live transcription, VAD and end-of-turn tests
  wake/        "Hey Oko" lines (positive) and near-misses (negative), in 8 voices

Every clip gets 1.5 s of silence after the last word so end-of-speech can be timed.
manifest.json records text, labels, and where speech really ends (from the samples).
Synthetic speech has cleaner timing than a person, so results here are a first pass only.
"""

import json
import pathlib
import subprocess
import wave

import array

HERE = pathlib.Path(__file__).parent
TAIL = "[[slnc 1500]]"

UTTERANCES = [
    ("weather", "What's the weather like in Bangalore today?", None),
    ("email-pause", "Can you write an email to my manager saying that [[slnc 1500]] I will be late tomorrow "
                    "because of a doctor's appointment.", 1.5),
    ("search-pause", "Open Safari and search for [[slnc 2000]] the best ramen places near me.", 2.0),
    ("timer-pause", "Set a timer for ten [[slnc 1200]] minutes.", 1.2),
    ("two-questions", "I have two questions. [[slnc 1500]] First, what time is it in Tokyo? "
                      "Second, what's the exchange rate for the yen?", 1.5),
    ("spreadsheet", "So I opened the spreadsheet my colleague sent, and the totals in column F don't match "
                    "the sum of the rows. Can you find which rows are wrong?", None),
]
UTTERANCE_VOICES = ["Samantha", "Daniel", "Rishi"]

WAKE_POSITIVE = ["Hey Oko, what time is it?", "Hey Oko.", "Hey Oko, open my calendar.", "Hey, Oko, read this page."]
WAKE_NEGATIVE = ["Hey, okay, what time is it?", "Hey Coco, come here.", "OK go, let's start.",
                 "Hey Otto, how are you?", "The okra is ready.", "Hey, look at this.",
                 "Okay, so what's next?", "I need to call Yoko tomorrow."]
WAKE_VOICES = ["Samantha", "Daniel", "Rishi", "Aman", "Tara", "Karen", "Tessa", "Reed"]


def render(text, voice, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["say", "-v", voice, "-o", str(path), "--file-format=WAVE",
                    "--data-format=LEI16@16000", f"{text} {TAIL}"], check=True)
    with wave.open(str(path)) as w:
        n, rate = w.getnframes(), w.getframerate()
        samples = array.array("h", w.readframes(n))
    loud = [i for i, s in enumerate(samples) if abs(s) > 300]
    return {"duration": n / rate, "speech_start": loud[0] / rate, "speech_end": loud[-1] / rate}


def main():
    manifest = []
    for key, text, pause in UTTERANCES:
        for v in UTTERANCE_VOICES:
            p = HERE / "utterances" / f"{key}-{v.lower()}.wav"
            info = render(text, v, p)
            manifest.append({"file": str(p.relative_to(HERE)), "set": "utterance", "voice": v,
                             "text": text.replace("[[slnc 1500]] ", "").replace("[[slnc 2000]] ", "")
                             .replace("[[slnc 1200]] ", ""), "mid_pause": pause, **info})
    for label, lines in (("positive", WAKE_POSITIVE), ("negative", WAKE_NEGATIVE)):
        for i, text in enumerate(lines):
            for v in WAKE_VOICES:
                p = HERE / "wake" / f"{label}-{i}-{v.lower()}.wav"
                info = render(text, v, p)
                manifest.append({"file": str(p.relative_to(HERE)), "set": "wake", "wake": label,
                                 "voice": v, "text": text, "mid_pause": None, **info})
    (HERE / "manifest.json").write_text(json.dumps(manifest, indent=1))
    print(len(manifest), "clips")


if __name__ == "__main__":
    main()
