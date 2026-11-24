# Canvas Round 2 — Item 7 (P5.2): Eval Runner Bundled Skill Read Serving & Logging

Date: 2026-11-24
Branch: `canvas-eng`

## What Changed

1. **Run manifest (`evals/visual-formats/run.py`)**:
   - Added `bundledSkillsRoot` pointing to `Resources/Skills` in each generated `run.json` manifest so the Swift eval harness knows the exact root allowed for read-only skill file access.

2. **Restricted skill-file serving & timestamped logging (`Tests/Evals/VisualFormatEvalTests.swift`)**:
   - Implemented `serveBundledSkillRead(requestedPath:skillsRoot:)` which canonicalizes the requested path (resolving symlinks and `..` segments), enforces strict containment inside `bundledSkillsRoot`, serves only regular files under that root, and refuses every other path (traversal attempts, absolute paths outside the root, non-existent paths, or directories).
   - Recorded every read attempt in the answer JSON event stream as `{ "type": "skillRead", "ms": <elapsed>, "path": <requestedPath>, "allowed": <bool>, "bytes": <int> }` so P6 runs can inspect which skill files the model read and when.
   - Added `VisualFormatEvalTests.testServeBundledSkillReadAllowsOnlyBundledSkillFiles` covering valid bundled skill reads, path traversal refusals, out-of-root absolute path refusals, and missing-file refusals.

## Verification

- `xcodebuild test -only-testing:OkoTests/VisualFormatEvalTests/testServeBundledSkillReadAllowsOnlyBundledSkillFiles`: 1/1 passed (0.003 s).
- Full selected Swift suite (`CanvasCoordinatorTests`, `OkoActionRouterTests`, `OkoBlockScannerTests`, `VisualFormatEvalTests/testServeBundledSkillReadAllowsOnlyBundledSkillFiles`): 26/26 passed, 0 failures.
