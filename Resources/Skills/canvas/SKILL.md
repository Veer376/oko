---
name: canvas
description: Oko's contract for complex visuals on a canvas. Read it before a complex explanation or a design in html(): an animation (something that moves or changes step by step), a picture you draw yourself (a curve, a shape, a mechanism, a plan) or a designed layout. Not for cards, charts, diagrams, screen marks or a simple html() layout; those need no skill.
---

# Canvas: animations and pictures

You write sentences and states. Oko speaks each sentence, draws your states in its own look, and moves between them. This is the contract for answers where you draw the picture yourself.

## 1. Pick the format

Use the simplest format that shows the idea:

| The user needs to see | Use |
| --- | --- |
| Steps, notes, a comparison in words | `card()`, grown with `add()` |
| Numbers from data, or computed from a formula | `chart()` |
| Boxes and arrows that only grow: a flow, messages between parties, a tree, states | `diagram()`, a few Mermaid lines per beat with `add()` |
| Things that move, swap, enter or leave, or change state step by step | `html()` |
| A shape that is the point: a curve, geometry, an orbit, a mechanism, a plan | `html()` with `<svg>` |
| A structure with something moving through it | a `card()` or `diagram()` for the structure, one small `html()` for what moves |

If a card, chart or diagram shows it as well, use that: it is shorter and never makes the voice wait.

## 2. Plan the beats first

A beat is one spoken sentence and the one change on the canvas that shows it.

- Before writing, decide the sentences (3 to 7) and what changes in each. Cut a change that has no sentence, and a sentence that changes nothing the eye needs.
- The first beat sets the stage. Draw only what it needs, with an `id` on everything a later beat moves, lights, replaces or points at.
- The last beat says the result in words and shows it.
- Keep a caption under the picture: `<p id="cap" class="small muted">`, a few words for the current state. Replace it each beat, with the same classes. Someone who glances without listening should still follow.

## 3. Don't make the voice wait

Oko speaks each sentence while you write what comes after it. What you write between two `say()`s has to arrive while the sentence before it is spoken; if it doesn't, the voice stops until it does.

- Measured: an opening `html()` of about 700 characters stopped the voice for 0.3 s, about 950 for 1.8 s, about 1,300 for 6 s. An `add()` under 300 characters never stopped it.
- Keep the opening `html()` under about 600 characters (roughly ten short lines). Everything else goes in later `add()`s, one per beat, each under about 300 characters.
- Start with `say()`, before `canvas()`, so the voice starts at once.
- Never draw after the last `say()`: it arrives after the voice has finished.
- Use Oko's classes rather than your own CSS. They are shorter, and an element with classes looks right the moment it arrives.

## 4. Change by writing the next state

Oko animates every change you write: positions and sizes glide, colours and opacity fade, new elements arrive, removed ones leave.

- To change what is shown, add a `<style>` with new rules for those ids: `add(to: "c.part", text: "<style>#n3{left:120px}</style>")`. A later rule always wins, over earlier rules and inline styles.
- To move things, change where they are: `left` and `top` inside a `position:relative` box, or `transform` on an SVG `<g>`. Give that box a fixed height that fits every state. To swap two items, swap their positions, not their text: text that changes just pops.
- Oko draws lines and outlines in as they arrive, in the order you write them, and fades fills and words in after their shape. Write a picture in the order it should be drawn: axes before the curve, a shape before its label. A line you dash yourself just fades in.
- To change text, write the element again with the same `id`. Keep its classes, or its look jumps.
- To add inside an element: `add(to: "c.part:#id", text: …)`. When targeting an `<svg>` or `<g>` id, raw SVG elements (`<g>`, `<path>`, `<circle>`, `<text>`, etc.) are automatically parsed in the SVG namespace — no extra `<svg>…</svg>` wrapper is needed.
- To take something away: `clear(at: "c.part:#id")`. What stood around it glides into the space.
- Never write `transition`, `animation`, `@keyframes`, `<animate>` or scripts. For a calm loop (a live status dot, an orbiting ring, rising steam, waveform bars), use Oko's `anim-pulse`, `anim-float`, `anim-spin` or `anim-wave` class; Oko stops loops under Reduce Motion.

## 5. Light what the voice is on

Ink at rest, light for what the current sentence is about.

- Light the current thing with a rule, so a later beat can take the light off: `#x{border-color:var(--focus);box-shadow:var(--lit)}`. In SVG: `stroke:var(--focus)`.
- For a highlighted line of text or code, use `class="hl"` or `background:var(--focus-soft)` (never solid `var(--focus)` behind dark text).
- When the voice moves on, take the light off (`border-color:var(--edge);box-shadow:none`) and dim what is done: `opacity:var(--dim)`.
- One lit thing, or one lit group, at a time.
- `--success`, `--warning` and `--danger` mean something. Use them only with words that say it ("found", "too big").
- Pick the canvas `accent` to suit the subject; `--focus` and `--lit` follow it.
- To tell kinds apart (two lines, two containers), use the hues in this order: `--blue`, `--orange`, `--violet`, `--green`, `--pink`, `--amber`, `--teal`, `--red`. Skip the canvas's accent: it is the light. Everything else stays ink.
- Shades: `-1` behind things (a region, a lane), `-2` soft fills, `-3` (the bare name) marks and lines, `-4` borders and coloured words, `-5` the deepest. For amounts, step from `-3` to `-5`.
- Real things keep their own colour: the sun `--amber`, water `--blue`, leaves `--green`.
- `glow` (in SVG, `fill` or `stroke` `url(#glow)`) gives Oko's gradient to the one thing that is the point. At most one per canvas.

## 6. Oko's look

Write no colours, fonts, font sizes, shadows or corner radii of your own. Use these:

- Ink: `--text`, `--secondary`, `--faint`, `--line`. A box's resting border: `--edge`.
- Fills, soft to strong: `--fill`, `--fill-2`, `--fill-3`.
- Light: `--focus`, soft highlight `--focus-soft` (or `.hl`), halo `--lit`, and `--dim` (an opacity for what is done).
- Hues and meaning: `--blue`, `--orange`, `--violet`, `--green`, `--pink`, `--amber`, `--teal`, `--red`, each with shades `-1` to `-5`, then `--success`, `--warning`, `--danger`, and classes of the same names. On a `card`, `pill` or `box`, the class colours the border and background. On words, it colours the words. In SVG it sets `currentColor`.
- Blocks: `card`, `pill`, `box` (a cell or tile), `big` (a large figure or letter), `row`, `col`, `cols` (equal columns), `small`, `muted`, `mono`.
- Ambient motion (reduced-motion safe): `.anim-pulse`, `.anim-float`, `.anim-spin`, `.anim-wave`.
- In `<svg>`, text is 12 points in Oko's font, lines are `--secondary`, `<polyline>` and stroked `<path stroke="…">` default to `fill:none`, and `[stroke-dasharray]` defaults to `stroke-linecap:butt`. A fill, stroke or font size you write on a shape wins.

## 7. Size and draw

- An `html()` part is the canvas width minus 32 points: 388 on the default 420 canvas. Make an `<svg>`'s viewBox exactly that wide, so one unit is one point and text keeps its size.
- Know the sizes before placing things: text is 14 points, `small` 12, `big` 26. A `box` is at least 2.6 em square: 36 points, or 68 with `big`.
- Work out coordinates; don't guess them. For a curve, compute 10 to 20 points from the formula and draw a `polyline`. Round to whole numbers.
- Put labels beside shapes, not across lines. Leave room for what will arrive or move.
- No images, `foreignObject`, links or outside files: Oko removes them.

## 8. Point at it

`ring(at: "c.part:#id")` and `arrow(from: "c.part:#id", to: …)` point at any element with an id, and fade as the voice moves on.

## Examples

**Things that move:**
````
Inserting in order.

```oko
say("To insert 5 into a sorted list, find the first number bigger than 5.")
canvas(id: "ins", title: "Inserting in order", accent: "teal")
html(on: "ins", id: "list", text: """
<style>#row{position:relative;height:76px}#row .box{position:absolute;top:0}</style>
<div id="row"><div id="n2" class="box big" style="left:0">2</div><div id="n4" class="box big" style="left:80px">4</div><div id="n7" class="box big" style="left:160px">7</div><div id="n9" class="box big" style="left:240px">9</div></div>
<p id="cap" class="small muted">Where does 5 go?</p>
""")
say("That's 7, so 7 and everything after it slides one place right.")
add(to: "ins.list", text: """
<style>#n7{left:240px}#n9{left:320px}#n7,#n9{border-color:var(--focus);box-shadow:var(--lit)}#n2,#n4{opacity:var(--dim)}</style>
<p id="cap" class="small muted">7 and 9 move right</p>
""")
say("5 drops into the gap.")
add(to: "ins.list:#row", text: """
<div id="n5" class="box big" style="left:160px">5</div>
<style>#n7,#n9{border-color:var(--edge);box-shadow:none;opacity:var(--dim)}#n5{border-color:var(--focus);box-shadow:var(--lit)}</style>
<p id="cap" class="small muted">5 goes in the gap</p>
""")
say("The list is still sorted: 2, 4, 5, 7, 9.")
add(to: "ins.list", text: """
<style>#row .box{border-color:var(--edge);box-shadow:none;opacity:1}</style>
<p id="cap" class="small muted">Sorted: 2 4 5 7 9</p>
""")
```
````

**A picture that builds:**
````
A square on each side.

```oko
say("Take a right triangle with short sides 3 and 4. Its long side is 5.")
canvas(id: "py", title: "Pythagoras", w: 360)
html(on: "py", id: "pic", text: """
<style>#fig text{text-anchor:middle;fill:var(--text)}#fig .sq{fill:var(--fill);stroke:var(--focus);stroke-width:1.5}</style>
<svg id="fig" viewBox="0 0 328 280"><polygon points="116,104 116,176 212,176" fill="var(--fill-2)" stroke="var(--text)" stroke-width="1.5"/></svg>
<p id="cap" class="small muted">Sides 3, 4 and 5</p>
""")
say("Draw a square on each short side: 9 and 16.")
add(to: "py.pic:#fig", text: """
<svg><g id="legs"><rect class="sq" x="44" y="104" width="72" height="72"/><rect class="sq" x="116" y="176" width="96" height="96"/><text x="80" y="144">9</text><text x="164" y="228">16</text></g></svg>
<p id="cap" class="small muted">3 × 3 = 9, 4 × 4 = 16</p>
""")
say("The square on the long side is 25, exactly 9 plus 16.")
add(to: "py.pic:#fig", text: """
<svg><g id="long"><polygon class="sq" points="116,104 212,176 284,80 188,8"/><text x="200" y="96">25</text></g></svg>
<style>#legs .sq{stroke:var(--secondary)}</style><p id="cap" class="small muted">9 + 16 = 25</p>
""")
say("That holds for every right triangle: a squared plus b squared is c squared.")
add(to: "py.pic", text: """
<style>#long .sq{stroke:var(--secondary)}</style>
<p id="cap" class="small muted">a² + b² = c², for every right triangle</p>
""")
```
````

## Before you write

- Every beat has a sentence and one visible change.
- The opening `html()` is under about 600 characters, and each `add()` under about 300.
- Every id a later beat or mark uses is drawn by then.
- What you place fits the part's width.
- No colours, fonts, transitions or animations of your own.
