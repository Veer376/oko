# Canvas P2 — Native Canvas Integration in Oko

**Date:** 2026-11-24
**Branch:** `canvas-eng` (worktree `/Users/aryaveer/Projects/oko-canvas-eng`)

## Summary of Changes

1. **Moved production canvas host into `Sources/Stage/Canvas/`**
   - `Sources/Stage/Canvas/CanvasAppFiles.swift`: Production `WKURLSchemeHandler` supporting both app-bundle mode (`init(bundle:policy:)`) for `Oko.app/Contents/Resources/CanvasWeb/` and repo/proof mode (`init(repository:build:policy:)`). Enforces scheme/host allowlist and rejects `..` path traversal.
   - `Sources/Stage/Canvas/CanvasPanel.swift`: Non-activating borderless `NSPanel` with `.outsideCanvases` default pass-through, `.scrollWheel` pass-through monitors, and `columnTopLeft(size:beside:in:margin:)` placement beside the active work window on whichever side has more room.
   - `Sources/Stage/Canvas/CanvasWebView.swift`: Locked-down `WKWebView` supporting both `make(bundle:...)` and `make(repository:build:...)`, plus `onPolicyBlocked` and `onWebContentTerminated` hooks.
   - `Sources/Stage/Canvas/CanvasCoordinator.swift`: Production `CanvasPresenting` + `CanvasWebSurface` + `LiveCanvasWebSurface` + `CanvasCoordinator`:
     - Lazy warm web view creation with statement queueing during cold start.
     - Single warm web view retained while canvases are shown; torn down after 60 s idle (`defaultIdleTeardownDelay`).
     - Post-turn auto-fade after 8 s (`defaultFadeDelay`) unless `keep: true` or user-pinned (`pinnedByUser`).
     - Interruption handling (`interrupt()`) drops pending statements not yet sent while keeping already-shown canvases on screen.
     - Metadata-only diagnostics (`canvasWebViewReady`, `canvasStatementApplied`, `canvasPolicyBlocked`, `canvasWebViewTerminated`) with no statement text, HTML, CSS, or user content.
   - Removed the 3 duplicate proof files from `Tests/Stage/CanvasWebView/` (`CanvasAppFiles.swift`, `CanvasPanel.swift`, `CanvasWebView.swift`) so `CanvasWebViewProofTests` tests the production `Sources/Stage/Canvas/` types directly via `@testable import Oko`.

2. **Single-clock pacing, stale-watch separation, and turn completion**
   - `Sources/OkoActions/OkoActionKind.swift`: Added `canvas`, `card`, `chart`, `diagram`, `html`, `add`, and `dot` to `.stage` category.
   - `Sources/OkoActions/OkoActionParser.swift`: Added `rawText: String = ""` on `OkoAction` captured from the parsed statement slice (with custom `Equatable` over `name` and `arguments` to preserve compatibility with existing parser tests).
   - `Sources/Stage/StagePacer.swift`: Added `isCanvasAction(_:)`, `pendingCanvasStatements`, `onEmitCanvasStatement`, and `onInterruptCanvas`. Canvas statements release on the exact same beat clock in `onBeatStarted` alongside screen marks. `markSnapshotStale()` clears screen marks only (preserving pending and shown canvases). `stop()` drops pending canvas statements and invokes `onInterruptCanvas`.
   - `Sources/Stage/StageCoordinator.swift`: Injected `canvasPresenter: any CanvasPresenting = CanvasCoordinator()`, wired `onEmitCanvasStatement` / `onInterruptCanvas`, and added `turnCompleted()` and `dismissCanvases()`.
   - `Sources/AppCoordinator.swift`: Forwarded turn completion (`stage.turnCompleted()`) when spoken playback finishes (`speech.onFinished`) or when a non-spoken turn completes (`routeExecution` `.completed`).

3. **Metadata-only diagnostics & app bundle build step**
   - `Sources/Diagnostics/DiagnosticModels.swift`: Added allowlisted `CanvasDiagnostic` (`action`, `beat`, `issueCount`, `canvasCount`, `warm`) on `DiagnosticDetails`.
   - `project.yml`: Added `"Bundle canvas web renderer"` post-build script running `node Design/present/canvas/bundle.mjs` and copying `renderer.js`, `vendor/`, `native.html`, `canvas.css`, `spec.json`, `oko.css`, and `Geist-*.ttf` into `Oko.app/Contents/Resources/CanvasWeb/`. Regenerated `Oko.xcodeproj` via `xcodegen generate`.
   - `Tests/Stage/CanvasCoordinatorTests.swift` & `scripts/test-integration.sh`: Added 7 offline unit tests covering single-clock pacing, stale-watch mark-only expiry, stop/interruption preservation, `keep: true` vs auto-fade & idle teardown, metadata-only diagnostics (asserting secret payload never appears in JSONL), work-window placement, and `CanvasAppFiles` bundle allowlist/traversal refusal.

## Verification

- `swiftc -parse` across all 12 new and modified Swift files: **PASSED** (`ALL_SWIFT_PARSE_OK`).
- `xcodegen generate --spec project.yml`: **PASSED** (updated `Oko.xcodeproj`).
- `node Design/present/canvas/bundle.mjs`: **PASSED** (`10 modules, 124780 bytes; 25 files in manifest.json`).
- `node Design/present/canvas/check.mjs`: **PASSED** (`25` fixture cases + all doc examples).
- **Deferred Xcode test execution:** `/Applications/Xcode.app` is outside the agent sandbox (`Operation not permitted`), so full `xcodebuild test` execution for `CanvasCoordinatorTests` and `scripts/test-integration.sh automated` must be run from an unsandboxed shell:
  ```bash
  OKO_CUA_BUILD_DIR=/Users/aryaveer/Projects/mac-voice-companion/ComputerUse/build/native \
    xcodebuild test -project Oko.xcodeproj -scheme Oko -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath /tmp/oko-canvas-p1-dd \
    -parallel-testing-enabled NO -only-testing:OkoTests/CanvasCoordinatorTests \
    -only-testing:OkoTests/OkoCallParserTests -only-testing:OkoTests/AgentBlockRouterTests \
    CODE_SIGNING_ALLOWED=NO
  ```
- Also noted: `python3 scripts/generate-signature-icons.py --check` currently reports `SignatureIconArtwork.swift is out of date` on the base `visual-formats-canvas` branch (pre-existing drift in design-owned assets; untouched).

## For design

- None in P2. All changes stayed inside engineering-owned files.
