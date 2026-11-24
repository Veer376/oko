# Canvas: engineering brief

Paste this whole file to the engineering agent. Written 24 November 2026.

---

You're taking the engineering and testing work for Oko's canvases. Oko is a native Swift/macOS voice agent; the repository is `/Users/aryaveer/Projects/mac-voice-companion`. While it speaks, Oko can draw canvases beside the user's work. The model writes statements in ```oko blocks, such as `canvas()`, `card()`, `chart()`, `diagram()` (Mermaid), `html()` with `add()`, and screen marks like `ring` and `arrow`.

The design side is done elsewhere, by another agent working in this repository: the canvas look and motion ("signature"), the html classes, the Mermaid theme, the prompt wording and the canvas skill. You do the rest: native integration, the renderer's engine, streaming, the eval tooling, the test runs and measurements. Use your sub-agents for the packages that can run in parallel (see "Order").

## Read first

- `AGENTS.md`: the engineering contract. Follow it.
- `docs/oko-alive/canvas.md`: the canvas spec, including "How native Oko draws it" (the web-view decision and what would change it).
- `Design/present/canvas/README.md`: the renderer, and "In native Oko" (the Swift/web split and what has to happen before shipping).
- `evaluations/canvas-webview-proof-2026-11-24/REPORT.md`: the native proof. Its verdict was go, and its "Before shipping" lists five open items.
- `evals/visual-formats/README.md` and `evals/visual-formats/runs/README.md`: the eval, its runs and the answer format.
- `evals/visual-formats/runs/2026-11-24-all51-html-sol/analysis.md`: the last run's analysis. Several of its findings were since corrected; see below.

## Where things stand

- The format under test is `html`: the Mermaid prompt plus `html()`; `circle()` is dropped. Prompt: `evals/visual-formats/formats/html.md`.
- Native Oko will draw each canvas body with the JS renderer in `Design/present/canvas/`, in a locked-down WebKit web view. Swift keeps the window, its placement, the pacing with the voice (`StagePacer`), the statement parser (`OkoActionParser`) and the screen marks (`StagePenRenderer`).
- The sanitizer in `html.js` parses model HTML once and reads CSS through the browser's parser. It was checked against hostile cases in Chromium and WebKit; don't weaken it.
- Real-voice pacing exists: `evals/visual-formats/voice.py` speaks each answer with Oko's Phonon voice, and the viewer plays it. With real voice, the last run had 2 voice waits (2.3 s in total), both from large opening `html()` statements. The analysis's figure of 4 waits (9.2 s) used the old reading estimate.
- The model writes about 50 tokens a second. A median card streams in 0.8 s and a diagram in 1.0 s; an `html()` opening took 6.2 s at the median and 9.9 s at most.

## Who owns which files

Design owns these. Don't edit them. If you need a change in one, write it under "For design" in your report:
- `Design/SIGNATURE.md`, `Design/tokens.json`, `Design/oko.css`
- `Design/present/canvas/canvas.css`, `html-base.js`, `specimens.js`, `index.html`
- the theme in `Design/present/canvas/diagram.js` (Mermaid's theme variables and the CSS for its SVG). The rendering logic in that file is yours.
- `Design/present/canvas/spec.json`: the vocabulary of functions and arguments. Propose additions; don't make them.
- `evals/visual-formats/formats/*.md` (the prompts) and the canvas skill when it exists.

Everything else in this brief is yours: `html.js`, `render.js`, `timeline.js`, `spec.js`, `native.js`, `bundle.mjs`, the Swift code under `Sources/` and `Tests/`, and `evals/visual-formats/` (`run.py`, `serve.py`, `viewer/`, `voice.py`, task drafts).

Never touch the user's own uncommitted work. Run `git status` before you start, and leave every file it lists alone. On 24 November that was `Design/index.html`, `Sources/Agent/Auth/ChatGPTAuthorization.swift`, `Design/oko-inside/`, `evals/visual-formats/tasks/user-facing-tasks/`, and the `review.json` and `analysis.md` files in `evals/visual-formats/runs/`.

## How to work

- **Branch.** Work in your own git worktree, on a branch cut from `visual-formats-canvas` after the proof branch `claude/great-faraday-f8b83c` has been merged into it: `git worktree add ../oko-canvas-eng -b canvas-eng visual-formats-canvas`. Design keeps working in the main checkout. Commit after each package. Never push, open a PR or merge into `visual-formats-canvas`; the user merges.
- **Sub-agents.** Give each parallel sub-agent its own worktree. Run Xcode builds one at a time, since two builds in one checkout collide.
- **Live runs.** Live eval runs and the native suite run inside a test copy of Oko signed in with the user's ChatGPT account. Before each one, ask the user to quit their own Oko and to leave the test copy open until the run ends.
- **No downloads without asking.** Ask before installing packages or browser engines. Pin exact versions and record their hashes.
- **Check in WebKit.** Native Oko uses WebKit (Safari's engine), not Chromium. Check every renderer change in both. CSS `d: path()` works only in Chromium; don't rely on it.
- **Measure, don't estimate.** Every performance or quality claim needs a measured number, with the machine and conditions. Keep what you measured apart from what you think.
- **Evals are reviewed by hand.** The runner records facts; never add automatic grading or scores. Keep the baseline set fixed: tasks 08 17 21 31 36 39 41 43 45 51.
- **Privacy.** Keep the user's email and personal details out of files, requests and commits. Don't copy code from HeyClicky or any other product.
- **Docs.** When behaviour changes, update `docs/oko-alive/canvas.md` and the renderer README in the same commit, in plain words.

## Packages

### P1. Close the proof's five open items

Work through the "Before shipping" list in the proof report:
1. **Clicks beside a canvas reach the app underneath.** Use a panel that follows the pointer, or one panel per canvas sized to it, and confirm with real clicks.
2. **The viewer only re-measures when a transition settles.** `render.js` re-renders today, which makes animated `add()`s jump in WebKit; `native.js` already does it right.
3. **One web view for the app, cleared between turns.** Find out what kept a closed web view's ~100 MB process alive before relying on closing it.
4. **The unexplained network connection.** Find what opens it and stop it.
5. **Mermaid stays lazy.** It loads only when the first diagram arrives.

Done when: each item has a fix and a measurement or test showing it, and the proof's suite (`scripts/test-integration.sh native-canvas`) passes.

### P2. Canvases in Oko

Move from test host to product: a canvas coordinator under `Sources/`, using the proof's panel and web-view code.
- **Placement and lifecycle.** As `docs/oko-alive/canvas.md` describes ("Placement on screen", "Lifecycle"). The panel never takes keyboard focus.
- **One clock.** `StagePacer` releases canvas statements to the web view at their beat, exactly as it releases screen marks. The web view has no timing of its own.
- **What expires.** Screen marks, and arrows from a canvas to the screen, expire with `ScreenPointerStaleWatch`. Canvases stay.
- **Interruption.** When the user cuts in, drop the canvas statements not yet shown and keep the ones on screen. Keep each canvas's statements as its record.
- **A record per statement.** Log each canvas statement's index, when it was released, shown, skipped or failed, and why, in Oko's diagnostics. Never log its text.
- **Bundling and lockdown.** Bundle the renderer with `bundle.mjs` into the app's resources, with the WebKit lockdown from the README, and keep one web view warm.
- **Canvas style setting.**
  - Add "Canvas style: Glass / Paper / Glass + Paper" to Oko's settings, defaulting to Glass.
  - Pass it to the web view as `data-canvas-style` on the stage root (`paper` or `glass-paper`; no attribute for glass), next to the light/dark theme `native.js` already takes.
  - A change applies to open canvases at once.
  - The look itself is design's, in `canvas.css`. Keep the title bar's 34 px, which `BAR` depends on.
- **Tests.** Unit tests for the coordinator, and `scripts/test-integration.sh automated` passing.

Done when a signed build shows a canvas from a real voice turn, placed beside the work window, in step with the voice. Build, install and relaunch it yourself, then ask the user to try one question that draws a canvas.

### P3. The update engine in `html.js`

Today `add()` can't change an element in place without replacing it, and a replaced element jumps instead of animating. Two traps were confirmed in the browser:
- an updated element wrapped in another element isn't matched, so a second copy with the same id appears;
- a later `add()`'s class rule loses to an earlier id rule, although the prompt promises that a later `add()` always wins.

Fix both:
- **Update in place by id.** When an element whose id is already shown arrives, anywhere in a chunk, update the shown element: same node, new attributes and text, then its children the same way. Class and text changes then animate, and nothing else is touched.
- **Removal.** Add a way to remove an element. Propose the syntax to design.
- **A later `add()` really wins**, whatever the specificity of the earlier rules.

Test in Chromium and WebKit: the cases above, transitions still running, marks re-measured where elements settle, and all 57 recorded html texts in the runs rendering the same as before. Done when that passes; write the prompt wording you need under "For design".

### P4. Streaming

1. **Swift.** `OkoBlockScanner` also announces a call while it's still arriving, with its text so far. Add the same partial parse to `spec.js`, and fixture cases in `Design/present/canvas/fixtures/statements.json`, so both parsers agree.
2. **Eval.** The runner (`Tests/Evals/VisualFormatEvalTests.swift`) records partial statements with their times, and the viewer replays them.
3. **Renderer.** Do `html()` first, since only `html()` openings make the voice wait: each element appears once it's complete, styles once their `<style>` closes. Then cards (the Markdown so far), then Mermaid (redrawn at each complete line, with existing nodes gliding to their new places).

Done when an `html()` opening's first element appears well before its statement ends in a replayed answer, measured on tasks 19, 21, 26 and 51.

### P5. Eval tooling

1. **A repeatable WebKit check.** Put a script in the repository that runs the specimens page and the viewer in Chromium and in Playwright's WebKit, and reports feature support, behaviour and screenshot differences. A version of this was run by hand on 24 November.
2. **Skill reads.**
   - Oko finds skills in the user's folder and in repos, not in the app bundle. Add a bundled root (the app's `Resources/Skills/`) to `SkillCatalog`.
   - The eval runner answers every tool call with "not available". Let it serve reads of the bundled skill's files only, record each read with its time, and keep refusing everything else.
   - Design writes the skill itself.
3. **Animation tasks.** Draft six new tasks in the format of `evals/visual-formats/tasks/*.json`: things that move or change step by step. Examples: a sort other than bubble sort, a queue, a ball under gravity, a process with stages, a curve from a formula, a step-by-step derivation. Mark them as drafts for the user to approve. Don't touch the baseline set.
4. **A Mermaid trial.**
   - The model wrote 52 diagrams in the kept runs: 45 flowcharts and 7 sequence diagrams.
   - Render all of them with beautiful-mermaid (lukilabs, MIT) and with the pinned Mermaid 11.4.1.
   - Report syntax coverage (edge labels, `&`, shapes, subgraphs), whether nodes get stable ids, speed, size and WebKit behaviour, with side-by-side images for the user.
   - Don't adopt either; this informs design's diagram decision.

### P7. The motion engine

Design defined the canvas motion: the tokens and moves in `canvas.css`, the change transitions in `html-base.js`, and `arrive()` and `leave()` in `motion.js`. The study `Design/present/canvas/studies/motion/` plays them on a scripted queue and on recorded answers. Its `EngineStandIn` class shows what the engine has to mark; port it into `render.js` and `html.js`, then delete it from the study.

Two things measured on 24 November in Chromium and WebKit:
- A CSS animation restarts whenever a node is re-attached. Today's `render()` rebuilds every canvas and re-attaches every html part, so a statement landing mid-motion makes an arrival flicker.
- Script animations (`element.animate`) carry on through a re-attach. That's why `motion.js` plays element arrivals and exits from script.

1. **Keep shown nodes.** A render updates what changed; it no longer rebuilds canvases, parts and drawings that are already shown. Then `.oko-enter` arrivals and line drawing finish even when the next statement lands mid-way, and WebKit's transitions don't jolt.
2. **Arrivals inside parts.**
   - For each html chunk, call `arrive(el, order)` on its outermost new elements, in document order. The part itself doesn't arrive again on `add()`.
   - For a card's `add()`, call it on the new blocks only.
   - While streaming, append each element as it completes and let it arrive; don't rebuild the part.
3. **Update by id in place.** Keep the node, update its attributes and children, so class and style changes transition. If its text changed, call `arrive()` on it, so a changed caption fades in.
4. **`remove(at)`**, now in `spec.json` for the html format.
   - An element: `leave(el)`, then take it out.
   - Elements in flow around it glide into the space: measure, remove, then animate `translate` from the old place over `--canvas-move` on `--canvas-spring`.
   - A whole part: `.oko-leave` on the part, then remove it.
   - Report a missing target as an issue.
5. **Canvas leave.** On auto-fade or ×, put `.oko-leave` on the canvas, and hide the panel only when its animation ends. Native: post a message from `native.js` before `orderOut`.
6. **Lines draw themselves.** Put `pathLength="1"` on each canvas `.oko-path` that isn't dashed or dotted.
7. **Stagger.** Set `--oko-delay` to n × `--canvas-stagger` on canvases, parts and drawings that arrive on the same beat.
8. **Diagrams.** When a diagram grows, existing nodes glide to their new places and new ones arrive (with P4's Mermaid streaming).

Done when the motion study plays with the stand-in deleted, the same way it plays today:
- in Chromium and WebKit, sampled once per frame;
- no element's opacity drops except the moves themselves;
- arrivals finish when statements land 100 ms apart;
- Reduce Motion keeps only fades.

For prompt wording, write under "For design".

### P6. Runs (later)

When design's look and the canvas skill are in:
- Prepare and run the `html` format on all 51 tasks and on the approved animation tasks, with and without the skill (`run.py`, then `voice.py`).
- Don't analyse the answers. Write an analysis brief for another agent, as in `runs/2026-11-24-all51-html-sol/analysis-prompt.md`.
- Ask before each live run (see "How to work").

## Order

- **Now, in parallel:**
  - one sub-agent on P1 then P2 (native; Xcode builds stay one at a time);
  - one on P3 then P4 (the renderer engine; both touch `html.js` and `render.js`, so keep them sequential);
  - one on P5.
- **P7** comes after P3 and P4, on the same branch of work: it changes `render.js` and `html.js` too.
- **P6** waits for design.
- If you have to choose, finish P1 and P2 first: they put canvases in front of users.

## Reporting

After each package, write a short report under `evaluations/<date>-<topic>/REPORT.md` and commit it with the work. Each report gives:
- what you measured, with numbers;
- what's still open;
- anything under "For design".

End with one summary for the user, listing each package as done, open or blocked, with its commits.
