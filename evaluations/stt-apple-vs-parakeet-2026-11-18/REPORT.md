# Apple on-device speech vs Parakeet for push-to-talk, November 18, 2026

**Status: draft.** Synthetic smoke results only. The accuracy verdict waits for the founder's recorded clips (see [Recording the corpus](#recording-the-corpus)).

## Recommendation

_Pending the founder's clips._

## Results

### Founder's voice

_Pending._

### Smoke check (macOS `say`, plumbing only)

These 40 clips are the 20 prompts read by `say` voices Samantha (en-US) and Rishi (en-IN), each with 300 ms of silence before and 400 ms after. Each arm got one warm round and three cold trials; there were no failed sessions. Synthetic speech is too clean to judge accuracy for a person. It shows that the harness works and gives a first look at timing. [Tables and transcripts](results/smoke-tables.md).

| Arm | WER | Key terms | Release→final p50 / p90 ms | First partial p50 ms | CPU ms per audio s | Cold press→ready p50 (max) ms |
|---|---:|---:|---:|---:|---:|---:|
| parakeet | 5.4% | 49/58 | 92 / 101 | 2088 (38/40 clips) | 47 | 225 (393) |
| dictation-en-IN | 13.4% | 39/58 | 80 / 209 | 1224 (40/40) | 104 | 167 (185) |
| dictation-en-US | 8.9% | 41/58 | 63 / 121 | 1228 (40/40) | 99 | 196 (206) |
| speech-en-IN | 8.0% | 45/58 | 91 / 113 | 4031 (11/40) | 47 | 134 (137) |
| speech-en-IN-fast | 9.6% | 43/58 | 78 / 107 | 1227 (40/40) | 53 | 129 (136) |
| speech-en-US-fast | 9.2% | 42/58 | 74 / 104 | 1226 (40/40) | 47 | 130 (132) |

- **Accuracy:** Parakeet made the fewest errors. Paired by clip, each Apple arm had more errors than Parakeet on 9–13 clips and fewer on 2–4. Every engine missed `Oko`, `Supabase` and `SwiftUI` at least once. Apple added misses such as `Codex` → "code X", `Chrome` → "microme" and, for `DictationTranscriber` en-IN, "Summarize my unread emails" → "Is my hundred emails".
- **Partials:** Apple's live text arrived about 1.2 s after the press on every clip. Parakeet's first preview arrives after 2 s of audio, so clips shorter than 2 s get none.
- **Release→final:** Apple was 12–25 ms faster at the per-clip median, except `SpeechTranscriber` without `.fastResults` (+1 ms). `DictationTranscriber` had the longest tail (p90 209 ms in en-IN).
- **Cold start:** Parakeet's fresh helper took 204–393 ms from launch to ready. Apple's asset check (about 90 ms in a fresh process) plus the first analyzer took 128–206 ms. On the same clip, the first transcription after a cold start finished within 51 ms of the warm time for every arm.
- **CPU and memory:** `DictationTranscriber` used about twice the CPU per audio second of Parakeet or `SpeechTranscriber`. Footprints were 14–34 MB and resident sizes 44–136 MB; model memory on the Neural Engine is not counted.

## What Apple's path would mean for Oko

- **Which Apple model this is.** `DictationTranscriber` is documented as using "the same speech-to-text machine learning models as system dictation features do, or as `SFSpeechRecognizer` does when it is configured for on-device operation" ([Apple](https://developer.apple.com/documentation/speech/dictationtranscriber)). `SpeechTranscriber` is the newer general-purpose model ([Apple](https://developer.apple.com/documentation/speech/speechtranscriber)). macOS 27's improved dictation uses an Apple Intelligence on-device model on Macs with M3 or later and at least 12 GB of memory, in English ([Apple](https://support.apple.com/guide/mac-help/mh40584/mac)). Apple documents no developer API for that model, and the `DictationTranscriber` wording predates it. The founder's impression of system dictation therefore may not carry over to either module. This evaluation measures what the Speech framework returns on this M5 (16 GB), which qualifies for the improved system dictation.
- **Availability.** `SpeechAnalyzer`, `SpeechTranscriber` and `DictationTranscriber` are macOS 26+. Oko deploys to macOS 15 (`project.yml`), so an Apple provider is an `@available(macOS 26, *)` type chosen behind `if #available(macOS 26, *)` where `AppCoordinator` builds the voice controller ([AppCoordinator.swift:699](../../Sources/AppCoordinator.swift)). Parakeet stays for macOS 15–25 unless the deployment target moves. `SpeechTranscriber.isAvailable` is the hardware check; it was `true` here.
- **Assets.** On this Mac, `SpeechTranscriber.installedLocales` listed all nine English locales and `DictationTranscriber.installedLocales` listed `en_IN` and `en_US` (the system dictation languages). `AssetInventory.status` reported `.supported` until the process called `assetInstallationRequest(supporting:)`. That call returned `nil` (nothing to download), reserved the locale (`reservedLocales` gained it; at most 5 per app) and the status became `.installed`. On a Mac without these assets the request must be downloaded with progress; setup would own that step in place of the 603 MB Parakeet download. A fresh Mac was not tested, so download size and time are unknown.
- **Permissions.** Transcription worked while `SFSpeechRecognizer.authorizationStatus()` was `notDetermined`, so `SpeechAnalyzer` did not need the Speech Recognition permission here. This ran as a command-line tool, so confirm it in the signed app before relying on it. Microphone access is unchanged.
- **Process model.** Apple's inference runs in its own `localspeechrecognition` XPC service, started per client process (`DictationTranscriber` started two instances). Oko would not need its own helper process for transcription.
- **Audio format.** Both modules list 16 kHz mono Int16 first among compatible formats: Oko's capture PCM can be passed as is.
- **Partials.** `DictationTranscriber`'s progressive short-dictation preset and `SpeechTranscriber` with `.volatileResults` + `.fastResults` show live text. Without `.fastResults`, `SpeechTranscriber`'s first partial came only after about 4 s.
- **Quirk.** With the `.phrase` and `.shortDictation` presets, `DictationTranscriber` returns one result that is never flagged final. A provider must treat text still pending at the end of the stream as final.
- **Vocabulary.** `DictationTranscriber` supports contextual strings (`AnalysisContext.contextualStrings`) and custom language models for names and app vocabulary. Not tested here.
- **Dependencies.** Replacing Parakeet removes the `ParakeetWorker` helper and the Parakeet model download. FluidAudio stays while Phonon TTS uses it (`PhononWorker` imports it).

## Method

**Engines.** Each arm runs in its own process, so CPU and memory are attributable.

- `parakeet`: the shipped helper `/Applications/Oko.app/Contents/Helpers/ParakeetWorker.app` with the installed Parakeet Ultra pack `95eaa59a`, driven as `ParakeetWorkerRuntime` and `ParakeetChannel` drive it. That means JSON lines over pipes and one WAV file per request. A provisional pass runs for each further 2 s of held audio while no pass is in flight. After release, any preview still running is awaited, then the whole clip is transcribed.
- `dictation-<locale>`: `DictationTranscriber`, preset `.progressiveShortDictation` (short-form hint, punctuation, volatile results, frequent finalization).
- `speech-<locale>-fast`: `SpeechTranscriber` with `.volatileResults` and `.fastResults` (preset `.progressiveTranscription`). `speech-<locale>` drops `.fastResults` to show what that option costs in accuracy.
- Apple arms create one `SpeechAnalyzer` per press, with `modelRetention: .processLifetime`, feed an `AsyncStream<AnalyzerInput>`, and call `finalizeAndFinishThroughEndOfInput()` at release.

**Replay.** Each clip is replayed as a press-hold-release in real time. Chunks of 200 ms (Oko's capture cadence) become available at their wall-clock time from the press; chunks that arrive before the engine is ready are queued and flushed, as `StreamingVoiceController` does. Release is the end of the clip.

- *Setup*: press until the engine accepts audio.
- *First partial*: first provisional text before release.
- *Release→final*: end of audio until the final transcript.
- *Warm* sessions follow one untimed warm-up session in the same process. Parakeet's helper is then already running, like a press within 30 s of the last one.
- *Cold* sessions run in a fresh process. Parakeet launches its helper and waits for `ready`; Apple checks assets, then loads the model on the first analyzer. The OS file cache is warm in both cases.

The in-app recorder stop and converter drain at release are common to both providers and not included.

**Accuracy.** Word error rate is word substitutions, insertions and deletions divided by reference words. Before comparison, text is lowercased, punctuation is removed, digits and clock times become words (`6:30` → `six thirty`) and fillers (`um`, `uh`) are dropped. Splitting a word (`X code`) counts as an error in WER. *Key terms* count app names and technical words as recognized when adjacent words spell them ignoring spaces, so `X code` matches Xcode and `okay` does not match Oko.

**CPU and memory.** `proc_pid_rusage` on the inference process(es) plus the probe itself, sampled before and after each session (Mach ticks converted with the timebase; checked against `ps`). *Footprint* is Activity Monitor's Memory column; *resident* also counts mapped model files. Neural Engine and GPU time are not visible to this method.

**Machine.** Apple M5, 16 GB, macOS 27.0.1 (26A434), Xcode 27.2. Other sessions and apps were running; load average was about 1.8 on 10 cores before the runs.

## Recording the corpus

`prompts.tsv` holds 20 short commands and questions with app names, technical words, a name, a time and two short confirmations. Lines can be added (`p21`, …) before recording.

```bash
cd evaluations/stt-apple-vs-parakeet-2026-11-18
swift build -c release
.build/release/stt-probe record --prompts prompts.tsv --out clips
```

Return starts and stops each clip like the held shortcut; audio is converted as Oko's capture worker converts it. The terminal asks for microphone access the first time. Clips stay in `clips/`, which Git ignores. If a line was said differently, fix it in `clips/references.tsv`.

## Rerun

```bash
cd evaluations/stt-apple-vs-parakeet-2026-11-18
swift test && python3 -m unittest test_score
./run.sh clips founder 3 5          # 3 warm rounds, 5 cold trials per arm
python3 make_smoke.py smoke && ARMS="parakeet dictation-en-IN speech-en-IN-fast" ./run.sh smoke smoke 1 3
.build/release/stt-probe release-locales   # undo this tool's locale reservations
```

Files: [probe sources](Sources/STTEval), [CLI](Sources/stt-probe/main.swift), [run script](run.sh), [scorer](score.py), [smoke generator](make_smoke.py), [results](results/).
