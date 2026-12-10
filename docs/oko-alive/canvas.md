# Canvas

What the model writes when Oko shows something that isn't on the screen, and what each function means. This is the spec the eval prompt and the [renderer](../../Design/present/canvas/README.md) follow; native Oko draws with that same renderer (see [How native Oko draws it](#how-native-oko-draws-it)). [spec.json](../../Design/present/canvas/spec.json) lists every function, argument and allowed value; this page explains them.

**Status, 24 November 2026:** version `canvas-1`, drawn by native Oko (`Sources/Stage/Canvas/`) and under test in the [visual formats eval](../../evals/visual-formats/README.md). The app prompt's "Show, guide, and act on screen" section is the eval's `html` format, word for word, so what the eval measures is what the app sends.

## The idea

A **canvas** is a panel Oko places beside the user's work. Oko owns where it goes, its paper, colours and title bar (title, minimise, close). The model fills it with **parts**: cards of words, charts, circles, lines and arrows. Screen marks (`ring`, `highlight`, `arrow` and so on) keep working on the screen, and the same functions work on a canvas.

All arguments are named (`x: 20`), except the sentence in `say("…")`.

**Canvas style** is the user's setting, never the model's:
- **Glass** (the default): light glass over the user's work.
- **Paper:** a flat sheet.
- **Glass + Paper:** a glass shell around a paper sheet.

Every style follows Light and Dark, and parts look the same in each apart from their surface. The [signature](../../Design/SIGNATURE.md#2-materials) describes them.

## Surfaces and coordinates

`on:` says which surface the numbers in a statement belong to:

| `on:` | Numbers mean |
| --- | --- |
| Left out | The screen, 0 to 1000 on both axes, as today |
| A canvas id | Points from the top-left of the canvas body (below its title bar) |
| A chart's name, for `line` only | Values on the chart: `line(on: "gold.price", y: 2250)` is a level at 2,250 |

A canvas is `w` points wide (default 420, from 320 to 640) and as tall as its content. It has a 16-point margin: place parts between x = 16 and x = w − 16.

## Names

Every part can have an id. A **name** is `canvas.part`, like a folder and a file. After a colon, a name can point inside a part:

- `db.orders` is the card `orders` on the canvas `db`.
- `db.orders:user_id` is the line, list item or table row in that card that contains "user_id".
- `sleep.chart:Thu` is the row labelled Thu in that chart.

A name carries its own surface, so a statement that uses only names needs no `on:`. Ids are short words: letters, digits, `-` and `_`.

## Functions

| Function | Draws | Notes |
| --- | --- | --- |
| `canvas(id, title, w?, keep?)` | A canvas | The same id later means the same canvas |
| `card(on, id?, x?, y?, w?, h?, text, class?)` | A rounded rectangle with Markdown text | With x and y it sits there, like a node in a diagram. Without them it stacks. Its height fits its text; `h` is a minimum |
| `add(to, text)` | More Markdown at the end of a card | Use it to reveal a card one piece per sentence |
| `chart(on, id?, kind, rows, title?, unit?, x?, y?, w?, h?, class?)` | A bar or line chart | `rows` has one `label,value` line per row. For several series, start with a header line such as `year,India,China` |
| `circle(on, id?, x, y, r, text?, class?)` | A circle around x, y | Not in the `html` format: no answer in the 51-task run used it, and `html()` draws circles in SVG |
| `text(on?, x, y, text, align?, class?)` | One line of text | x is where the line starts and y its middle. `align: "center"` or `"right"` puts that point on x instead. It doesn't wrap |
| `line(on?, from, to, label?, class?)` | A line | Also `line(on, points: [x1, y1, x2, y2, …])` for a path, and `line(on: chart, y:)` for a level |
| `arrow(on?, from, to, label?, class?)` | A line with a head at `to` | Each end is a point `[x, y]` or a name. Oko attaches a name's end to the edge of that part |
| `dot(on?, x, y, label?, class?)` or `dot(at, label?)` | A small dot | |
| `ring(at, label?)` or `ring(on?, x, y, w, h, label?)` | An outline around an area | Oko draws a ring around a small thing and a frame around a large one |
| `highlight(at, label?)`, `highlight(from, to, label?)` or `highlight(on?, x, y, w, h, label?)` | A soft wash over an area | `from` and `to` cover a run of chart rows or card lines |
| `point_cursor(x, y, label?)` or `point_cursor(at, label?)` | Oko's cursor glides there | |
| `clear(at?)` | No target: clears the screen marks. `"canvas"`: empties it. `"canvas.part"` or `"canvas.part:#id"`: takes that part or html element away with the leave motion, and what stood around it glides into the space | `remove(at)` was folded into it |
| `say(text)` | A spoken sentence | |

**What the app's prompt teaches is narrower than what Oko draws.** A call is something Oko does (speak, open a canvas, mark, act) or data HTML cannot hold (chart rows, Mermaid, an equation); everything the user reads on a canvas is a tag inside `html()`. So the prompt gives `card()` only for an equation or a code block, and `text()` only for words on the screen. Oko still draws the wider forms in this table when a model writes them. The reasons are in [canvas v2](canvas-v2.md#second-look-at-the-format-with-an-independent-review-2-dec).

`wait_for` and the desktop actions (`open`, `copy_to_clipboard`, `point_on_screen`, `click`, `type_text`, `press_key`, `insert_here`) are unchanged. Today's `frame` is now `ring`, and `point` is now `dot`.

## Classes

How something looks is set with one `class` argument, a list of names separated by spaces: `class: "title muted"`. Only these exist:

| Group | Classes |
| --- | --- |
| Text | `title`, `small`, `mono`, `bold` (plain body text is the default) |
| Colour | `muted`, `accent`, `success`, `warning`, `danger` |
| Cards and circles | `outline` (a frame, no fill), `plain` (no frame and no fill: words straight on the canvas) |
| Lines and arrows | `dashed`, `dotted`, `smooth` (a curve through `points`) |
| Text on the screen | `pill` (the default there) or `plain` |

A chart with several series draws them in ink, then blue, orange, violet, green, pink, amber, teal, and red (9 series at most, no repeating). Warning, success and danger are never a series; they mean something.

## Colours and type in html parts

An `html()` part has Oko's colours as CSS variables, and a few classes ([html-base.js](../../Design/present/canvas/html-base.js)). One rule: ink at rest, light for what the voice is on now.

Built on `canvas-eng`: eight hues with five shades each, an accent per canvas, colour in diagrams, drawing in, and sounds. See [Canvas look](canvas-look.md).

| What | Variables and classes |
| --- | --- |
| Ink for words, lines and edges | `--text`, `--secondary`, `--faint`, `--line` |
| Fills for areas | `--fill`, `--fill-2`, `--fill-3`: solid greys, soft to strong. `--tint` is an older name for `--fill-2` |
| What the voice is on now | `--focus` (from the canvas `accent`, default `blue`; light amber uses shade 4), `--lit`, class `focus` |
| Hues and shades, in kinds order | `--blue`, `--orange`, `--violet`, `--green`, `--pink`, `--amber`, `--teal`, `--red`, each with shades `-1` (softest) to `-5` (strongest), and classes of the same names |
| One signature highlight | `glow` class in HTML, `url(#glow)` in SVG (at most one per canvas) |
| Meaning, always with words | `--success`, `--warning`, `--danger`, and classes of the same names |
| Building blocks | `card`, `pill`, `box` (a cell or tile), `big` (one 26-point figure), `row`, `col`, `cols` (equal columns), `small`, `muted`, `mono` |

A `box` on its own line is a bordered panel that reads as text: start-aligned, body weight, as wide as its words. It is a tile (a short value, centred and bold) when it is `big`, an inline `<span>`, or sits in a `row` or `cols` without lines of its own (10 December 2026: the model puts quotes, messages and steps in a box). A `class="focus"` on a card, pill or box draws its ring inside its edge, so the part's own edge never cuts it.

A colour class on a card, pill or box colours its border and gives it a soft background. On words it colours the words, slightly darkened so they stay readable. On an SVG shape it sets the fill. Inside an `<svg>`, a fill, stroke or `font-size` the model writes on a shape or group always wins, and anything the model styles itself wins over these classes.

## Layout

- **Anchors.** A card's x and y are its top-left corner. A line of text starts at x with y at its middle. A circle's and a dot's x and y are their centre.
- **Sizes.** The model gives widths. Cards and canvases are as tall as their content. A placed card without `w` fits its text up to 220 points. Text sizes come from classes.
- **Stacking.** A card or chart without x and y goes below everything drawn so far, full width, with a 10-point gap. That's how a card lands under a diagram.
- **Text alignment.** A placed card holding one short paragraph is centred. Everything else is left-aligned. A line break in a card's text is kept.
- **Overflow.** A canvas taller than the screen allows scrolls as a whole. While an answer grows it, the canvas scrolls to show what the voice is on, unless the person scrolls it themselves during that answer. A wide table or a long code line scrolls sideways inside its card; a long address wraps. Oko never moves a part the model placed. A part that runs off its canvas or overlaps another is drawn as placed and reported.
- **Order.** Later parts sit on top of earlier ones.
- **Labels keep off each other** (3 December 2026).
  - A line chart writes a value on its ends and extremes only. Each goes on the side the curve leaves free (above a peak, below a dip), stays inside the plot's width, and is left out when it would touch one already written; the extremes are written first.
  - A bar chart writes its values only when the widest fits within one bar's share of the width.
  - The label of a `dot(at:)` goes beside the dot, then further out, then under or over it: the place that covers least of the chart's own numbers and points and of the canvas's other parts, never the dot itself.
  - Every mark's label is kept on the screen.
- **Scrolled content fades under the title.** The title bar has no ground of its own, so what scrolls up to it fades out over 16 points.

**Buttons are raised and squared; labels are flat and round (3 December 2026).** An ask button is solid in the canvas's colour. A reveal button is the card surface with a chevron. A `pill` is a label and cannot be pressed.

**Pictures are `<img>` in `html()` (3 December 2026).** `image()` is still drawn for old answers but is no longer offered to the model.

**A reveal makes room (3 December 2026).** When a reveal button opens or closes an element, its part changes height and the canvas stacks its parts again, so what is below moves down and comes back.

## The canvas skill

The prompt carries what every answer needs. The [canvas skill](../../Resources/Skills/canvas/SKILL.md) carries the contract for complex visuals: animations and pictures the model draws itself in `html()`. Oko bundles it in the app, and the model sees only its one-line description until it reads the file.

- **When it's read:** only before writing `html()` for an animation or a drawn picture. Cards, charts, diagrams and screen marks never need it. Each read pauses the answer once, and the user hears silence during the pause, so the description says plainly when not to read it.
- **What it holds:**
  - how to pick the format;
  - how to plan beats, one sentence and one change each;
  - how big a statement can be before the voice waits, from the 51-task run;
  - how to write the next state and let Oko animate;
  - how to light and dim;
  - Oko's classes and colours, sizes, and drawing;
  - two worked examples.
- **Checked:**
  - `check.mjs` parses its examples against the `html` format.
  - The [motion study](../../Design/present/canvas/studies/motion/) plays them straight from the file.
- **Later:** the skill's folder can hold more as tests show the need, such as references for other kinds of pictures, the user's preferences or saved pictures.

## Placement on screen

Oko, not the model, places canvases: in a column beside the window the user is working in, on the side with more room. If neither side has room, the column overlaps that side of the window. Several canvases stack top to bottom in the column; when it's full, a second column goes next to it.

## Time

- `say("…")` starts a spoken sentence. The parts and marks after it appear as that sentence starts, staggered a little.
- Parts and marks before the first `say()` appear at once.
- Text written outside the `oko` block is spoken too, in the order it arrives.
- **How things move:** parts arrive as their sentence starts, rising a little as they fade in. A change written with `add()` animates: in an html part, positions and sizes glide and colours fade. What the voice is on takes the focus colour and what it has passed dims. A removed element leaves quickly, and a line on a canvas draws itself. The model doesn't write transitions or animations; Oko plays the same motion for every answer. Reduce Motion keeps only short fades. The [signature](../../Design/SIGNATURE.md#4-motion) gives the timings.
- **What fades:** marks (`ring`, `highlight`, `point_cursor`) and anything drawn on the screen, including an arrow from a canvas to the screen, fade as the voice moves on: full strength for the current sentence, 0.84 one sentence back, 0.34 two back, gone after three. Each answer counts its sentences from the start: `StagePacer.beginTurn` tells the page (`okoCanvas.answerStarted`, queued after everything the last answer brought), so a follow-up answer's marks on a kept canvas show at full strength and the last answer's marks and screen arrows go. Parts, drawings on a canvas, and lines, arrows or dots on parts of canvases stay with the canvases.

## Lifecycle

A canvas stays for the answer, then fades **8 seconds** after the voice (or silent turn) ends, unless the model wrote `keep: true` or the user pinned it. The user closes it with ×. Writing a part again with the same id updates it in place: only the arguments given change, the change animates, and attached arrows follow. On interruption (PTT barge-in or Stop), `StagePacer.stop()` drops pending canvas statements not yet sent while `CanvasCoordinator.interrupt()` keeps already-shown canvases on screen until dismissed or replaced. Scrolling or switching windows (`ScreenPointerStaleWatch`) clears screen marks only and never expires canvases.

## Code, tables and equations in the answer

Code blocks, tables and display equations the model writes in its answer text, outside any `oko` block, aren't read aloud. Oko shows them as cards on a canvas titled "Answer" when the voice reaches them. The rest of the answer is spoken as today.

## What Oko reports

Oko draws what it can and reports the rest. The eval's viewer shows each report in red:

| The model wrote | Oko |
| --- | --- |
| A function that doesn't exist | Skips the statement |
| An argument that doesn't exist, or a value outside its list | Ignores that argument |
| A class that doesn't exist | Ignores that class |
| A name that doesn't resolve | Skips the mark |
| An argument without a name (except in `say`) | Skips the statement |
| An `oko` block in a commentary message | Ignores the block, as Oko does today |

## How native Oko draws it

Decided 24 November 2026, with an independent review agreeing: native Oko draws each canvas body with the [renderer](../../Design/present/canvas/README.md#in-native-oko) in a WebKit web view, the same files the eval viewer uses. Nothing is rewritten in Swift.

- **Why:** nothing native can lay out Mermaid or play the HTML, SVG and CSS the model writes in `html()`, so a web engine is needed anyway. In the 51-task run, 22 of the 40 answers that drew a canvas used `diagram()` or `html()`, and 9 canvases mixed one of them with cards. Splitting part types between two renderers would mean two text engines, two motion systems and names that cross between them.
- **Swift keeps:** `CanvasCoordinator` and `CanvasPanel` (non-activating borderless panel with `.outsideCanvases` click and scroll-wheel pass-through, placed beside the frontmost work window on the side with more room), lifecycle (single warm `WKWebView` lazily created on first canvas, 8 s post-turn auto-fade unless `keep: true` or pinned, 60 s idle teardown after dismissal, interruption preserving shown canvases), `OkoActionParser` (with `rawText` and `parsePartial` streaming support), `StagePacer` (single beat clock shared by speech, canvases, and screen marks), metadata-only `CanvasDiagnostic` logging (no raw statement text), and `StagePenRenderer` screen marks.
- **Canvas style setting:** Users choose **Canvas style: Glass / Paper / Glass + Paper** (default **Glass**) in Settings → General (`Companion.canvasStyle`). `AppCoordinator` forwards it through `StageCoordinator` and `CanvasCoordinator` to `okoCanvas.start({ style })` and live `okoCanvas.setStyle(style)`, setting `data-canvas-style="paper"` or `"glass-paper"` on `.oko-stage` (removing the attribute for `glass`) so open canvases switch immediately while keeping the 34 px title bar.
- **Lighting:** what the sentence being spoken brought is outlined in the canvas's colour, and the outline breathes while the sentence plays ([lighting](canvas-v2.md#3-what-lights-up-while-oko-speaks)). There is one look and no setting. Only a spoken answer is lit.
- **Bundled skills root:** `SkillCatalog.standard` includes `Bundle.main.resourceURL/Skills` (`Resources/Skills/`, `scope: "bundled"`) ahead of `~/.agents/skills`, ready to ship the canvas skill inside `Oko.app`.
- **Marks that point into a canvas** (decided 26 November 2026): `ring(at:)`, `highlight(at:)` or `(from:, to:)`, `dot(at:)` and lines or arrows between parts are drawn by the web view, in the canvas's accent, so they move, scroll and collapse with their canvas. Swift's pen keeps every mark on the screen. `StagePacer` sends a mark to the canvas when any end is a name and tells the page each beat the voice reaches, so those marks dim on the same schedule as the pen's. The two strokes are not identical: the pen tapers and carries a lit nib, the canvas stroke is even. A mark with no usable place is recorded as `stageMarkNotDrawn`.
- **A line or arrow from a canvas to the screen** (10 December 2026): drawn by the page, above every canvas. `StageCoordinator` hands the canvas the display of the answer's screen picture; `LiveCanvasWebSurface.screenRect` turns it into page points (`okoCanvas.setScreen`), so `[x, y]` lands where the model saw it, below the menu bar's offset. With no screen picture, or a point on another display, the page draws nothing and reports why. The arrow fades with its canvas's marks and goes when the next answer starts, not when the screen goes stale.
- **Pictures Oko may not show** (10 December 2026): an `<img>` whose address was refused, or that fails to load, leaves a dashed stand-in with its alt text (a small `width` keeps its size); a Markdown link written into text, as web citations come, becomes a checked link.
- **The web view draws:** the parts inside a canvas, their layout and names, and the canvas look and motion (bundled at build time into `Oko.app/Contents/Resources/CanvasWeb/`). `html.js` uses CSS Cascade Layers (`@layer base, cN, ..., c1, c0`) so later `add()` `<style>` chunks always beat earlier specificity and inline styles while keeping transitions and `@keyframes`, and updates matching `#id` elements in place anywhere in a chunk (pruning empty wrappers). Streaming partial calls (`Stage.applyPartial`) hold back unclosed `<style>` blocks and incomplete tags via `safeStreamingHtmlPrefix`.
- **Measured, 24 November 2026:** [the web view proof](../../evaluations/canvas-webview-proof-2026-11-24/REPORT.md) and [P1 closure](../../evaluations/2026-11-24-canvas-p1/REPORT.md) confirmed cold/warm paint latency, focus retention, `.outsideCanvases` click/scroll pass-through, smooth `settleSoon()` transitions (`largestStepShare` 0.133–0.144), and zero hostile network requests or preconnects (with `inertDoc` CSS parsing + dead-loopback `ProxyConfiguration`).
- **What would change it:** a web view that can't start fast enough (a first part more than about a second late), uses too much memory, or can't behave in a panel that never takes focus, while diagrams and html turn out rare in real use. Then cards and charts would be drawn natively, and only canvases with a diagram or html would get a web view.

## Not decided yet

- Remembering canvases across turns: the next request would need to tell the model which canvases are open, with their ids and contents.
- Moving overlapping parts automatically.
- A shorter form with values in order for required arguments.
