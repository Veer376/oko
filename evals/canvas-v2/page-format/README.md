# Format test: how should Oko's canvas be written?

Asks, one decision at a time, whether the model writes a canvas as correctly, as cheaply and as promptly in another format as it does in today's. It measures how the model writes. The app can draw only today's format, so nothing here shows how an answer looks. The decisions it serves are in [Canvas v2: decisions](../../../docs/oko-alive/canvas-v2.md).

## The runs

Each run is one format, in its own run folder, with the same tasks, model and effort. Every run is compared with `app`; no run mixes two formats.

| Run | What changes against `app` | Decision it serves |
| --- | --- | --- |
| `app` | nothing: today's prompt and skill | the baseline |
| `before` | the prompt and skills of an earlier Oko (`--prompt-from`, `--skills-from`) | did a change to the prompt help |
| `bare` | tags are written straight into the block; `html()` is gone | drop `html()`? |
| `say` | a sentence that brings in an element is that element's `say="…"`; `html()` stays | sentence on the element? |
| `page` | everything shown, said or marked is a tag; only actions are calls | everything as tags? |

The prompt and canvas skill of `bare`, `say` and `page` are rebuilt from the app's own by `page.mjs`, so each says the same things as the app and differs in the one stated way.

| | `app` | `bare` | `say` | `page` |
| --- | --- | --- | --- | --- |
| A sentence | `say("…")` on its own line | as `app` | `say="…"` on the element it brings in; `say("…")` before a chart, a diagram or a mark | `<say>…</say>`, anywhere, also inside a table or a drawing |
| A canvas | `canvas(id: …, title: …)` | as `app` | as `app` | `<canvas id title>` … `</canvas>` |
| What is in it | `html(on:, id:, text: """…""")` | tag lines after `canvas()` | as `app` | written straight into the canvas |
| Growing it | `add(to: "canvas.part:#id", text: …)` | tag lines after the next `say()`; `<add to="#id">` inside a closed element | later elements of the same `html()`, each with its `say`; `add()` after another call | writing on after the next `<say>`; `<add to="#id">` |
| Chart, diagram, equation | `chart()`, `diagram()`, `card()` | as `app` | as `app` | `<chart>`, `<diagram>`, `<equation>` |
| A mark | `ring(at: "canvas.part:#id")` | `ring(at: "canvas.id")` | as `app` | `<ring at="canvas.id"/>` |
| An action | `click(…)`, `open(…)` | as `app` | as `app` | the same calls, outside any canvas |

The page format's rules are in [language.md](language.md). The wording `bare` and `say` change is the table of passages in `page.mjs`.

## Running it

```sh
python3 evals/canvas-v2/prepare.py --name format-app  --format app  --repeats 3 --tasks <ids>
python3 evals/canvas-v2/prepare.py --name format-bare --format bare --repeats 3 --tasks <ids>
python3 evals/canvas-v2/prepare.py --name format-say  --format say  --repeats 3 --tasks <ids>
python3 evals/canvas-v2/prepare.py --name format-page --format page --repeats 3 --tasks <ids>
python3 evals/canvas-v2/prepare.py --name format-before --arm before --prompt-from <prompts.md> --skills-from <Skills> --repeats 3 --tasks <ids>
python3 evals/visual-formats/run.py run evals/visual-formats/runs/<date>-format-app --no-voice      (quit your Oko first; once per folder)
node evals/canvas-v2/page-format/measure.mjs evals/visual-formats/runs/<date>-format-* --list
```

## What is measured

`measure.mjs` reads each recorded reply as the model wrote it, with the time every piece arrived.

- **Valid on the first attempt.** No piece would be skipped or swallow what follows. Calls are checked against `spec.json`, tags against the format's rules. Every format gets the same checks on what is inside a canvas and on every name a mark or an add points at.
- **Details Oko would drop,** counted apart: a button that does nothing, a link with no address, an unknown attribute.
- **Tokens:** written and thought, from the model's own count.
- **Time:** to the first word, to the first complete sentence, and from each sentence being complete to everything it brings in being complete.
- **Stalls (an estimate):** sentences whose parts take longer to arrive than the sentence takes to say, at 15 characters a second.
- **What was shown:** how many stats, cards, tables, charts and so on, to see whether the format changes what the model reaches for.
- **Block written as commentary:** answers whose `oko` block was not in the answer but in the commentary channel. Oko shows none of it, and the runner keeps only its statements, so these are counted and not scored. `--read-commentary` scores those kept statements as if Oko had shown them; it says whether the block was valid, not when it arrived, and does not cover `bare`, whose tags are not statements.
- **In `say` only:** how many sentences sit on an element, how many were written in both forms (spoken twice), and how long after such a sentence its call closes. Today's reader hears a call only when it closes, so that last number is the wait it would add unless it learns to read inside the string.

## Limits

- The runner cuts off a request still arriving after two minutes and records the answer as an error, so one reply that never ends cannot hold up a run.
- Three answers per task and format show only a large difference.
- The eval answers every tool call except a skill read with "not available", so tasks that need a search are answered without one.
- A follow-up task in `page` is sent without the list of open canvases, because the runner reads that list from calls. In `bare` it lists canvases but not what is in them.
- Each format has its own reader. They share the canvas and name checks, but a rule one has and another lacks would tilt the count; `--list` prints every fault so they can be read.
- `bare`, `say` and `page` are judged by rules written for this test. An engine built for one of them may be stricter or more forgiving.
