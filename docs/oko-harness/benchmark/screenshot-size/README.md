# Screenshot size

**Send this:** not settled. Keep today's 1280 px, JPEG, quality 80 until the kept-back questions are asked. Early sign: 896 px.
**Drop old pictures after turn:** 1, as today. This comes from the sums and from token counts Oko had recorded; the check with real 20-turn chats is still open.

**Status, 22 December 2026:** two ChatGPT accounts reached their usage limit, the second after 263 requests. 49 of the 120 choosing questions were answered at all five sizes, 245 answers. The 144 kept-back questions have not been asked.

| Picture | Reading | Pointing |
|---|---|---|
| 1280 px | 24 of 25 | 24 of 24 |
| 1024 px | 24 of 25 | 24 of 24 |
| 896 px | 24 of 25 | 24 of 24 |
| 768 px | 21 of 25 | 24 of 24 |
| 640 px | 21 of 25 | 24 of 24 |

At 768 and 640 px it misread small print: a contract number, a version number and a small board number. 25 reading questions are too few to say 896 is as good: a size that fails 1 question in 10 would still get through all of them about 7 times in 100. All answers were read by hand; the [sheet](results/2026-12-22-gpt-6.3-astra-high/sheet.html) shows those on the created screens, the [tables](results/2026-12-22-gpt-6.3-astra-high/tables.md) all counts.

![The same small print at four sizes, with what the model read](results/2026-12-22-gpt-6.3-astra-high/what-broke.png)

![Four targets of 14 to 20 points at 640 px, with where the model pointed](results/2026-12-22-gpt-6.3-astra-high/pointing-640.png)

**A smaller picture was not faster.** The same 49 questions at effort high, four at once, compared with 1280 px:

| Picture | Picture tokens | Picture, KB | Thought before answering | Whole answer, median difference (95%) |
|---|---|---|---|---|
| 1280 px | 1,248 | 258 | 19 of 49 | — |
| 1024 px | 807 | 188 | 25 of 49 | −0.4 s (−1.0 to −0.0) |
| 896 px | 639 | 151 | 31 of 49 | +0.8 s (−0.1 to +1.4) |
| 768 px | 461 | 117 | 38 of 49 | +0.6 s (−0.2 to +1.3) |
| 640 px | 312 | 90 | 43 of 49 | +0.7 s (+0.0 to +2.7) |

The smaller the picture, the more often the model thought first. Sending 640 px instead of 1280 saved 0.04 s. Live mode runs at effort low; the time step, which measures that, has not run.

Oko sends a picture of the screen with every request: a JPEG, 1280 pixels on its long side, quality 80. A smaller one costs fewer tokens and uploads faster. This benchmark finds the smallest picture the model still reads and points on as well as today's, and the turn after which an old picture should leave the chat. It is meant to be run again for every new model.

## Rules, written down before the first run (22 December 2026)

**Good enough** means, on the 144 questions kept back, for reading and for pointing separately:

1. At most 2 points worse than 1280.
2. The 95% interval of that difference does not go below 5 points worse (paired, screens drawn again 10,000 times).
3. No kind of target (normal, small, dense) more than 10 points worse.
4. Each of the two rounds alone also passes rule 1.

A size that fails is out, and the next bigger one is confirmed the same way. The rule is not softened afterwards.

**The candidate** is the smallest size that is, like every size above it, at most 2 points worse than 1280 on the 120 choosing questions, in reading and in pointing, with no kind of target more than 10 points worse. If none is, 1024 is confirmed anyway.

**Right** means:

- Reading: an accepted value stands in the answer. 13:57 may be said as 1:57 p.m., 27 as twenty-seven. Every wrong answer and a sample of the right ones are read by hand. A verdict changed by hand counts for the same answer at every size (`verdicts.json`).
- Pointing: the first pointer lands in the target, or at most 4 points outside it, and is nearer to it than to the neighbours marked for that question. The 24 old questions keep their old rule: 8 points, no neighbours.
- No pointer, or no answer, is wrong. A request that failed is asked again.

**Split** ([split.json](split.json), fixed seed): 8 real, 8 created and the 8 old flat screens to choose with; 12 real and 12 created stay unseen until the end.

**The 60 hardest** choosing questions are those with the most wrong answers over the five sizes; between equals, the smallest target.

**Changed after the 10 try-out questions, before any that count:** every question now follows a fixed "Hi." and "Hello!", the same for every size. It was meant to keep Oko's rules, about 9,000 tokens, in the cache. It hardly did: 75 of the first 261 requests found them there. The greeting stays, so that all questions are asked the same way. The try-out answers are not counted; the questions are asked again.

**Changed before the chat step:** the 20-turn chats run on one open connection, as in the app, instead of a new one per request.

**Changed after the first 249 answers:**

- The scorer took "December 18, 2026" for one number and did not know "percent" for "%". Two questions were marked wrong although the answers were right. The fix is the same for every size.
- Questions are asked one by one on one open connection, no longer four at once. Of the first 261 requests only 75 found Oko's rules in the cache, and a request cost about 1.7 credits by the price list. How much the open connection saves is not measured yet.
- The choosing part ends at 49 questions, which came in a shuffled order. By the rule above they name 896 px as the candidate. The kept-back questions and the pass mark stay as they were.

### Predictions

- Reading holds at 1024, loses its first small grey text at 896, and is clearly worse at 768 and 640.
- Pointing at normal targets holds everywhere. Small and dense ones start to miss at 768.
- The candidate is 1024 or 896.
- JPEG 60 reads as well as 80; JPEG 40 loses small grey text. WebP 80 is about a quarter smaller than JPEG 80 and reads the same.
- A picture's tokens are within 5% of ceil(width/32) × ceil(height/32) × 1.2.
- On a 5K or ultrawide display a fixed 1280 is already too small for the small text, so the rule has to be a scale, not a width.
- A 1280 picture adds 0.1 to 0.3 s before the first word; going smaller wins back at most 0.1 s.
- Dropping a picture on the next turn is cheapest almost from the start, because in a turn with one call the answer behind the picture is new to the cache anyway. The first sums said turn 7.

## Keeping or dropping old pictures

The sums are in [drop_maths.md](drop_maths.md), made by [drop_maths.py](drop_maths.py) from the official prices of 22 December 2026.

| Size | Tokens | Keep all, 100 turns | Note next turn, 100 turns | Keep all, 1 call in 6 cold | Note, 1 call in 6 cold |
|---|---|---|---|---|---|
| 1280 | 1,248 | $2.32 | $2.14 | $5.87 | $4.82 |
| 1024 | 807 | $1.80 | $1.70 | $5.03 | $4.38 |
| 896 | 639 | $1.60 | $1.53 | $4.71 | $4.21 |
| 768 | 461 | $1.39 | $1.36 | $4.38 | $4.03 |
| 640 | 312 | $1.22 | $1.21 | $4.09 | $3.89 |

Input only, gpt-6.3-astra at API prices, chats of 10 turns, 200 tokens of text a turn, one call per turn.

- **Measured:** a picture costs exactly the tokens of the formula. Between the five sizes the reported input differed by 442, 168, 178 and 148 tokens; the formula says 441, 168, 178 and 149.
- **Measured, in Oko's records of 18 to 22 December (88 calls that followed another in the same chat):** the last answer was never in the cache. In 55 the cached part was exactly the request before, in 23 it was shorter, and 10 found the cache cold.
- **So** in a turn with one call there is almost nothing behind the picture that has to be read again, and the note is cheaper from turn 2 at 1280 px, 3 at 1024, 4 at 896, 6 at 768 and 9 at 640. The first sums counted the answer as read again and said turn 7.
- **The exception:** turns with tools. With 2,200 tokens in 3 calls, keeping every picture is cheaper for 14 turns at 1280 px, but only if the cache never goes cold; with 1 call in 6 cold it is 2 turns.
- **Still open:** two real chats of 20 turns, what the note does to answers about an earlier screen, and how much later the first word comes with 5 and 10 pictures in the chat.

## The questions

| Screens | How many | Questions | Where |
|---|---|---|---|
| Real, from the founder's Mac | 20 | 120 | `screens/real/`, only on that Mac |
| Created: menu bar, Dock, Stage Manager, photo wallpaper, overlapping windows | 20 | 120 | [screens/made/](screens/made/screens.json), drawn by `make/make_screens.py` |
| Flat ones of the [eval of 28 November](../../../../evals/screenshot-quality/README.md) | 8 | 24 | [screens/drawn/](screens/drawn/screens.json), pictures included |
| Created for a 5K and an ultrawide display | 8 | 48 | [screens/large/](screens/large/screens-large.json), drawn by `make/make_screens.py --large` |

Every real and created screen has three reading and three pointing questions: one normal target, one small one of 16 to 24 points, one in a dense row or the menu bar. The place of a created target comes from the page itself; on the real screens it was measured by hand and checked by eye. As sent, the real pictures weigh 218 to 423 KB (median 293) and the created ones 246 to 416 KB (median 294). The flat ones weigh about 90 KB, which is why they passed too easily.

Pictures and answers of the real screens are never committed; only counts are.

## Run it

```bash
cd docs/oko-harness/benchmark/screenshot-size
python3 make/make_screens.py screens/made && python3 make/make_screens.py screens/large --large
python3 run.py build
python3 run.py all --model gpt-6.3-astra --effort high
```

`all` goes through every step by the rules above and writes a new `results/<date>-<model>-<effort>/`; an older run is never written over. A run that was stopped goes on with `python3 run.py all --results results/<name>`. It quits Oko while it asks, because only one program may use the sign-in, and opens it again. `python3 report.py results/<name>` writes the tables and the sheet.

| File | What it does |
|---|---|
| [run.py](run.py) | takes the turn, runs the steps, counts requests |
| [plan.py](plan.py) | what each step asks |
| [score.py](score.py) | right or wrong, intervals, the rule |
| [report.py](report.py) | tables and the sheet of every answer |
| [drop_maths.py](drop_maths.py) | the sums for keeping or dropping old pictures |
| [ScreenshotSizeBenchmarkTests.swift](../../../../Tests/Benchmarks/Harness/ScreenshotSizeBenchmarkTests.swift) | asks the model through the app's own code |

In a results folder, `tables.md`, `sheet.html` and `verdicts.json` are committed. `raw/` holds the answers, the pictures that were sent and the sheet with the real screens, and stays on the Mac that ran it. The full set of screens is 110 MB of PNG files and is not committed either: the two commands above draw the created ones again from [make/](make/), and [preview.jpg](preview.jpg) shows them.
