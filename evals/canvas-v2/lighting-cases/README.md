# Lighting cases: does lighting with the voice help?

Five hand-written answers that push sentence lighting to its edges, so it can be judged by eye and ear with the light on and off. They are not model output: each was written to stress one thing. The decision they serve is [What lights up while Oko speaks](../../../docs/oko-alive/canvas-v2.md#3-what-lights-up-while-oko-speaks).

**Status, 2 December 2026:** judged by the founder and kept, and ported to the app. The look is a breathing outline in the canvas's colour (decided 3 December).

## What "lit" means here

While a sentence is spoken, everything that sentence brought onto the canvas is outlined in the canvas's colour, and the outline breathes. When the next sentence starts, the outline stays for 0.3 s and fades over 0.4 s. Nothing dims. After the last sentence nothing is lit.

```
say("The Air is the cheapest.")      ─┐ beat 2
add(to: "laptops.table:#rows", <tr>)  ─┘ this row is lit while that sentence plays

say("It is also the lightest.")      ─┐ beat 3: the row above fades, the new one is lit
add(to: "laptops.table:#rows", <tr>)  ─┘
```

A sentence that brings nothing (it only puts a mark on a chart, say) lights nothing.

## The cases

| Case | What it stresses | What to look for |
| --- | --- | --- |
| 01 A table, one row a sentence | seven rows of the same shape | is it clear which row the voice is on, and is a moving band in a table restful or busy? |
| 02 Eight cards, very short sentences | sentences of three to five words | does the light keep up, or flicker? |
| 03 One sentence brings everything | the first sentence brings two figures, a chart and a note; the next three bring only marks | when everything is lit at once, does the light say anything? Is the silence after it odd? |
| 04 A drawing the model lights itself | the canvas skill's bubble-sort lesson: the model's own rules light the boxes, and a caption is replaced every sentence | do Oko's light and the model's fight? |
| 05 A diagram, steps and figures together | a diagram that grows, steps one a sentence, two parts in one sentence | the diagram is lit only as a whole, when it first appears; do the steps carry it? |

## Comparing

```sh
python3 evals/visual-formats/serve.py
```

Open the run `2026-12-02-lighting-cases` in the viewer, play a case with **Light with the voice** ticked, then untick it and play it again. Keep **Voice** on: the light is timed to the spoken sentence.

## Changing or adding a case

A case is `NN-name.oko`: the opener on the first line, a blank line, then the statements of the `oko` block. Case 04 has no file; it is read from the canvas skill. Add the case's title and question to `CASES` in `build.mjs`, then:

```sh
node evals/canvas-v2/lighting-cases/build.mjs <run name>
python3 evals/visual-formats/voice.py evals/visual-formats/runs/<run name>
```

`build.mjs` checks every statement against `spec.json` and stops on the first one Oko would skip.

## Limits

- **The viewer is not the app.** Both use the same renderer, but the viewer lights from a recording's timing and the app from the speech player. The app lights only a spoken answer.
- **A diagram is lit as a whole.** A node added later by `add()` does not light on its own, because Mermaid redraws the diagram.
- **Hand-written answers are tidier than a model's.** A model often brings several things with one sentence (case 03), and then the light is coarse.
- **The linger is a guess.** 0.3 s, then a 0.4 s fade; no minimum lit time beyond that.
