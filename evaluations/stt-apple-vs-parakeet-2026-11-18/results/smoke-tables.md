| Arm | WER | Exact | Key terms | Release→final p50 / p90 ms | First partial p50 ms (sessions) | Setup p50 ms | CPU ms / audio s | Footprint MB (peak) | Resident MB |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| parakeet | 5.4% | 29/40 | 49/58 | 92 / 101 | 2088 (38/40) | 0 | 47 | 24 (42) | 84 |
| dictation-en-IN | 13.4% | 19/40 | 39/58 | 80 / 209 | 1224 (40/40) | 8 | 104 | 33 (42) | 130 |
| dictation-en-US | 8.9% | 24/40 | 41/58 | 63 / 121 | 1228 (40/40) | 8 | 99 | 34 (41) | 136 |
| speech-en-IN | 8.0% | 23/40 | 45/58 | 91 / 113 | 4031 (11/40) | 6 | 47 | 17 (29) | 49 |
| speech-en-IN-fast | 9.6% | 21/40 | 43/58 | 78 / 107 | 1227 (40/40) | 5 | 53 | 14 (25) | 46 |
| speech-en-US-fast | 9.2% | 23/40 | 42/58 | 74 / 104 | 1226 (40/40) | 5 | 47 | 14 (22) | 44 |

| Arm (fresh process) | Trials | Prepare p50 (max) ms | Press→ready p50 (max) ms | Release→final p50 (max) ms | First text p50 ms |
|---|---:|---:|---:|---:|---:|
| parakeet | 3 | 225 (393) | 225 (393) | 93 (96) | 2128 |
| dictation-en-IN | 3 | 92 (96) | 167 (185) | 134 (134) | 828 |
| dictation-en-US | 3 | 90 (92) | 196 (206) | 54 (55) | 1238 |
| speech-en-IN | 3 | 86 (88) | 134 (137) | 136 (143) | 3207 |
| speech-en-IN-fast | 3 | 88 (92) | 129 (136) | 77 (78) | 1224 |
| speech-en-US-fast | 3 | 86 (88) | 130 (132) | 72 (73) | 1228 |

Paired with Parakeet on the same clips (median over rounds):

| Arm | Clips with fewer errors | Same | More errors | Median per-clip release→final Δ ms |
|---|---:|---:|---:|---:|
| dictation-en-IN | 2 | 27 | 11 | -12 |
| dictation-en-US | 4 | 26 | 10 | -25 |
| speech-en-IN | 3 | 28 | 9 | +1 |
| speech-en-IN-fast | 2 | 25 | 13 | -14 |
| speech-en-US-fast | 2 | 25 | 13 | -16 |

Per clip: word errors (median over rounds) · median release→final ms.

| Clip | Words | Audio s | parakeet | dictation-en-IN | dictation-en-US | speech-en-IN | speech-en-IN-fast | speech-en-US-fast |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| in-p01 | 7 | 3.1 | 2 · 89 | 1 · 110 | 2 · 48 | 2 · 85 | 2 · 74 | 2 · 70 |
| in-p02 | 6 | 3.2 | 0 · 93 | 0 · 57 | 0 · 55 | 0 · 82 | 0 · 70 | 0 · 67 |
| in-p03 | 10 | 4.2 | 0 · 102 | 0 · 55 | 0 · 52 | 0 · 113 | 0 · 103 | 0 · 95 |
| in-p04 | 6 | 3.5 | 2 · 96 | 4 · 174 | 0 · 46 | 1 · 97 | 1 · 86 | 0 · 71 |
| in-p05 | 8 | 3.3 | 0 · 92 | 2 · 90 | 1 · 60 | 1 · 97 | 1 · 67 | 1 · 73 |
| in-p06 | 6 | 2.8 | 0 · 88 | 4 · 188 | 3 · 42 | 0 · 79 | 0 · 79 | 0 · 70 |
| in-p07 | 3 | 2.0 | 0 · 102 | 0 · 42 | 0 · 49 | 0 · 64 | 0 · 52 | 0 · 54 |
| in-p08 | 7 | 3.5 | 2 · 101 | 2 · 200 | 2 · 149 | 2 · 97 | 3 · 84 | 3 · 79 |
| in-p09 | 7 | 3.3 | 1 · 96 | 1 · 50 | 1 · 122 | 1 · 90 | 1 · 74 | 1 · 68 |
| in-p10 | 9 | 3.3 | 0 · 85 | 0 · 79 | 0 · 56 | 0 · 82 | 0 · 72 | 0 · 73 |
| in-p11 | 15 | 6.5 | 0 · 80 | 0 · 64 | 0 · 105 | 0 · 138 | 0 · 130 | 0 · 119 |
| in-p12 | 3 | 2.2 | 0 · 63 | 0 · 36 | 0 · 47 | 0 · 65 | 0 · 55 | 0 · 51 |
| in-p13 | 11 | 4.7 | 0 · 93 | 2 · 104 | 0 · 99 | 0 · 110 | 0 · 110 | 0 · 105 |
| in-p14 | 6 | 3.2 | 0 · 94 | 0 · 66 | 0 · 53 | 0 · 80 | 0 · 62 | 0 · 62 |
| in-p15 | 6 | 3.3 | 1 · 94 | 1 · 116 | 1 · 95 | 2 · 96 | 2 · 75 | 2 · 64 |
| in-p16 | 8 | 3.5 | 0 · 86 | 0 · 54 | 0 · 53 | 0 · 75 | 0 · 62 | 0 · 59 |
| in-p17 | 10 | 4.7 | 2 · 100 | 1 · 62 | 1 · 71 | 2 · 114 | 2 · 109 | 2 · 104 |
| in-p18 | 7 | 3.5 | 0 · 96 | 0 · 72 | 0 · 86 | 2 · 90 | 2 · 76 | 2 · 66 |
| in-p19 | 11 | 4.6 | 0 · 92 | 0 · 121 | 1 · 75 | 0 · 111 | 0 · 105 | 0 · 99 |
| in-p20 | 11 | 4.6 | 1 · 90 | 1 · 244 | 1 · 82 | 3 · 112 | 2 · 104 | 2 · 94 |
| us-p01 | 7 | 2.9 | 0 · 83 | 1 · 99 | 0 · 68 | 0 · 91 | 0 · 80 | 0 · 75 |
| us-p02 | 6 | 2.9 | 0 · 86 | 0 · 72 | 0 · 51 | 0 · 78 | 0 · 77 | 0 · 82 |
| us-p03 | 10 | 3.7 | 0 · 97 | 1 · 242 | 1 · 132 | 1 · 114 | 1 · 94 | 1 · 102 |
| us-p04 | 6 | 3.1 | 2 · 97 | 2 · 184 | 0 · 66 | 1 · 99 | 1 · 72 | 0 · 79 |
| us-p05 | 8 | 3.1 | 0 · 93 | 5 · 82 | 2 · 116 | 1 · 77 | 1 · 78 | 1 · 76 |
| us-p06 | 6 | 2.7 | 0 · 91 | 3 · 78 | 0 · 52 | 2 · 92 | 2 · 71 | 2 · 66 |
| us-p07 | 3 | 2.0 | 0 · 71 | 0 · 41 | 0 · 42 | 0 · 53 | 0 · 57 | 0 · 58 |
| us-p08 | 7 | 3.2 | 0 · 70 | 3 · 192 | 3 · 52 | 1 · 95 | 1 · 86 | 2 · 87 |
| us-p09 | 7 | 3.3 | 1 · 163 | 1 · 104 | 0 · 44 | 1 · 90 | 2 · 72 | 2 · 72 |
| us-p10 | 9 | 3.2 | 0 · 89 | 0 · 55 | 0 · 69 | 0 · 90 | 0 · 72 | 0 · 74 |
| us-p11 | 15 | 6.0 | 0 · 161 | 0 · 45 | 0 · 47 | 0 · 126 | 0 · 120 | 0 · 114 |
| us-p12 | 3 | 2.2 | 0 · 79 | 0 · 53 | 0 · 42 | 0 · 70 | 0 · 55 | 0 · 56 |
| us-p13 | 11 | 4.2 | 0 · 88 | 0 · 73 | 0 · 74 | 0 · 111 | 0 · 101 | 0 · 96 |
| us-p14 | 6 | 3.1 | 0 · 84 | 0 · 63 | 0 · 53 | 0 · 74 | 0 · 61 | 0 · 58 |
| us-p15 | 6 | 3.3 | 1 · 71 | 1 · 84 | 3 · 93 | 1 · 87 | 1 · 78 | 1 · 76 |
| us-p16 | 8 | 2.9 | 0 · 79 | 0 · 51 | 0 · 48 | 0 · 84 | 0 · 79 | 0 · 80 |
| us-p17 | 10 | 4.4 | 2 · 101 | 2 · 208 | 3 · 80 | 0 · 108 | 3 · 106 | 3 · 100 |
| us-p18 | 7 | 3.2 | 0 · 93 | 0 · 99 | 0 · 123 | 1 · 84 | 1 · 79 | 1 · 72 |
| us-p19 | 11 | 4.2 | 0 · 97 | 2 · 224 | 1 · 84 | 0 · 104 | 0 · 106 | 0 · 104 |
| us-p20 | 11 | 4.1 | 0 · 74 | 2 · 244 | 2 · 121 | 0 · 110 | 1 · 96 | 1 · 91 |

Transcripts where any arm made an error (round 1):

- **in-p01** reference: Open Xcode and run the unit tests.
  - parakeet: Open the code and run the unit tests.
  - dictation-en-IN: Open Xcode and run the unit test
  - dictation-en-US: Open ZIP Code and run the unit tests
  - speech-en-IN: Opens code and run the unit tests.
  - speech-en-IN-fast: Opens code and run the unit tests.
  - speech-en-US-fast: Opens code and run the unit tests.
- **in-p04** reference: Summarize my unread emails from GitHub.
  - parakeet: Summarize my 100 emails from GitHub.
  - dictation-en-IN: Is my hundred emails from the hub?
  - speech-en-IN: Summarise my unread emails from GitHub.
  - speech-en-IN-fast: Summarise my unread emails from GitHub.
- **in-p05** reference: Push this branch and open a pull request.
  - dictation-en-IN: Push this branch and open up request
  - dictation-en-US: Push this branch and open a pool request
  - speech-en-IN: Push this branch and open a full request.
  - speech-en-IN-fast: Push this branch and open a full request.
  - speech-en-US-fast: Push this branch and open a full request.
- **in-p06** reference: Ask Codex why the build failed.
  - dictation-en-IN: Aa code by the bill failed
  - dictation-en-US: Aas Kodex, why the bill failed
- **in-p08** reference: Search Slack for the Kubernetes deploy thread.
  - parakeet: Search Slack for the Kuba needs deploy thread.
  - dictation-en-IN: Search Slack for The Cuban eats deploy thread
  - dictation-en-US: Search Slack for the Cuban needs deploy thread
  - speech-en-IN: Search slack for the Cuba needs deploy thread.
  - speech-en-IN-fast: Search like for the Cuban needs deploy thread.
  - speech-en-US-fast: Search like for the Cuban needs deploy thread.
- **in-p09** reference: Open Oko settings and change the shortcut.
  - parakeet: Open Oco settings and change the shortcut.
  - dictation-en-IN: Open auto settings and change the shortcut
  - dictation-en-US: Open Ako settings and change the shortcut
  - speech-en-IN: Open auto settings and change the shortcut.
  - speech-en-IN-fast: Open audio settings and change the shortcut.
  - speech-en-US-fast: Open audio settings and change the shortcut.
- **in-p13** reference: Convert the PDF in my Downloads folder to a Word document.
  - dictation-en-IN: Convert the PDF in my downloads folder to our document
- **in-p15** reference: Check whether the Supabase migration finished.
  - parakeet: Check whether the superbase migration finished.
  - dictation-en-IN: Check whether The Superbase migration finished
  - dictation-en-US: Check whether the Superbase migration finished
  - speech-en-IN: Check whether the super base migration finished.
  - speech-en-IN-fast: Check whether the super-based migration finished.
  - speech-en-US-fast: Check whether the super-based migration finished.
- **in-p17** reference: Why is the SwiftUI preview crashing after the API change?
  - parakeet: Why is the Swift UE preview crashing after the API change?
  - dictation-en-IN: Why is the swift preview crashing after the API change?
  - dictation-en-US: Why is the swift preview crashing after the API change?
  - speech-en-IN: Why is the Swift we preview crashing after the API change?
  - speech-en-IN-fast: Why is the Swift we preview crashing after the API change?
  - speech-en-US-fast: Why is the Swift we preview crashing after the API change?
- **in-p18** reference: Close all my Chrome tabs except Gmail.
  - speech-en-IN: Close all microme tabs except Gmail.
  - speech-en-IN-fast: Close all microme tabs except Gmail.
  - speech-en-US-fast: Close all microme tabs except Gmail.
- **in-p19** reference: Export the Figma frames as PNG and drop them in Notion.
  - dictation-en-US: Export the Sigma frames as PNG and drop them in notion
- **in-p20** reference: Write a regex that matches every JSON key in this file.
  - parakeet: Write a rejects that matches every JSON key in this file.
  - dictation-en-IN: Write a rejects that matches every JSON key in this file
  - dictation-en-US: Write a reject that matches every JSON key in this file
  - speech-en-IN: Right or rejects that matches every JSON key in this file.
  - speech-en-IN-fast: Write or rejects that matches every JSON key in this file.
  - speech-en-US-fast: Write or rejects that matches every JSON key in this file.
- **us-p01** reference: Open Xcode and run the unit tests.
  - dictation-en-IN: Open Xcode and run the unit test
- **us-p03** reference: Reply to Abhishek and say I'll send the draft tonight.
  - dictation-en-IN: Reply to Asha and say, I'll send the draft tonight
  - dictation-en-US: Reply to Avishka and say I'll send the draft tonight
  - speech-en-IN: Reply to Abishek and say I'll send the draft tonight.
  - speech-en-IN-fast: Reply to Abisek and say I'll send the draft tonight.
  - speech-en-US-fast: Reply to Abishek and say I'll send the draft tonight.
- **us-p04** reference: Summarize my unread emails from GitHub.
  - parakeet: Summarize my on read emails from GitHub.
  - dictation-en-IN: Is my unread emails from hub?
  - speech-en-IN: Summarise my unread emails from GitHub.
  - speech-en-IN-fast: Summarise my unread emails from GitHub.
- **us-p05** reference: Push this branch and open a pull request.
  - dictation-en-IN: Push this brand, gentle opening request
  - dictation-en-US: Push this branch and open up your request
  - speech-en-IN: Push this branch and open a pool request.
  - speech-en-IN-fast: Push this branch and open a pool request.
  - speech-en-US-fast: Push this branch and open a pool request.
- **us-p06** reference: Ask Codex why the build failed.
  - dictation-en-IN: Pass code XY, the build failed
  - speech-en-IN: Ask Code X why the build failed.
  - speech-en-IN-fast: Ask code X why the build failed.
  - speech-en-US-fast: Ask code XY the build failed.
- **us-p08** reference: Search Slack for the Kubernetes deploy thread.
  - dictation-en-IN: Search Slack for the Kuber needs, deployed thread
  - dictation-en-US: Search Slack for the Cuba needs deployed thread
  - speech-en-IN: Search Slack for the Cubernates Deploy thread.
  - speech-en-IN-fast: Search slack for the Cubernates Deploy thread.
  - speech-en-US-fast: Search slack for the Cuber Needs Deploy thread.
- **us-p09** reference: Open Oko settings and change the shortcut.
  - parakeet: Open Oco settings and change the shortcut.
  - dictation-en-IN: Open settings and change the shortcut
  - speech-en-IN: Open Oco settings and change the shortcut.
  - speech-en-IN-fast: Open Oco settings and change a shortcut.
  - speech-en-US-fast: Open Oco settings and change a shortcut.
- **us-p15** reference: Check whether the Supabase migration finished.
  - parakeet: Check whether the superbase migration finished.
  - dictation-en-IN: Check whether the Superbase migration finished
  - dictation-en-US: Check whether the soup the base migration finished
  - speech-en-IN: Check whether the superbase migration finished.
  - speech-en-IN-fast: Check whether the superbase migration finished.
  - speech-en-US-fast: Check whether the superbase migration finished.
- **us-p17** reference: Why is the SwiftUI preview crashing after the API change?
  - parakeet: Why is the Swift 2i preview crashing after the API change?
  - dictation-en-IN: Why is the switch? I preview crashing after the API change?
  - dictation-en-US: Why is the swift too high preview crashing after the API change?
  - speech-en-IN-fast: Why is the Swift 2 high preview crashing after the API change?
  - speech-en-US-fast: Why is the Swift 2 high preview crashing after the API change?
- **us-p18** reference: Close all my Chrome tabs except Gmail.
  - speech-en-IN: Close all my Chrome Tabs Xf Gmail.
  - speech-en-IN-fast: Close all my Chrome Tabs Xf Gmail.
  - speech-en-US-fast: Close all my Chrome Tabs Xf Gmail.
- **us-p19** reference: Export the Figma frames as PNG and drop them in Notion.
  - dictation-en-IN: Export the Figma frame is PNG and drop them in notion
  - dictation-en-US: Export the Sigma frames as PNG and drop them in notion
- **us-p20** reference: Write a regex that matches every JSON key in this file.
  - dictation-en-IN: Write a X that matches every key in this file
  - dictation-en-US: Write a rag that matches every J key in this file
  - speech-en-IN-fast: Ride a regex that matches every JSON key in this file.
  - speech-en-US-fast: Ride a regex that matches every JSON key in this file.
