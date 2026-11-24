You're analysing one run of Oko's visual formats eval. Oko is a native macOS voice agent. It answers out loud and can draw canvases, small panels beside the user's work, by writing statements in ```oko blocks: `say("…")`, `canvas(…)`, `card(…)`, `chart(…)`, `diagram(…)`, `html(…)`, `add(…)`, and screen marks such as `ring` and `arrow`. Each part appears while the sentence before it is spoken.

## Read first

- `evals/visual-formats/README.md`: what the eval is and how answers are recorded.
- `evals/visual-formats/runs/README.md`: the answer JSON (events, usage, timings).
- `evals/visual-formats/formats/html.md`: what this format adds. The exact prompt that was sent is `runs/2026-11-24-all51-html-sol/prompts/html.md`.
- `Design/present/canvas/html.js` and `Design/present/canvas/spec.json`: how `html()` and `add()` behave.
- `evals/visual-formats/tasks/*.json`: each task, with what a good answer shows. Ignore the `tasks/user-facing-tasks/` folder.

## The run

`evals/visual-formats/runs/2026-11-24-all51-html-sol`: all 51 tasks, format `html`, gpt-6.2-sol at low effort, one pass.

The `html` prompt is the `mermaid` prompt plus 498 tokens:
- An `html()` part for "pictures, custom layouts, and anything that moves or changes step by step". Steps, notes and comparisons still go to Markdown cards, numbers to `chart()`, and connections to Mermaid `diagram()`.
- `add()` on an html part can append inside `"canvas.part:#id"`. A top-level element whose id is already shown replaces it. A later `add()`'s `<style>` wins over earlier rules and inline styles, and Oko animates the change.

## Comparisons on the same model and effort

These are one pass each, so a single task's difference is noise; look at totals and patterns.
- `runs/2026-11-24-baseline2-sol` and the mermaid answers in `runs/2026-11-24-baseline2-html-vs-mermaid`: tasks 08 17 21 31 36 39 41 43 45 51.
- `runs/2026-11-24-baseline-sol` (mermaid): 26 31 35 36 39 40 41 43 45 49.
- The html answers in `runs/2026-11-24-baseline2-html-vs-mermaid`: the earlier format, where `html()` was the only part (its prompt is in that run's `prompts/html.md`).
- The other 37 tasks have no Mermaid answer on this model.

## Tools

- **Tokens:** `usage.outputTokens` and `usage.reasoningTokens` in each answer are what the model billed. To split an answer into parts, count each statement's `raw` text with tiktoken `o200k_base`.
- **Voice waits:** `node` can import `Design/present/canvas/timeline.js`, which needs no DOM. `buildTimeline(answer).facts` gives first sound, first part, waits and wait seconds; leave out its `lift` option.
- **Off-spec statements:** `node Design/present/canvas/check.mjs <answer.json>…`
- **Seeing answers:** run `python3 evals/visual-formats/serve.py`, open `http://127.0.0.1:4178/` and pick the run. It draws each answer the way Oko would, replays it at Oko's pace, and lists in red what Oko would report.

## Questions

Answer each under its own heading, with numbers and the task ids behind them.

1. **Where do the output tokens go?** Per task and in total:
   - spoken prose against oko statements;
   - within statements, by function (`html`, `card`, `chart`, `diagram`, `add`, marks, `say`);
   - inside `html()` and `add()` text: CSS (`<style>` and `style="…"`), SVG, HTML structure, and the words themselves.

   Which tasks cost the most, and why?
2. **Which parts did the model pick, and did it follow the routing?** Count `html`, `card`, `chart`, `diagram` and `circle` per task.
   - Where did it use html for something a card, chart or diagram would show as well for fewer tokens?
   - Where did it use a card or diagram where html would clearly have shown it better?
3. **How did it use html?** Look at pictures (SVG), layouts, animation through a later `<style>`, `add` inside `#id`, replacing by id, and inline styles. Note anything Oko would skip, or would sanitize away (images, links, forms, buttons and inputs are stripped). Note anything it would draw broken: overlaps, cut-off text, missing `#id` targets, empty parts.
4. **Pacing:** first sound, first part and voice waits. Which statements caused the long waits, for example a big statement still streaming while the voice has nothing to say?
5. **Against Mermaid on the shared tasks:** compare tokens, waits, and how the canvases look. Is html making answers better, or only longer?
6. **What repeats?** Find the CSS and HTML the model writes again and again across answers: the same layout, the same kind of picture, the same animation set-up.
   - For each pattern, say how many answers and tokens it accounts for, and whether one general Oko class or function would cover it.
   - We want a small, general set that covers about 80% of what html is used for, not one helper per task.
   - Three candidates we've thought of; test them against the data rather than assuming them:
     - `flow`: arrows between items in a row or column, for steps.
     - `board`: items placed in grid cells that slide when a later style changes their cell, for sorts, queues and moves.
     - `check`: a ticked checklist.
   - Also say whether `card()` still earns its place next to html.
7. **Anything else** you notice that we haven't asked about.

## How to write it

- Change no file in the repository except your report, `evals/visual-formats/runs/2026-11-24-all51-html-sol/analysis.md`.
- Use plain words. For each finding, say what happens today, give a concrete example (the task id and the statement), and say why it matters. Use tables for numbers.
- Keep what you measured apart from what you think.
