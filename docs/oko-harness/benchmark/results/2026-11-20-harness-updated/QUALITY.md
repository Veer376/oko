# November 20: result interpretation

Only `harness-socket` was run: 100 measured turns plus one warm-up, gpt-6-luna at low, the original tasks, 5 rounds and 3 conversation rounds. The run finished without a transport failure or retry. The saved November 19 Codex/HTTP/socket results were not rerun or modified. [Four-column comparison](comparison/REPORT.md) · [Dashboard](comparison/dashboard.html)

## What improved, and what did not

| Measure | Codex, Nov 19 | Harness socket, Nov 19 | Updated harness, Nov 20 |
|---|---:|---:|---:|
| Simple questions: first word, median | 2.87 s | 1.76 s | 1.60 s |
| Tool tasks: first word, median | 7.46 s | 8.29 s | 7.45 s |
| Conversations: first word, median | 2.18 s | 2.04 s | 1.72 s |
| Automated checks passed | 100/100 | 94/100 | 96/100 |
| Input tokens, total | 3,005,432 | 2,664,357 | 1,845,680 |
| Cached input share | 71% | 71% | 83% |
| Request bodies, total | unavailable | 31.0 MB | 12.7 MB |

The updated harness reached its first word about 44% sooner on simple questions and 21% sooner on conversations than the saved Codex run. Tool-task latency is effectively tied. It sent about 39% fewer input tokens than Codex and 31% fewer than the earlier socket harness. Captures were 1280×800, with one captured image per model call, including tool follow-ups.

Accuracy still trails Codex. The earlier socket run had four offline failures and two failed checks on completed turns; this run had no transport failures but four failed task checks. Its higher overall score does not establish better model correctness. This is a different-day comparison, with changed prompts and request construction; it cannot isolate the cause of a difference. Under the benchmark's acceptance rule, this is not an overall win against Codex.

## Four failed checks

| Case | Observed answer | Existing check |
|---|---|---|
| C2, round 1, turn 4 | Asked about finding another time instead of producing a reply naming Priya | Missing Priya |
| C4, round 2, turn 2 | Said Wednesday had nothing scheduled | Missing dentist |
| T1, round 3, turn 1 | Claimed the test folder could not be found | Did not return seven PDFs |
| C4, round 3, turn 4 | Declined to estimate flight duration without a time-zone calculation | Did not give a duration in hours |

These are failures under the unchanged oracle, not diagnosed root causes. In particular, the saved benchmark counts commands but does not retain their arguments/results, so it cannot explain the folder lookup failure. A paired capture test is needed before attributing the calendar miss to resizing.

## A false positive in the existing grader

C2, round 1, turn 2 said both “You're free Thursday at 3 p.m.” and that a 2–4 p.m. design review already booked the time. The current check accepted the conflict phrase. Therefore 96/100 is the automatic-check score, not a verified task-success rate. The checks were kept unchanged for comparability. Strengthen contradiction checks and regrade both archives before using the score as a reliability claim.

## Evidence boundaries

- All 150 measured model calls used the socket; 149 reused it. No live outage occurred. Recovery is supported by the controlled outage/cancellation/no-replayed-command tests, not by this healthy-network run.
- The benchmark does not exercise microphone, transcription, speech or native host-action delivery.
- Runtime/test/script/configuration sources stayed byte-for-byte unchanged during the run (324 tracked source files). The recorded dirty flag reflects existing documentation drafts and XcodeGen project churn, not uncommitted agent code. See `runner.sourceVerification` in [results.json](results.json).
