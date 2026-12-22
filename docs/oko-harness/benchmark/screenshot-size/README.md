# Screenshot size

How small can the picture of the screen be before the model reads or points worse, and when should an old one leave the chat?

**Oko sends 1024 px, JPEG, quality 80** since 22 December 2026. Before that it was 1280. It is the founder's choice of the safe step: no more mistakes than 1280 so far, but the final questions are still unasked.
**Old pictures leave on the next turn**, as before ([why](OLD_PICTURES.md)).

## Result so far

gpt-6.3-astra, effort high, 49 questions at every size, 22 December 2026:

| Picture | Reading | Pointing | Picture tokens | KB | Whole answer against 1280 (95%) |
|---|---|---|---|---|---|
| 1280 px | 24 of 25 | 24 of 24 | 1,248 | 258 | — |
| **1024 px** | **24 of 25** | **24 of 24** | **807** | **188** | **−0.4 s (−1.0 to −0.0)** |
| 896 px | 24 of 25 | 24 of 24 | 639 | 151 | +0.8 s (−0.1 to +1.4) |
| 768 px | 21 of 25 | 24 of 24 | 461 | 117 | +0.6 s (−0.2 to +1.3) |
| 640 px | 21 of 25 | 24 of 24 | 312 | 90 | +0.7 s (+0.0 to +2.7) |

- **Reading breaks first.** At 768 and 640 px it misread small print: a contract number, a version and a board number.
- **Pointing holds even at 640 px**, on targets of 13 to 20 points. Big external displays are not tested.
- **Smaller is not faster.** It thought before answering in 19 of 49 answers at 1280 px and in 43 at 640. Sending 640 instead of 1280 saved 0.04 s.
- **25 reading questions prove little.** A size that fails 1 in 10 still gets through all of them about 7 times in 100.

![The same small print at four sizes, with what the model read](results/2026-12-22-gpt-6.3-astra-high/what-broke.png)

![Four targets of 14 to 20 points at 640 px, with where the model pointed](results/2026-12-22-gpt-6.3-astra-high/pointing-640.png)

All counts are in the [tables](results/2026-12-22-gpt-6.3-astra-high/tables.md), every answer on the created screens in the [sheet](results/2026-12-22-gpt-6.3-astra-high/sheet.html).

## Go on

ChatGPT's usage limit stopped the run after 280 requests. First draw the created screens and build:

```bash
cd docs/oko-harness/benchmark/screenshot-size
python3 make/make_screens.py screens/made && python3 make/make_screens.py screens/large --large
python3 run.py build
```

| Next | Command | Requests |
|---|---|---|
| 1. Confirm 1024, and 896 with it, on the 144 kept-back questions | `python3 run.py confirm --candidate 1024 --results results/2026-12-22-gpt-6.3-astra-high` | 864 |
| 2. Speed at effort low, as in live mode | the same with `time --winner 1024` | 160 |
| 3. Old pictures in real chats | `chats`, `earlier`, `wait`, each with `--winner 1024` | about 270 |
| 4. Other formats, effort low, big displays | `format`, `low`, `large`, each with `--winner 1024` | about 680 |

Then `python3 report.py results/<name>`, read every wrong answer by hand, and update this page. The [rules](RULES.md) say what counts as passed.

- A stopped step goes on with the same command. It stops at the first usage limit and keeps every answer.
- It quits Oko while it asks, after 5 quiet minutes, and opens it again.
- Most of the cost is Oko's rules, not the pictures: 85% against 8% in this run. Questions now go one by one on one open connection so the rules come from the cache; the saving is not measured yet.
- For a new model: `python3 run.py all --model <model> --effort <effort>`. It writes a new results folder.

## Files

| File | What it is |
|---|---|
| [RULES.md](RULES.md) | what counts as good enough, the questions, predictions and changes |
| [OLD_PICTURES.md](OLD_PICTURES.md), [drop_maths.py](drop_maths.py) | keeping or dropping old pictures |
| [run.py](run.py), [plan.py](plan.py) | runs the steps; what each one asks |
| [score.py](score.py), [report.py](report.py) | right or wrong; tables and sheet |
| [questions.py](questions.py), [split.json](split.json), `screens/`, `make/` | the screens and their questions ([preview](preview.jpg)) |
| [ScreenshotSizeBenchmarkTests.swift](../../../../Tests/Benchmarks/Harness/ScreenshotSizeBenchmarkTests.swift) | asks the model through the app's own code |
| `~/.oko/benchmarks/screenshot-size/` | the founder's 20 real screens, all raw answers and the full sheet; only on that Mac, never committed |
