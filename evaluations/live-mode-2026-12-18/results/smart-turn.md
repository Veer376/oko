### Smart Turn v3.2 (audio only) at real pause points

- Correct: **15/30**; cut the person off: 10; made them wait: 5
- Inference: median **31.8 ms** per check on 1 CPU thread (feature extraction not counted)

| Clip | Point | Right answer | Smart Turn | P(finished) |
|---|---:|---|---|---:|
| weather-samantha.wav | 2.44 s | SEND | SEND | 0.99 |
| weather-daniel.wav | 2.51 s | SEND | SEND | 0.84 |
| weather-rishi.wav | 2.55 s | SEND | SEND | 0.63 |
| email-pause-samantha.wav | 2.95 s | WAIT | SEND | 0.93 |
| email-pause-samantha.wav | 7.17 s | SEND | SEND | 0.70 |
| email-pause-daniel.wav | 2.88 s | WAIT | SEND | 0.87 |
| email-pause-daniel.wav | 7.38 s | SEND | SEND | 0.94 |
| email-pause-rishi.wav | 3.40 s | WAIT | WAIT | 0.06 |
| email-pause-rishi.wav | 8.18 s | SEND | WAIT | 0.10 |
| search-pause-samantha.wav | 1.99 s | WAIT | SEND | 0.99 |
| search-pause-samantha.wav | 5.82 s | SEND | SEND | 0.96 |
| search-pause-daniel.wav | 2.28 s | WAIT | SEND | 0.98 |
| search-pause-daniel.wav | 6.18 s | SEND | SEND | 0.86 |
| search-pause-rishi.wav | 2.11 s | WAIT | SEND | 0.97 |
| search-pause-rishi.wav | 6.10 s | SEND | SEND | 0.93 |
| timer-pause-samantha.wav | 1.62 s | WAIT | SEND | 0.99 |
| timer-pause-samantha.wav | 3.28 s | SEND | SEND | 0.86 |
| timer-pause-daniel.wav | 1.70 s | WAIT | SEND | 0.97 |
| timer-pause-daniel.wav | 3.45 s | SEND | SEND | 0.77 |
| timer-pause-rishi.wav | 1.79 s | WAIT | WAIT | 0.12 |
| timer-pause-rishi.wav | 3.51 s | SEND | WAIT | 0.02 |
| two-questions-samantha.wav | 1.57 s | WAIT | SEND | 0.93 |
| two-questions-samantha.wav | 8.29 s | SEND | SEND | 0.95 |
| two-questions-daniel.wav | 1.71 s | WAIT | SEND | 0.96 |
| two-questions-daniel.wav | 8.87 s | SEND | WAIT | 0.22 |
| two-questions-rishi.wav | 1.55 s | WAIT | SEND | 0.94 |
| two-questions-rishi.wav | 8.85 s | SEND | WAIT | 0.02 |
| spreadsheet-samantha.wav | 7.84 s | SEND | SEND | 0.94 |
| spreadsheet-daniel.wav | 8.43 s | SEND | SEND | 0.52 |
| spreadsheet-rishi.wav | 8.84 s | SEND | WAIT | 0.13 |
