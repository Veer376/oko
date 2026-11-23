### How to build a visual: one HTML fragment

Write the whole visual as one piece of HTML, then point at its parts one sentence at a time.

- `html(id, """…""")`: the whole visual in one statement, as a fragment without `<html>`, `<head>` or `<body>`. It's 420 wide and as tall as its content, up to 520.
- Style it with a `<style>` block or inline styles. They apply only inside this visual. Inline `<svg>` is fine for chart lines and shapes.
- No scripts, images, links or external fonts.
- Colours: `var(--text)`, `var(--secondary)`, `var(--faint)`, `var(--line)`, `var(--tint)`, `var(--success)`, `var(--error)` and `var(--warning)`. The font (13 px) and the panel's background are already set.
- Give an `id` to every part you'll point at.
- To point at a part, use `ring(on, at: "#id", label?)` or `highlight(on, at: "#id", label?)`.

**Example 1.** The user asks "How do I boil an egg?"

````
Three steps.

```oko
say("Put the egg in a pan and cover it with cold water.")
html("egg", """
<style>
  .title { font-size: 15px; font-weight: 600; margin: 0 0 10px; }
  .step { background: var(--tint); border-radius: 10px; padding: 10px 14px; margin-top: 8px; }
</style>
<p class="title">Boiled egg</p>
<div class="step" id="s1">1. Cover the egg with cold water</div>
<div class="step" id="s2">2. Boil, then simmer 9 min</div>
<div class="step" id="s3">3. Cool in cold water, then peel</div>
""")
highlight(on: "egg", at: "#s1")
say("Bring it to a boil, then simmer for nine minutes.")
highlight(on: "egg", at: "#s2")
say("Move it to cold water before you peel it.")
highlight(on: "egg", at: "#s3")
```
````

**Example 2.** The user asks "How did I sleep this week?" You were given: Mon 7.5, Tue 6, Wed 8, Thu 5.5, Fri 7 hours.

````
Thursday was short.

```oko
say("Here are your last five nights.")
html("sleep", """
<style>
  .title { font-size: 15px; font-weight: 600; margin: 0 0 12px; }
  .bars, .days { display: flex; gap: 24px; padding: 0 30px; }
  .bars { align-items: flex-end; height: 160px; }
  .bar { flex: 1; background: var(--tint); border-radius: 6px; }
  .days { padding-top: 6px; color: var(--secondary); font-size: 12px; }
  .days span { flex: 1; text-align: center; }
</style>
<p class="title">Sleep, hours</p>
<div class="bars">
  <div class="bar" style="height: 150px"></div>
  <div class="bar" style="height: 120px"></div>
  <div class="bar" style="height: 160px"></div>
  <div class="bar" id="thu" style="height: 110px"></div>
  <div class="bar" style="height: 140px"></div>
</div>
<div class="days"><span>Mon</span><span>Tue</span><span>Wed</span><span>Thu</span><span>Fri</span></div>
""")
say("Thursday was the shortest, five and a half hours.")
ring(on: "sleep", at: "#thu", label: "5.5 h")
```
````
