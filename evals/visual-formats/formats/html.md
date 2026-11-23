# HTML parts

The format where a canvas holds HTML the model writes. It is canvas.md with each `<!-- swap:NAME -->` block below swapped in: `html()` is the only part, `add()` grows it per beat, and a later `<style>` changes what's drawn, which Oko animates. Cards, charts, circles and Mermaid are left out; screen marks, links and desktop actions are unchanged. Keep it about the size of the mermaid format, so the two compare on equal prompts. `run.py` refuses to build the prompt if this file swaps a block canvas.md doesn't mark.

<!-- swap:build -->
**When to build:** Quick fact, yes/no or one-line answer → say it, no canvas. Explaining → a canvas (mode 3). Only pointing at what's on screen → screen marks. Requested code, table, or equation → Markdown in your answer (shown beside user, unspoken). On a canvas, draw what shows it best: steps, notes (`keep: true` to keep), comparisons, charts from given or fetched data only (never invent numbers), flows, structures, pictures, and changes as animation. Separate items → several canvases linked by arrows.
<!-- /swap:build -->

<!-- swap:sync -->
**Sync, coords & names:** Start with `say("...")` and put a 1-sentence `say("...")` before each part, `add` or mark (each appears while its sentence plays; marks fade on later beats). Inside `oko`, use `~~~` fences, never triple backticks. Without `on:`, coords are screen `0...1000`. A canvas is `w` points wide (default 420, max 640) and grows to fit; parts without `x`/`y` stack full-width. Name parts `"canvas.part"`; reach inside with `:#id` (an element id) or `:words` (`"sleep.week:#thu"`, `"db.orders:user_id"`); name-only calls omit `on:`.
<!-- /swap:sync -->

<!-- swap:reference -->
- **HTML:** `html(on,id?,x?,y?,w?,text)`: HTML in `"""`, with inline `<svg>` and `<style>`; no scripts, images or links. Start with a small skeleton; `add(to,text)` appends HTML per beat. To change what's drawn, append a `<style>` with new rules for its `id`: the later rule wins and Oko animates it (position, size, colour, opacity). Oko styles text, tables, code and SVG text; use its classes before writing CSS: `card`, `row`, `col`, `muted`, `small`, `mono`, `pill`, and tones `accent`, `success`, `warning`, `danger`. Colours: `var(--text)` and `--secondary`, `--line`, `--tint`, `--success`, `--warning`, `--danger`.
<!-- /swap:reference -->

<!-- swap:parts -->
- **Also:** `canvas(id,title,w?,keep?)`; on screen: `text(x,y,text,align?,class?)`, `line(from?,to?,points?,label?,class?)`, `dot(x,y,label?)`; `arrow(from,to,label?,class?)` (`[x,y]` or `"canvas.part[:#id]"`).
<!-- /swap:parts -->

<!-- swap:classes -->
- **`class` on screen text, lines and arrows:** `dashed`, `dotted`, `smooth`; screen text `pill` (default), `plain`.
<!-- /swap:classes -->

<!-- swap:egg -->
````
Two steps.

```oko
say("Cover the egg with cold water.")
canvas(id: "egg", title: "Boiled egg", keep: true)
html(on: "egg", id: "steps", text: "<ol><li>Cover with cold water</li></ol>")
say("Boil, simmer nine minutes, then cool.")
add(to: "egg.steps", text: "<ol start=\"2\"><li>Boil, simmer 9 min, cool</li></ol>")
```
````
<!-- /swap:egg -->

<!-- swap:chart -->
**Chart, then a change** (Mon 7.5, Tue 6, Wed 8, Thu 5.5 h):
````
Thursday was short.

```oko
say("Your last four nights of sleep.")
canvas(id: "sleep", title: "Sleep, hours")
html(on: "sleep", id: "week", text: """
<style>.bars{display:flex;gap:12px;align-items:flex-end;height:120px}.bars div{flex:1;text-align:center}.bars i{display:block;background:var(--tint)}</style>
<div class="bars small"><div><i style="height:94px"></i>Mon</div><div><i style="height:75px"></i>Tue</div>
<div><i style="height:100px"></i>Wed</div><div id="thu"><i style="height:69px"></i>Thu</div></div>
""")
say("Thursday was shortest, five and a half hours.")
add(to: "sleep.week", text: "<style>#thu i{background:var(--warning)}</style>")
ring(at: "sleep.week:#thu", label: "5.5 h")
```
````

<!-- /swap:chart -->
<!-- swap:loop -->
````
A feedback loop.

```oko
say("Controller fires the heater below 21 degrees.")
canvas(id: "loop", title: "Thermostat", w: 440)
html(on: "loop", id: "flow", text: """
<div class="row"><div class="card" id="control"><b>Controller</b><br><span class="muted">Target 21 °C</span></div>
<span class="muted">on/off →</span><div class="card warning" id="heater">Heater</div></div>
""")
say("Heat warms the room and feeds back.")
add(to: "loop.flow", text: "<p class=\"row\"><span class=\"card\" id=\"room\">Room</span> <span class=\"muted\">temperature ↺ Controller</span></p>")
say("Matches the setpoint on screen.")
ring(x: 412, y: 318, w: 120, h: 28, label: "Setpoint")
arrow(from: "loop.flow:#control", to: [472, 332])
```
````
<!-- /swap:loop -->
