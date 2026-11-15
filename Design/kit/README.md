# Oko signature kit

Everything needed to give Oko the same face, voice and behaviour in another app or on another platform. The rules are in [SIGNATURE.md](../SIGNATURE.md); this folder holds the parts in formats any language can read, and the test a port must pass.

Two implementations exist and are kept identical by that test: the web one (where the design is made) and the Mac one (Swift). Nothing has been built on Windows yet.

To hand the kit to another project as one self-contained folder (rig, fonts and contract included):

```sh
node scripts/export-signature-kit.mjs --bundle ../oko-signature-kit
```

## What is here

| File | What it is | Made from |
| --- | --- | --- |
| `../tokens.json` | Colours, opacities, eye and name geometry, notch material, type, sizes, spacing, motion durations. | Written by hand. The one source. |
| `eyes.fixture.json` | The test script for the eye rig, with the expected result of every step. | `node Design/eyes/export-parity.mjs` |
| `replay.mjs` | Replays the fixture against the reference rig. The model for a port's own test. | Written by hand |
| `marks.json` | The eyes and the wordmark as outlines, the k, the hello moment's beats, the state, gesture and act names, the signal light's colours. | `node scripts/export-signature-kit.mjs` |
| `eyes.svg`, `wordmark.svg` | The two marks, still, in ink. | same |
| `icons.json` | All icons on a 16-unit grid, with which part of each one acts. | same, from `Design/icons/icons.js` |
| `Design/eyes/engine.js` | The eye rig. One file, no dependencies. The reference to translate. | Written by hand |
| `Design/icons/icon-motion.json` | Hover and live motion, including Search's whole icon pose and clipped glass reflection. | Written by hand |
| Geist, Geist Mono | The typeface (SIL Open Font Licence). | `Packages/Island/Sources/IslandUI/Resources/` |

## Porting, in order

1. **Tokens.** Read `tokens.json` into the platform's own constants, by a generator if possible (`scripts/generate-design-tokens.py` is the example: it writes Swift and CSS). `signature.*` never follows light or dark mode. `colors.*` do, each with a high-contrast pair.
2. **Type.** Ship Geist and Geist Mono with the app. Sizes are in `tokens.sizes`.
3. **The eyes.** Translate `engine.js` line for line. Keep the fixed step (1/120 s), the seeded random generator and the order in which random numbers are drawn: the fixture depends on all three. `frame(optical)` gives each eye as loops: draw a `round` loop as a closed curve through the midpoints of its points (bending at the points), any other as a polygon; fill the eye's loops together with the nonzero rule, clipped to its `window` when it has one, at the alpha the rig gives. Fill with ink, or, when `light()` returns stops, with that gradient along `lightAxis`, placed in rig units so both eyes are cut from one field. Stroke each of `marks` with round caps. Use the `micro` drawing when the eyes are about 15 px tall or less, `display` otherwise.
4. **Prove the eyes.** Translate `replay.mjs`. Build the rig with the fixture's `seed` and `geometry`, replay the steps, and compare eleven numbers per eye, the light's stops and the marks after every advance, within `tolerance`. A port is not done until this passes; the Swift port's worst difference is 0.0005 units.
5. **Feed the eyes the truth.** The host gives the rig: the state (from whatever really owns the microphone, playback and the agent, never from a label), the running tool, what just happened as a one-shot act (played once, only by eyes that could be seen when it happened), a signal when something beside the state needs light, the pointer as −1…1 across the screen, the voice level while listening or speaking, and the system's reduce-motion setting.
6. **The marks.** The eyes alone are Oko; the wordmark is the name; they never sit side by side. Still versions are the two SVG files. The living version is one rig whose geometry moves between `agent` and `name` in `marks.json`, with the k rising last.
7. **Icons.** Stroke 1.5, round caps and joins, in the text colour. The part marked `a` can move; its stroke and fill follow the classes documented in `icons.json`. Search moves the whole glyph and clips the moving reflection to the glass using the separate tracks in `icon-motion.json`.
8. **The surface.** See the table below. Inside it: one sentence, at most one more, answers as buttons, and the eyes as the only light.
9. **Voice.** Section 3 of the contract, under Voice. It applies to every string, including system permission text.

## The surface on each platform

| Where | Shape | Body |
| --- | --- | --- |
| Mac with a notch | Grows out of the hardware notch. Rests as bare hardware. | Solid black through the band. Below it, when open: one blur under a black tint that falls to `notch.depth` along `notch.fall`. |
| Mac without a notch | A capsule at the top centre, under the menu bar. Radius 18. | Solid black. |
| Windows | Not built. Proposed: the same capsule at the top centre of the primary display, above other windows, never taking focus. | Solid black first. Acrylic under the same tint is the equivalent of the glass and is untested. |
| Web | A fixed notch at the top of the page. | As the Mac notch, with `backdrop-filter` at `notch.blur`. |

Reduce Transparency and Increase Contrast (and their equivalents elsewhere) always give the solid body.

## What may change, and what may not

- **Fixed:** the tokens, the eye rig's behaviour (the fixture), the marks, the icon artwork, the voice rules, "the eyes say what is actually happening".
- **Adapts:** the surface's shape and material, the blur (each system has its own), the shortcut, system dialogs and their wording, where settings live.

## Changing the design later

1. Change `tokens.json` or `engine.js` (never a port first).
2. Run `node Design/eyes/export-parity.mjs`, `python3 scripts/generate-design-tokens.py` and `node scripts/export-signature-kit.mjs`.
3. Port the change to each platform until its replay test passes again.
4. `node scripts/export-signature-kit.mjs --check` fails if a file here is stale, if the rig no longer matches its fixture, or if a number that is written in more than one place (eye geometry, name geometry, the notch fall) has drifted from the tokens.
