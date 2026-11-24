# Canvas renderer

Draws the [canvas functions](../../../docs/oko-alive/canvas.md) the way Oko should: canvases beside the user's work, cards of Markdown, charts, circles, arrows by name, and screen marks drawn with the shared pen. The [visual formats eval](../../../evals/visual-formats/README.md) reviews every answer with it, and native Oko draws canvases with these same files in a web view: nothing here is rewritten in Swift (see [In native Oko](#in-native-oko)).

Serve the repository root, not just `Design/`, so the pages can reach the fonts and the eval's screens:

```sh
python3 evals/visual-formats/serve.py
```

Then open `http://127.0.0.1:4178/Design/present/canvas/` for the specimens: every function and class on made-up screens, light and dark, in each canvas style, and the eval prompt's own examples replayed at Oko's pace. Red lines under a specimen are what Oko would report.

| File | What |
| --- | --- |
| `spec.json` | Every function, argument and allowed value. The renderer, `run.py` and the native port read it |
| `spec.js` | The statement parser, a line-for-line port of `OkoActionParser.swift`, and the checker for `spec.json`. No DOM |
| `render.js` | `Stage`: lays out canvases and parts, resolves names, draws lines, arrows and marks |
| `markdown.js` | Card text: GFM with Oko's math rules, via marked and KaTeX (pinned, from jsDelivr) |
| `diagram.js` | `diagram()` parts: Mermaid source laid out and themed by Mermaid (pinned, from jsDelivr) |
| `html-base.js` | The look of an `html()` part: Oko's colours (ink, fills, focus, the four data colours, meaning), type, the classes the model may use (`card`, `pill`, `box`, `big`, `row`, `col`, `cols` and a class per colour), and the transitions a later `add()` animates with. Picture defaults sit on the `<svg>` and are inherited, so a fill, stroke or `font-size` the model writes always wins |
| `html.js` | `html()` parts: the sanitizer, and how `add()` grows one: inside `"canvas.part:#id"`, replacing a top-level element whose id is shown, and with a later `<style>` marked `!important` so it beats earlier rules and inline styles. A part is kept between renders so changes animate, and marks are measured again when a transition ends |
| `timeline.js` | Replays a recorded answer at Oko's pace: reading time, beats, waits |
| `canvas.css` | The look, from Oko's tokens in `Design/oko.css`, in three canvas styles. A host sets `data-canvas-style="paper"` or `"glass-paper"` on `.oko-stage`; without it a canvas is glass. Every style keeps the 34 px title bar that `render.js` and `native.js` place marks with (`BAR`). Mermaid diagrams take their colours from the style through CSS, so changing style or appearance needs no redraw. Chart series are ink, then blue, pink and violet (`tokens.json`). The motion tokens (`--canvas-enter`, `--canvas-move`, `--canvas-spring` and the rest) live here too, with Reduce Motion's set; a host can also ask for it with `data-motion="reduce"` |
| `motion.js` | `arrive(el, order)` and `leave(el)` for elements inside a part, played from script because a browser restarts CSS animations each time a render re-attaches a part. Timing comes from the motion tokens |
| `studies/styles/` | The three styles side by side on five recorded answers, light and dark, replayed with the recorded voice |
| `studies/motion/` | The five moves on a scripted queue and on four recorded answers and the canvas skill's examples (read from the skill), with the voice, a quarter-speed view and Reduce Motion. Its `EngineStandIn` shows what the engine should mark; it goes once `render.js` and `html.js` do it |
| `../../../Resources/Skills/canvas/SKILL.md` | The canvas skill: the contract for animations and pictures the model draws in `html()`, read only before those. `check.mjs` checks its examples |
| `fixtures/statements.json` | Statements and their exact parse. `check.mjs` and `OkoCanvasFixtureTests` both run them, so the two parsers agree |
| `check.mjs` | `node Design/present/canvas/check.mjs` checks the fixture and every example in the eval's prompts |

Screen marks reuse `../ideas/hand.js` and `pen.js`, the shapes and ink already ported to Swift. When Markdown or math can't load (offline), cards fall back to plain text with line breaks.

## In native Oko

Decided 24 November 2026 ([why](../../../docs/oko-alive/canvas.md#how-native-oko-draws-it)): each canvas body is drawn by these files in a WebKit web view, and Swift keeps the window, the timing and the ink. In `render.js`, `buildCanvas` is what ships; `placeCanvases` and `drawInk` stand in for the native side in the viewer.

```
Swift                                            web view (this folder)
OkoActionParser ── statements, and partial ones ──► parts: cards, charts, diagrams, html
StagePacer (beats)                                  layout, names, the canvas look and motion
StagePenRenderer ◄── where parts and #ids landed ── content height, settled transitions
panel placement, lifecycle, focus
```

Before it ships:
- Bundle Mermaid, marked and KaTeX; they load from jsDelivr today.
- Block every load from outside the app bundle in WebKit itself (a content security policy and a content rule list), run the renderer with page scripts off, and keep no website data. The sanitizer in `html.js` is the second layer, not the only one.
- Check every change in WebKit, not only Chromium. Shape morphing with CSS `d: path()`, for one, works in Chromium and not in WebKit.
- Keep one web view warm so the first canvas isn't slow. A closed web view's process outlived it by at least 30 s ([the proof](../../../evaluations/canvas-webview-proof-2026-11-24/REPORT.md)), so check what holds it before relying on closing it when idle.
- Let clicks beside a canvas through on purpose: a transparent web view's empty margin takes clicks unless the panel ignores the mouse away from its canvases.
- When a transition settles, only measure again. `native.js` does; the viewer's full re-render makes animated `add()`s jump in WebKit.

`native.js` is the web view's side of this, `native.html` its page, and `bundle.mjs` packs both, with the vendored libraries, into what the web view injects (`build/canvas-web/`). `scripts/test-integration.sh native-canvas` measures it.
