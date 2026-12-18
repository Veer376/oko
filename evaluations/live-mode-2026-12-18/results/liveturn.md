### Stop speaking → send, joined live test (Parakeet + pause + Apple judge), 18 recordings, real time

| Run | Cut off mid-sentence | Stop → send, median | p90 | Max | Sent by judge / fallback / pause | Under 1.5 s |
|---|---:|---:|---:|---:|---|---:|
| judge-v1 | 8/18 | 639 ms | 854 ms | 1965 ms | 9 / 1 / 0 | 9/10 |
| judge-v2 | 6/18 | 874 ms | 2013 ms | 2060 ms | 8 / 4 / 0 | 8/12 |
| silence-0.3 | 17/18 | 119 ms | 119 ms | 119 ms | 0 / 0 / 1 | 1/1 |
| silence-0.7 | 12/18 | 694 ms | 714 ms | 739 ms | 0 / 0 / 6 | 6/6 |

Medians, for clips that were not cut off:

- **judge-v1**: stop → last word shown -45 ms; last word → judge asked 314 ms; judge answered in 332 ms (max 741)
  - cut off: sent "open safari and search for" at 2.95 s (speech ends 5.52 s)
  - cut off: sent "open safari and search for" at 2.72 s (speech ends 5.88 s)
  - cut off: sent "open safari and search for" at 2.42 s (speech ends 5.80 s)
  - cut off: sent "set a timer for ten" at 2.67 s (speech ends 3.15 s)
  - cut off: sent "set a timer for ten" at 2.90 s (speech ends 3.21 s)
  - cut off: sent "i have two questions" at 2.25 s (speech ends 7.99 s)
  - cut off: sent "i have two questions" at 1.89 s (speech ends 8.57 s)
  - cut off: sent "i have two questions" at 2.00 s (speech ends 8.55 s)
  - judge kept saying WAIT, fallback sent "so i opened the spread sheet my colleague sent and the totals in column f don't matter the sum of the rows can you find which rows are wrong"
- **judge-v2**: stop → last word shown -40 ms; last word → judge asked 325 ms; judge answered in 400 ms (max 945)
  - cut off: sent "open safari and search for" at 3.70 s (speech ends 5.52 s)
  - cut off: sent "open safari and search for" at 4.08 s (speech ends 5.88 s)
  - cut off: sent "open safari and search for" at 3.77 s (speech ends 5.80 s)
  - cut off: sent "i have two questions" at 3.12 s (speech ends 7.99 s)
  - cut off: sent "i have two questions" at 3.23 s (speech ends 8.57 s)
  - cut off: sent "i have two questions" at 3.20 s (speech ends 8.55 s)
  - judge kept saying WAIT, fallback sent "set a timer for ten minutes"
  - judge kept saying WAIT, fallback sent "set a timer for ten minutes"
  - judge kept saying WAIT, fallback sent "set a timer for ten minutes"
  - judge kept saying WAIT, fallback sent "so i opened the spread sheet my colleague sent and the totals in column f don't matter the sum of the rows can you find which rows are wrong"
- **silence-0.3**: stop → last word shown -201 ms
  - cut off: sent "what's the weather like in" at 1.45 s (speech ends 2.14 s)
  - cut off: sent "what's the weather like in" at 1.68 s (speech ends 2.25 s)
  - cut off: sent "can you" at 0.65 s (speech ends 6.87 s)
  - cut off: sent "can you run" at 0.89 s (speech ends 7.08 s)
  - cut off: sent "can you write an email to my" at 2.25 s (speech ends 7.88 s)
  - cut off: sent "open safari and search for" at 2.00 s (speech ends 5.52 s)
  - cut off: sent "open" at 0.73 s (speech ends 5.88 s)
  - cut off: sent "open" at 0.73 s (speech ends 5.80 s)
  - cut off: sent "set a timer for" at 1.36 s (speech ends 2.98 s)
  - cut off: sent "set a timer for ten" at 1.85 s (speech ends 3.15 s)
  - cut off: sent "set a timer for" at 1.52 s (speech ends 3.21 s)
  - cut off: sent "i have" at 0.73 s (speech ends 7.99 s)
  - cut off: sent "i have" at 0.73 s (speech ends 8.57 s)
  - cut off: sent "i have" at 0.81 s (speech ends 8.55 s)
  - cut off: sent "so" at 0.64 s (speech ends 7.54 s)
  - cut off: sent "so" at 0.65 s (speech ends 8.13 s)
  - cut off: sent "so" at 0.65 s (speech ends 8.54 s)
- **silence-0.7**: stop → last word shown -25 ms
  - cut off: sent "can you write an email to my manager saying that" at 3.28 s (speech ends 6.87 s)
  - cut off: sent "can you run an email to my manager saying that" at 3.12 s (speech ends 7.08 s)
  - cut off: sent "can you write an email to my manager saying that" at 3.77 s (speech ends 7.88 s)
  - cut off: sent "open safari and search for" at 2.42 s (speech ends 5.52 s)
  - cut off: sent "open safari and search for" at 2.81 s (speech ends 5.88 s)
  - cut off: sent "open safari and search for" at 2.49 s (speech ends 5.80 s)
  - cut off: sent "set a timer for" at 1.76 s (speech ends 2.98 s)
  - cut off: sent "set a timer for ten" at 2.25 s (speech ends 3.15 s)
  - cut off: sent "set a timer for ten" at 2.56 s (speech ends 3.21 s)
  - cut off: sent "i have two questions" at 1.85 s (speech ends 7.99 s)
  - cut off: sent "i have two questions" at 1.94 s (speech ends 8.57 s)
  - cut off: sent "i have two questions" at 1.92 s (speech ends 8.55 s)
