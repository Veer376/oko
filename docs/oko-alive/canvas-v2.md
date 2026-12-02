# Canvas v2: decisions

The running record for the second version of the canvas: what is decided, what is planned, what is still open, and what is left for v2.1. Started 30 November 2026. The current version is specified in [Canvas](canvas.md) and its look in [Canvas look](canvas-look.md).

Each entry starts with the situation it answers, so it can be read on its own.

## To do

The whole list, in the order of work. Updated 2 December 2026.

**Done**
- [x] **The prompt: nothing spoken before the canvas, and a form per kind of content.** In `Sources/Agent/prompts.md`, installed on 1 Dec. It holds: the first line is six words or fewer in all 15 canvas answers of the first run.
- [x] **Fixed tasks to judge every change on.** Twenty-one, in [evals/canvas-v2](../../evals/canvas-v2/README.md). Run once on 2 Dec and [reviewed](#first-full-run-and-review-2-dec).
- [x] **The accent is the canvas's colour.** Default in `canvas.css` since 2 Dec ([the grey look](#the-grey-look-2-dec)). Seen in the renderer only; not in the installed app until it is rebuilt.

**Next: what Oko draws should look good**
- [x] **Fix the chart faults.** Done 2 Dec in `render.js`: a long name under a bar wraps to two lines, a currency sign goes before the number, and a unit that is a word is written once above the axis. Seen on the recorded answers 15, 19 and 21 in the renderer.
- [x] **Bundle the Lucide icon set.** Built 2 Dec ([what was built](#built-components-buttons-and-links-2-dec)).
- [x] **Build ready-made components:** a figure with its change (coloured and arrowed by Oko), items with a pick, an icon and a tag, steps, a table with a picked column, a note. Built 2 Dec.
- [x] **Build two kinds of button** (ask, reveal) **and allow links.** Built 2 Dec. A link opens only after the user has seen its full address and agreed.
- [x] **Give a canvas a colour when the model picks none.** Built 2 Dec: Oko picks one from the canvas's id.
- [ ] **Judge the four above on the fixed tasks.** The model has not written a single answer with the new tags yet.

**After that** (each follows from [the questions closed on 2 Dec](#questions-closed-with-research-2-dec))
- [x] **One way to write each thing.** Done in the prompt and the canvas skill on 2 Dec ([what changed](#second-look-at-the-format-with-an-independent-review-2-dec)). Installed 2 Dec. On the tasks it changed nothing counted on `gpt-6.2-sol` and helped on `gpt-6-luna` ([the format test](#the-format-test-2-dec)).
- [x] **Test the other ways of writing a canvas.** Run 2 Dec, one run per decision, on `gpt-6.2-sol` and on the weaker `gpt-6-luna` ([the format test](#the-format-test-2-dec)). Sol writes all of them as reliably as today's; luna loses blocks in every format but everything-as-tags. Decision 1 (the clean-up) is kept and installed; the other formats are recorded, to come back to. Parked by the founder for v2.2, with the commentary fault.
- [x] **Light the parts a sentence brought while it is spoken.** Nothing dims. The founder played [five hard cases](../../evals/canvas-v2/lighting-cases/README.md) on 2 Dec and kept it: it keeps the user with the flow. Ported to the app the same day and tested. The look, since 3 Dec, is a breathing outline with nothing filled behind it, and there is no setting ([lighting](#3-what-lights-up-while-oko-speaks)). Still owed: a look at it in the installed app with a real voice.
- [ ] **A pressed button's answer is spoken when the answer that drew the canvas was spoken.** Today it is always silent.
- [ ] **The chat shows the spoken sentences as text** under the headline.

**Proposed to leave v2, waiting for the founder's yes**
- [ ] **A small script in a canvas.** Decided in on 1 Dec; the research and the tasks argue for v2.1.

**Dropped**
- A spoken sentence carried by each component. `say()` lines stay.
- Lighting single words inside a sentence. Left for v2.1 unless sentence lighting proves too coarse.

**Checks owed**
- [ ] **Mend four tasks.** 08 and 09 were sent with the wrong screen, 18 promises product page addresses and gives none, 13 does not say which country.
- [ ] **Run the tasks at low effort**, which is what the app uses, and measure the wait before the voice. Partly done by [the format test](#the-format-test-2-dec): 19 tasks at low effort, read by script, never drawn or looked at. The first run was at medium. In the same run, count by script: statements Oko refuses, how often a drawing answer reads the canvas skill file first (it cost 11 to 13 seconds in tasks 06 and 20), and how often a `diagram()` or an SVG drawing fails to draw.
- [ ] **Look at every change in the app**, not only in the renderer.

Left for later: photos and logos ([v2.1](#left-for-v21)).

## Why a second version

The canvas is what Oko is pitched on, and in the founder's own use it falls short in four ways:

1. **Mostly text.** Answers arrive as cards of words.
2. **Voice and canvas do not match.** What is spoken is not what is shown, and nothing on the canvas lights up as the voice reaches it.
3. **Plain designs.** No icons and no images, except for pure-picture questions such as "explain how atoms work".
4. **Nothing to press.** No buttons such as "Show diagram", and no links.

### What the logs show

Counted from Oko's diagnostics for 30 November 2026: seven canvases. One day, so a first look only.

| What Oko used | Count |
|---|---|
| Text cards | 11 |
| Pictures (`html`) | 2 |
| Diagrams | 2 |
| Charts | 0 |
| Rings or highlights on a canvas part while speaking | 0 |

- **The prompt asks for cards.** It says "steps/notes/comparisons → cards" and "details → short cards". Most everyday questions are lists of options, and none of the prompt's three examples is of that kind.
- **Speech comes in two pieces.** For "outdoor activities for fifty people", Oko spoke a 190-character paragraph before the canvas appeared, then 36 more words tied to cards. The prompt asks for "the headline and a 2–4 sentence story" and does not say where the story goes.
- **Lighting is manual.** To light a part, the model must write its own style rules. It did so zero times.
- **The current format can produce a good picture.** The atom answer grew an SVG over five spoken sentences. So the format does not prevent good output; the question is what it makes easy.

## Decided

### The story is never spoken before the canvas (30 Nov)

**Situation.** The model treats "say the headline" and "narrate the canvas" as two jobs and does both, so half the speech plays with nothing on screen.

**Decision.** When Oko shows a canvas, everything it says beyond a headline of a few words goes in the narration tied to the canvas. If the model still speaks a paragraph first, the headline line is removed from the prompt as well.

**For later.** What the chat and the notch show as the answer when there is no text outside the canvas. Ideas so far: list the spoken sentences in the chat, or show a link that reopens the finished canvas.

### Icons are bundled with Oko (30 Nov)

**Situation.** An image today must be a web address found by a search, which costs seconds, so the model adds none.

**Decision.** Oko ships a set of icons. The model names one in a word; nothing is fetched. No icon server.

### Two kinds of button (30 Nov)

**Situation.** The canvas has nothing to press.

**Decision.**
- **Reveal:** shows a part that is already drawn. Instant.
- **Ask:** sends Oko a follow-up question. Costs a full turn, a few seconds.

### Ready-made components (30 Nov)

**Situation.** The model writes loose HTML or Markdown cards and has to design each answer itself.

**Decision.** Oko offers named components, such as a card, a table and a button, that the model fills in. A component's slots guide the model: a card with a place for an icon prompts it to pick one. Oko owns how each component looks.

### The old limits are not inherited (30 Nov)

**Situation.** The current contract says "no scripts, links or forms".

**Decision.** v2 is designed from what the user needs, not from the current contract. Links and buttons are in.

### The format is decided by a test, later (30 Nov)

*Replaced on 2 Dec: [the format stays, and the test runs only on a stated trigger](#1-how-the-model-writes-a-canvas).*

**Situation.** Today the model writes calls (`canvas()`, `card()`, `html()`, `add()`), with HTML inside a quoted string inside a call. The proposal is that a canvas becomes one page of tags, and calls stay only for marks on the real screen (`ring`, `highlight`, `point_cursor`).

**Decision.** Not chosen by argument. A test will compare the two on real questions. It is not being written now.

**For the page.** Models write a plain page more easily than escaped strings and `add(to: "x.y:#id")`. Components and buttons are tags, so they fit a page naturally.

**Against.** The atom answer shows today's format can work. Growing a page sentence by sentence needs new engine work.

Components and voice sync below work in either format, so they do not wait for this.

## Principle: a visual sets the order of understanding (1 Dec, from the founder)

**Situation.** Asked for a chart of the Nifty, Oko searched and drew the line, but showed no figure for how far the index was down that day, and nothing was green or red. The one thing that answers "how is the market today" was missing.

**Principle.** The eye takes in colour, size and position before it reads. A good canvas uses that to set an order: first the colour (red, so it is down), then the big figure (by how much), then the detail (the line). A beginner gets the answer from the first two; an expert goes on to the third.

**What follows from it.**
- Every canvas has one thing the eye lands on first, and that thing is the answer.
- This is a second kind of order. Lighting follows the voice through time; this one works at a glance, with no voice at all.
- Oko should carry it, not the model's memory. Proposed: a number's `change` is coloured and given an arrow by Oko from its sign, and a chart carries its own headline figure and change, so a chart cannot arrive without its takeaway. "Charts stay as they are today" is withdrawn for that reason.
- Not every fall is bad: a lower bill is good. The colour needs a way to say which direction is good. The arrow and sign stay as well, so the meaning does not rest on colour alone.

**Not checked.** The Nifty answer itself is not in the logs that were read.

**Kept as a task.** The question is [task 21](../../evals/canvas-v2/tasks/21-nifty-today.json), with made-up prices, so every later change is judged on it.

## First full run and review (2 Dec)

**Situation.** All 21 tasks were run once on gpt-6.2-sol at medium effort with the app's own prompt, each answer was drawn into pictures, and Claude reviewed them. The review is [analysis.md](../../evals/visual-formats/runs/2026-12-02-canvas-v2-sol-medium/analysis.md). The founder has not reviewed the answers. Gemini was asked first and failed.

**Result.** 6 good, 9 mixed, 4 poor, 2 not judged (sent with the wrong screen).

**What repeats, most tasks first.**
1. Almost everything is grey. Comes from Oko's styles.
2. No icons, and no picture unless the model draws one. Oko has none to give.
3. Sets of things still come as text cards. The prompt says tiles; the model followed it only for the question that matches the prompt's example.
4. Nothing to click. Oko removes buttons and links.
5. The answer is often not the first thing the eye sees (Nifty, electricity, phones).
6. A long wait before the voice in 8 answers; in three of them it is the model thinking at medium effort.
7. The voice names a thing on a chart and nothing marks it. Oko can mark it; the model used the wrong form or did not try.
8. Chart faults: labels that collide, the rupee sign after the number.

**What worked.** The three drawings, the table, a large figure, a lit pick, and nothing spoken before the canvas.

**The founder chose to take the grey look first.**

## The grey look (2 Dec)

**Situation.** The grey was a rule, not an accident. The canvas look of 25 November said: ink at rest, light only for what the voice is on now, and "the accent doesn't colour single-series charts, cards or text. It's the light, not a theme" ([canvas look](canvas-look.md)). So a model that asks for a green canvas gets a canvas with nothing green on it unless a part is lit.

**Decided by the founder on 2 Dec, and now the default.** The accent is the canvas's colour, not only its light. With no change to what the model writes:
- a soft wash of the accent from the top of the canvas;
- Oko's eyes in the title bar take the accent;
- a chart's first series takes the accent, and a line that stands alone gets a soft area under it;
- a lit card is tinted, as a lit html card already is.

Meaning colours (red for down, green for good) are untouched, and nothing else gains colour.

**How it was checked.** The 15 recorded canvas answers were redrawn in both looks, light, and three in dark. No answer was rerun. Nothing broke in the drawings.

**What it does not fix.**
- A canvas of text cards with no lit card gains only the wash and the eyes. Its cards stay neutral; that needs icons or a different form.
- A canvas where the model picked no accent is blue, so those all look alike. Six of the 15 picked none (07, 12, 13, 15, 17, 18).
- Chart labels that collide and the rupee sign after the number are separate faults.

**Where it lives.** In `canvas.css`, which the app bundles, and in the [canvas look](canvas-look.md#accent-each-canvas-has-its-own-colour). Not checked in the app, and not in the installed Oko until it is rebuilt.

## Independent review of the component sets (1 Dec)

**Situation.** Two component sets had been proposed: one built around a `<card>`, and one with no card, where every component is named for what its content is (`<items>`, `<stat>`, `<note>`, `<picture>` and so on). A separate reviewer was given both, without a preference, and the real output in the logs.

**What it found, checked against the logs.**
- **The cards are not prose.** The 30 November cards average 23 words, and 35 of 39 lines are 12 words or fewer. The model already writes "Name · trait" and two short lines unprompted. So "a card gets filled with sentences" is not what happened. (The reviewer counted 13 cards; the table above says 11.)
- **The prompt causes "mostly text" and the paragraph before the canvas.** It routes "steps/notes/comparisons → cards", has no example of an everyday list, and asks for "the headline and a 2–4 sentence story". Five of eight canvas turns spoke 139 to 203 characters first. Fixing this needs no build.
- **Components do not help the voice match the canvas, and can make it worse.** Everything written in one `html()` call appears on one sentence. Three items in one call land together, and the later sentences play over a canvas that does not move.
- **Slots do change what the model writes; rules do not.** A rule asking for a header and key figures has been in the prompt since 25 November and was not followed. So a slot such as `pick` or `change` is worth having.
- **"Things to choose among" is too narrow.** It fits one of the seven real canvases. Three others were sets of like things that are not choices (definitions, capabilities).
- **`<picture>` is already an HTML tag** with another meaning, so it cannot be used.
- **Ask buttons have evidence; reveal buttons have none.** Three of five canvas turns in one session were follow-ups such as "Visualize me".
- **Not covered by either set:** a scatter chart (charts are bar or line only), and a photo of each thing.

**What the reviewer would build.** `<stat value label change>`, `<steps>`, `<table>`, `<items>` with `<item icon title tag pick>` and one or two short lines, meaning "a set of like things", `<note>` as the only free line, `<button ask>`, `<a>`, `<icon>`. Each item able to carry its own spoken sentence, so items arrive one at a time.

**Order, as the founder set it on 1 Dec.**
1. Fix the prompt and read what the model writes. Done; see "First answers after the prompt fix".
2. Make what the model draws look good: components, in the reviewer's set.
3. Lighting that follows the voice comes after that. The reviewer had it second; the founder moved it, because the picture has to look good before it is worth lighting.

The components plan below predates this review.

## First answers after the prompt fix (1 Dec)

**Situation.** The new prompt was installed and the founder asked three of the fixed questions by voice. This is what the logs hold; how the canvases looked was seen only by the founder.

- **Nothing was spoken before the canvas.** All three answers gave a short first line ("Nifty fell 0.98%.", "A mini field day.", "Better camera, bigger price.") and put the rest in `say(...)`.
- **Nifty: the change is there and red.** A big 25,893.25 beside a big −0.98% in the `danger` colour, with −257.30 points under it. There is no arrow. The line under it has only three points, because the search returned three quotes, and the sources went in as a loose line of text placed by hand.
- **Outdoor ideas: three tiles, one per sentence, the first lit.** But the three ideas and their labels are the prompt's own example almost word for word, so this answer shows that the form is followed and does not show that the model chooses well.
- **Phones: three text cards.** The prompt took "comparisons" away from cards and offered no form for a comparison, so the model fell back to a card per row. No phone is marked as the better buy on the canvas.

**Not the way forward (founder, 2 Dec).** Designing components around these three answers was proposed and turned down: a fix shaped around one answer fits that answer only. The outdoor answer above shows the same thing from the model's side. Changes go into what every answer passes through, and are judged across all the fixed tasks.

**What this says.** The prompt fixed what it was meant to fix. What is left is the look, a comparison with no form of its own, and a chart that is only as good as the numbers a search returns.

## Plan: components

Planned 1 Dec. [Built on 2 Dec](#built-components-buttons-and-links-2-dec).

### What a component is

**Situation.** For an everyday answer such as "give me options", the model writes Markdown cards, because that is the cheapest thing the prompt offers. To get a designed look today it would have to write the layout and styling itself.

**Plan.** The model writes a short tag that says what the content is. Oko turns it into the finished look.

```html
<card icon="tent" title="Photo scavenger hunt" tag="Easy to organise">
  Five teams, one shared list of photo prompts.
</card>
```

The slots do the guiding: `icon=` is there, so the model fills it. The model never writes a component's colours, spacing or layout.

### The first set

Three new tags, and three tags HTML already has. The model knows the HTML ones perfectly, so Oko gives them a look and a meaning instead of inventing new names.

| Tag | What it is for | Slots |
|---|---|---|
| `<card>` | One thing: an option, a place, a person, a note | `icon`, `title`, `tag`, then a few lines |
| `<stat>` | One number that matters | `value`, `label`, `icon` |
| `<steps>` with `<step>` | An order: how to do it, or what happened when | per step: `title`, `when`, then a line |
| `<table>` (HTML's own) | Comparing things side by side | rows and cells as in HTML |
| `<button>` (HTML's own) | Something to press | `reveal="#id"` or `ask="question"` |
| `<a href>` (HTML's own) | A link | opens in the browser |

Also `<icon name="...">`, to put an icon anywhere: a table cell, a heading, a step.

**When a card gets an icon (1 Dec).** An icon does one useful thing: it lets the eye tell several different cards apart, and find one again, faster than reading their titles. It does not explain anything. So the slot is optional, and the prompt says: use an icon only when the cards are different kinds of things; never the same icon on every card; none when nothing fits. A slot invites the model to fill it, so the review in step 6 counts how many icons carried meaning. Icons answer "plain designs" only in part; "mostly text" is answered by choosing a stat, steps, a table or a picture over a card.

**Layout is Oko's.** Several cards or stats in a row arrange themselves by how many there are and how wide the canvas is.

**Not in the first set.** Tabs, a slider (that is a script), a photo gallery, a map. Charts, diagrams and free pictures stay as they are today.

### How it is written today, before the format is decided

Tags go inside the `html()` call the model already uses, so Oko's two parsers (Swift and JavaScript) do not change. The Markdown `card()` call keeps working but is taken out of the prompt, so the model stops reaching for it.

### What changes in Oko

All in the web view that draws canvases (`Design/present/canvas/`), which the app bundles.

- **A new step before cleaning.** Today the cleaner in `html.js` removes `<button>` along with scripts and forms. The new step runs first, turns each component tag into Oko's markup, and lets through only the two kinds of button.
- **Styles** for each component in `html-base.js`, from Oko's existing colours and classes.
- **Icons.** Lucide packed into the renderer bundle (`bundle.mjs`) at a pinned version. Loaded the first time a canvas uses an icon.
- **Buttons.** Reveal is handled in the page. Ask and links send a message to the app over the channel the page already has (`post` in `native.js`, received in `CanvasWebView.swift`); the app submits the question like a typed message, or opens the link.
- **Names for the voice.** Each component and each step, row and stat gets a name automatically, so lighting it later needs nothing from the model.

### Rules that keep it safe while it streams

- An unknown tag or icon name shows its content plainly, never an error.
- Every component has an explicit closing tag. A browser ignores `/>` on tags it does not know, so `<stat ... />` would swallow what follows.
- A card's title and icon are attributes, so they show as soon as the opening tag has arrived.

### Order of work

Each step ends in something that can be looked at.

1. **Design page.** Every component on the specimens page in `Design/present/canvas/`, light and dark, in the canvas styles and hues. Reviewed by eye before anything else.
2. **Icons.** Lucide in the bundle and `<icon>` working.
3. **Renderer.** The new step in `html.js`, the styles, the names.
4. **Buttons and links**, including the app side.
5. **Prompt.** Replace the "→ cards" rules with when to use each component, and add one worked example of an everyday answer.
6. **Judge.** Run the real questions from the logs through it and review the canvases by hand.

### Expected effect on waiting

A component is fewer characters than the same look written by hand, and icons are local, so no added wait is expected. The icon set adds to what the web view loads on the first icon. Neither is measured.

### To settle

- What an ask button does while Oko is still working. Once steering exists, it would steer the running turn.
- Whether the icon set needs a lookup from common words to icon names. Decide from how often the model's names miss in step 6.

## Built: components, buttons and links (2 Dec)

**Situation.** The first run showed 25 text cards in 15 canvas answers, no icon anywhere, nothing to press, and a market answer whose change was neither red nor arrowed. The founder agreed the list on 2 Dec and asked for a confirmation, with the full address, before any link opens.

**What the model writes.** Tags inside the `html()` part it already writes, as planned above. Nothing changes in the two statement parsers.

```html
<stat label="Nifty 50" value="24,186" change="−294 · 1.20%"></stat>
<card class="focus" icon="battery-full" title="Laptop C" tag="Best battery">₹68,990 · 18 h</card>
<steps><step title="Fill the form" when="Day 1">Ten minutes.</step></steps>
<note class="warning">Leave the system caches alone.</note>
<button ask="Compare C and A in a table">Compare C and A</button>
<button reveal="#fees">Show the fees</button>
<a href="https://example.com/c">Laptop C's page</a>
```

**What Oko does with each.**
- **A stat's change:** a leading `+` or `−` picks the arrow and the colour (up green, down red). A meaning class overrides the colour for cases where up is bad, such as a bill.
- **A card:** icon tile, title, tag and at most a couple of lines. The lit one (`class="focus"`) takes the canvas's colour.
- **Icons:** Lucide 0.460.0, packed with the app and loaded the first time a canvas uses one. A name Lucide does not have shows nothing.
- **A table:** `class="focus"` on a heading tints its whole column.
- **An ask button:** sends its question to Oko as if the user had typed it.
- **A reveal button:** shows or hides an element of the same part. Instant; nothing is sent.
- **A link:** the canvas shows "Open this link in your browser?" with the whole address and its site in bold. Only Open sends it to the app, which checks it again (web addresses only) and opens the default browser. A press made by code, not by the user, is ignored.
- **No colour named:** the canvas takes one of six hues from its id. Red and amber are left out: red reads as wrong, amber is weak on a light ground.

**Where it differs from the plan.** `<stat>` gained `change`. `<note>` was added, for a warning that should stay on screen. Not built: automatic names on each component for the voice (that belongs to lighting), and cards arranging themselves into a grid.

**The prompt.** The form rules now name the tags, `card()` is described as a Markdown box only, and the gold and options examples use `<stat>` and `<card>`. The options example ends with one ask button.

**Checked.** On the design page (`Design/present/canvas/`, three "Components" specimens): each tag drawn, a link press showing the confirmation, a reveal growing the canvas, an ask press reaching the stage. Not yet seen in the app, and no model answer has used the tags.

## Plan: voice and canvas together

Proposed 30 Nov. Not built. Changed on 2 Dec by [the questions closed with research](#3-what-lights-up-while-oko-speaks): step 1 lights without dimming, and step 2 leaves v2.

**What exists.** The speech player reports when each spoken sentence starts and how long it lasts, and the canvas is told (`beatStarted`). The speech engine does not report when each word is spoken.

**Step 1: a sentence lights its section.** Each section of a canvas, of any kind, carries the sentence spoken for it. When that sentence starts, Oko reveals the section and lights it; when the next one starts, it dims (changed 2 Dec: it returns to rest, nothing dims). When the answer ends, everything returns to normal so a kept canvas reads cleanly. With the voice off, the existing reading-pace clock drives the same steps. The model writes no style rules.

**Step 2: a word lights a thing (left for v2.1 on 2 Dec).** Inside a sentence the model tags the words that matter with what they refer to:

```
It climbed to [4,000](#peak) in October.
```

- The voice gets the plain sentence. Oko keeps where the tagged words sit in it.
- The target is anything with a name: a number, a shape in a picture, a chart point, a table cell.
- When the sentence starts, Oko sets a timer for the moment the voice should reach those words, estimated from their position in the sentence and the sentence's length, and lights the target then.
- A target that does not exist does nothing.

**Not known.** How close the estimate lands. If it is off by more than about a third of a second, the fallback is to split the sentence at the tag, which gives an exact moment but may change how the sentence sounds.

**Added delay.** None expected: the spoken text is unchanged and the lighting runs on timers. To be measured.

## Questions closed with research (2 Dec)

Six questions had been left open or answered two ways at once. Each is closed here with one decision. Decisions made by Claude on the founder's instruction to reason each one through; the founder tests them in the app. Evidence comes from [the research report](<research/reports/Generative UI formats for agents.md>) (notes in `research/research_notes/`) and from counting the 21 recorded answers of the first run. The report's figures were read through a tool that summarises pages; check a number against its paper before quoting it elsewhere.

**What the first run cost, counted from its answer files.**

| | Median | Range |
|---|---|---|
| Tokens the model wrote, per canvas answer (15 answers) | 467 | 249 to 1,499 |
| Of those, thinking | 65 | 0 to 262 |
| Tokens sent to the model, per request | about 11,200 | |
| Statements Oko refused, as found in the review | 1 of 162 (a `dot` on a chart) | |
| Quotes the model had to escape inside a string | 0 | |

Sent tokens were 360,883 over the run, 64% of them reused from the cache; written tokens were 9,072. So what Oko sends is about forty times what the model writes. Not priced: Oko runs on the user's own ChatGPT account, so the cost is waiting time and usage limits, not a bill.

### 1. How the model writes a canvas

**Situation.** The model writes one statement per line (`say`, `canvas`, `html`, `add`, `chart`), with HTML and Oko's tags inside `html()`. Two other shapes were on the table: one page of tags, and a compact language or JSON tree of components. And several things can be written two ways today: `card()` and `<card>`, the `big` class and `<stat>`, a Markdown table and `<table>`.

**Decision.** Keep the shape: lines for order and timing, tags for content. No compact language, no JSON. The page-of-tags test is not run now. Remove the doubles from the prompt:
- `card()` is only for code and equations, which `html()` cannot show. Prose goes in a `<note>` or `<card>`.
- The `card` and `big` classes leave the prompt; `<card>` and `<stat>` do those jobs.
- A table is always `<table>`.
- `chart()` stays a call: its points have names that marks attach to (`dot(at: "gold.price:Oct")`).

**Why.**
- A compact format is not cheaper once thinking is counted. A pre-registered study on three Claude models found 25 to 40% fewer answer tokens for a taught format than for HTML, but total output of 0.81, 0.99 and 1.13 times HTML's, no gain in speed, and fewer valid first answers (85 to 95% against 100%).
- Google's A2UI and Thesys both stopped having the model write JSON and moved to one statement per line. That is the shape Oko has.
- Lines are the easiest shape to draw safely before the answer is finished, and HTML is what models write most reliably.
- Oko's own answers are already short and valid (table above). The format is not where the cost is. The prompt is: about 11,200 tokens a request.

**Where the report disagrees.** It leans to one page of tags and says to run the comparison first: both formats on the 21 tasks, three repeats each. Its reason is that the invented part of Oko's format is the call layer, and taught syntax is where first answers go wrong. It also says the evidence for this is indirect and that today's format already has what the evidence rewards: each line is a unit that can be checked and drawn, the same id replaces, the sentence comes first.

**Why the test is not run now.** Oko's own answers do not show the fault the test would look for: one refused statement in 162, and that one was a mark, which stays a call in either format. The test needs a second prompt and about 126 runs, and a page needs new engine work to grow sentence by sentence. The report's own estimate of the prize is about a fifth of total output either way.

**What would change this.** The low-effort rerun counts refused statements by script. Above 3 in 100, the comparison runs.

**Not shown by anyone.** No study holds one model fixed and has people judge HTML against a component format, and none compares calls with a page.

### Second look at the format, with an independent review (2 Dec)

**Situation.** The founder pointed out that a table is a tag the model knows wrapped in a call it was taught, asked whether `html()` is needed at all, and suggested allowing a sentence on a component as well as `say()`. Claude gave a take from first principles; a reviewer who was not told that take read the prompt, the Swift code that reads the reply, and the 21 answers.

**The rule, agreed by all three.** A call is something Oko does (speak, open a canvas, mark, act) or data HTML cannot hold (chart rows, Mermaid, an equation). Everything the user reads on a canvas is a tag inside `html()`.

**Changed in the prompt and the canvas skill (no engine change).**
- `card()` is only for an equation or a code block. The skill's worked lesson now uses `<note>` and `<steps>`.
- `text()` is only a pill on the screen. Words on a canvas go in `html()`.
- `dot()` now shows its `at` argument. The prompt listed only `x,y`, and the one refused statement of the first run followed that listing (`dot(on:, x: 0, y: 0)`).
- The `card` class is gone from the list. `big` stays: it is for a large letter in a drawn cell, not for a figure.
- Every example writes HTML in `"""`. Six examples taught escaped quotes, which tags with attributes would make the likeliest new fault.
- Not changed: `image()`. An `<img>` inside `html()` has no look of its own yet, so the double stays until it has.

**Where Claude and the reviewer differ.** Claude's take: the wrapper and `add()` exist only because a `say()` line cannot sit inside an HTML string, so the cleaner end state is a page with the sentence on the element it brings in. The reviewer's verdict: keep `html()`, keep `say()` lines only, and reject both forms together.

**What the reviewer found in the code and the answers.**
- Speech is queued the moment a `say` line closes; Swift never reads the HTML. A sentence inside the string would wait for the string to close (2.7 to 3.9 seconds for the longest parts in the run) unless Swift learns to read half-written HTML.
- With two forms, a model at low effort will sometimes write both and the point is spoken twice.
- 21 of 28 `add()` calls append inside an element. Bare tags cannot do that, so dropping the wrapper would add a third way to write content.
- No fault in the run traces to the wrapper: 38 `html` and `add` statements, none refused.
- Mermaid source does not survive an HTML parser, so `diagram()` stays a call; `chart()` stays because marks attach to its rows by name.
- Engine cost: bare tags, a day or two in the Swift reader; a sentence on an element, the largest piece; a true page, weeks.

**Decision.** The reviewer's, for now. `html()` and `say()` lines stay, and there is one way to write a sentence. The wrapper is 22% of the characters in content statements (counted), which is a cost and not a fault.

**What would reopen it,** counted in the low-effort rerun on the new prompt: refused `html` or `add` statements above 3 in 100; the model writing bare tags without being asked; or sets of things still arriving as text now that `card()` is gone. The last would mean the wrapper is what puts the model off tags.

**The founder's replies (2 Dec, after trying the installed build, "better than before").**
- `text()` stays for words on the real screen. That is what the prompt now says; only its use on a canvas was removed.
- A sentence on an element, and tags without `html()`, are not settled by argument: "needs to be tested".
- Asked why chart rows, Mermaid and equations cannot be tags too (`<chart>`, `<diagram>`, `<equation>`), and why calls are needed at all when `<say>`, `<dot>` and `<ring>` could be tags.

**Claude's answer, not yet agreed.**
- Chart, diagram and equation can be tags. Their source is not HTML (`a<b` in an equation, `<br>` in Mermaid), so Oko must lift it out before the HTML parser sees it. Renderer work, and marks need a new way to name a chart inside a part. Reasoned, not tried.
- Marks and actions should stay calls. They are commands on the user's real screen, with no content and no nesting. Keeping commands in a different syntax from what is shown means text copied into a canvas from a web page can never become a click or an open.
- The test: the 21 tasks at low effort, three repeats, today's format against a page (tags without `html()`, the sentence on the element). Read from the raw replies: valid on the first attempt, total tokens, and when each sentence is complete. It shows how the model writes, not how the result looks.

### The format test (2 Dec)

The founder chose to test before deciding, one run per decision, never two changes in one run. Five runs of 19 tasks (all but 08 and 09), three answers each, `gpt-6.2-sol` at low effort, 285 answers. One answer was lost to an overloaded server. How each format is written, and how to run it, is in [the format test's README](../../evals/canvas-v2/page-format/README.md). The answers are in `evals/visual-formats/runs/2026-12-02-format-*`.

| | Today (`app`) | Before the clean-up (`before`) | Tags without `html()` (`bare`) | Sentence on the element (`say`) | Everything as tags (`page`) |
| --- | --- | --- | --- | --- | --- |
| Valid on the first attempt | 47 of 48 | 49 of 49 | 46 of 48 | 48 of 48 | 52 of 52 |
| Tokens written, median per canvas answer | 330 | 331 | 297 | 296 | 299 |
| Tokens against today's, task by task (median) | | −1% | −12% | −7% | −9% |
| Tasks that got shorter, of 16 that drew in both | | 9 | 15 | 15 | 12 |
| A sentence complete to its parts complete (median) | 1.4 s | 1.3 s | 1.0 s | 0.8 s | 1.1 s |
| First word to first complete sentence (median) | 0.7 s | 0.7 s | 0.6 s | 0.8 s | 0.7 s |
| Prompt sent, tokens per request | 11,621 | 11,611 | 11,622 | 11,772 | 11,489 |

What each run showed:

- **The clean-up (`before` against `app`).** Nothing counted moved. The model was already not using `card()` for words: no Markdown card in either run. The clean-up stands on the agreed rule, not on a number.
- **Tags without `html()`.** The model never wrote `html()`, never left an element open across a `say()`, and used `<add to="#id">` 19 times, all correct. Both failures are one thing: `arrow(from: "intro", …)`, naming the whole canvas where the test's rules asked for `"canvas.id"`. An engine that accepts a canvas's own name has no failure here.
- **Sentence on the element.** 85 of 157 sentences were written on an element, none was written twice, and 26 of 59 strings held two or more sentences (five at most). The cost is in Oko: a sentence on an element was complete a median 1.9 s before its call closed (3.9 s for one in ten, 6.3 s at worst). Today's reader hears a call only when it closes, so it would hold each such sentence back that long. This format needs a reader that speaks from inside an open string.
- **Everything as tags.** No failure in 52. Three times a `<say>` sat inside an open table or drawing, the one thing only this format can do.
- **Today's format** failed once: a coordinate written as `798/10`.

Limits:

- Three answers a task shows only a large difference. The validity counts do not separate the formats.
- The runs ran one after another, so times that depend on the server are not compared: the first word arrived after 1.9 to 3.1 s across runs before any format could matter. The two times in the table are measured inside one answer.
- Nothing was drawn. Each format was read by rules written for this test.
- How much the model chose to draw varied by run (own SVG drawings: 4, 10, 5, 3, 9), which moves total tokens more than the format does. Summed over the 16 tasks, `page` and `before` wrote more than `app`.

What it settles: on `gpt-6.2-sol` the model is not the constraint. Every format was written as reliably as today's at low effort, and the shorter ones save about 30 written tokens an answer, against 11,600 read. The choice rests on what Oko has to build and on what the user sees, and is the founder's.

#### The same five runs on a weaker model (2 Dec)

The founder asked for `gpt-6-luna` at low effort, because a weaker model fails where something is off. Same tasks and repeats, in `evals/visual-formats/runs/2026-12-02-luna-format-*`. Five answers ended in an error (three refused by the server as a flagged prompt, one still calling tools after five requests, one cut off after two minutes).

| `gpt-6-luna`, low | `app` | `before` | `bare` | `say` | `page` |
| --- | --- | --- | --- | --- | --- |
| Answers that tried to show something | 49 | 48 | 48 | 50 | 50 |
| Block written as commentary, so Oko shows nothing | 4 | 9 | 8 | 11 | 0 |
| Valid, of the blocks written in the answer | 44 of 45 | 36 of 39 | 35 of 40 | 37 of 39 | 50 of 50 |
| Shown and valid, of those that tried | 44 of 49 | 36 of 48 | 35 of 48 | 37 of 50 | 50 of 50 |

- **Luna's own failure is the channel.** It often writes its `oko` block as commentary, the channel meant for a note before a tool call, and Oko reads only the answer. `gpt-6.2-sol` never did this in 284 answers.
- **Everything as tags is the one format luna never lost.** Every format that keeps `say()` and `canvas()` as calls lost 4 to 11 blocks to commentary; the page lost none. A guess at why, not tested: a line like `canvas(…)` reads as a tool call, and tags read as content.
- **The clean-up helps here.** 44 of 49 against 36 of 48 before it.
- **Tags without `html()` are no better than today on luna,** and a sentence on an element is no worse to write: 41 of 90 sentences on elements, none twice.
- The other faults are luna's, in every format with calls: `insert_here("…")` written with no argument name (7 times), where the user was not dictating.

Limits as above, and one more: what Oko does with a block written as commentary is taken from the runner's own count, not tried in the app.

**If Oko read a block written as commentary (counted 2 Dec, not built).** The runner keeps the statements of such a block, so they can be scored as if Oko had shown them (`measure.mjs --read-commentary`). No answer was rerun.

| `gpt-6-luna`, valid of blocks written | `app` | `before` | `say` | `page` |
| --- | --- | --- | --- | --- |
| As Oko reads today | 44 of 45 | 36 of 39 | 37 of 39 | 50 of 50 |
| With commentary blocks read | 48 of 49 | 45 of 48 | 48 of 50 | 50 of 50 |

Every commentary block in `app` and `say` was valid. So almost all of what everything-as-tags gains on the weaker model is this one fault, and reading the commentary channel would give today's format nearly the same result. `bare` is left out: its tags are not statements, so the runner did not keep them. Whether the app can read that channel in step with the voice is not tried.

**Which format wins (2 Dec).** On the counts, everything as tags: the only format with no invalid answer and no lost block on both models. On `gpt-6.2-sol` the gap is one answer in 48 and about a tenth of the tokens written, which is 0.3% of the tokens a turn uses. On `gpt-6-luna` the gap is the commentary fault above. It is also the format the app cannot draw and the dearest to build. Today's format stays; the others are recorded.

**Which model this matters for.** The app's built-in model is `gpt-6-luna` at low effort (`AgentRuntimeSettings.model`); a user who never opens the model picker gets it. So the luna column is what a new user sees, and the commentary fault (4 of 49 canvas answers in today's format) is the open item from this test.

#### Where the tokens go, and what each format can save (2 Dec)

Asked by the founder: an estimate of what any format could save, or improve otherwise. Counted from the `gpt-6.2-sol` answers; the split is by characters.

| Part of a canvas answer's block, today's format | Characters | Share | Can a format reduce it? |
| --- | --- | --- | --- |
| Spoken sentences | 264 | 24% | No: it is the answer |
| Words and numbers shown | 268 | 25% | No: only by showing less |
| Tag syntax (names, brackets, closing tags, classes, ids) | 202 | 19% | Barely, while it stays HTML |
| Call scaffolding (`say("")`, `canvas()`, the `html()` and `add()` wrappers, marks) | 277 | 25% | Yes: this is all a format changes |
| Chart rows and Mermaid | 41 | 4% | No |
| The model's own drawings and styles | 37 | 3% | Not by a format (10 to 12% in runs that drew more) |

- **The ceiling of a format change is about 13% of what is written.** Scaffolding falls from 277 characters to 217 with the sentence on the element, 167 without `html()`, and 139 with everything as tags. The measured savings (7 to 12%) are already close to it.
- **What is written is 2% of the tokens an answer uses.** An answer reads about 11,700 tokens a request (72% of them cached) and writes about 330.
- **In time, the saving is under a second and not at the start.** The model writes about 50 tokens a second, so 30 to 40 tokens fewer is 0.6 to 0.8 s of writing, after the voice has begun.

What moves cost and waiting more than any format, measured in the same answers:

| | With | Without |
| --- | --- | --- |
| The model reads the canvas skill first (28 of 224 canvas answers) | first word after 5.1 s, done in 20.4 s, 30,800 tokens read | first word after 2.2 s, done in 8.8 s, 11,700 read |
| The model draws its own picture (25 of 224) | 731 tokens written, done in 20.1 s | 296 written, done in 8.9 s |

Improvements a format brings that are not tokens:

- **Sentence on the element:** parts are complete sooner after their sentence (0.8 s against 1.4 s on sol, 0.6 s against 0.9 s on luna), and the element a sentence belongs to is written down, which lighting needs.
- **Everything as tags:** the only format a weaker model never lost to the commentary channel.
- **Tags without `html()`:** nothing beyond the tokens.

### 2. Where a spoken sentence lives

**Situation.** Today a `say("...")` line comes before the parts it introduces. A proposal from 30 Nov gave each component its own sentence, spoken when the component is drawn.

**Decision.** `say()` lines stay. A sentence owns every part written after it, up to the next `say()`. No sentence on components.

**Why.** Oko already records, for every part, the sentence it arrived on, and the page is told when each sentence starts (`setBeat`). So nothing new is needed from the model. A `say()` line also reaches the voice after about ten tokens; a sentence inside a tag would wait for Oko to read a half-written tag inside a string.

### 3. What lights up while Oko speaks

**Situation.** A part appears when its sentence starts, and that is all. Nothing shows which part the voice is on. The plan from 30 Nov lit the current section and dimmed the others, then lit single things on single words.

**Decision.**
- While a sentence plays, the parts it brought are lit. When the next sentence starts they go back to rest. A part stays lit for a minimum time, so a short sentence does not flash it.
- Nothing dims.
- The model's pick (`class="focus"`) is a different look and stays after the answer ends.
- A sentence about something inside a part that is already there names it with a mark the model already has (`ring(at: "sun.pic:#you")`, `highlight(from: "gold.price:Oct", to: "gold.price:Dec")`, `dot`), which fades as the voice moves on. This is the next step the report recommends: the model names the thing, Oko lights it for the sentence.
- Single-word lighting leaves v2.

**Why.** Highlighting helps understanding only when it moves with the voice (studies put the gain between 0.3 and 0.7 of a standard deviation). The closest study to Oko, sentence-timed highlights on narrated slides with 24 people, found lower effort and better understanding, used no dimming, and placed 12% of highlights badly. No study compares dimming with highlighting. No speech engine reports word times and nobody has measured how well they can be guessed.

**Added delay.** None: a class set on a signal the page already receives.

**Judged and kept (2 Dec).** The founder played the [five hand-written cases](../../evals/canvas-v2/lighting-cases/README.md) with the light on and off: "it keeps the things with the user with the flow". One complaint: the wash blends in.

**What is lit.** Every element a sentence adds to an html part, and every other part (chart, diagram, equation, image) the sentence creates. An element replaced by id is lit by the sentence that replaced it. A diagram is lit only as a whole, when it first appears, because adding a node redraws it. A sentence that brings only a mark lights nothing.

**Timing.** On while the sentence plays; when the next starts it stays 0.3 s and fades over 0.4 s. This stands in for the minimum lit time and is a guess.

**Only a spoken answer is lit.** A typed answer, and the rest of an answer whose speech failed, light nothing.

**How the app does it (ported 2 Dec).**

```
speech player starts sentence 2
  StagePacer.onSpokenBeatChanged(2)            nil when speech ends, is stopped or falls back to silent pacing
  CanvasCoordinator queue, in order            spokenBeat(2) · statement · statement · spokenBeat(3) · … · spokenBeat(nil)
  page: okoCanvas.setSpokenBeat(2)             lights everything applied with beat 2
  page: okoCanvas.setSpokenBeat(null)          rests everything; the answer's parts forget their numbers
```

- The spoken sentence travels in the same queue as the statements, so the page hears that a sentence started before it gets what the sentence brought, and hears of the end last.
- A sentence that brings no canvas starts no page. The first statement that needs one takes the current sentence along.
- Sentence numbers start from 0 with every answer. When speech ends, everything on screen forgets its number, so the next answer's sentence 2 cannot light what this one's brought.
- **Added delay:** none on the voice path. One more message to the page per sentence.

**Tested.** `StagePacerTests` (which sentence is reported, and when none), `CanvasCoordinatorTests` (the order the page receives, and lighting inside the app's own web view: outlined, unfilled, breathing, then faded and still), and `test-native-light-browser.html` (24 checks of the page Oko loads, in WebKit and Chromium: what is lit, the outline and its breath on words, a row and a chart, that nothing moves, that a redraw keeps it, that a finished answer cannot be lit again). Not yet seen in the installed app with a real voice.

**The look: a breathing outline (decided 3 Dec).** What is lit gets a 2 px line in the canvas's colour around it, with nothing filled behind it. While the sentence plays the line breathes, about 1.3 s each way; under Reduce Motion it is still.

| What is lit | How it is drawn | How it breathes |
| --- | --- | --- |
| Words, a card, a box, a whole chart or diagram | an outline a few pixels off its edge | the gap grows by 2 px and shrinks back |
| A table row | lines along the edges of its cells | the lines fade to 40% and back |
| A shape inside a drawing | a glow around it | the glow fades to 40% and back |

How it got here:
- 2 Dec: the first look, a soft tint of the canvas's colour, blended in on a canvas already washed in that colour. A highlighter's yellow, the tint and an outline over a faint tint were made a setting, yellow the default.
- 3 Dec: the founder found any fill "interfering" with what it sits on, and the outline works on everything. The outline alone is kept, without the tint, and the setting and the other two looks are removed.
- Dropped earlier: a bar on the leading edge, which sat flush against plain text.

Known weaknesses:
- An outline can be mistaken for the ring the model draws as a mark.
- When one sentence brings several neighbours, their outlines sit close together.
- A row's fade-out is checked in WebKit, the app's engine. In Chromium, where the eval viewer may be open, a row's lines go out at once instead of fading.
- An element the model set looping (`anim-pulse` and the like) stops its loop while it is lit.

### 4. A pressed button's answer: spoken or silent

**Situation.** Pressing a `<button ask>` sends its question the way a typed message goes, so the answer is shown and not spoken, even when the canvas came from a spoken answer.

**Decision.** It follows the answer that drew the canvas. If that was spoken, the press's answer is spoken. The question reaches the model with the canvas it was pressed on; today only its text is sent.

**Why.** The user is in one conversation and has not changed how they want to be answered; a press is their next question. Every system surveyed returns a press as the user's next message, with nothing special about it. Cheap to reverse. Not built.

### 5. What works without asking the model, and scripts

**Situation.** Built: a reveal button works on the page with no model call; an ask button goes to the model. Decided on 1 Dec and not built: a small script written by the model, for things like a slider that recalculates.

**Decision.** Reveal stays local, ask goes to the model. **Proposed, needs the founder's yes:** scripts move to v2.1.

**Why.**
- One task in 21 needs a script (17, "let me change the numbers").
- Every system surveyed that runs model-written scripts does it inside a sealed frame. Oko's canvas runs with page scripts switched off, so this means switching them on and proving it safe again.
- The five rules that keep a script from clashing with Oko are untested.
- Google says its answers written as a free page with scripts take a minute or more (a vendor's statement, not a measurement).
- Until then, an ask button covers the need with one more turn: "Make it 5,000 a month".

### 6. What the chat shows for a canvas answer

**Situation.** The chat shows a headline of a few words and one row per canvas. The spoken sentences are written nowhere, so a closed canvas leaves no record of the answer. The founder set this aside on 1 Dec.

**Decision.** The chat shows the headline and then the spoken sentences as plain text. Reopening a closed canvas from its row is v2.1.

**Why.** Voice guidance is consistent: say the short answer, keep the detail where it can be read again. The text already exists, so this adds nothing to what the model writes.

## Decided: JavaScript written by the model (1 Dec)

*On 2 Dec this was [proposed to move to v2.1](#5-what-works-without-asking-the-model-and-scripts); it stands until the founder says yes.*

**Situation.** Today a canvas cannot run code the model writes. Some answers need it: calculating a curve, a slider that recalculates a loan payment, a toggle between monthly and yearly.

**Decision.** v2 allows a script in a canvas. It is kept small, and the prompt presents it as the exception so the model does not reach for it often.

**What exists.** The web view runs with the page's own scripts switched off; only Oko's renderer runs, in a separate world (`bundle.mjs`). Allowing a script means switching page scripts on. Buttons do not need this, because Oko's renderer handles them.

**When the code has a bug.** For now the canvas simply shows without the script's effect. Later, Oko can hand the error back to the model to fix. Not built now.

**How a script can clash with Oko, and the rule for each.** Oko itself changes the page while the voice plays.

| Clash | Example | Rule |
|---|---|---|
| It runs too early | The page arrives piece by piece; the script looks for a slider that has not arrived and stops | A script runs once, after its whole canvas has arrived |
| Oko replaces what it holds | Oko updates an element by swapping it; the script's click handler was on the old one, so the slider goes dead | A script's own part is not swapped by Oko after the script has run |
| Both set the same style | Oko dims a passed section; the script sets that section's opacity for its own reasons | A script changes what is inside its part, never whether the part is shown, lit or dimmed |
| Two clocks | A script's animation starts at once, before the voice reaches it | Script motion starts on a user's action, not by itself |
| The size changes | The script adds rows; the canvas does not grow and arrows point at the old place | Oko measures again after a script changes its part |

These rules are a first proposal, not tested.

## Overlaps and spacing, measured (3 Dec)

**Situation.** The founder: "the model sometimes is overlapping things a bit, not too much, and also the current spacing is not satisfactory enough."

**What was measured.** The 101 recorded answers that end with a canvas (61 from `gpt-6.2-sol`, 40 from `gpt-6-luna`), drawn by the eval viewer in headless WebKit at the end of the answer. For each: text on text, anything cut off, and the gap between neighbours.

**What it found.** The overlaps were Oko's own drawing, not the model's writing. Parts built from Oko's tags had no overlap and no cut text in 112 html parts, and the model's own styles caused none.

| Fault | Before | After the fixes |
| --- | --- | --- |
| Two value labels of a line chart printed on each other | 6 answers (every line chart that shows values) | 0 |
| A mark's label on a chart's own number | 3 | 0 |
| A mark's label running off the screen | 3 | 0 |
| A canvas at its full height that scrolls | 7 | 7, and what scrolls under the title now fades out instead of being cut |
| A diagram wider than its canvas (all on luna) | 3 | 3, not touched |
| A label in a model-drawn picture cut by the canvas edge | 1 | 1, the model's own |
| A diagram laid over the text above it | 1 | 1; seen only when the viewer opens straight at the end, not in playback, cause not found |
| **Answers with any of these** | **19 of 101** | **11 of 101** |

Not counted in either column: a faint grid line passing behind a chart's number (13 answers).

**What changed** ([the rules](canvas.md#layout)): where a line chart writes its values, where a `dot(at:)` puts its label, every mark's label kept on the screen, and a fade where content scrolls under the title. No change to the prompt. **Added delay:** none; drawing only.

**Spacing.** Every gap comes from a small fixed set in `html-base.js`. The tight ones: a plain line of text gets no gap above or below (11 cases in 7 answers), a card's title sits 1 px above its body, a stat's label 1 px above its figure, a step's title 0 px above its body, cards are 8 px apart, and two stats in a row are 8 px apart. A looser set was drawn on five recorded answers, before and after, for the founder to choose from; nothing is changed until they pick.

**Limits.** The viewer, not the app. The end of each answer only. Light theme only. The breathing outline's reach was not measured against neighbours.

## Pressing, and choosing the picture (3 Dec)

**Situation.** The prompt gave the two buttons as syntax only, and the canvas skill did not mention them. Of 114 recorded answers (57 on each model), none used a reveal button, and 10 used an ask button. In the founder's own use, a question about a game was answered with three cards of rules and a drawing of two empty courts; the players the sentences were about were never drawn.

**Changed in the contract.**
- Prompt: a physical thing, a place, a layout or a game is drawn, with its parts labelled on the drawing. A "Let them press" rule says when to use each button: a reveal for what only some will want, an ask button per choice when the next step is the user's. Ask buttons: three at most (was two). The data example now ends with a reveal that shows the sums.
- Skill: decide the picture before the words; every shape stands for something a sentence names; a new section 11 on the two buttons and their limits.
- The prompt went from 2,433 to 2,589 words (with `image()` taken out). Its effect on the time to the first spoken word is not measured.
- Trimmed the same day to 2,473 words: repeats of the `say` rule, the card length rule and the address rule merged, hand placement (`x`/`y` on canvases and parts, `line(points)`, several linked canvases) and five unused class names taken out. Not yet run on the tasks.

**First run with the new wording (3 Dec).** [2026-12-03-pressable-contract](../../evals/visual-formats/runs/2026-12-03-pressable-contract/): eight tasks, once each, gpt-6.2-sol at low effort; all answered. Beside the three earlier answers to each task in `2026-12-02-format-app` (the game task is new, so it has none):

| Task | Before (3 answers) | After (1 answer) |
| --- | --- | --- |
| 22 game roles | (logged answer: three cards of rules, two empty courts) | players drawn on the court with each role labelled, steps for server and receiver, one reveal |
| 20 engine | no drawing in any of the three | one drawing of the cylinder that changes per stroke; no reveal; 26.6 s in all against about 8 s |
| 06 atoms | a drawing, no button | a drawing and one reveal |
| 17 investment | one ask button | three ask buttons, one per input |
| 01, 12, 14 | | same form as before; 14 wrote an `<img>` |
| 11 saving | spoken only | spoken only |

One answer a task shows the wording can change the output, not how often it does. Time to the first statement stayed inside the earlier spread except task 12 (4.4 s against 2.2 to 2.6 s), which one answer cannot settle. Awaiting the founder's review by hand.

**Fixed in the renderer.** Opening a reveal made its part taller without moving the parts stacked under it, so the opened content lay over the next part. The canvas is now stacked again on each press. Checked by pressing the prompt's own example in WebKit and Chromium: the chart moves down 35 points and returns on close.

**The button look (founder's pick, 3 Dec).** A button and a `pill` label shared one shape, so a label looked as pressable as a button. Buttons are now the only raised, squared things on a canvas: an ask button is solid in the canvas's colour, and a reveal button is the card surface with a chevron that turns over when its element is open. Drawn in the light and dark themes.

**`image()` is retired (founder's call, 3 Dec).** It was the picture call from before `html()`, used by one task of 40 in the recorded runs and never in the founder's own answers. The prompt no longer offers it and it is no longer listed in `host_actions`. A picture is an `<img>` inside `html()`, which now has a rim and round corners, shows its `alt` in place of a picture that fails to load, and restacks the canvas when it loads late. The parser and the renderer still draw `image()`, so recorded answers keep playing. Given up: a caption, a crop of the screen capture, and the click to enlarge.

**Known limits.** A reveal shows or hides one element. It cannot swap one view for another.

## Left for v2.1

- Photos and logos of real people, companies and products. Icons do not cover these, and finding them needs a search.
- Lighting single words inside a sentence (2 Dec).
- Reopening a closed canvas from its row in the chat (2 Dec).

## Left for v2.2

Parked by the founder on 2 Dec, after [the format test](#the-format-test-2-dec).

- **Another way of writing a canvas.** Today's format stays. Everything as tags (sentences, canvases, charts, diagrams and marks such as `dot` and `ring` all written as tags, only actions left as calls) was the only format with no invalid answer and no lost canvas on both models, and is the dearest to build. Sentence on the element lost the most canvases on the weaker model (11 of 50 written as commentary).
- **A canvas written as commentary is not shown.** On `gpt-6-luna`, the app's built-in model, 4 of 49 canvas answers in today's format. Reading that channel would recover them by the runner's count; whether the app really drops them has not been tried in the app.
