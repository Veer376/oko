"""Build deterministic file-only fixtures for the context boosting comparison."""

import hashlib
import io
import json
from pathlib import Path
import random
import struct
import subprocess
import sys
import tarfile
import wave


HINTS = {
    "yes-no": ["yes", "no"],
    "send-card": ["send it", "don't send it"],
    "dictionary": ["Aryaveer", "Abhishek", "Aarav", "Saurabh", "Priyanka", "Ananya"],
    "editor": ["gnaw", "bade", "quay", "eaves"],
    "apps": ["Codex", "Xcode", "Oko", "Qwen", "Tuist", "SwiftPM", "Parakeet"],
    "read-speech": ["Solanki", "Quilter", "Birkett Foster", "Chandra Shekhar"],
}
SCREEN = """Gmail, Google Drive, Finder, Obsidian, Figma, Anthropic, Linear, GitHub, Slack,
Chrome, Safari, Homebrew, Kubernetes, Supabase, PostgreSQL, Cloudflare, Vercel,
WhisperKit, Claude, OpenAI, Hugging Face, Sora, EMEA, Maya, Astra, Nuxt, Svelte,
Tailwind, SwiftUI, AppKit, Core ML, NeMo, FluidAudio, Notion, TailScale, launch,
push changes, ship it, save draft, retention, unblock, send the draft, queue,
reply all, edits, review, status, permission, focus, follow up, preferences"""
VOICES = [
    ("Rishi", 170), ("Tara (English (India))", 185),
    ("Samantha (English (US))", 175), ("Daniel (English (UK))", 200),
]
# Scope, expected transcript, exact target span, optional TTS pronunciation input.
PROMPTS = [
    ("yes-no", "Yes.", "yes", None),
    ("yes-no", "Yes, that's right.", "yes", None),
    ("yes-no", "No.", "no", None),
    ("yes-no", "No, please wait.", "no", None),
    ("yes-no", "Take a guess.", None, None),
    ("yes-no", "Jess is here.", None, None),
    ("send-card", "Send it.", "send it", None),
    ("send-card", "Yes, send it now.", "send it", None),
    ("send-card", "Don't send it.", "don't send it", None),
    ("send-card", "No, don't send it.", "don't send it", None),
    ("send-card", "Wait, don't send it until tomorrow.", "don't send it", None),
    ("send-card", "End it here.", None, None),
    ("send-card", "Save it for later.", None, None),
    ("send-card", "Set it aside for a minute.", None, None),
    ("dictionary", "Aryaveer.", "Aryaveer", None),
    ("dictionary", "Please show this to Aryaveer.", "Aryaveer", "Please show this to Arya Veer."),
    ("dictionary", "Abhishek.", "Abhishek", None),
    ("dictionary", "Ask Abhishek to check the address.", "Abhishek", None),
    ("dictionary", "Send the draft to Saurabh.", "Saurabh", None),
    ("dictionary", "Aria is already on the list.", None, None),
    ("dictionary", "Abby checked the address.", None, None),
    ("editor", "Gnaw.", "gnaw", None),
    ("editor", "The dog will gnaw on the stick.", "gnaw", None),
    ("editor", "Bade.", "bade", None),
    ("editor", "They bade us farewell.", "bade", None),
    ("editor", "Now listen to this.", None, None),
    ("editor", "Nah, let's try it again.", None, None),
    ("editor", "Mark it as a bad example.", None, None),
    ("apps", "Open Oko and check the settings.", "Oko", "Open Oh koh and check the settings."),
    ("apps", "Open Codex and read the patch.", "Codex", None),
    ("apps", "Open Xcode and run the tests.", "Xcode", None),
    ("apps", "Compare Qwen with the other model.", "Qwen", "Compare Quinn with the other model."),
    ("apps", "Use Tuist to build the project.", "Tuist", "Use Too ist to build the project."),
    ("apps", "Twist the cap to open it.", None, None),
    ("apps", "A quick note before lunch.", None, None),
    ("apps", "I wrote the code after lunch.", None, None),
]
NOISE_PROMPTS = [0, 2, 6, 8, 11, 15, 17, 22, 24, 27, 28, 30, 33]
READ_SPEECH = [
    ("quilter", "Mister Quilter is the apostle of the middle classes, and we are glad to welcome his gospel.", "Quilter"),
    ("quilter-possessive", "Nor is mister Quilter's manner less interesting than his matter.", "Quilter's"),
    ("solanki", "Police superintendent Chandra Shekhar Solanki said the accused appeared in court with covered faces.", "Solanki"),
]


def write_wav(path, samples):
    with wave.open(str(path), "wb") as output:
        output.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        output.writeframes(struct.pack(f"<{len(samples)}h", *samples))


def clipped_noise(path, target, seed):
    with wave.open(str(path)) as source:
        n = source.getnframes()
        samples = struct.unpack(f"<{n}h", source.readframes(n))
    rng = random.Random(seed)
    noise = [rng.gauss(0, 1) for _ in samples]
    scale = (sum(x*x for x in samples) / sum(y*y for y in noise)) ** 0.5 / 10 ** (15/20)
    mixed = [x + y*scale for x, y in zip(samples, noise)]
    gain = min(1.0, 32766 / max(abs(x) for x in mixed))
    write_wav(target, [round(x*gain) for x in mixed])


def synthesize(directory):
    audio = directory / "audio"
    audio.mkdir(parents=True, exist_ok=True)
    for i, (voice, rate) in enumerate(VOICES):
        for j, (_, ref, _, alternate) in enumerate(PROMPTS):
            key = f"tts-{i}-{j:02d}"
            wav = audio / f"{key}.wav"
            aiff = wav.with_suffix(".aiff")
            subprocess.run(["/usr/bin/say", "-v", voice, "-r", str(rate), "-o", str(aiff),
                            alternate or ref], check=True, timeout=15)
            if aiff.stat().st_size <= 4096:
                raise RuntimeError(f"Empty synthesis for {voice}: {key}")
            subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1",
                            str(aiff), str(wav)], check=True, timeout=15)
            with wave.open(str(wav)) as f:
                assert (f.getframerate(), f.getnchannels(), f.getsampwidth()) == (16000, 1, 2), key
                n = f.getnframes()
                samples = struct.unpack(f"<{n}h", f.readframes(n))
                assert n > 0 and max(abs(x) for x in samples) > 100, key
            if n < 4800:
                write_wav(wav, (*samples, *([0] * (4800 - n))))
            aiff.unlink()
            if j in NOISE_PROMPTS:
                clipped_noise(wav, audio / f"noise-{i}-{j:02d}.wav", 1000*i + j)
        print(f"Generated {voice}: {len(PROMPTS)} clean + {len(NOISE_PROMPTS)} noisy", flush=True)


def corpus(directory, archive, human_fixtures):
    audio = directory / "audio"
    rows = []
    broad = list(dict.fromkeys([term for scope in HINTS.values() for term in scope]
                              + [word.strip() for word in SCREEN.split(",")]))

    def add(key, bucket, scope, reference, target, origin):
        rows.append(dict(id=key, path=str(audio / f"{key}.wav"), bucket=bucket, scope=scope,
                         reference=reference, target=target, origin=origin,
                         scoped=HINTS[scope], broad=broad))

    for i, (voice, _) in enumerate(VOICES):
        for j, (scope, ref, target, alternate) in enumerate(PROMPTS):
            origin = dict(voice=voice, text_spoken_by_tts=alternate or ref)
            add(f"tts-{i}-{j:02d}", "synthetic-clean", scope, ref, target, origin)
            if j in NOISE_PROMPTS:
                add(f"noise-{i}-{j:02d}", "synthetic-15dB", scope, ref, target, origin)

    # Select 12 distinct held-out speakers per word, without reference to ASR output.
    seen_speakers = set()
    with tarfile.open(archive) as dataset:
        members = dataset.getmembers()
        for label in ("yes", "no", "go", "stop"):
            clips = [m for m in members if m.isfile() and m.name.removeprefix("./").startswith(f"{label}/")
                     and m.name.endswith(".wav")]
            clips.sort(key=lambda m: hashlib.sha256(m.name.encode()).digest())
            selected = 0
            for m in clips:
                speaker = Path(m.name).name.split("_nohash_")[0]
                if speaker in seen_speakers:
                    continue
                data = dataset.extractfile(m).read()
                with wave.open(io.BytesIO(data)) as f:
                    if f.getnframes() < 4800:
                        continue
                    assert (f.getframerate(), f.getnchannels(), f.getsampwidth()) == (16000, 1, 2)
                seen_speakers.add(speaker)
                key = f"human-{label}-{selected:02d}"
                (audio / f"{key}.wav").write_bytes(data)
                add(key, "human-command", "yes-no", label, label if label in ("yes", "no") else None, m.name)
                selected += 1
                if selected == 12:
                    break
            assert selected == 12
    for name, reference, target in READ_SPEECH:
        (audio / f"human-{name}.wav").write_bytes((human_fixtures / f"{name}.wav").read_bytes())
        add(f"human-{name}", "human-read", "read-speech", reference, target, name)
    write_wav(audio / "silence.wav", [0]*16000)
    add("silence", "silence", "send-card", "", None, "1 second of zero PCM")

    for row in rows:
        path = Path(row["path"])
        assert path.is_file(), path
        row["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
    random.Random(88411).shuffle(rows)
    (directory / "manifest.json").write_text(json.dumps(rows, indent=2) + "\n")
    print(f"Manifest: {len(rows)} clips, {len(broad)} broad hints")


if __name__ == "__main__":
    verb, directory, *args = sys.argv[1:]
    if verb == "synthesize" and not args:
        synthesize(Path(directory))
    elif verb == "manifest" and len(args) == 2:
        corpus(Path(directory), *map(Path, args))
    else:
        raise SystemExit("usage: corpus.py synthesize TMP | manifest TMP SPEECH_COMMANDS_TGZ FLUIDAUDIO_VOCAB_FIXTURES")
