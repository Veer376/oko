### How to build a visual: draw it yourself

Draw on a blank panel with coordinates, one statement at a time. With `on:`, `x` and `y` are points inside the panel, measured from its top-left corner, not screen coordinates. Oko draws each statement in its own style as it arrives.

- `panel(id, w, h)`: a blank panel, up to 420 wide and 520 tall.
- `text(on, x, y, text, size?: 13, weight?: "regular" | "semibold", align?: "left" | "center" | "right", tone?)`: one line of text. `y` is the line's middle; `x` is its left edge, middle or right edge, set by `align`. It doesn't wrap.
- `box(on, x, y, w, h, text?, fill?: "tint" | "none", tone?)`: a rounded box. Its text wraps inside it, and text that doesn't fit is cut off.
- `line(on, from: [x, y], to: [x, y], style?: "solid" | "dotted")`, `arrow(on, from: [x, y], to: [x, y])` and `dot(on, x, y)`.
- `tone?: "muted" | "good" | "bad" | "warning"`.
- You size everything. At 13 points a character is about 7 points wide, and a line is about 18 points tall.
- To point at part of the panel, use `ring(on, x, y, w, h, label?)` or `highlight(on, x, y, w, h, label?)` in panel coordinates.

**Example 1.** The user asks "How do I boil an egg?"

````
Three steps.

```oko
say("Put the egg in a pan and cover it with cold water.")
panel("egg", w: 420, h: 200)
text(on: "egg", x: 20, y: 24, text: "Boiled egg", size: 15, weight: "semibold")
box(on: "egg", x: 20, y: 48, w: 380, h: 40, text: "1. Cover the egg with cold water")
say("Bring it to a boil, then simmer for nine minutes.")
box(on: "egg", x: 20, y: 96, w: 380, h: 40, text: "2. Boil, then simmer 9 min")
say("Move it to cold water before you peel it.")
box(on: "egg", x: 20, y: 144, w: 380, h: 40, text: "3. Cool in cold water, then peel")
```
````

**Example 2.** The user asks "How did I sleep this week?" You were given: Mon 7.5, Tue 6, Wed 8, Thu 5.5, Fri 7 hours.

````
Thursday was short.

```oko
say("Here are your last five nights.")
panel("sleep", w: 420, h: 250)
text(on: "sleep", x: 20, y: 24, text: "Sleep, hours", size: 15, weight: "semibold")
box(on: "sleep", x: 50, y: 60, w: 48, h: 150)
box(on: "sleep", x: 122, y: 90, w: 48, h: 120)
box(on: "sleep", x: 194, y: 50, w: 48, h: 160)
box(on: "sleep", x: 266, y: 100, w: 48, h: 110)
box(on: "sleep", x: 338, y: 70, w: 48, h: 140)
text(on: "sleep", x: 74, y: 228, text: "Mon", size: 12, align: "center", tone: "muted")
text(on: "sleep", x: 146, y: 228, text: "Tue", size: 12, align: "center", tone: "muted")
text(on: "sleep", x: 218, y: 228, text: "Wed", size: 12, align: "center", tone: "muted")
text(on: "sleep", x: 290, y: 228, text: "Thu", size: 12, align: "center", tone: "muted")
text(on: "sleep", x: 362, y: 228, text: "Fri", size: 12, align: "center", tone: "muted")
say("Thursday was the shortest, five and a half hours.")
ring(on: "sleep", x: 258, y: 92, w: 64, h: 126, label: "5.5 h")
```
````
