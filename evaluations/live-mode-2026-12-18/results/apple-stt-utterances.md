### Apple live transcriber (SpeechTranscriber, volatile + fast results)

- Median time to first words: **1.12 s** after speech starts
- Median time until the last word shows: **0.74 s** after speech ends (max 1.04 s; 1 clip(s) never showed it)
- Median time until the text stops changing: **1.74 s** after speech ends
- Word error rate against the script: **3.7%** (10/273 words)
- Setup per session (not on the voice path if kept open): median 0.03 s

| Clip | First words | Last word shown | Settled | Word errors |
|---|---:|---:|---:|---:|
| weather-samantha.wav | 1.13 s | 0.88 s | 1.80 s | 0/7 |
| weather-daniel.wav | 1.11 s | 0.82 s | 1.75 s | 0/7 |
| weather-rishi.wav | 1.11 s | 0.77 s | 1.77 s | 0/7 |
| email-pause-samantha.wav | 1.12 s | -0.06 s | 1.77 s | 0/20 |
| email-pause-daniel.wav | 1.12 s | 0.74 s | 1.77 s | 0/20 |
| email-pause-rishi.wav | 1.12 s | -0.06 s | 1.80 s | 1/20 |
| search-pause-samantha.wav | 1.12 s | 0.40 s | 1.35 s | 0/11 |
| search-pause-daniel.wav | 1.11 s | 0.93 s | 0.97 s | 0/11 |
| search-pause-rishi.wav | 1.13 s | 0.11 s | 1.78 s | 0/11 |
| timer-pause-samantha.wav | 1.12 s | 1.04 s | 1.77 s | 0/6 |
| timer-pause-daniel.wav | 1.11 s | 0.87 s | 1.76 s | 0/6 |
| timer-pause-rishi.wav | 1.12 s | 0.81 s | 1.73 s | 0/6 |
| two-questions-samantha.wav | 1.12 s | 0.83 s | 0.89 s | 1/19 |
| two-questions-daniel.wav | 1.12 s | 0.24 s | 1.20 s | 0/19 |
| two-questions-rishi.wav | 1.11 s | never | 1.21 s | 1/19 |
| spreadsheet-samantha.wav | 1.11 s | 0.29 s | 1.33 s | 1/28 |
| spreadsheet-daniel.wav | 1.11 s | 0.68 s | 1.64 s | 4/28 |
| spreadsheet-rishi.wav | 1.12 s | 0.28 s | 1.23 s | 2/28 |
