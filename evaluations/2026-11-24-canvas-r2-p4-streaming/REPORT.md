# Canvas Round 2 — Item 5 (P4.2): Recorded Partial Statements & Viewer Replay

Date: 2026-11-24
Branch: `canvas-eng`

## What Changed

1. **Swift partial-call event plumbing (`Sources/OkoActions/OkoBlockEvent.swift`, `Sources/OkoActions/OkoActionRouter.swift`, `Sources/Agent/AgentTurnOutput.swift`)**:
   - Added `OkoBlockEvent.partialCall(index: Int)` so the eval runner can observe in-flight partial statements during live streaming without affecting production `OkoActionRouter` (which ignores `.partialCall` so native Oko keeps its existing behavior unchanged unless explicitly opted in).
   - Added `emitPartialCalls: Bool = false` on `AgentTurnOutput` so only callers that opt in (the visual-formats eval runner) receive `.partialCall` events as partial ```` ```oko ```` statements stream in.

2. **Eval runner recording (`Tests/Evals/VisualFormatEvalTests.swift`)**:
   - Enabled `emitPartialCalls: true` in the visual-formats eval runner and recorded each partial statement as a `{ "type": "partialStatement", "ms": <elapsed>, "raw": <rawPartial> }` event in the answer JSON alongside completed `statement` events.

3. **Timeline & viewer replay (`Design/present/canvas/timeline.js`, `evals/visual-formats/viewer/viewer.js`)**:
   - Updated `timeline.js` to preserve `partialStatement` events with their recorded timestamps and expose `facts.firstPartial`.
   - Updated `viewer.js` to replay in-flight `partialStatement` events via `stage.applyPartial(...)` before the corresponding final `statement` lands, allowing streaming latency and visual progression to be measured directly from recorded streams rather than the 50 tok/s estimate.

## Verification

- `node Design/present/canvas/bundle.mjs && node Design/present/canvas/check.mjs`: passed (`build/canvas-web/renderer.js: 10 modules, 132360 bytes; 25 files in manifest.json`, `parser fixture: 25 cases, 5 partial cases`, `all good`).
- Node unit check on `timeline.js`: verified `partialStatement` events retain timestamps and populate `facts.firstPartial`.
- `xcodebuild test` (`OkoTests/OkoActionRouterTests`, `OkoTests/OkoBlockScannerTests`, `OkoTests/CanvasCoordinatorTests`): 25/25 tests passed with 0 failures.
