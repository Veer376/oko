Canvas look: build colour, drawing in and sound, then deploy and verify everything visually.

## Before you start

**Read the spec first.** The spec is `docs/oko-alive/canvas-look.md` on `visual-formats-canvas` (`782e0b96` or later). Design owns its values, timings, sound recipes and wording. Build them exactly as written. If something can't work as specified, don't change it: build the closest thing, and report what you saw and why under "For design".

**Rebase.** Rebase `canvas-eng` onto the current `visual-formats-canvas` first. Commit on `canvas-eng` after each slice. Don't push.

**Uncommitted changes in the main checkout.** `/Users/aryaveer/Projects/mac-voice-companion` has uncommitted changes in:
- `Design/present/canvas/native.html`, `native.js`, `render.js`, `spec.js`;
- `Sources/Stage/Canvas/CanvasCoordinator.swift`, `CanvasPanel.swift`, `CanvasWebView.swift`;
- `Website/index.html`.

If they're yours, commit them on `canvas-eng` before the rebase. If not, leave them alone.

**Never stage these founder files:**
- `Design/index.html`
- `Sources/Agent/Auth/ChatGPTAuthorization.swift`
- any `review.json` or `analysis.md` under `evals/visual-formats/runs/`
- `Design/oko-inside/`
- `evals/visual-formats/tasks/user-facing-tasks/`
- `instructions.md`
- `oko-instructions.md`
- `resume-point.md`

**One wording fix to your last commit.** `c84ef065` changed design-owned wording in `Resources/Skills/canvas/SKILL.md`.
- **Keep** the `.anim-pulse`, `.anim-float`, `.anim-spin`, `.anim-wave` classes, `--focus-soft` and `.hl`.
- **Remove** "you may add `animation-delay` or a short `@keyframes` when needed". Model-written keyframes stay forbidden: Oko's motion is the same in every answer.
- **Change the bullet to:** "Never write `transition`, `animation`, `@keyframes`, `<animate>` or scripts. For a calm loop (a live status dot, an orbiting ring, rising steam, waveform bars), use Oko's `anim-pulse`, `anim-float`, `anim-spin` or `anim-wave` class; Oko stops loops under Reduce Motion."
- **"Before you write" goes back to:** "No colours, fonts, transitions or animations of your own."

**How to work.** Follow AGENTS.md, including the `structure` skill for new code. Build and verify each slice in its Design study in Chromium and WebKit before any Swift. Every check below needs evidence in the report: numbers, screenshots or frame sheets, never "looks fine".

## Slice 1: colour

1. **Tokens.**
   - Add the 4 new bare hues and all 40 shades from the spec to `Design/tokens.json`. The new hues' `contrastLight`/`contrastDark` are their shade 4.
   - Extend `scripts/generate-design-tokens.py` so `Design/oko.css` gets `--oko-<hue>-<n>`. Swift may skip the shades.
   - Regenerate both outputs.
2. **`html-base.js`.**
   - Expose `--<hue>` and `--<hue>-1`…`-5` for all 8 hues.
   - Add the classes `orange`, `green`, `amber`, `red` and `glow`.
   - Inject `<linearGradient id="glow">` into every `<svg>` in a part, using the signature stops.
   - Derive `--focus`/`--lit` from the canvas accent: shade 3, or shade 4 for amber in light mode.
3. **`canvas(accent:)`.**
   - In `spec.json`, add `accent`: an enum of the 8 hues, default `blue`.
   - The parser (Swift and JS) and the checker accept it; any other value is a checker issue.
   - The accent reaches every part on that canvas, and rings and arrows pointing into it.
4. **Charts.**
   - Series 0 stays ink, then the hues in the kinds order: 9 series at most.
   - Remove the `k % 4` cycling. More than 9 series is a checker issue: "fold the rest into Other".
5. **Diagrams.**
   - Keep `:::<hue>` and `class A,B <hue>` for the 8 hues: shade 1 fill, shade 3 border, ink text.
   - `class A focus` lights a node with the accent border and `--lit`. Only the latest `focus` line is lit.
   - Strip everything else as today.
6. **Glow.** A second glow on one canvas is a checker layout issue.
7. **Study: `Design/present/canvas/studies/palette/`.** It must show:
   - all ramps in light and dark;
   - the checker's results computed on the page, which must match the spec's numbers;
   - one sample answer (the skill's insertion example) replayed with each of the 8 accents;
   - charts with 1, 4 and 9 series;
   - a diagram whose lit node moves across 3 `add()`s;
   - one glow;
   - everything in all three canvas styles (glass, paper, glass-paper).
8. **Verify:**
   - screenshots in Chromium and WebKit, light and dark, all three styles;
   - computed colours of a sample of elements read back with `getComputedStyle` and matched to the spec hexes;
   - `grep` shows no hard-coded hex outside the tokens;
   - `node Design/present/canvas/check.mjs` passes.

## Slice 2: drawing in

1. **Implement the spec's rules in `motion.js`, `render.js`, `html.js` and `diagram.js`:**
   - the element table;
   - the duration formula, 40% overlap and the 1.4 s budget;
   - the stream queue, and finishing at once when the next sentence starts;
   - charts and diagrams;
   - the new `canvas.css` tokens;
   - Reduce Motion means fades only.
2. **Study: `Design/present/canvas/studies/drawing/`.** It replays:
   - both skill examples;
   - P6 answer 26 (bell curve);
   - P6b answers 52 (binary search), 53 (TCP sequence diagram), 56 (seasons) and 57 (git);
   - one bar chart and one line chart.

   Add a Reduce Motion toggle, and a readout of each element's start time and duration.
3. **Verify by sampling every animation frame (rAF) in Chromium and WebKit:**
   - each stroke's `stroke-dashoffset` goes steadily from its length to 0;
   - each duration matches the formula within one frame;
   - no beat runs past 1.4 s;
   - drawing order equals writing order;
   - nothing is visible before its turn;
   - no visible jump when the dash is cleaned up after drawing;
   - arrowheads appear only at the end;
   - lines the model dashed itself only fade;
   - with Reduce Motion, nothing draws.
4. **Evidence:** one frame sheet per replay (a frame every 100 ms) in the report.

## Slice 3: sound

1. **Study: `Design/present/canvas/studies/sound/`.**
   - Build each recipe in the spec's sound table with Web Audio.
   - A button per cue, and an "under the voice" toggle that plays a Phonon clip from `evals/visual-formats/runs/2026-11-24-p6b-animation-skill-vs-noskill/voice/` underneath.
   - Draw each waveform and print its measured peak (dBFS) and length. They must match the table within 1 dB and 10 ms.
   - An export that renders 48 kHz mono files into `Resources/Sounds/`, each under 30 KB.
2. **Native.**
   - Make `ShortcutSoundPlayer` the one cue player, with each cue naming its file and volume. Bundle `Resources/Sounds` as a folder reference.
   - Wire `canvasOpen`, `canvasClose` and `markLand` exactly as the spec's cue table says.
   - Leave the shortcut on its current system sounds. The `listen*` cues are audition-only.
3. **Rules.**
   - At most one sound every 350 ms, and the same cue within 1.5 s is skipped.
   - Sounds play only when the macOS "Play user interface sound effects" setting (`com.apple.sound.uiaudio.enabled`) is on and a new Oko "Sounds" setting is on (the default).
   - Find out whether the microphone is open while Oko speaks. If it is, play cues through the voice's output path so echo cancellation removes them, or skip them while capture is open. Report which you did and why.
4. **Verify:**
   - unit tests for pacing and both settings;
   - in the installed app, logs showing the cue, file and volume at canvas open, canvas close and a screen mark;
   - three canvases at once make one sound;
   - with either setting off, nothing plays.

## Slice 4: wording

1. **Apply the spec's "4. Wording" word for word** to:
   - `evals/visual-formats/formats/html.md`
   - `evals/visual-formats/formats/mermaid.md`
   - `Sources/Agent/prompts.md`
   - `Resources/Skills/canvas/SKILL.md`, after the fix above
2. **Check:**
   - the eval's html format section equals the app prompt's section (the `format_section('html')` check);
   - `node Design/present/canvas/check.mjs` passes, including the skill's examples with `accent: "teal"`.
3. **Tests:** `OkoActionParserTests`, `OkoCanvasFixtureTests`, `SkillCatalogTests`, `VisualFormatEvalTests` and `AgentInstructionTests`. In `AgentInstructionTests`, only the 13 failures that predate this work are allowed; list them.

## Slice 5: deploy and verify in the app

1. **Build the signed Release app** with the project's Apple Development signing. Check its designated requirement matches `/Applications/Oko.app`, so permissions carry over.
2. **Install it.**
   - Tell the founder before quitting their Oko.
   - Quit only `/Applications/Oko.app` by its pid. `quit app id` also quits test hosts.
   - Move the old app to `/Applications/.Oko-before-canvas-look-20261125.app`, `ditto` the build in, and open it.
3. **In the running app, show fixture answers without calling the model.** Use the existing fixture or debug path; if there isn't one, add a Debug-only one and say so. Show:
   - the Pythagoras example;
   - a diagram whose lit node moves;
   - a 4-series chart;
   - the insertion example with `accent: "amber"`.

   Capture the canvas window with `screencapture -l <window id>` in light and dark, in each canvas style, and a frame sequence of one drawing in.
4. **One live eval run.** The founder approves it with this prompt.
   ```
   run.py prepare --name canvas-look --formats html --skill both --tasks 19 21 26 33 51 52 53 54 55 56 57 --repeats 1 --model gpt-6.2-sol --effort low
   ```
   Then `run.py run`. Before it starts, tell the founder: "keep your normal Oko closed, but the run's Oko belongs to the run; don't quit it". Then record:
   - how many canvases set an accent, and which;
   - which hues and shades were used;
   - any colour outside the palette;
   - checker issues;
   - voice waits;
   - a side-by-side with P6 and P6b for tasks 51–57.

   Don't judge quality: the founder reviews by hand.
5. **Reopen the founder's Oko afterwards.**

## Report

Write `evaluations/2026-11-25-canvas-look/REPORT.md` with these sections:
- **What changed**, per slice, with commits;
- **Verified**, with numbers, and paths to every screenshot and frame sheet;
- **The live run**, with the figures above;
- **Open**;
- **For design**: anything in the spec that didn't work as written, with what you saw.

Then reply with a short summary and the report path.
