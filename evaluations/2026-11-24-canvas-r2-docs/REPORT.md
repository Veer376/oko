# Canvas Round 2 — Documentation Update (Item 4)

**Date:** 2026-11-24
**Branch:** `canvas-eng` (worktree `/Users/aryaveer/Projects/oko-canvas-eng`)

## Summary of Changes

Updated both engineering documentation files to match the implemented native canvas architecture across P1–P5 and the P2 Canvas style addition:

1. **`docs/oko-alive/canvas.md`**
   - Updated status to reflect native integration in `Sources/Stage/Canvas/` on `canvas-eng`.
   - Documented lifecycle details: 8 s post-turn auto-fade unless `keep: true` or user-pinned, interruption (`StagePacer.stop()` + `CanvasCoordinator.interrupt()`) dropping pending statements while keeping shown canvases, and mark-only `ScreenPointerStaleWatch` expiry.
   - Documented `CanvasCoordinator`, `CanvasPanel` (`.outsideCanvases` click & scroll-wheel pass-through, work-window placement), 60 s idle teardown, metadata-only `CanvasDiagnostic`, **Canvas style: Glass / Paper / Glass + Paper** (`Companion.canvasStyle`, `data-canvas-style` on `.oko-stage`, live `okoCanvas.setStyle`), bundled `Resources/Skills/` root in `SkillCatalog.standard`, `html.js` `@layer` + nested `#id` update engine, and streaming partial calls (`parsePartial` + `Stage.applyPartial`).

2. **`Design/present/canvas/README.md`**
   - Updated the file table for `spec.js`, `render.js`, `markdown.js`, `diagram.js`, and `html.js`.
   - Replaced the pre-shipping checklist under **In native Oko** with the shipped native architecture (`CanvasWeb` bundling in `project.yml`, WebKit lockdown + `ProxyConfiguration` + `inertDoc`, `CanvasCoordinator` lifecycle, `CanvasPanel` pass-through/placement, Canvas style setting, streaming, and `SkillCatalog` bundled root).

## For design

- None. Only engineering-owned docs (`docs/oko-alive/canvas.md`, `Design/present/canvas/README.md`) were modified.
