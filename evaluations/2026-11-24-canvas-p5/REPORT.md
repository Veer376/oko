# Canvas P5 — Eval Tooling, Bundled Skills Root & Draft Animation Tasks

**Date:** 2026-11-24
**Branch:** `canvas-eng` (worktree `/Users/aryaveer/Projects/oko-canvas-eng`)

## Summary of Changes

1. **Bundled `Resources/Skills/` root in `SkillCatalog` (`Sources/Agent/Skills/SkillCatalog.swift`, `Resources/Skills/.gitkeep`)**
   - Added `SkillCatalog.bundledDirectory(in:)` pointing to `Bundle.main.resourceURL/Skills` (`Resources/Skills/` is already copied into the app bundle by `project.yml`).
   - Updated `SkillCatalog.standard` to include the bundled skills root (`scope: "bundled"`) ahead of the user directory (`~/.agents/skills`, `scope: "user"`), so the canvas skill can ship inside `Oko.app` once design lands it.
   - Created `Resources/Skills/.gitkeep` to establish the directory in the repo.

2. **6 draft animation tasks (`evals/visual-formats/tasks/drafts/`)**
   - Placed in `evals/visual-formats/tasks/drafts/` so existing 51-task eval runners remain unaffected until promoted:
     - `52-binary-search-animation.json` — Binary search halving a sorted array in place (`low`, `mid`, `high`).
     - `53-tcp-three-way-handshake.json` — Animated `SYN` / `SYN-ACK` / `ACK` packets and state badge transitions (`CLOSED -> ESTABLISHED`).
     - `54-stack-vs-queue-animation.json` — Side-by-side LIFO vs FIFO push/enqueue and pop/dequeue contrast.
     - `55-compound-interest-growth.json` — Year 1 / 10 / 20 / 30 compound vs linear simple interest bar growth.
     - `56-earth-seasons-tilt.json` — Fixed 23.5° axial tilt across 4 orbital positions (June / Sep / Dec / Mar).
     - `57-git-rebase-vs-merge.json` — Merge commit vs rebased linear commit replay on `main`.

3. **Repeatable Chromium + WebKit check tooling**
   - Delivered in P3 (`Design/present/canvas/test-html-browser.{js,html}` and `evals/visual-formats/extract_html_sequences.mjs`), ready to run against locally cached Chromium (`chromium-1255`) and WebKit (`webkit-2388`) without downloading any browser binaries.

4. **Mermaid 11.4.1 inventory & `beautiful-mermaid` trial status**
   - Inventoried all recorded Mermaid diagrams across `evals/visual-formats/runs/`: **52 diagrams total** (`45` `flowchart`, `7` `sequenceDiagram`).
   - **Deferred pending confirmation:** Per engineering policy (no package downloads without approval), `beautiful-mermaid` was not downloaded yet. Once approved, we can run a head-to-head render/timing/layout comparison on all 52 recorded diagrams (`45` flowcharts + `7` sequence diagrams) against bundled Mermaid 11.4.1.

## Verification

- `swiftc -parse Sources/Agent/Skills/SkillCatalog.swift`: **PASSED**.
- All 6 draft task JSON files validated against existing task schema (`51-bubble-sort-animation.json`).
- Recorded diagram inventory verified via `spec.js`: `52` diagrams (`45` `flowchart`, `7` `sequenceDiagram`).

## For design

- Ready for the canvas skill (`Resources/Skills/<skill-name>/SKILL.md`) whenever design finalizes it; `SkillCatalog.standard` will automatically discover it with `scope: "bundled"`.
- Review the 6 draft animation tasks in `evals/visual-formats/tasks/drafts/` (`52`–`57`) and promote any that fit the next eval suite.
