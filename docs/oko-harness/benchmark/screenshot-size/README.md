# Screenshot size

**Send this:** not measured yet.
**Drop old pictures after turn:** not measured yet.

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

### Predictions

- Reading holds at 1024, loses its first small grey text at 896, and is clearly worse at 768 and 640.
- Pointing at normal targets holds everywhere. Small and dense ones start to miss at 768.
- The candidate is 1024 or 896.
- JPEG 60 reads as well as 80; JPEG 40 loses small grey text. WebP 80 is about a quarter smaller than JPEG 80 and reads the same.
- A picture's tokens are within 5% of ceil(width/32) × ceil(height/32) × 1.2.
- On a 5K or ultrawide display a fixed 1280 is already too small for the small text, so the rule has to be a scale, not a width.
- A 1280 picture adds 0.1 to 0.3 s before the first word; going smaller wins back at most 0.1 s.
- Dropping a picture on the next turn is cheapest almost from the start, because in a turn with one call the answer behind the picture is new to the cache anyway. The first sums said turn 7.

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
