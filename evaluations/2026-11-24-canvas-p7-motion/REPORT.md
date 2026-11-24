# Canvas P7 — Motion Engine Implementation

Date: 2026-11-24
Branch: `canvas-eng`

## What Changed

Implemented all 8 P7 motion-engine items across the JS renderer and native Swift bridge, and deleted `EngineStandIn` from the motion study:

1. **Keep shown nodes between renders (`Design/present/canvas/render.js`, `Design/present/canvas/html.js`)**:
   - Added `Stage.canvasNodes` (`Map`) and `Stage.clearDomCache()` so `render()` reconciles existing `<section class="oko-canvas">`, part nodes, and `<g>` drawings in place without calling `canvasLayer.replaceChildren()` or re-attaching already-connected `HtmlParts` nodes.
   - Prevents CSS `.oko-enter` and `.oko-draw` animations from restarting when later statements arrive mid-motion.

2. **Arrivals inside parts (`Design/present/canvas/html.js`, `Design/present/canvas/render.js`)**:
   - Imported `arrive` and `leave` from `Design/present/canvas/motion.js` (bundled into `build/canvas-web/renderer.js`).
   - `HtmlParts.build(..., { animate })` tracks shown elements in a per-part `WeakSet` and calls `arrive(el, order)` on outermost newly inserted elements in document order; the HTML part wrapper itself does not get `.oko-enter`.
   - `card()` parts reuse their DOM node on `add()`, append only newly rendered markdown blocks, and call `arrive(block, i)` on those new blocks only.

3. **In-place `#id` updates (`Design/present/canvas/html.js`)**:
   - Replaced `shown.replaceWith(el)` with `updateElementInPlace(shown, incoming, animate, seen)` when tag and namespace match: preserves the exact DOM node, syncs attributes and children (reconciling nested `#id` descendants in place) so `class` and `style` transitions run smoothly, and calls `arrive(shown, 0)` when text content changes.

4. **`remove(at)` (`Design/present/canvas/render.js`, `Design/present/canvas/html.js`, `Sources/OkoActions/OkoActionKind.swift`, `Sources/Stage/StagePacer.swift`, `Sources/Diagnostics/DiagnosticModels.swift`, `Sources/Presentation/IslandActivitySource.swift`)**:
   - Added `remove(at)` handling for HTML `#id` targets (`leave(el)` followed by DOM removal and FLIP-style glide of in-flow siblings over `--canvas-move` on `--canvas-spring`), whole parts (`.oko-leave` then removal on `animationend`), and missing-target issue reporting.
   - Added `OkoActionKind.remove`, `StagePacer` routing, `IslandActivitySource` exhaustive switch arm, and `CanvasDiagnostic.Action.remove`.

5. **Canvas leave (`Design/present/canvas/render.js`, `Design/present/canvas/native.js`, `Sources/Stage/Canvas/CanvasWebView.swift`, `Sources/Stage/Canvas/CanvasCoordinator.swift`)**:
   - Added `Stage.leaveAll()` and `Stage.playLeave(node)` applying `.oko-leave` and awaiting `animationend`.
   - Wired `okoCanvas.dismiss()` (posting `{ type: 'left' }`) and title-bar `×` close button (`{ type: 'dismiss', id }`) in `native.js`.
   - Updated `CanvasCoordinator.dismissAll()` to await `surface.dismiss()` before calling `surface.hidePanel()` (`orderOut`).

6. **Self-drawing lines (`Design/present/canvas/render.js`)**:
   - Set `pathLength="1"` on every non-dashed, non-dotted `.oko-path` in `drawCanvasDrawings()`.

7. **Per-beat stagger (`Design/present/canvas/render.js`)**:
   - Set `--oko-delay: calc(n * var(--canvas-stagger))` (capped at 8 steps) on canvases, parts, and drawings arriving fresh on the same beat.

8. **Mermaid diagram growth (`Design/present/canvas/render.js`)**:
   - Measured existing `g.node[id]`, `g.actor[id]`, and `g.statediagram-state[id]` bounding rects before swapping a grown diagram SVG; glided existing nodes from old to new positions over `--canvas-move` / `--canvas-spring` and called `arrive()` on new nodes.

9. **Motion study cleanup (`Design/present/canvas/studies/motion/play.js`)**:
   - Deleted `EngineStandIn` and its `afterRender`/`remove` hooks; `play.js` now drives `Stage.render({ beat, animate })` and `Stage.clearDomCache()` directly.

10. **Browser verification harness (`Design/present/canvas/test-motion-browser.{html,js}`, `evals/visual-formats/check_engines.mjs --motion`)**:
    - Added per-frame motion study check (`#moves`), 100 ms spaced arrival check, in-place `#id` identity check, `remove(at)` + sibling glide + whole-part leave + missing-target check, and `data-motion="reduce"` token check.

## Verified

- **Bundle & CLI checks**:
  - `node Design/present/canvas/bundle.mjs`: **PASSED** (`build/canvas-web/renderer.js: 11 modules, 155754 bytes; 25 files in manifest.json`).
  - `node Design/present/canvas/check.mjs`: **PASSED** (`25` fixture cases, `5` partial cases, all doc examples, `all good`).
  - `spec.js` `remove(at)` parsing (`remove(at: "q.line:#a")` and `remove(at: "q.line")`): **PASSED** (`0` issues).

- **P7 Motion Verification (`node evals/visual-formats/check_engines.mjs --motion --out /tmp/oko-canvas-p7-motion`)**:
  - **Chromium (`PASS`)**: `pageErrors: 0`; motion study `#moves` sampled `1080` frames (`canvasSettled: true`, `cardSettled: true`, `canvasUnexpectedDrop: false`, `cardUnexpectedDrop: false`, `finalHasA: false`, `finalCapText: "Everyone moves up"`, `arrowPathLength: "1"`); engine checks: `sameNodesAt100ms: true`, `animationStarts: 1`, `restartsAfterInitial: 0`, `arrivalsFinished: true`, `inPlaceIdKept: true`, `item1Removed: true`, `siblingMovedUp: true`, `c2Leaving: true`, `c2Gone: true`, `missingReported: true`, `reduceOk: true` (`enter: 160ms`, `move: 0ms`, `draw: 0ms`, `stagger: 0ms`, `rise: 0px`, `grow: 1`).
  - **WebKit (`PASS`)**: `pageErrors: 0`; motion study `#moves` sampled `538` frames (`canvasSettled: true`, `cardSettled: true`, `canvasUnexpectedDrop: false`, `cardUnexpectedDrop: false`, `finalHasA: false`, `finalCapText: "Everyone moves up"`, `arrowPathLength: "1"`); identical engine checks (`restartsAfterInitial: 0`, all `true`).

- **P3 HTML Update Regression (`node evals/visual-formats/check_p3.mjs --out /tmp/oko-canvas-p7-p3`)**:
  - **Chromium**: Unit checks `6/6` PASS; recorded replay `21/21` PASS (`failures=0`, `duplicateIds=0`); before vs after screenshots `0/21` changed (max diff `0.000%`).
  - **WebKit**: Unit checks `6/6` PASS; recorded replay `21/21` PASS (`failures=0`, `duplicateIds=0`); before vs after screenshots `0/21` changed (max diff `0.000%`).

- **Swift Tests (`xcodebuild test`)**:
  - `CanvasCoordinatorTests`: **8/8 passed**
  - `OkoActionRouterTests`: **2/2 passed**
  - `OkoBlockScannerTests`: **15/15 passed**
  - `OkoCanvasFixtureTests`: **1/1 passed**
  - `VisualFormatEvalTests/testServeBundledSkillReadAllowsOnlyBundledSkillFiles`: **1/1 passed**
  - Total: **27/27 passed, 0 failures**.

## Note on Branch Sync

- Design's committed files from `visual-formats-canvas` (`72d41fd3`, `535eadb4`) were synced into the working tree for testing and left unstaged/uncommitted on `canvas-eng` so our commits touch only engineering-owned files.

## For design

- None; `remove(at)` in `spec.json`, `motion.js`, and the `canvas.css` motion tokens matched the engine requirements cleanly.
