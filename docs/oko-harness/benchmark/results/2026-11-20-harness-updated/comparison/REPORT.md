# Harness benchmark, 2026-11-20 (live)

**Historical comparison: Codex, HTTP and socket baseline from 2026-11-19; only the updated harness was run on 2026-11-20. Different days, prompts and service conditions can affect the result; this does not isolate the cause of a change.**

## Conditions

- Model gpt-6-luna, effort low.
- Key held 2100 ms per turn, 1500 ms between turns.
- 5 rounds; conversations in the first 3 rounds. Round 0 warmed each setup and is left out.
- Setups: codex, harness-http, harness-socket, harness-updated. Tasks: Q1, Q2, Q3, Q4, T1, T2, T3, T4, C1, C2, C3, C4.
- Mac17,3, Version 27.0.1 (Build 26A434). Codex codex-cli 0.157.0. Commit 6e897a2 with local changes.
- Started 2026-11-20T15:58:47Z, finished 2026-11-20T16:12:16Z.

## Dated comparison columns

| Measure | Codex · 2026-11-19 | Harness HTTP · 2026-11-19 | Harness socket · 2026-11-19 | Harness updated · 2026-11-20 |
|---|---:|---:|---:|---:|
| One question, no tools: Passed | 20/20 | 20/20 | 20/20 | 20/20 |
| One question, no tools: First word, median | 2.87 s | 3.96 s | 1.76 s | 1.60 s |
| One question, no tools: Finished, median | 4.53 s | 5.63 s | 3.92 s | 3.13 s |
| One question, no tools: Input tokens, median | 16,632 | 13,332 | 13,332 | 10,503 |
| One question with tools: Passed | 20/20 | 19/20 | 20/20 | 19/20 |
| One question with tools: First word, median | 7.46 s | 13.11 s | 8.29 s | 7.45 s |
| One question with tools: Finished, median | 8.20 s | 14.24 s | 9.79 s | 8.55 s |
| One question with tools: Input tokens, median | 43,754 | 33,640 | 33,642 | 32,358 |
| Conversations: Passed | 60/60 | 58/60 | 54/60 | 57/60 |
| Conversations: First word, median | 2.18 s | 4.32 s | 2.04 s | 1.72 s |
| Conversations: Finished, median | 2.79 s | 4.97 s | 2.71 s | 2.36 s |
| Conversations: Input tokens, median | 27,090 | 28,722 | 28,653 | 14,248 |

## Speed and cost by kind of task

Times run from the key release and cover completed turns only. Tokens are per turn, as OpenAI reported them.

| Kind | Setup | Turns | Passed | First word, median (p90) | Finished, median | Model calls | Input tokens | Cached | Written | Output | Reasoning |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| One question, no tools | codex | 20 | 20 | 2.87 s (5.05 s) | 4.53 s | 1 | 16,632 | 39% | — | 77 | 0 |
| One question, no tools | harness-http | 20 | 20 | 3.96 s (4.65 s) | 5.63 s | 1 | 13,332 | 50% | — | 84 | 0 |
| One question, no tools | harness-socket | 20 | 20 | 1.76 s (5.65 s) | 3.92 s | 1 | 13,332 | 61% | — | 84 | 0 |
| One question, no tools | harness-updated | 20 | 20 | 1.60 s (1.81 s) | 3.13 s | 1 | 10,503 | 87% | 0 | 84 | 0 |
| One question with tools | codex | 20 | 20 | 7.46 s (9.66 s) | 8.20 s | 2 | 43,754 | 68% | — | 126 | 0 |
| One question with tools | harness-http | 20 | 19 | 13.11 s (22.41 s) | 14.24 s | 2 | 33,640 | 50% | — | 185 | 0 |
| One question with tools | harness-socket | 20 | 20 | 8.29 s (13.71 s) | 9.79 s | 2 | 33,642 | 72% | — | 180 | 0 |
| One question with tools | harness-updated | 20 | 19 | 7.45 s (10.37 s) | 8.55 s | 3 | 32,358 | 85% | 0 | 158 | 0 |
| Conversations | codex | 60 | 60 | 2.18 s (5.29 s) | 2.79 s | 1 | 27,090 | 79% | — | 32 | 0 |
| Conversations | harness-http | 60 | 58 | 4.32 s (11.46 s) | 4.97 s | 1 | 28,722 | 33% | — | 34 | 0 |
| Conversations | harness-socket | 60 | 54 | 2.04 s (8.12 s) | 2.71 s | 1 | 28,653 | 73% | — | 32 | 0 |
| Conversations | harness-updated | 60 | 57 | 1.72 s (4.33 s) | 2.36 s | 1 | 14,248 | 80% | 0 | 30 | 0 |

## Compared with Codex

Change in the median against Codex for the same kind of task. Negative is faster or cheaper.

| Kind | Setup | First word | Finished | Input tokens per turn |
|---|---|---:|---:|---:|
| One question, no tools | harness-http | +38% | +24% | -20% |
| One question, no tools | harness-socket | -39% | -13% | -20% |
| One question, no tools | harness-updated | -44% | -31% | -37% |
| One question with tools | harness-http | +76% | +74% | -23% |
| One question with tools | harness-socket | +11% | +19% | -23% |
| One question with tools | harness-updated | -0% | +4% | -26% |
| Conversations | harness-http | +98% | +78% | +6% |
| Conversations | harness-socket | -6% | -3% | +6% |
| Conversations | harness-updated | -21% | -16% | -47% |

## Totals by setup

| Setup | Turns | Passed | Input tokens | Cached | Written | Output | Reasoning | Uploaded | Images sent |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| codex | 100 | 100 | 3,005,432 | 71% | — | 8,001 | 0 | not seen | not seen |
| harness-http | 100 | 97 | 2,778,486 | 39% | — | 9,858 | 336 | 32.0 MB | 305 |
| harness-socket | 100 | 94 | 2,664,357 | 71% | — | 9,484 | 342 | 31.0 MB | 297 |
| harness-updated | 100 | 96 | 1,845,680 | 83% | 0 | 8,243 | 221 | 12.7 MB | 150 |

Codex sends its requests itself, so its upload size and images are not visible to Oko.

## Harness model calls

Each model request, timed from the moment Oko handed it over.

| Setup | Calls | Over the socket | Reused socket | Fell back to HTTP | Connected | OpenAI started | First text | Finished | Request size |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| harness-http | 143 | 0 | 0 | 0 | 0.00 s | 2.35 s | 3.73 s | 4.93 s | 146 KB |
| harness-socket | 141 | 130 | 130 | coolingDown 10, dropped 1 | 0.00 s | 0.52 s | 1.81 s | 3.23 s | 127 KB |
| harness-updated | 150 | 150 | 149 | 0 | 0.00 s | 0.53 s | 1.47 s | 2.36 s | 66 KB |

## By task

| Task | Setup | Passed | First word, median | Finished, median | Input tokens, median |
|---|---|---:|---:|---:|---:|
| Q1 | codex | 5/5 | 2.92 s | 3.43 s | 16,626 |
| Q1 | harness-http | 5/5 | 3.25 s | 4.20 s | 13,327 |
| Q1 | harness-socket | 5/5 | 2.28 s | 2.70 s | 13,327 |
| Q1 | harness-updated | 5/5 | 1.51 s | 1.86 s | 10,492 |
| Q2 | codex | 5/5 | 2.54 s | 5.07 s | 16,635 |
| Q2 | harness-http | 5/5 | 4.34 s | 8.47 s | 13,332 |
| Q2 | harness-socket | 5/5 | 1.41 s | 4.93 s | 13,333 |
| Q2 | harness-updated | 5/5 | 1.75 s | 5.15 s | 10,500 |
| Q3 | codex | 5/5 | 2.98 s | 3.51 s | 16,631 |
| Q3 | harness-http | 5/5 | 4.04 s | 4.99 s | 13,332 |
| Q3 | harness-socket | 5/5 | 1.72 s | 2.72 s | 13,330 |
| Q3 | harness-updated | 5/5 | 1.66 s | 2.39 s | 10,499 |
| Q4 | codex | 5/5 | 2.40 s | 4.69 s | 16,638 |
| Q4 | harness-http | 5/5 | 3.62 s | 6.17 s | 13,337 |
| Q4 | harness-socket | 5/5 | 1.68 s | 4.42 s | 13,337 |
| Q4 | harness-updated | 5/5 | 1.54 s | 3.76 s | 10,505 |
| T1 | codex | 5/5 | 5.62 s | 5.66 s | 33,422 |
| T1 | harness-http | 5/5 | 9.52 s | 9.89 s | 26,807 |
| T1 | harness-socket | 5/5 | 5.08 s | 5.50 s | 26,805 |
| T1 | harness-updated | 4/5 | 7.57 s | 8.29 s | 31,996 |
| T2 | codex | 5/5 | 6.21 s | 6.67 s | 33,478 |
| T2 | harness-http | 4/5 | 15.63 s | 16.23 s | 40,479 |
| T2 | harness-socket | 5/5 | 9.18 s | 10.13 s | 40,476 |
| T2 | harness-updated | 5/5 | 10.29 s | 10.87 s | 42,835 |
| T3 | codex | 5/5 | 8.59 s | 9.52 s | 37,311 |
| T3 | harness-http | 5/5 | 11.41 s | 13.23 s | 17,441 |
| T3 | harness-socket | 5/5 | 6.26 s | 7.08 s | 17,526 |
| T3 | harness-updated | 5/5 | 6.25 s | 7.71 s | 14,706 |
| T4 | codex | 5/5 | 8.94 s | 12.47 s | 52,335 |
| T4 | harness-http | 5/5 | 14.26 s | 16.18 s | 41,281 |
| T4 | harness-socket | 5/5 | 8.42 s | 10.74 s | 41,086 |
| T4 | harness-updated | 5/5 | 7.67 s | 9.92 s | 32,869 |
| C1 | codex | 9/9 | 2.84 s | 3.40 s | 19,870 |
| C1 | harness-http | 9/9 | 3.46 s | 3.91 s | 18,349 |
| C1 | harness-socket | 9/9 | 1.59 s | 2.14 s | 18,345 |
| C1 | harness-updated | 9/9 | 1.44 s | 2.01 s | 10,711 |
| C2 | codex | 12/12 | 2.41 s | 3.01 s | 21,452 |
| C2 | harness-http | 10/12 | 3.39 s | 4.55 s | 20,814 |
| C2 | harness-socket | 7/12 | 1.59 s | 2.34 s | 20,815 |
| C2 | harness-updated | 11/12 | 1.41 s | 2.25 s | 10,832 |
| C3 | codex | 12/12 | 3.82 s | 4.20 s | 36,964 |
| C3 | harness-http | 12/12 | 8.72 s | 9.67 s | 37,968 |
| C3 | harness-socket | 12/12 | 5.32 s | 6.70 s | 37,579 |
| C3 | harness-updated | 12/12 | 3.98 s | 4.77 s | 22,656 |
| C4 | codex | 27/27 | 1.69 s | 2.26 s | 32,726 |
| C4 | harness-http | 27/27 | 4.45 s | 5.02 s | 33,704 |
| C4 | harness-socket | 26/27 | 2.26 s | 2.90 s | 33,556 |
| C4 | harness-updated | 25/27 | 1.73 s | 2.16 s | 19,767 |

## Turns that did not pass

| Setup | Task | Turn | Round | Why |
|---|---|---:|---:|---|
| harness-http | C2 | 2 | 1 | none of design review, not free, busy, conflict, booked, aren't free, are not free |
| harness-socket | C2 | 1 | 1 | turn failed; missing Priya; none of Thursday, meet, budget (Could not reach the model endpoint (network error -1009).) |
| harness-socket | C2 | 2 | 1 | turn failed; none of design review, not free, busy, conflict, booked, aren't free, are not free (Could not reach the model endpoint (network error -1009).) |
| harness-socket | C2 | 3 | 1 | turn failed; no 4850 (Could not reach the model endpoint (network error -1009).) |
| harness-socket | C2 | 4 | 1 | turn failed; none of Priya; 0 words, not 8-120 (Could not reach the model endpoint (network error -1009).) |
| harness-socket | C2 | 2 | 2 | none of design review, not free, busy, conflict, booked, aren't free, are not free |
| harness-http | C2 | 2 | 2 | none of design review, not free, busy, conflict, booked, aren't free, are not free |
| harness-socket | C4 | 4 | 3 | none of hour, hr |
| harness-http | T2 | 1 | 5 | missing sales-2026.csv |
| harness-updated | C2 | 4 | 1 | none of Priya |
| harness-updated | C4 | 2 | 2 | none of dentist |
| harness-updated | T1 | 1 | 3 | no 7 |
| harness-updated | C4 | 4 | 3 | none of hour, hr |

## Not measured

- The microphone, transcription and speech. They are the same for every setup.
- OpenAI's own server timing on the socket. It arrives after the answer completes, and the socket does not keep it yet.
- Plan usage. ChatGPT plans have no per-token price, so cost is counted in tokens.
- Other Macs and networks. Every number here comes from one Mac on one network.
