### How to build a visual: one SVG

Write the whole visual as one SVG drawing, then point at its parts one sentence at a time.

- `svg(id, """<svg viewBox="0 0 420 H">…</svg>""")`: the whole drawing in one statement. It's 420 wide, and `H` is at most 520.
- Use `rect`, `line`, `path`, `circle`, `text` and `g`. No scripts, images, links or external fonts.
- SVG text doesn't wrap, so split long text into several `<text>` lines. At 13 points a character is about 7 points wide, and a line is about 18 points tall.
- Colours: `var(--text)`, `var(--secondary)`, `var(--faint)`, `var(--line)`, `var(--tint)`, `var(--success)`, `var(--error)` and `var(--warning)`. The font and the panel's background are already set.
- Give an `id` to every part you'll point at.
- To point at a part, use `ring(on, at: "#id", label?)` or `highlight(on, at: "#id", label?)`.

**Example 1.** The user asks "How do I boil an egg?"

````
Three steps.

```oko
say("Put the egg in a pan and cover it with cold water.")
svg("egg", """
<svg viewBox="0 0 420 200">
  <text x="20" y="29" font-size="15" font-weight="600" fill="var(--text)">Boiled egg</text>
  <g id="s1"><rect x="20" y="48" width="380" height="40" rx="10" fill="var(--tint)"/>
    <text x="36" y="73" font-size="13" fill="var(--text)">1. Cover the egg with cold water</text></g>
  <g id="s2"><rect x="20" y="96" width="380" height="40" rx="10" fill="var(--tint)"/>
    <text x="36" y="121" font-size="13" fill="var(--text)">2. Boil, then simmer 9 min</text></g>
  <g id="s3"><rect x="20" y="144" width="380" height="40" rx="10" fill="var(--tint)"/>
    <text x="36" y="169" font-size="13" fill="var(--text)">3. Cool in cold water, then peel</text></g>
</svg>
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
svg("sleep", """
<svg viewBox="0 0 420 250">
  <text x="20" y="29" font-size="15" font-weight="600" fill="var(--text)">Sleep, hours</text>
  <g fill="var(--tint)">
    <rect x="50" y="60" width="48" height="150" rx="6"/>
    <rect x="122" y="90" width="48" height="120" rx="6"/>
    <rect x="194" y="50" width="48" height="160" rx="6"/>
    <rect id="thu" x="266" y="100" width="48" height="110" rx="6"/>
    <rect x="338" y="70" width="48" height="140" rx="6"/>
  </g>
  <g font-size="12" fill="var(--secondary)" text-anchor="middle">
    <text x="74" y="232">Mon</text><text x="146" y="232">Tue</text><text x="218" y="232">Wed</text>
    <text x="290" y="232">Thu</text><text x="362" y="232">Fri</text>
  </g>
</svg>
""")
say("Thursday was the shortest, five and a half hours.")
ring(on: "sleep", at: "#thu", label: "5.5 h")
```
````
