# Live mode building blocks, 18 Dec 2026

Five checks for a hands-free "live" Oko: a fast reply model, live speech-to-text, a "Hey Oko" wake word, voice activity detection, and Apple's on-device model deciding whether the person has finished speaking. All runs were on this Mac (Apple M5, 16 GB, macOS 27.0.1), on the home connection in India.

**Main limit:** every recording here is synthetic (macOS `say` voices, 3 to 8 accents). Nothing was tested with a real person, a real microphone or background noise. Timing and transcription numbers are a fair first pass. Anything that depends on intonation (Smart Turn) is not judged fairly by synthetic speech.

## The live turn, as tested

```
mic ─▶ "Hey Oko" spotter (sherpa-onnx KWS) ─▶ live transcript (Parakeet EOU 120M, every 160 ms)
                                                   │
                     pause: no new words for 0.3 s ┘
                                                   ▼
          Apple on-device judge (~0.3 s) ──┬── SEND ─▶ reply model (GPT-6.2 Sol / Sonnet 5.5, ~0.8–1.0 s to first text)
                                           └── WAIT ─▶ keep listening
```

## 1. Reply model: speed and cost

10 short spoken-style questions, each sent once to each model, alternating; one unrecorded warm-up per model; streaming; text only (no screenshot, no tools, a two-line system prompt). Script: `model-speed/bench.py`; raw: `model-speed/results.json`.

| Model (effort low) | First text, median | Fastest | Slowest | Whole reply, median | Tokens in / out | Cost per 1,000 replies |
|---|---:|---:|---:|---:|---:|---:|
| GPT-6.2 Sol | **0.79 s** | 0.64 s | 3.84 s | 2.15 s | 50 / 22 | $0.32 |
| Claude Sonnet 5.5 | **0.96 s** | 0.58 s | 1.37 s | 1.31 s | 74 / 41 | $0.56 |

- Both models cost $2 per million input tokens and $10 per million output tokens. Sonnet's price comes from Anthropic's list; GPT-6.2 Sol's comes from third-party price sites, not OpenAI's own page.
- GPT reached its first word sooner on most questions but had one 3.8 s outlier. Sonnet was steadier and finished whole replies sooner.
- Real Oko turns carry a screenshot and long instructions, so expect a slower first word and far more input tokens than this test.

## 2. Apple on-device model: send or wait?

The model gets the transcript at a pause and answers SEND or WAIT. Each call uses a new session with greedy sampling and at most 4 output tokens. Code: `turn-detection/judge.swift`; cases: `turn-detection/cases.py`, `holdout.py`; prompts: v1 in `judge.swift`, v2 (with examples) in `instructions-v2.txt`.

**Written test set:** 91 transcripts, each run twice (as written, and lowercase without punctuation), so 182 runs.

| Prompt | Correct | Obvious | Tough | Cut person off | Made them wait |
|---|---:|---:|---:|---:|---:|
| v1 | 162/182 (89%) | 97% | 80% | 15 | 5 |
| v2 (with examples) | 173/182 (95%) | 99% | 91% | 4 | 5 |

The v2 score is inflated: some of its examples are also in this test set. On **40 new tough transcripts** (80 runs) that the examples don't cover, v1 got 91% and v2 got 92%. v2 cut people off half as often (3 against 6) and made them wait more (3 against 1).

**Speed doesn't depend on length:**

| Transcript | Median | p90 |
|---|---:|---:|
| Short (≤ 8 words) | 303 ms | 324 ms |
| Medium (9–30 words) | 312 ms | 355 ms |
| Long (31+ words) | 346 ms | 354 ms |

The first call after the model has been idle took 0.8–1.0 s. Calling `prewarm()` made no difference once the model was loaded: 287 ms median without it.

**At real pauses in the recordings** (30 points: 12 mid-sentence pauses, 18 true ends), judged on the live transcript as it stood at that moment:

| Transcript fed to the judge | Prompt | Correct | Cut person off | Made them wait |
|---|---|---:|---:|---:|
| Parakeet (live) | v1 | 26/30 | 4 | 0 |
| Parakeet (live) | v2 | 24/30 | 0 | 6 |
| Apple transcriber (live) | v2 | 18/30 | 3 | 9 |

Apple's transcriber falls short here because its text runs about a second behind, so the judge reads half a sentence. It also adds punctuation at pauses ("saying that?"), which makes an unfinished sentence look finished.

## 3. Live speech-to-text

Each recording is fed in real time in 100 ms chunks. 18 recordings: 6 requests × 3 voices (US, UK, Indian English), four of them with a 1.2–2 s mid-sentence pause. Code: `live-audio/Sources/AppleSTT`, `live-audio/Sources/ParakeetEOU`; summaries: `results/*-utterances*.md`.

| Engine | First words after speech starts | Last word shown after speech ends | Word errors | Updates | Notes |
|---|---:|---:|---:|---|---|
| Apple SpeechTranscriber (volatile + fast results) | 1.12 s | 0.74 s | 3.7% | about once a second | built in, no download |
| Parakeet realtime EOU 120M (FluidAudio, 160 ms) | **0.42 s** | **0.01 s** | 4.8% | every 160 ms | 220 MB download; FluidAudio is already Oko's speech library |

- Parakeet's errors were 10.6% when the recording started with no silence before the first word. A live microphone always has some audio first, so the 4.8% run, with 0.5 s of silence in front, is the realistic one.
- Parakeet's own end-of-utterance signal (debounce 0) fired before the person finished in 9 of 18 recordings, including at sentence breaks. It can't decide the turn on its own.

## 4. "Hey Oko" wake word

96 recordings: 32 "Hey Oko" lines and 64 near-misses ("Hey, okay…", "Hey Coco", "OK go", "Hey Otto", "Yoko", …) in 8 voices, plus the 18 requests as extra negatives. Scripts: `live-audio/wake_match.py`, `live-audio/wake_kws.py`.

| Method | Caught | False wakes on near-misses | False wakes on requests |
|---|---:|---:|---:|
| Apple transcript contains "hey oko" | 11/32 | 0/64 | – |
| Apple transcript, "hey" + a word close to "oko" | 17/32 | 0/64 | – |
| Same, also accepting okay, coco, echo… | 26/32 | 15/64 | – |
| Parakeet transcript contains "hey oko" | 1/32 | 0/64 | – |
| **sherpa-onnx keyword spotter** (3.3M model, threshold 0.1) | **27/32** | **2/64** ("Hey Otto") | **0/18** |

- Apple hears "Oko" as Oko, Ocho, Yoko, Arco, Oco… depending on the voice. Adding "Oko" as a contextual string changed nothing.
- The sherpa-onnx spotter takes the wake phrase as text, so no training is needed. It used about 8 ms of CPU per second of audio on one thread. It's Apache-2.0 and runs on ONNX Runtime.

## 5. Voice activity and smart turn detection

| Detector | What it does | Result here |
|---|---|---|
| Silero VAD (FluidAudio CoreML, 256 ms chunks) | speech or silence | 0.2 ms per chunk. Set to 0.3 s of silence, it still called "speech ended" a median **0.91 s** after the real end (1.16 s when set to 0.7 s). It fires at every mid-sentence pause, as a plain VAD should. |
| Smart Turn v3.2 (pipecat, 8 MB ONNX, BSD-2) | judges from the audio (intonation) whether the person has finished | 15/30 at the real pause points, 32 ms per check. The synthetic voices end their first half with "finished" intonation, so this result says little about real speech. |

The cheapest pause trigger is the transcript itself: no new Parakeet words for 0.3 s. That signal comes free with the transcriber.

## 6. Joined test: stop speaking → send

This runs everything together in one process (`live-audio/Sources/LiveTurn`): the 18 recordings are fed in real time in 20 ms chunks, the live text comes from Parakeet, a pause is "no new words for 0.3 s", and Apple's judge runs on that text. A SEND counts only if no new words arrived while the judge was answering. If the judge keeps saying WAIT, the message is sent anyway after 2 s of silence. Summary: `results/liveturn.md`.

12 of the 18 recordings have a deliberate 1.2–2 s pause mid-sentence, so this set is much harder than everyday speech.

| Run | Cut off mid-sentence | Stop → send, median | p90 | Max | Sent within 1.5 s |
|---|---:|---:|---:|---:|---:|
| 0.3 s pause + judge v1 | 8/18 | **639 ms** | 854 ms | 1,965 ms (2 s fallback) | 9/10 |
| 0.3 s pause + judge v2 | 6/18 | 874 ms | 2,013 ms | 2,060 ms | 8/12 |
| plain 0.3 s silence, no judge | 17/18 | 119 ms | – | – | – |
| plain 0.7 s silence, no judge | 12/18 | 694 ms | 714 ms | 739 ms | 6/6 |

Where the 639 ms goes (judge v1, medians):

| Step | Time |
|---|---:|
| Last word on screen | 45 ms *before* the measured end of speech |
| Waiting out the pause | 314 ms |
| Apple judge, while Parakeet keeps running | 332 ms (max 741 ms) |

- "No new words for 0.3 s" is **not** a safe pause signal by itself. Parakeet's words arrive in bursts, so without the judge it sent "can you", "so" and "i have" while the person was still talking (17 of 18 cut off). The judge caught most of these, and SEND answers that arrived after new words were thrown away. A real silence check (VAD) should still gate the trigger.
- Every judge-v1 cut-off happened at one of the real 1.2–2 s pauses: "open safari and search for", "set a timer for ten", "i have two questions".
- The judge was called about twice per recording; 49 calls happened while the person was still talking, and 36 of those answered WAIT.

## 6b. Oko's current recogniser at each pause (Parakeet Ultra, whole clip)

Oko today transcribes with Parakeet Ultra (a TDT 0.6B model that works on a finished clip) once the talk key is released. The earlier "chunk mode", removed on 28 Nov, re-ran it every 2 s to show preview text. A hands-free turn needs no preview text, only an accurate transcript at each pause. `live-audio/Sources/UltraPoints` runs Ultra on all the audio up to each of the 30 pause points (with 0.3 s of silence before it):

| Recogniser | Word errors (end points) | Time per pass |
|---|---:|---:|
| Parakeet Ultra, whole audio so far | **0.7%** (2/273) | **65 ms** median, 128 ms max (clips up to 9 s) |
| Parakeet realtime EOU 120M, streaming | 4.8% | live |
| Apple SpeechTranscriber, streaming | 3.7% | live, about 1 s behind |

The Apple judge on Ultra's text at the same 30 points got 24/30 every way it was tried: v1 or v2, with or without punctuation. Only the kind of mistake changed: v1 cut people off (6), while v2 on unpunctuated text made them wait (6) and never cut anyone off. With Ultra's punctuation, "Set a timer for 10." and "…saying that?" look finished. In this run the judge took 424–491 ms median per call. So the transcript is not what limits accuracy now; the judge is.

## 7. ChatGPT research on fast small voice models

The brief went to a ChatGPT worker (id `fast-voice-models-20261218-1`), but Local System reported its delivery as unproven, with no reply and no recovery possible. Nothing came back.

## Not tested

- A real person's voice, a real microphone, background noise or other people talking.
- The whole chain in the app, including the reply model. Stop → send is measured (section 6); stop → first reply text is still an estimate: about 0.64 s + 0.8–1.0 s ≈ 1.45–1.6 s if the request waits for the judge, or about 0.3 s + 0.8–1.0 s ≈ 1.1–1.3 s if it's sent at the pause and cancelled on WAIT.
- Battery and CPU of always-on listening. The Apple transcriber runs in a system process this test didn't measure.
- Reply-model speed with a screenshot and Oko's real instructions.

## Re-running

- Keys come from `~/.config/projects/.env` (`OPENAI_API_KEY`, `CLAUDE_API_KEY`) and are never printed.
- Python: `uv venv .venv --python 3.12 && uv pip install --python .venv/bin/python anthropic openai sherpa-onnx sentencepiece soundfile numpy huggingface_hub onnxruntime transformers`
- Recordings: `python3 audio/make_clips.py`
- Swift tools: `swift build -c release` in `live-audio/`
- Judge: `swiftc -O turn-detection/judge.swift -o turn-detection/judge`
- Models download on first use:
  - Parakeet EOU and Silero, via FluidAudio, to `~/Library/Application Support/FluidAudio/Models`
  - sherpa-onnx KWS, from the k2-fsa GitHub releases, to `models/`
  - Smart Turn v3.2, from Hugging Face `pipecat-ai/smart-turn-v3`, to `models/`
