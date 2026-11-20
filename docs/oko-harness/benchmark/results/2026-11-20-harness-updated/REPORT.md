# Harness benchmark, 2026-11-20 (live)

## Conditions

- Model gpt-6-luna, effort low.
- Key held 2100 ms per turn, 1500 ms between turns.
- 5 rounds; conversations in the first 3 rounds. Round 0 warmed each setup and is left out.
- Setups: harness-socket. Tasks: Q1, Q2, Q3, Q4, T1, T2, T3, T4, C1, C2, C3, C4.
- Mac17,3, Version 27.0.1 (Build 26A434). Codex codex-cli 0.157.0. Commit 6e897a2 with local changes.
- Started 2026-11-20T15:58:47Z, finished 2026-11-20T16:12:16Z.

## Speed and cost by kind of task

Times run from the key release and cover completed turns only. Tokens are per turn, as OpenAI reported them.

| Kind | Setup | Turns | Passed | First word, median (p90) | Finished, median | Model calls | Input tokens | Cached | Written | Output | Reasoning |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| One question, no tools | harness-socket | 20 | 20 | 1.60 s (1.81 s) | 3.13 s | 1 | 10,503 | 87% | 0 | 84 | 0 |
| One question with tools | harness-socket | 20 | 19 | 7.45 s (10.37 s) | 8.55 s | 3 | 32,358 | 85% | 0 | 158 | 0 |
| Conversations | harness-socket | 60 | 57 | 1.72 s (4.33 s) | 2.36 s | 1 | 14,248 | 80% | 0 | 30 | 0 |

## Totals by setup

| Setup | Turns | Passed | Input tokens | Cached | Written | Output | Reasoning | Uploaded | Images sent |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| harness-socket | 100 | 96 | 1,845,680 | 83% | 0 | 8,243 | 221 | 12.7 MB | 150 |

Codex sends its requests itself, so its upload size and images are not visible to Oko.

## Harness model calls

Each model request, timed from the moment Oko handed it over.

| Setup | Calls | Over the socket | Reused socket | Fell back to HTTP | Connected | OpenAI started | First text | Finished | Request size |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| harness-socket | 150 | 150 | 149 | 0 | 0.00 s | 0.53 s | 1.47 s | 2.36 s | 66 KB |

## By task

| Task | Setup | Passed | First word, median | Finished, median | Input tokens, median |
|---|---|---:|---:|---:|---:|
| Q1 | harness-socket | 5/5 | 1.51 s | 1.86 s | 10,492 |
| Q2 | harness-socket | 5/5 | 1.75 s | 5.15 s | 10,500 |
| Q3 | harness-socket | 5/5 | 1.66 s | 2.39 s | 10,499 |
| Q4 | harness-socket | 5/5 | 1.54 s | 3.76 s | 10,505 |
| T1 | harness-socket | 4/5 | 7.57 s | 8.29 s | 31,996 |
| T2 | harness-socket | 5/5 | 10.29 s | 10.87 s | 42,835 |
| T3 | harness-socket | 5/5 | 6.25 s | 7.71 s | 14,706 |
| T4 | harness-socket | 5/5 | 7.67 s | 9.92 s | 32,869 |
| C1 | harness-socket | 9/9 | 1.44 s | 2.01 s | 10,711 |
| C2 | harness-socket | 11/12 | 1.41 s | 2.25 s | 10,832 |
| C3 | harness-socket | 12/12 | 3.98 s | 4.77 s | 22,656 |
| C4 | harness-socket | 25/27 | 1.73 s | 2.16 s | 19,767 |

## Turns that did not pass

| Setup | Task | Turn | Round | Why |
|---|---|---:|---:|---|
| harness-socket | C2 | 4 | 1 | none of Priya |
| harness-socket | C4 | 2 | 2 | none of dentist |
| harness-socket | T1 | 1 | 3 | no 7 |
| harness-socket | C4 | 4 | 3 | none of hour, hr |

## Not measured

- The microphone, transcription and speech. They are the same for every setup.
- OpenAI's own server timing on the socket. It arrives after the answer completes, and the socket does not keep it yet.
- Plan usage. ChatGPT plans have no per-token price, so cost is counted in tokens.
- Other Macs and networks. Every number here comes from one Mac on one network.
