**Oko took 12.70 s median and 32.92 s p90 from talk-key release to playback start.** Across 173 responses on the installed Release build, the fastest was **2.25 s**. None reached one second. Playback start is the closest logged proxy for audible speech. The logs cannot establish acoustic onset or whether the first phrase answered the question.

| Observed turn type | Release → playback, median / p90 | Responses |
|---|---:|---:|
| Screenshot, no tool invoked | **5.41 / 9.84 s** | 74 |
| With tools | **19.00 / 41.53 s** | 92 |
| Unclassified | 16.66 / 24.95 s | 7 |
| Plain, no screenshot or tool | No samples | 0 |

**The largest block was first send → first returned text**, at **11.31 / 31.96 s**. It accounted for a median **91%** of release-to-playback time on 166 matched turns. This includes tool work before text. On 77 turns with timed hosted searches before first text, those searches alone occupied **11.18 / 28.28 s**.

| Installed-build stage | Median | P90 |
|---|---:|---:|
| Key press → published “Listening” state | 569 ms | 1,042 ms |
| Key release → final transcript | 287 ms | 530 ms |
| Harness preparation, including request build | 250 ms | 414 ms |
| JSON request serialization alone | 5 ms | 11 ms |
| First send → first returned text | 11,311 ms | 31,964 ms |
| First returned text → speakable phrase, reconstructed | 40 ms | 160 ms |
| First phrase sent to TTS → first PCM | 160 ms | 236 ms |
| Key release → first PCM | 12,664 ms | 32,865 ms |

Against the supplied 18 November baseline, phrase formation improved from **423 ms to about 40 ms**. Transcription rose from **135 to 287 ms**, TTS from **82 to 160 ms**, and release-to-first-PCM from **9.1 to 12.66 s**. The current Parakeet implementation streams PCM into a buffer and runs recognition on the whole recording after release. Even removing the entire measured request-preparation interval would move median playback from **12.51 to 12.22 s** on the same 166 turns.

The installed executable matched the repository’s local **Release** product byte-for-byte. Build timing and the Git reflog support **`main` at `995ce2a1`**; the bundle has no embedded commit. The seven-day ledger supplied **287 real voice-turn summaries**. All installed-build tables reproduced on a second read. Oko rotated one older event segment during verification, so some earlier-build key timings now require that retired segment.

[Full report with model and effort splits, request sizes, token counts, source-line audit, exact log files, and executable aggregation query](</private/tmp/claude-502/s/701574403343/scratchpad/latency/Oko-voice-latency-2026-12-08.md>)