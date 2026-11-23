# Visual formats

When Oko builds a visual that isn't on the screen while it talks (steps, a comparison, a note, a chart, a diagram), what should the model write? This eval compares five formats on the same tasks, one question at a time. Each answer removes formats from the next run. It answers the "who builds it" point in [Oko alive](../../docs/oko-alive/README.md).

**Status, 23 November 2026:** designed. The tasks are drafts, to replace with real asks. The screens, runner and viewer aren't built, and nothing has run.

**Review:** you review every question by hand, with its sheet in [review/](review/). Nothing is scored automatically for now. The runner only records what came back and when, and the viewer only draws and replays it.

## Formats

| Format | File | The model writes | Who places things | Who styles |
| --- | --- | --- | --- | --- |
| Imperative | [imperative.md](formats/imperative.md) | `panel(…)`, then `text`, `box` and `line` with coordinates | The model | Oko |
| SVG | [svg.md](formats/svg.md) | One `svg(…)` | The model | The model |
| HTML, whole | [html-whole.md](formats/html-whole.md) | One `html(…)` | The browser | The model |
| HTML, in pieces | [html-pieces.md](formats/html-pieces.md) | `html(…)`, then `add(…)` after each `say()` | The browser | The model |
| Oko's kinds | [oko-kinds.md](formats/oko-kinds.md) | `card(…)` with Markdown, `chart(…)` with rows | Oko | Oko |

Each run's prompt is Oko's [prompts.md](../../Sources/Agent/prompts.md), with [shared.md](formats/shared.md) and one format file added after the `oko` action reference.
- shared.md is the part that's the same for every format: when to build a visual, timing, data and panel size.
- Every format file ends with the same two worked examples, boiling an egg and a week of sleep. Neither is one of the tasks.
- SVG and HTML get Oko's colours as CSS variables, so they're tested at their best.

Imperative is HeyClicky's approach in Oko's own syntax, so JavaScript isn't a second difference. The other comparisons each change one thing:
- SVG vs HTML whole: who places things.
- HTML whole vs HTML in pieces: whether the visual arrives whole or a piece per sentence.
- HTML in pieces vs Oko's kinds: who designs it.

## Questions

| | Question | Formats | Tasks | Answers | Sheet |
| --- | --- | --- | --- | --- | --- |
| Q1 | Can the model place things itself? | Imperative, SVG, HTML whole | 04, 05, 09, 12 | 36 | [q1-placing](review/q1-placing.md) |
| Q2 | Whole visual, or a piece per sentence? | HTML whole, HTML in pieces | 04, 05, 08, 12 | 24 | [q2-timing](review/q2-timing.md) |
| Q3 | Should the model design it, or fill in Oko's kinds? | Q2's winner, Oko's kinds | 04–14, 16 | 72 | [q3-look](review/q3-look.md) |
| Q4 | How should marks point at parts? | Q3's winner, three ways | 05, 07, 08, 09, 11 | 45 | [q4-pointing](review/q4-pointing.md) |
| Q5 | Does the model know when to draw? | Q3's winner, pointing as Q4 chose | 01–16 | 48 | [q5-when-to-draw](review/q5-when-to-draw.md) |

- Every task runs 3 times per format.
- Q1 and Q2 don't depend on each other, so they share the first run.
- Q3 is the decision that's expensive to undo: a web view showing the model's HTML, or native SwiftUI views for Oko's kinds. It needs Oko's card and chart drawn first, as a design study.
- Q4's three format files are written after Q3, from its winner.

## Tasks

16 drafts are in [tasks/](tasks/README.md), from "What's 18 percent of 2,400?" to the gold chart. Replace them with what you actually ask, and mark how often each comes up. That matters most for Q5: if most of your asks need no visual, most of its tasks shouldn't either.

Each request is sent the way Oko sends a real one: the user's words, plus a made-up screenshot from [screens/](screens/README.md). Any data the task gives is added as if it had already been fetched.

## Model

Every format runs on gpt-6-luna at low effort, Oko's default. The final winner is re-run once on the model you use day to day, to check the result holds there too.

## Predictions

Written on 23 November 2026, before any run:

- Imperative and SVG break the layout in more than 1 answer in 5.
- HTML whole makes the voice stop and wait on tasks with several sentences.
- HTML in pieces works, but looks different every time.
- Oko's kinds have the fewest broken answers, but can only show the diagram tasks as steps.

## Decisions

None yet. Each decision gets a dated line here with a link to its run's REPORT.md, and goes into [Oko alive](../../docs/oko-alive/README.md).

## Still to build

In order:

1. **Screens:** the three made-up screenshots described in [screens/](screens/README.md).
2. **Runner:** the live task runner that was removed along with Codex in commit `52defda`, restored as an opt-in test with only the harness path. It will:
   - read `tasks/` and `formats/`, and build each prompt
   - send each request through Oko's harness and sign-in
   - write each answer with the time every statement arrived

   The Swift test goes in `Tests/Evals/`, launched by a `run.py` in this folder.
3. **Viewer:** a page in `viewer/` that lists a run's answers and draws each one in its 420-point panel over its screen. It will:
   - replay an answer at the pace it arrived, with each sentence as a caption
   - hide which format is which for blind reviews
4. **Oko's card and chart:** a design study in [Design/present/](../../Design/present/), needed from Q3. The native version would port from it anyway.

Left out until real asks call for them: diagrams as their own kind (or Mermaid), several visuals on screen at once, and automatic checks.
