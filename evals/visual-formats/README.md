# Visual formats

When Oko shows something that isn't on the screen, what should the model write? This eval tests the canvas functions in [canvas.md](../../docs/oko-alive/canvas.md): the exact set Oko would implement, through Oko's own harness, on 50 tasks. It answers the "who builds it" point in [Oko alive](../../docs/oko-alive/README.md).

**Status, 23 November 2026:** built and checked on made-up answers. No live run yet, and nothing reviewed.

## What's tested

Every format is Oko's [prompts.md](../../Sources/Agent/prompts.md) with its "Show, guide, and act on screen" section swapped for the format's version, plus the skills prompt, joined the way Oko joins them. The model gets Oko's tools; if it calls one, it's told the tool isn't available here and carries on.

| Format | File | A card's text is | Who styles the words |
| --- | --- | --- | --- |
| `canvas` | [canvas.md](formats/canvas.md) | Markdown | Oko |
| `html-words` | [html-words.md](formats/html-words.md), swapped into canvas.md | HTML | The model |
| `mermaid` | [mermaid.md](formats/mermaid.md), swapped into canvas.md | Markdown, plus Mermaid `diagram()` for anything with connections | Oko |
| `html` | [mermaid.md](formats/mermaid.md), then [html.md](formats/html.md), swapped into canvas.md | Markdown. `html()` joins cards, charts and diagrams for pictures, layouts and anything that moves, and `circle()` is dropped: HTML and SVG over Oko's base stylesheet, grown with `add()` (inside `#id`, or replacing an element by id); a later `<style>` wins and animates | Oko for cards; the model, with Oko's classes and colours, inside `html()` |

Each format changes only its swap blocks; everything else is the same prompt. The `html` prompt is the `mermaid` prompt with html.md's blocks swapped in: it adds `html()` and drops `circle()`, and stays under 600 tokens more than Mermaid (473 on 24 November; 498 before `circle()` was dropped).

## Questions

| | Question | Answers | What you do |
| --- | --- | --- | --- |
| Q1 | Can the model build readable canvases with these functions? | All 50 tasks, `canvas`, repeat 1 | Mark each answer ✓ or ✗, with tags for what broke |
| Q2 | Words as Markdown cards, or as HTML? | 16 tasks × 3 repeats, both formats, shown as A and B | Pick the better-looking one, blind |

Q2's tasks are the ones with the most words: 04, 05, 07, 08, 09, 12, 17, 21, 24, 27, 31, 36, 39, 41, 45 and 47.

**How each is decided:**
- **Q1** passes with at least 40 of 50 working. Otherwise the tags say what to fix first: overlaps and cut-off text point at the layout rules, missed links and marks at names, too much or too little at the "when to build a canvas" table.
- **Q2** keeps HTML only if it wins at least twice as many pairs as Markdown cards. Otherwise cards stay: they're native, need no web view, and look the same every time.

The runner also records, for every answer, when the voice starts, when the first part appears, any time the voice waits, tokens, and statements Oko would skip or ignore. These are facts for context, not grades.

## Run it

1. Prepare a run. With no options it's all 50 tasks, both formats, 3 repeats, on gpt-6-luna at low effort, Oko's default:
   ```sh
   python3 evals/visual-formats/run.py prepare --name full
   ```
   This writes `runs/<date>-full/` and checks every example in both prompts against the spec.
2. Quit your Oko: the run uses its ChatGPT sign-in. The run opens a test copy of Oko of its own; leave that one open until it ends.
   ```sh
   python3 evals/visual-formats/run.py run evals/visual-formats/runs/<date>-full
   ```
   It skips answers already written, so a stopped run picks up where it left off.
3. Open the viewer:
   ```sh
   python3 evals/visual-formats/serve.py
   ```
   Then go to `http://127.0.0.1:4178/`. The "evals" configuration in `.claude/launch.json` starts the same server.

## Reviewing

The viewer opens each answer at its end state. Play replays it at Oko's pace, in Oko's own Phonon voice: each sentence lasts as long as its clip, and parts appear with the sentence before them. `run.py run` records the voice when the jobs finish; for an older run, `python3 evals/visual-formats/voice.py runs/<run>` (about a minute for 51 answers). A run without voice falls back to words ÷ 2.5 seconds. V turns the voice off, or picks the side that speaks when comparing. The bar under the screen shows speech in grey, waits in red, and a tick for each part.

- The panel on the right shows the task, a good answer, its links and points, and what Oko would report about the answer, in red. Click a report or a statement to jump to it.
- For Q1, pick `canvas` and mark ✓ or ✗ with tags. For Q2, pick Blind A/B; the formats are hidden until you open `key.json`.
- Verdicts save to `runs/<run>/review.json` as you go.
- Keys: Space plays, ← → step, J K change task, 1 2 3 change repeat, Y N mark, A S B pick. Press ? in the viewer for the list.

## Baseline set

Ten visual-heavy tasks, kept fixed so runs on different prompts or models can be compared: **08, 17, 21, 31, 36, 39, 41, 43, 45, 51**. Between them they need a chart from given data, an explanation built step by step, a structure, linked tables, a crash, a kept list, links to the screen, lanes and an animation driven by the voice.

- `2026-11-24-baseline-sol`: the first set (26, 31, 35, 36, 39, 40, 41, 43, 45, 49), Mermaid prompt, gpt-6.2-sol low.
- `2026-11-24-baseline2-sol`: the current set, same prompt and model. 08, 17, 21 and 51 replaced 26, 35, 40 and 49.
- `2026-11-24-all51-html-sol`: all 51 tasks, the baseline 10 among them, on the `html` format (the Mermaid prompt plus `html()`), same model. Its `analysis-prompt.md` is the brief for an agent to analyse it.

## Predictions

Written on 23 November 2026, before any run:

- Most Q1 breaks will be in placed diagrams (overlaps and long nodes), not in stacked cards or charts.
- Names will mostly resolve; misses will be words inside cards.
- HTML words will vary from answer to answer, show their first part later, and won't win Q2 clearly.

## Decisions

Each gets a dated line here and goes into [Oko alive](../../docs/oko-alive/README.md).

- **24 November 2026: card text stays Markdown.** In run `2026-11-24-words-md-vs-html` (16 word tasks, gpt-6.1-terra medium, one pass, Mermaid prompt in both), HTML cards used only `<b>`, `<br>`, `<p>` and one table: what Markdown already gives. They never used `<style>` or inline styles. They cost more characters and about 7% more output tokens, and showed the first card no sooner. Where the pairs looked different, it was the model choosing what to build, not the markup. HTML needs a web view and a sanitizer natively, so it doesn't earn its place.

## Files

| Path | What |
| --- | --- |
| [formats/](formats/) | The two prompt sections |
| [tasks/](tasks/README.md) | 50 tasks, one JSON file each |
| [screens/](screens/README.md) | The made-up screenshots tasks are sent with |
| [runs/](runs/README.md) | One folder per run |
| `run.py` | Prepares and runs |
| `voice.py` | Speaks a run's answers with Oko's Phonon voice, for the viewer |
| `serve.py`, [viewer/](viewer/) | The review viewer |
| [Tests/Evals/VisualFormatEvalTests.swift](../../Tests/Evals/VisualFormatEvalTests.swift) | The live runner inside Oko's test host |
| [Design/present/canvas/](../../Design/present/canvas/README.md) | The renderer and spec table the viewer draws with |

The first runs, of formats since replaced, are kept in [evaluations/visual-formats-2026-11-23](../../evaluations/visual-formats-2026-11-23/README.md).
