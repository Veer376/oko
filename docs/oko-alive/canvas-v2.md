# Canvas v2: decisions

The running record for the second version of the canvas: what is decided, what is planned, what is still open, and what is left for v2.1. Started 30 November 2026. The current version is specified in [Canvas](canvas.md) and its look in [Canvas look](canvas-look.md).

Each entry starts with the situation it answers, so it can be read on its own.

## To do, decided

- [ ] **Stop the paragraph before the canvas.** In the prompt, keep a headline of a few words and move everything else into the narration tied to the canvas. If the model still speaks a paragraph first, remove the headline line too.
- [ ] **Bundle the Lucide icon set.**
- [ ] **Allow a small script in a canvas**, under the rules in "JavaScript written by the model".
- [ ] **Test how accurately a spoken word can be timed** before building "a word lights a thing".
- [ ] **Build ready-made components**, starting with the six listed under "Plan: components".
- [ ] **Build two kinds of button**: reveal and ask.
- [ ] **Allow links.**
- [ ] **Write a test that compares one page of tags against today's calls.** Not now; the format stays undecided until it has run.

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

**Situation.** Today the model writes calls (`canvas()`, `card()`, `html()`, `add()`), with HTML inside a quoted string inside a call. The proposal is that a canvas becomes one page of tags, and calls stay only for marks on the real screen (`ring`, `highlight`, `point_cursor`).

**Decision.** Not chosen by argument. A test will compare the two on real questions. It is not being written now.

**For the page.** Models write a plain page more easily than escaped strings and `add(to: "x.y:#id")`. Components and buttons are tags, so they fit a page naturally.

**Against.** The atom answer shows today's format can work. Growing a page sentence by sentence needs new engine work.

Components and voice sync below work in either format, so they do not wait for this.

## Plan: components

Planned 1 Dec. Not built.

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

## Plan: voice and canvas together

Proposed 30 Nov. Not built.

**What exists.** The speech player reports when each spoken sentence starts and how long it lasts, and the canvas is told (`beatStarted`). The speech engine does not report when each word is spoken.

**Step 1: a sentence lights its section.** Each section of a canvas, of any kind, carries the sentence spoken for it. When that sentence starts, Oko reveals the section and lights it; when the next one starts, it dims. When the answer ends, everything returns to normal so a kept canvas reads cleanly. With the voice off, the existing reading-pace clock drives the same steps. The model writes no style rules.

**Step 2: a word lights a thing.** Inside a sentence the model tags the words that matter with what they refer to:

```
It climbed to [4,000](#peak) in October.
```

- The voice gets the plain sentence. Oko keeps where the tagged words sit in it.
- The target is anything with a name: a number, a shape in a picture, a chart point, a table cell.
- When the sentence starts, Oko sets a timer for the moment the voice should reach those words, estimated from their position in the sentence and the sentence's length, and lights the target then.
- A target that does not exist does nothing.

**Not known.** How close the estimate lands. If it is off by more than about a third of a second, the fallback is to split the sentence at the tag, which gives an exact moment but may change how the sentence sounds.

**Added delay.** None expected: the spoken text is unchanged and the lighting runs on timers. To be measured.

## Open

### What the chat shows for a canvas answer

**Situation.** Once the paragraph before the canvas is gone, the chat has only a headline of a few words. Today the chat adds one row per canvas, "Presented <title>", and nothing else. The spoken sentences are not written anywhere, and no way to reopen a closed canvas was found in the code.

**Set aside 1 Dec, to be decided later.** One proposal on the table: the chat shows the headline, the spoken sentences as plain text under it, and the canvas row, which reopens the finished canvas when clicked.

## Decided: JavaScript written by the model (1 Dec)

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

## Left for v2.1

- Photos and logos of real people, companies and products. Icons do not cover these, and finding them needs a search.
