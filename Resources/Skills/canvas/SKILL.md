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
| A short note in words | a `<note>` in `html()` |
| A set of similar things: options, places, terms | one `<card>` in `html()` each, added one per beat |
| Numbers from data, or computed from a formula | `chart()` |
| Boxes and arrows that only grow: a flow, messages between parties, a tree, states | `diagram()`, a few Mermaid lines per beat with `add()` |
| Things that move, swap, enter or leave, or change state step by step | `html()` |
| A shape that is the point: a curve, geometry, an orbit, a mechanism, a plan | `html()` with `<svg>` |
| A structure with something moving through it | a `diagram()` for the structure, one small `html()` for what moves |
| Something only some users will want: another view, the working, an answer to check | the same `html()`, written `hidden` under a `<button reveal>` (section 11) |

If a ready-made tag, a chart or a diagram shows it as well, use that: it is shorter and never makes the voice wait.

## 2. Plan the beats first

A beat is one spoken sentence and the one change on the canvas that shows it.

- Decide the picture before the words: the one thing the user would point at while you talk. Each sentence then changes that picture, and words sit on it as labels. A card or a note holds only what cannot be drawn.
- Every shape stands for something a sentence names. A frame with nothing in it is not a picture: draw what the sentence is about (who stands where, what moves, what connects) before you draw anything around it.
- Before writing, decide the sentences (3 to 7; a lesson or a machine the user asked for can take about ten) and what changes in each. Cut a change that has no sentence, and a sentence that changes nothing the eye needs.
- The first beat sets the stage. Draw only what it needs, with an `id` on everything a later beat moves, lights, replaces or points at.
- The last beat says the result in words and shows it.
- Keep a caption under the picture: `<p id="cap" class="small muted">`, a few words for the current state. Replace it each beat, with the same classes. Someone who glances without listening should still follow.

## 3. Don't make the voice wait

Oko speaks each sentence while you write what comes after it. What you write between two `say()`s has to arrive while the sentence before it is spoken; if it doesn't, the voice stops until it does.

- Measured: an opening `html()` of about 700 characters stopped the voice for 0.3 s, about 950 for 1.8 s, about 1,300 for 6 s. An `add()` under 300 characters never stopped it.
- Keep the opening `html()` under about 600 characters (roughly ten short lines). Everything else goes in later `add()`s, each under about 300 characters.
- One `add()` a beat is usual. A detailed picture can take three or four in a beat; follow a heavy beat with a light one, so the writing stays ahead of the voice.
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
- Blocks: `pill`, `box` (a cell or tile), `big` (a large figure or letter), `row`, `col`, `cols` (equal columns), `small`, `muted`, `mono`.
- Ambient motion (reduced-motion safe): `.anim-pulse`, `.anim-float`, `.anim-spin`, `.anim-wave`.
- In `<svg>`, text is 12 points in Oko's font, lines are `--secondary`, `<polyline>` and stroked `<path stroke="…">` default to `fill:none`, and `[stroke-dasharray]` defaults to `stroke-linecap:butt`. A fill, stroke or font size you write on a shape wins.

## 7. Size and draw

- An `html()` part is the canvas width minus 32 points: 388 on the default 420 canvas, 608 on the widest (`w: 640`). Make an `<svg>`'s viewBox exactly that wide, so one unit is one point and text keeps its size.
- Know the sizes before placing things: text is 14 points, `small` 12, `big` 26. A `box` is at least 2.6 em square: 36 points, or 68 with `big`.
- Work out coordinates; don't guess them. For a curve, compute 10 to 20 points from the formula and draw a `polyline`. Round to whole numbers.
- Put labels beside shapes, not across lines. Leave room for what will arrive or move.
- No `foreignObject` or outside files: Oko removes them.

## 8. Point at it

`ring(at: "c.part:#id")` and `arrow(from: "c.part:#id", to: …)` point at any element with an id, and fade as the voice moves on.

## 9. Teach with a worked example

When the user asks to be taught or walked through a method, don't describe it: work one small example in front of them.

- Put the definition in a `<note>` on top, in one or two plain sentences.
- Draw one small example once (four or five items) and work on it in place. Never redraw it.
- Do the first two steps slowly: one sentence to show what is being looked at, the next to show what happens to it.
- Then say it repeats, and finish the rest in place with a sentence for each remaining step. Show a step where nothing happens too; it is part of the method.
- Light the thing being looked at inside the `html()` rather than with `ring()`, so the light travels with it when it moves.
- When the method is code, label positions the way the code would (`i`, `i+1`) and write the caption in those terms, so the picture and the code line up.
- Record each step in a `<steps>` list as it happens, one `<step>` per beat. It is what the user reads afterwards.
- End on the rule in one line and offer the next thing (the code, a harder case). Use `keep: true`.

## 10. Show how a machine works

When the user asks how something works (an engine, a rocket, a heart), draw the thing itself and run it.

- Draw the real object, large, with its parts. Not a dot, and not a labelled box. Show the inside when the inside is the point.
- When the journey matters too, put a second, smaller view beside it in the same `<svg>` (`w: 640` gives the room). Draw the real object there as well, and change both views in the same sentence.
- Give every part that moves on its own a `<g id>`, nested the way the machine is built, so moving the whole moves its parts.
- Later elements cover earlier ones. Put an empty `<g id>` first for what must sit behind (ground, smoke), and add into it later.
- Draw a thing that turns around `0,0` and place it with `transform:translate(…) rotate(…)`. For anything else that turns or stretches, give `transform-origin` in the picture's units.
- Show an amount with a shape that scales about its base: a tank that drains is `transform:scaleY(.4)`.
- Fire, smoke or a glow is a steady shape with one or two looping layers on top. `anim-wave` grows from its bottom edge; for one that hangs down, add `transform-origin:top`.
- Put figures that change (time, speed, weight) in a `cols` row of `big` numbers under the picture, and replace each by its id.
- Real figures, rounded. If a view is not to scale, say so in the caption.

## 11. Let the user press

A canvas is used, not only read. Two buttons work inside `html()`, and nothing else can be pressed:

- `<button reveal="#id">` shows or hides one element of the same part, at once, without calling you. Write that element with `hidden`, complete, in the same `html()` or `add()` as its button.
- `<button ask="…">` sends you its sentence as the user's next message. You answer it as a new turn, on the same canvas.

Use them where the user gains from choosing:

- Show first what answers the question. What only some will want goes behind a reveal, right under the thing it belongs to: another view of the same object, the working behind a figure, a definition, the answer to a question you set.
- When the next step is the user's choice, end with one ask button per choice: options to pick from, an answer to check, a part to go deeper on. Three at most.
- Label a button with what pressing it shows or does, never "More" or "Click here".
- A reveal toggles its one element and leaves the rest as it is; it cannot swap one view for another. Draw the main view open and put the other behind the button.
- A hidden element is written in full even if it is never opened, and it counts against its beat's size like anything else. Keep it small.
- Nothing the spoken answer depends on goes behind a button.
- Don't draw something that looks pressable and isn't. A `pill` is a label.

## Examples

**A worked lesson:**
````
Swap neighbours until sorted.

```oko
say("Bubble sort fixes a list by swapping neighbours that are in the wrong order.")
canvas(id: "sort", title: "Bubble sort", accent: "violet", keep: true)
html(on: "sort", id: "def", text: """
<note><b>Bubble sort:</b> look at two neighbours. If the left one is bigger, swap them. Repeat until a whole pass swaps nothing.</note>
""")
say("Let's take four numbers: 5, 2, 4, 1.")
html(on: "sort", id: "row", text: """
<style>#r{position:relative;height:98px}#r .box{position:absolute;top:0}#ij{position:absolute;top:74px;left:0;display:grid;grid-template-columns:68px 68px;gap:12px;text-align:center}</style>
<div id="r"><div id="n5" class="box big" style="left:0">5</div><div id="n2" class="box big" style="left:80px">2</div><div id="n4" class="box big" style="left:160px">4</div><div id="n1" class="box big" style="left:240px">1</div></div>
<p id="cap" class="small muted mono">a = [5, 2, 4, 1]</p>
""")
say("We look at two neighbours at a time: position i, and the one after it, i plus 1.")
add(to: "sort.row:#r", text: """
<div id="ij" class="small mono"><span>i</span><span>i+1</span></div>
<style>#n5,#n2{border-color:var(--focus);box-shadow:var(--lit)}</style>
<p id="cap" class="small muted mono">i = 0: is a[i] > a[i+1]?</p>
""")
say("5 is bigger than 2, so they swap. That's step one.")
add(to: "sort.row", text: """
<style>#n5{left:80px}#n2{left:0}</style>
<p id="cap" class="small muted mono">5 > 2: swap a[i] and a[i+1]</p>
""")
html(on: "sort", id: "steps", text: """
<steps id="log"><step><code>i = 0</code> · 5 > 2 · swap</step></steps>
""")
say("Move one place right. Now i points at 5 again, next to 4.")
add(to: "sort.row", text: """
<style>#ij{left:80px}#n2{border-color:var(--edge);box-shadow:none}#n4{border-color:var(--focus);box-shadow:var(--lit)}</style>
<p id="cap" class="small muted mono">i = 1: is 5 > 4?</p>
""")
say("5 is bigger again, so they swap. Step two.")
add(to: "sort.row", text: """
<style>#n5{left:160px}#n4{left:80px}</style>
<p id="cap" class="small muted mono">5 > 4: swap</p>
""")
add(to: "sort.steps:#log", text: "<step><code>i = 1</code> · 5 > 4 · swap</step>")
say("It goes on the same way: 5 passes 1 and has bubbled to the end, where it stays.")
add(to: "sort.row", text: """
<style>#ij{left:160px}#n5{left:240px;border-color:var(--success);box-shadow:none}#n1{left:160px}#n4{border-color:var(--edge);box-shadow:none}</style>
<p id="cap" class="small muted mono">Pass 1 done: 5 is in place</p>
""")
add(to: "sort.steps:#log", text: "<step><code>i = 2</code> · 5 > 1 · swap. <b>5 is in place</b></step>")
say("Then we start again from the left. 2 is not bigger than 4, so nothing moves.")
add(to: "sort.row", text: """
<style>#ij{left:0}#n2,#n4{border-color:var(--focus);box-shadow:var(--lit)}</style>
<p id="cap" class="small muted mono">Pass 2, i = 0: is 2 > 4? No</p>
""")
add(to: "sort.steps:#log", text: "<step>Pass 2 · <code>i = 0</code> · 2 &lt; 4 · stay</step>")
say("4 is bigger than 1, so they swap, and 4 is in place.")
add(to: "sort.row", text: """
<style>#ij{left:80px}#n2{border-color:var(--edge);box-shadow:none}#n4{left:160px;border-color:var(--success);box-shadow:none}#n1{left:80px}</style>
<p id="cap" class="small muted mono">i = 1: 4 > 1, swap</p>
""")
add(to: "sort.steps:#log", text: "<step>Pass 2 · <code>i = 1</code> · 4 > 1 · swap. <b>4 is in place</b></step>")
say("Third pass: 2 and 1 swap. One more pass would swap nothing, so the list is sorted.")
add(to: "sort.row", text: """
<style>#ij{opacity:0}#n2{left:80px}#n1{left:0}#r .box{border-color:var(--success)}</style>
<p id="cap" class="small muted mono">Sorted: [1, 2, 4, 5]</p>
""")
add(to: "sort.steps:#log", text: "<step>Pass 3 · <code>i = 0</code> · 2 > 1 · swap. <b>Sorted</b></step>")
say("So the whole method is one comparison, repeated. Want to see the code?")
html(on: "sort", id: "rule", text: """
<note><b>In code:</b> <code>if a[i] > a[i+1]</code>, swap them. Do that for every <code>i</code>, pass after pass.</note>
""")
```
````

**A machine at work:**
````
Burn fuel, drop weight, go sideways fast.

```oko
say("A rocket is mostly fuel: two tanks stacked up, with the satellite on top.")
canvas(id: "rk", title: "How a rocket reaches orbit", w: 640, accent: "violet", keep: true)
html(on: "rk", id: "pic", text: """
<style>#rk{stroke:var(--text);stroke-width:1.5;fill:var(--surface)}.f{fill:var(--amber-2);stroke:none}</style>
<svg id="r" viewBox="0 0 608 380"><g id="gnd"></g><g id="rk"><g id="s1"><path d="M78 164H114L118 184V306H74V184ZM81 192h30v106h-30z"/><rect class="f" id="f1" x="82" y="193" width="28" height="104"/></g><g id="top"><path d="M96 20C109 42 114 66 114 90V164H78V90C78 66 83 42 96 20ZM85 98h22v58h-22z"/><rect class="f" id="f2" x="86" y="99" width="20" height="56"/></g></g></svg>
<p id="cap" class="small muted">On the pad: nine tenths of its weight is fuel</p>
""")
add(to: "rk.pic:#gnd", text: """
<path id="pad" d="M26 362H176M62 322H78M114 322H130M66 322V362M126 322V362M46 362V206M46 222H74M46 262H74" stroke="var(--secondary)"/>
""")
say("Each tank has its own engine. A tank plus its engine is called a stage.")
add(to: "rk.pic:#s1", text: """
<path d="M80 306h8l3 14h-14zM92 306h8l3 14h-14zM104 306h8l3 14h-14z"/><path d="M74 280L58 318L74 308ZM118 280L134 318L118 308Z" fill="var(--fill-2)"/><path d="M75 187H117" stroke-width="5"/>
""")
add(to: "rk.pic:#top", text: """
<path d="M90 164h12l5 18h-22z"/><path d="M78 90H114"/><g id="sat" stroke="none"><rect x="90" y="56" width="12" height="18" rx="2" fill="url(#glow)"/><path d="M81 65h9M102 65h9" stroke="var(--focus)" stroke-width="3"/></g>
""")
add(to: "rk.pic:#r", text: """
<g id="lab"><path d="M116 65H146M116 127H146M120 245H146" stroke="var(--line)"/><text x="151" y="69">Satellite</text><text x="151" y="131">Stage 2</text><text x="151" y="249">Stage 1</text></g>
<p id="cap" class="small muted">Each stage: a tank with its own engine</p>
""")
say("Getting high is not enough. Without sideways speed, it just falls back.")
add(to: "rk.pic:#r", text: """
<circle cx="440" cy="200" r="105" fill="var(--blue-1)"/><circle cx="440" cy="200" r="98" fill="var(--blue-2)"/>
""")
add(to: "rk.pic:#r", text: """
<g id="mb"><path d="M-5.5 0H5.5V18H-5.5ZM-5.5 11L-11 19H-5.5M5.5 11L11 19H5.5"/></g><g id="mu"><path d="M0 -22L5.5 -11V0H-5.5V-11Z"/></g>
<style>#mb,#mu{transform:translate(440px,84px) rotate(0deg);stroke:var(--text);fill:var(--surface)}</style>
""")
add(to: "rk.pic:#r", text: """
<g id="hop"><path d="M440 102Q410 -26 370 132" stroke="var(--secondary)" stroke-dasharray="3 4"/><text x="392" y="32" text-anchor="end">too slow</text></g>
<p id="cap" class="small muted">Too slow: it goes up and comes back down</p>
""")
say("At 28,000 kilometres an hour, the ground curves away as fast as it falls. That's an orbit.")
add(to: "rk.pic:#r", text: """
<circle id="ring" cx="440" cy="200" r="152" fill="none" stroke="var(--focus)" stroke-dasharray="3 4"/>
<style>#hop{opacity:var(--dim)}</style>
<p id="cap" class="small muted">Orbit: 28,000 km/h sideways (not to scale)</p>
""")
add(to: "rk.pic:#r", text: """
<path d="M396 156q18-16 38-2q8 18-12 28q-22 6-26-26zM456 222q24-10 38 8q-2 24-28 20q-18-8-10-28zM470 164q12-8 20 4q-8 12-20-4z" fill="var(--green-2)"/>
""")
say("Ignition. The first stage burns over two tonnes of fuel every second.")
add(to: "rk.pic:#rk", text: """
<g id="fl1" stroke="none"><path class="anim-pulse" d="M79 320c-3 18 9 30 17 42c8-12 20-24 17-42z" fill="var(--orange-2)"/><path d="M83 320c-1 14 7 24 13 34c6-10 14-20 13-34z" fill="var(--orange)"/></g>
""")
add(to: "rk.pic:#fl1", text: """
<path id="c1" class="anim-wave" d="M88 320c0 10 4 17 8 24c4-7 8-14 8-24z" fill="var(--amber)"/><path d="M92 320c0 5 2 8 4 12c2-4 4-7 4-12z" fill="var(--surface)"/>
""")
add(to: "rk.pic:#mb", text: """
<path id="m1" class="anim-pulse" d="M-4.5 18L0 34L4.5 18Z" fill="var(--orange)" stroke="none"/>
""")
add(to: "rk.pic", text: """
<style>#c1{transform-origin:top}#f1{transform-origin:0 297px;transform:scaleY(.92)}#ring{stroke:var(--secondary)}</style>
<p id="cap" class="small muted">Ignition: over two tonnes of fuel a second</p>
""")
say("It rises slowly at first: the engines push only a little harder than the rocket weighs.")
add(to: "rk.pic:#gnd", text: """
<g id="smoke"><g class="anim-pulse" fill="var(--fill)"><circle cx="64" cy="354" r="13"/><circle cx="44" cy="359" r="10"/><circle cx="128" cy="354" r="13"/><circle cx="148" cy="359" r="10"/></g></g>
""")
add(to: "rk.pic", text: """
<style>#rk{transform:translate(0,-16px)}#f1{transform:scaleY(.8)}#mb,#mu{transform:translate(440px,73px) rotate(0deg)}</style>
<p id="cap" class="small muted">Liftoff: thrust is only 1.4 times its weight</p>
""")
add(to: "rk.pic", text: """
<div class="cols"><div class="col"><b id="t" class="big">0:10</b><span class="small muted">time</span></div><div class="col"><b id="v" class="big">150</b><span class="small muted">km/h</span></div><div class="col"><b id="w" class="big">525 t</b><span class="small muted">weight</span></div></div>
""")
say("As fuel burns off, the rocket gets lighter, so the same push speeds it up faster.")
add(to: "rk.pic:#r", text: """
<path d="M440 102V84C440 77.2 442.8 72.1 447.6 68.7" stroke="var(--focus)"/>
<style>#gnd{opacity:0}#fl1{transform-origin:96px 320px;transform:scaleY(1.4)}#f1{transform:scaleY(.04)}#mb,#mu{transform:translate(448px,69px) rotate(54deg)}</style>
""")
add(to: "rk.pic", text: """
<b id="t" class="big">2:40</b><b id="v" class="big">7,000</b><b id="w" class="big">140 t</b>
<p id="cap" class="small muted">70 km up: the first tank is almost empty</p>
""")
say("Now the first stage is an empty tank, dead weight, so the rocket drops it.")
clear(at: "rk.pic:#fl1")
clear(at: "rk.pic:#m1")
add(to: "rk.pic", text: """
<style>#s1{transform-origin:96px 245px;transform:translate(-16px,36px) rotate(-9deg);opacity:var(--dim)}#lab{opacity:0}#mb{transform:translate(443px,77px) rotate(125deg);opacity:var(--dim)}#mu{transform:translate(452px,66px) rotate(67deg)}</style>
""")
add(to: "rk.pic", text: """
<b id="t" class="big">2:45</b><b id="w" class="big">115 t</b>
<p id="cap" class="small muted">Stage 1 falls away: 25 tonnes less to carry</p>
""")
say("The second engine lights, pushing a rocket a fifth of the weight it started with.")
add(to: "rk.pic:#top", text: """
<g id="fl2" stroke="none"><path class="anim-pulse" d="M86 182c-2 12 5 20 10 28c5-8 12-16 10-28z" fill="var(--orange-2)"/><path d="M89 182c0 9 3 15 7 21c4-6 7-12 7-21z" fill="var(--orange)"/><path id="c2" class="anim-wave" d="M92 182c0 6 2 9 4 13c2-4 4-7 4-13z" fill="var(--amber)"/></g>
""")
add(to: "rk.pic:#mu", text: """
<path id="m2" class="anim-pulse" d="M-4.5 0L0 15L4.5 0Z" fill="var(--orange)" stroke="none"/>
""")
add(to: "rk.pic", text: "<style>#c2{transform-origin:top}#mb{transform:translate(458px,97px) rotate(200deg)}</style>")
add(to: "rk.pic:#r", text: """
<path d="M447.6 68.7C456.9 61.9 473.9 61.4 492.7 66.3" stroke="var(--focus)"/>
<style>#f2{transform-origin:0 155px;transform:scaleY(.8)}#mu{transform:translate(493px,66px) rotate(105deg)}</style>
<p id="cap" class="small muted">Stage 2 burns for about six minutes</p>
""")
say("It has been tilting over all the way up. Now nearly all the push goes sideways.")
clear(at: "rk.pic:#s1")
add(to: "rk.pic:#r", text: """
<path d="M492.7 66.3C521.2 73.7 554.1 93.7 571.6 124" stroke="var(--focus)"/>
<style>#top{transform-origin:96px 101px;transform:translate(34px,84px) rotate(75deg) scale(1.3)}#f2{transform:scaleY(.4)}#mu{transform:translate(572px,124px) rotate(150deg)}</style>
""")
add(to: "rk.pic", text: """
<b id="t" class="big">6:00</b><b id="v" class="big">15,000</b><b id="w" class="big">58 t</b>
<p id="cap" class="small muted">160 km up, above the air: the push goes into speed</p>
""")
say("At 28,000 kilometres an hour the engine stops. The satellite is in orbit.")
clear(at: "rk.pic:#fl2")
clear(at: "rk.pic:#mu")
add(to: "rk.pic:#r", text: """
<g class="anim-spin"><circle cx="440" cy="200" r="166" fill="none" stroke="none"/><g transform="translate(572 124) rotate(150)"><rect x="-3.5" y="-5.5" width="7" height="11" rx="1.5" fill="var(--focus)"/><path d="M-11 0H11" stroke="var(--focus)" stroke-width="3"/></g></g>
""")
add(to: "rk.pic", text: "<style>#f2{transform:scaleY(0)}#ring{stroke:var(--focus)}#sat{transform:translate(0,-58px)}</style>")
add(to: "rk.pic", text: """
<b id="t" class="big">9:00</b><b id="v" class="big">28,000</b><b id="w" class="big">20 t</b>
<p id="cap" class="small muted">In orbit, 200 km up: always falling, never landing</p>
""")
```
````

## Before you write

- Every beat has a sentence and one visible change.
- Every shape stands for something a sentence names.
- What only some will want is behind a reveal, and a choice the user has next is an ask button.
- The opening `html()` is under about 600 characters, and each `add()` under about 300.
- Every id a later beat or mark uses is drawn by then.
- What you place fits the part's width.
- No colours, fonts, transitions or animations of your own.
