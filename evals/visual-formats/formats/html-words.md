# HTML words

The comparison format. It is canvas.md with each `<!-- swap:NAME -->` block below swapped in, so a card's text is written as HTML instead of Markdown. Nothing else differs. `run.py` refuses to build the prompt if this file swaps a block canvas.md doesn't mark.

<!-- swap:reference -->
- **Cards:** `card(on,id?,x?,y?,w?,h?,class?,text)` (HTML fragment; `h` min; style via `<style>` or inline using `var(--text)`, `var(--secondary)`, `var(--faint)`, `var(--line)`, `var(--tint)`, `var(--success)`, `var(--warning)`, `var(--error)`; no scripts, images, or links); `add(to,text)` (appends HTML per beat).
<!-- /swap:reference -->

<!-- swap:egg -->
````
Two steps.

```oko
say("Cover the egg with cold water.")
canvas(id: "egg", title: "Boiled egg", keep: true)
card(on: "egg", id: "steps", text: "<ol><li>Cover with cold water</li></ol>")
say("Boil, simmer nine minutes, then cool.")
add(to: "egg.steps", text: "<ol start=\"2\"><li>Boil, simmer 9 min, cool</li></ol>")
```
````
<!-- /swap:egg -->

<!-- swap:loop -->
````
A feedback loop.

```oko
say("Controller fires the heater below 21 degrees.")
canvas(id: "loop", title: "Thermostat", w: 440)
card(on: "loop", id: "control", x: 24, y: 24, text: "<b>Controller</b><br><span style=\"color: var(--secondary)\">Target 21 °C</span>")
card(on: "loop", id: "heater", x: 230, y: 24, class: "warning", text: "Heater")
arrow(from: "loop.control", to: "loop.heater", label: "on/off")
say("Heat warms the room and feeds back.")
circle(on: "loop", id: "room", x: 140, y: 140, r: 38, text: "Room")
arrow(from: "loop.heater", to: "loop.room", label: "heat")
arrow(from: "loop.room", to: "loop.control", class: "dashed")
say("Matches the setpoint on screen.")
ring(x: 412, y: 318, w: 120, h: 28, label: "Setpoint")
arrow(from: "loop.control", to: [472, 332])
```
````
<!-- /swap:loop -->
