# Canvas renderer

Draws the [canvas functions](../../../docs/oko-alive/canvas.md) the way Oko should: canvases beside the user's work, cards of Markdown, charts, circles, arrows by name, and screen marks drawn with the shared pen. The [visual formats eval](../../../evals/visual-formats/README.md) reviews every answer with it, and native Oko draws canvases with these same files in a web view: nothing here is rewritten in Swift (see [In native Oko](#in-native-oko)).

Serve the repository root, not just `Design/`, so the pages can reach the fonts and the eval's screens:

```sh
python3 evals/visual-formats/serve.py
```

Then open `http://127.0.0.1:4178/Design/present/canvas/` for the specimens: every function and class on made-up screens, light and dark, in each canvas style, and the worked examples of the eval prompt and of the app's own prompt (`Sources/Agent/prompts.md`) replayed at Oko's pace, so a changed example can be watched before it ships. Red lines under a specimen are what Oko would report.

| File | What |
| --- | --- |
| `spec.json` | Every function, argument and allowed value. The renderer, `run.py` and the native port read it |
| `spec.js` | The statement parser (`parseStatement` and streaming `parsePartialStatement` + `safeStreamingHtmlPrefix`), a line-for-line port of `OkoActionParser.swift`, and the checker for `spec.json`. No DOM |
| `render.js` | `Stage`: lays out canvases and parts, supports progressive `applyPartial`, resolves names, draws lines, arrows and marks, and re-measures on `settleSoon()` without full DOM rebuilds |
| `markdown.js` | Card text: GFM with Oko's math rules, via marked and KaTeX (bundled in `CanvasWeb/vendor/` for native Oko) |
| `diagram.js` | `diagram()` parts: Mermaid source laid out and themed by Mermaid (injected lazily on first `diagram()` in native Oko) |
| `html-base.js` | The look of an `html()` part: Oko's colours (ink, fills, focus, the four data colours, meaning), type, the classes the model may use (`card`, `pill`, `box`, `big`, `row`, `col`, `cols` and a class per colour), and the transitions a later `add()` animates with. An element running one of Oko's loops takes no transition on what the loop animates, so a later rule on it wins at once in WebKit as in Chromium. Picture defaults sit on the `<svg>` and are inherited, so a fill, stroke or `font-size` the model writes always wins |
| `html.js` | `html()` parts: inert-document sanitizer (`inertDoc`), CSS Cascade Layers (`@layer base, cN, ..., c1, c0`) so later `add()` `<style>` chunks always beat earlier specificity and inline styles while keeping transitions and `@keyframes`, in-place replacement by `#id` anywhere in a chunk (pruning empty wrappers), and every chunk's `<style>` kept at the top of the part, so clearing the element it arrived in leaves its rules in force. `test-html-browser.html` checks these in a browser |
| `components.js` | The tags the model fills in inside an `html()` part, and what Oko builds from each: `<card>`, `<stat>`, `<steps>` with `<step>`, `<note>`, `<icon>` (Lucide, loaded on the first icon), and a table's picked column. `html.js` lets through the two buttons (`ask`, `reveal`) and a web link, and reports a press; `render.js` asks before a link opens. [Why](../../../docs/oko-alive/canvas-v2.md#built-components-buttons-and-links-2-dec) |
| `timeline.js` | Replays a recorded answer at Oko's pace: reading time, beats, waits |
| lighting (`render.js` `light`, `html.js` `lightElements`) | `stage.render({ lit })` lights what the sentence `lit` brought: elements inside an html part carry `data-oko-beat`, other parts `data-beat`. The looks are `[data-oko-lit]` in `html-base.js` and `.oko-lit` in `canvas.css`. A host that never passes `lit` lights nothing. The eval viewer passes the sentence being played; native Oko passes the one `okoCanvas.setSpokenBeat` last gave it, and `endLighting()` makes a finished answer's parts forget their numbers. The look is one: a breathing outline in the canvas's colour, with nothing filled behind it |
| `canvas.css` | The look, from Oko's tokens in `Design/oko.css`, in three canvas styles. A host sets `data-canvas-style="paper"` or `"glass-paper"` on `.oko-stage`; without it a canvas is glass. Every style keeps the 34 px title bar that `render.js` and `native.js` place marks with (`BAR`). Mermaid diagrams take their colours from the style through CSS, so changing style or appearance needs no redraw. Chart series are ink, then blue, pink and violet (`tokens.json`). The motion tokens (`--canvas-enter`, `--canvas-move`, `--canvas-spring` and the rest) live here too, with Reduce Motion's set; a host can also ask for it with `data-motion="reduce"` |
| `canvas.css`, accent | A canvas's accent is its colour: a wash from the top, the eyes, a chart's first series (with a soft area under a line that stands alone) and a lit card. [Why](../../../docs/oko-alive/canvas-v2.md#the-grey-look-2-dec) |
| `follow.js` | Native only: keeps a scrolling canvas body on what the voice is on. An answer that grows the body follows its end, lit rows off show are brought on show, and a person's own scroll during the answer stops it until the next answer. Its own scrolls, and the browser pulling a scroll back when the body grows, don't count as the person's touch, so they don't pin the canvas |
| `motion.js` | `arrive(el, order)` and `leave(el)` for elements inside a part, played from script because a browser restarts CSS animations each time a render re-attaches a part. Timing comes from the motion tokens |
| `studies/styles/` | The three styles side by side on five recorded answers, light and dark, replayed with the recorded voice |
| `studies/motion/` | The five moves on a scripted queue and on four recorded answers and the canvas skill's examples (read from the skill), with the voice, a quarter-speed view and Reduce Motion. It runs on the real engine |
| `../../../Resources/Skills/canvas/SKILL.md` | The canvas skill: the contract for animations and pictures the model draws in `html()`, read only before those. `check.mjs` checks its examples |
| `fixtures/statements.json` | Statements and their exact parse. `check.mjs` and `OkoCanvasFixtureTests` both run them, so the two parsers agree |
| `check.mjs` | `node Design/present/canvas/check.mjs` checks the fixture and every example in the eval's prompts |
| `test-native-ink-browser.html` | Opens the page native Oko loads (`native.js` with `native.html`'s styles) and checks that marks pointing into a canvas are drawn, follow their canvas, hide when it collapses and fade with the voice, while marks on the screen are left to Oko; an arrow from a canvas to a screen point lands where `okoCanvas.setScreen` puts the screen, and is reported when there is no screen picture or the point is on another display; once `okoCanvas.answerStarted()` starts the next answer, its marks show at full strength while the last answer's marks and screen arrow go |
| `test-native-follow-browser.html` | Opens the same page with a short screen and checks scroll-following: the body follows rows an answer adds, a lit row off show is brought on show, neither Oko's scrolls nor a body growing into its height post the person's touch, the person's own scroll does and stops following, even through a late statement of that answer, until `okoCanvas.answerStarted()` |
| `test-native-light-browser.html` | Opens the same page and checks lighting: `setSpokenBeat` lights what that sentence brought and nothing else, what is lit is outlined, unfilled and breathing (words, a table row, a whole chart), a part that lands late is lit when it lands, lighting moves nothing, a redraw keeps it, and a finished answer cannot be lit by the next answer's sentence numbers |

Screen marks reuse `../ideas/hand.js` and `pen.js`, the shapes and ink already ported to Swift. When Markdown or math can't load (offline), cards fall back to plain text with line breaks.

## In native Oko

Decided 24 November 2026 ([why](../../../docs/oko-alive/canvas.md#how-native-oko-draws-it)): each canvas body is drawn by these files in a WebKit web view, and Swift keeps the window, the timing and the ink. In `render.js`, `buildCanvas` is what ships and `placeCanvases` stands in for the native side in the viewer. `drawInk` is shared in part: the page draws the marks that point into a canvas (decided 26 November 2026, so a mark moves, scrolls and collapses with its canvas), and Swift's pen draws the marks on the screen.

```
Swift                                            web view (this folder)
OkoActionParser ── statements, and partial ones ──► parts: cards, charts, diagrams, html
StagePacer (beats)                                  layout, names, the canvas look and motion
StagePacer ── each beat the voice reaches ───────► marks that name a canvas part: ring(at:), highlight, dot(at:)
screen picture's display ── setScreen ──────────► arrow(from: "c.part", to: [x, y]) lands on the screen point
StagePacer.beginTurn ── answerStarted (queued) ──► beats count from 0 again; the last answer's marks come off
StagePenRenderer: marks on the screen ◄── where parts and #ids landed ── content height, settled transitions
panel placement, lifecycle, focus
```

Native architecture (`Sources/Stage/Canvas/`):
- **Bundling:** `project.yml` runs `node Design/present/canvas/bundle.mjs` in the `Bundle canvas web renderer` build phase and copies `renderer.js`, `vendor/` (marked, KaTeX, Mermaid), `native.html`, `canvas.css`, `oko.css`, `spec.json`, and `Geist-*.ttf` into `Oko.app/Contents/Resources/CanvasWeb/`. Mermaid stays lazy-injected on first `diagram()`.
- **Lockdown:** `CanvasWebView` runs with `allowsContentJavaScript = false`, a `WKContentRuleList` blocking everything outside `oko-canvas://app/`, CSP header + meta tag, `WKWebsiteDataStore.nonPersistent()` with a dead-loopback `ProxyConfiguration` (blocking speculative preconnects), and `CanvasAppFiles` path allowlist + traversal refusal.
- **Lifecycle (`CanvasCoordinator`):** One warm web view is created lazily on first canvas, queues statements during cold start, auto-fades non-`keep` unpinned canvases 8 s after turn completion, tears down after 60 s idle, and on `interrupt()` drops pending statements while keeping shown canvases on screen. `ScreenPointerStaleWatch` expires screen marks only. Diagnostics (`CanvasDiagnostic`) log allowlisted action/count metadata only.
- **Pass-through & placement (`CanvasPanel`):** `.outsideCanvases` default ignores mouse and scroll-wheel events outside canvas rects; `columnTopLeft` places canvases beside the frontmost work window on the side with more room.
- **Canvas style:** `okoCanvas.start({ style })` and live `okoCanvas.setStyle(style)` set `data-canvas-style` (`"paper"` or `"glass-paper"`, removed for default `glass`) on `.oko-stage`, driven by Settings → General → **Canvas style** (`Companion.canvasStyle`), preserving `BAR = 34`.
- **Streaming:** `OkoBlockScanner` (opt-in `emitPartialCalls`), `OkoActionParser.parsePartial`, `spec.js` `parsePartialStatement` + `safeStreamingHtmlPrefix`, and `Stage.applyPartial` support progressive rendering of in-flight `html()`, `card()`, and `diagram()` calls.
- **Bundled skills:** `SkillCatalog.standard` includes `Resources/Skills/` (`scope: "bundled"`).

`native.js` is the web view's side of this, `native.html` its page, and `bundle.mjs` packs both, with the vendored libraries, into `build/canvas-web/` (and `Oko.app/Contents/Resources/CanvasWeb/`). `scripts/test-integration.sh native-canvas` measures it.
