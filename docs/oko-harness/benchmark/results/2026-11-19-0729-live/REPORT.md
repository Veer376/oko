# Harness benchmark, 2026-11-19 (live)

## Conditions

- Model gpt-6-luna, effort low.
- Key held 2100 ms per turn, 1500 ms between turns.
- 1 round; conversations in the first 1 round. Round 0 warmed each setup and is left out.
- Setups: codex, harness-http, harness-socket. Tasks: Q1, T1, T3, C1.
- Mac17,3, Version 27.0.1 (Build 26A434). Codex codex-cli 0.157.0. Commit a656530 with local changes.
- Started 2026-11-19T01:59:39Z, finished 2026-11-19T02:02:48Z.

## Speed and cost by kind of task

Times run from the key release. Tokens are per turn, as OpenAI reported them.

| Kind | Setup | Turns | Passed | First word, median (p90) | Finished, median | Model calls | Input tokens | Cached | Output | Reasoning |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| One question, no tools | codex | 1 | 1 | 2.33 s (2.33 s) | 2.43 s | 1 | 16,632 | 0% | 18 | 0 |
| One question, no tools | harness-http | 1 | 1 | 3.75 s (3.75 s) | 4.30 s | 1 | 13,325 | 31% | 25 | 0 |
| One question, no tools | harness-socket | 1 | 1 | 1.98 s (1.98 s) | 2.20 s | 1 | 13,326 | 31% | 18 | 0 |
| One question with tools | codex | 2 | 2 | 6.82 s (8.58 s) | 7.62 s | 2 | 35,284 | 23% | 118 | 0 |
| One question with tools | harness-http | 2 | 2 | 15.07 s (23.62 s) | 15.72 s | 2 | 28,912 | 28% | 152 | 26 |
| One question with tools | harness-socket | 2 | 2 | 8.47 s (10.78 s) | 9.29 s | 2 | 22,180 | 56% | 104 | 20 |
| Conversations | codex | 3 | 3 | 2.38 s (4.30 s) | 3.00 s | 1 | 19,872 | 59% | 28 | 0 |
| Conversations | harness-http | 3 | 3 | 3.42 s (3.76 s) | 4.01 s | 1 | 18,349 | 30% | 28 | 0 |
| Conversations | harness-socket | 3 | 3 | 1.43 s (1.88 s) | 1.98 s | 1 | 18,333 | 69% | 19 | 0 |

## Compared with Codex

Change in the median against Codex for the same kind of task. Negative is faster or cheaper.

| Kind | Setup | First word | Finished | Input tokens per turn |
|---|---|---:|---:|---:|
| One question, no tools | harness-http | +61% | +77% | -20% |
| One question, no tools | harness-socket | -15% | -9% | -20% |
| One question with tools | harness-http | +121% | +106% | -18% |
| One question with tools | harness-socket | +24% | +22% | -37% |
| Conversations | harness-http | +44% | +34% | -8% |
| Conversations | harness-socket | -40% | -34% | -8% |

## Totals by setup

| Setup | Turns | Passed | Input tokens | Cached | Output | Reasoning | Uploaded | Images sent |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| codex | 6 | 6 | 146,794 | 35% | 331 | 0 | not seen | not seen |
| harness-http | 6 | 6 | 126,169 | 29% | 406 | 53 | 0.9 MB | 11 |
| harness-socket | 6 | 6 | 112,674 | 60% | 286 | 41 | 0.8 MB | 10 |

Codex sends its requests itself, so its upload size and images are not visible to Oko.

## Harness model calls

Each model request, timed from the moment Oko handed it over.

| Setup | Calls | Over the socket | Reused socket | Fell back to HTTP | Connected | OpenAI started | First text | Finished | Request size |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| harness-http | 8 | 0 | 0 | 0 | 0.00 s | 2.08 s | 3.52 s | 4.40 s | 82 KB |
| harness-socket | 7 | 7 | 7 | 0 | 0.00 s | 0.52 s | 1.70 s | 2.14 s | 82 KB |

## By task

| Task | Setup | Passed | First word, median | Finished, median | Input tokens, median |
|---|---|---:|---:|---:|---:|
| Q1 | codex | 1/1 | 2.33 s | 2.43 s | 16,632 |
| Q1 | harness-http | 1/1 | 3.75 s | 4.30 s | 13,325 |
| Q1 | harness-socket | 1/1 | 1.98 s | 2.20 s | 13,326 |
| T1 | codex | 1/1 | 5.06 s | 5.38 s | 33,432 |
| T1 | harness-http | 1/1 | 23.62 s | 24.05 s | 40,388 |
| T1 | harness-socket | 1/1 | 6.17 s | 6.89 s | 26,804 |
| T3 | codex | 1/1 | 8.58 s | 9.86 s | 37,135 |
| T3 | harness-http | 1/1 | 6.51 s | 7.38 s | 17,436 |
| T3 | harness-socket | 1/1 | 10.78 s | 11.70 s | 17,556 |
| C1 | codex | 3/3 | 2.38 s | 3.00 s | 19,872 |
| C1 | harness-http | 3/3 | 3.42 s | 4.01 s | 18,349 |
| C1 | harness-socket | 3/3 | 1.43 s | 1.98 s | 18,333 |

## Turns that did not pass

None.

## Not measured

- The microphone, transcription and speech. They are the same for every setup.
- OpenAI's own server timing on the socket. It arrives after the answer completes, and the socket does not keep it yet.
- Plan usage. ChatGPT plans have no per-token price, so cost is counted in tokens.
- Other Macs and networks. Every number here comes from one Mac on one network.
