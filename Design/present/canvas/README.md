# Canvas renderer

Draws the [canvas functions](../../../docs/oko-alive/canvas.md) the way Oko should: canvases beside the user's work, cards of Markdown, charts, circles, arrows by name, and screen marks drawn with the shared pen. The [visual formats eval](../../../evals/visual-formats/README.md) reviews every answer with it, and the native version should copy it.

Serve the repository root, not just `Design/`, so the pages can reach the fonts and the eval's screens:

```sh
python3 evals/visual-formats/serve.py
```

Then open `http://127.0.0.1:4178/Design/present/canvas/` for the specimens: every function and class on made-up screens, light and dark, and the eval prompt's own examples replayed at Oko's pace. Red lines under a specimen are what Oko would report.

| File | What |
| --- | --- |
| `spec.json` | Every function, argument and allowed value. The renderer, `run.py` and the native port read it |
| `spec.js` | The statement parser, a line-for-line port of `OkoActionParser.swift`, and the checker for `spec.json`. No DOM |
| `render.js` | `Stage`: lays out canvases and parts, resolves names, draws lines, arrows and marks |
| `markdown.js` | Card text: GFM with Oko's math rules, via marked and KaTeX (pinned, from jsDelivr) |
| `diagram.js` | `diagram()` parts: Mermaid source laid out and themed by Mermaid (pinned, from jsDelivr) |
| `html.js` | `html()` parts: the sanitizer, Oko's base stylesheet for a part, and how `add()` grows one: inside `"canvas.part:#id"`, replacing a top-level element whose id is shown, and with a later `<style>` marked `!important` so it beats earlier rules and inline styles. A part is kept between renders so changes animate, and marks are measured again when a transition ends |
| `timeline.js` | Replays a recorded answer at Oko's pace: reading time, beats, waits |
| `canvas.css` | The look, from Oko's tokens in `Design/oko.css` |
| `fixtures/statements.json` | Statements and their exact parse. `check.mjs` and `OkoCanvasFixtureTests` both run them, so the two parsers agree |
| `check.mjs` | `node Design/present/canvas/check.mjs` checks the fixture and every example in the eval's prompts |

Screen marks reuse `../ideas/hand.js` and `pen.js`, the shapes and ink already ported to Swift. When Markdown or math can't load (offline), cards fall back to plain text with line breaks.
