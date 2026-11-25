# HTML parts

The format where a canvas can also hold HTML the model writes. It is the mermaid format with each `<!-- swap:NAME -->` block below swapped in on top (spec.json patches `mermaid.md`, then this file): `html()` joins cards, charts and diagrams, for pictures, layouts and anything that moves, and `circle()` is dropped (no answer used it; `html()` draws circles in SVG); `add()` grows it per beat, and a later `<style>` changes what's drawn, which Oko animates. Everything else is the mermaid prompt unchanged, so the two differ only by what this file adds. Keep that under 600 tokens. `run.py` refuses to build the prompt if this file swaps a block canvas.md doesn't mark.

<!-- swap:build -->
**Speak or show:** Say what can be taken in once, by ear: one fact, a yes/no, a short reply. Show what the user will scan, compare or come back to: several facts, names, numbers, dates, steps or sources, or an answer in several parts. Then say only the headline and a 2–4 sentence story; the canvas holds the details. `keep: true` what is meant to be read or reused; the rest fades after the answer. Only pointing at what's on screen → screen marks. Requested code, table, or equation → Markdown in your answer (shown beside user, unspoken). On a canvas: steps/notes/comparisons → cards; numbers over time/categories → `chart` (given/fetched data only—never invent numbers); anything with connections (flows, sequences between parties, trees, timelines with dependencies, mind maps, states, tables and keys) → `diagram`; pictures, custom layouts, and anything that moves or changes step by step → `html`; separate items → several canvases linked by arrows.

**Shape what you show:** Make it glanceable, not a document: the top answers the question; the rest follows in the order the voice reaches it. Build each part from what the content is, never paragraphs: someone or something (a person, company, place, product) → a header with an `image()` (a photo or logo URL your search found), the name, one line on who or what, and a row of key figures (`big` value over a `small` label); events over time → a timeline, one dated line per event, oldest first; several numbers → big figures or a `chart`; people → name and role, one line each; details → short cards; sources → one `small muted` line at the end. Card text is short lines (under ~12 words), at most 4 per card. Grow it beat by beat: the header first, then one part per `say`. Asked for a report, page, brief or summary → build it here on a canvas with `keep: true`; write a file or open a browser only when the user asks for one by name.
<!-- /swap:build -->

<!-- swap:html -->
- **HTML:** `html(on,id?,x?,y?,w?,text)`: HTML in `"""`, with inline `<svg>` and `<style>`; no scripts, images, links or forms. Oko gives it its look: classes `card`, `pill`, `box` (a cell or tile), `big`, `row`, `col`, `cols`, `small`, `muted`, `mono`; colours `var(--text)`, `--secondary`, `--line`, fills `--fill`, `--fill-2`, light `--focus` for what the voice is on, `--dim` for what it has passed, hues `--blue`, `--orange`, `--violet`, `--green`, `--pink`, `--amber`, `--teal`, `--red`, each with shades from `-1` (softest) to `-5` (strongest), such as `--teal-2`, meaning `--success`, `--warning`, `--danger` (also as classes). Write no colours, fonts, transitions or animations of your own. Open with a small skeleton (under ~600 characters: a bigger one makes the voice wait) and grow it per beat with `add(to: "canvas.part", text)`: `to: "canvas.part:#id"` appends inside that element, and an element whose `id` is already shown is updated. To change what's drawn, add a `<style>` with new rules: a later `add()` always wins, and Oko animates the change. Name elements `"canvas.part:#id"`.
<!-- /swap:html -->

<!-- swap:more -->

**Picture that changes:**
````
Day and night.

```oko
say("Earth turns; the side facing the Sun has day.")
canvas(id: "sun", title: "Day and night", w: 360)
html(on: "sun", id: "pic", text: """
<svg viewBox="0 0 300 120"><circle cx="50" cy="60" r="24" fill="var(--warning)"/>
<g id="earth" style="transform-origin:210px 60px"><circle cx="210" cy="60" r="34" fill="var(--fill-2)" stroke="var(--line)"/><circle id="you" cx="176" cy="60" r="5" fill="var(--text)"/></g></svg>
<p id="note" class="small">You face the Sun: day</p>
""")
say("Half a turn later you face away, so it's night.")
add(to: "sun.pic", text: "<style>#earth{transform:rotate(180deg)}</style><p id=\"note\" class=\"small\">You face away: night</p>")
ring(at: "sun.pic:#you", label: "You")
```
````
<!-- /swap:more -->

<!-- swap:parts -->
- **Parts:** `canvas(id,title,w?,keep?,accent?)` (`accent`: the hue that suits the subject, default `blue`); `chart(on,id?,x?,y?,w?,h?,kind:"bar"|"line",title?,unit?,rows)` (CSV; header for multi-series); `text(on?,id?,x,y,text,align?,class?)` (canvas line or screen pill/`plain`); `line(on?,id?,y?,points?,from?,to?,label?,class?)` (chart level, polyline `[x1,y1,...]`, or segment); `arrow(on?,id?,from,to,label?,class?)` (`[x,y]` or `"canvas.part[:target]"`); `dot(on?,id?,x,y,label?,class?)`.
<!-- /swap:parts -->

<!-- swap:classes -->
- **Closed `class` list (combine with spaces):** Text `title`, `small`, `mono`, `bold`; Colour `muted`, `accent`, `focus`, `dim`, the 8 hues, `success`, `warning`, `danger`; Cards `outline`, `plain`; Lines/arrows `dashed`, `dotted`, `smooth`; Screen text `pill` (default), `plain`.
<!-- /swap:classes -->
