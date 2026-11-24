# Canvas P4 — Streaming Partial Calls & Progressive Rendering

**Date:** 2026-11-24
**Branch:** `canvas-eng` (worktree `/Users/aryaveer/Projects/oko-canvas-eng`)

## Summary of Changes

1. **Partial-call parser parity in Swift and JS (`Sources/OkoActions/OkoActionParser.swift`, `Design/present/canvas/spec.js`, `Design/present/canvas/fixtures/statements.json`, `Design/present/canvas/check.mjs`)**
   - Added `parsePartialStatement(raw)` and `safeStreamingHtmlPrefix(html)` to `spec.js`.
   - Added matching `OkoPartialAction` and `OkoActionParser.parsePartial(_:)` to `OkoActionParser.swift`.
   - Added opt-in `emitPartialCalls: Bool = false` and `case partialCall(String)` on `OkoBlockScanner` (default `false` preserves 100% backward compatibility with existing scanner tests).
   - Added 5 `partialCases` to `Design/present/canvas/fixtures/statements.json` covering in-flight `html()`, `card()`, `diagram()`, `add()`, and completed `say()`, verified by `check.mjs`.

2. **Progressive rendering (`Design/present/canvas/render.js`)**
   - Added `Stage.applyPartial(raw, meta)` supporting in-flight `card`, `html`, and `diagram` statements:
     - `card`: renders streamed Markdown in place, closing any odd open code fence cleanly.
     - `html`: strips unclosed `<style>` blocks and trailing incomplete `<...` tags via `safeStreamingHtmlPrefix` so raw CSS or broken tags never flash during streaming.
     - `diagram`: waits for at least 2 lines and renders complete preceding lines without flashing parse errors on the trailing partial line.

3. **Measured latency reduction on tasks `19, 21, 26, 51` (`evals/visual-formats/measure_streaming.mjs`)**
   - Replayed recorded answers from `evals/visual-formats/runs/2026-11-24-all51-html-sol` at the measured 50 tok/s throughput model (40-char / ~10-token partial chunks):

| Task | Opening Part | Chars | Whole Arrival (ms) | First Safe Partial (ms) | First-Part Saved (ms) | Safe Updates | Total Saved Across Parts (ms) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `19` | `html` | 846 | 13,743 | 11,113 | **2,630** | 14 | 5,940 |
| `21` | `html` | 949 | 9,840 | 5,895 | **3,945** | 16 | 4,990 |
| `26` | `html` | 1,266 | 13,504 | 8,174 | **5,330** | 16 | 6,175 |
| `51` | `html` | 726 | 7,657 | 6,627 | **1,030** | 6 | 1,530 |

   - **Observation:** Holding back unclosed `<style>` blocks prevents raw CSS flashing; tasks with longer opening `<style>` blocks (like `51`) naturally emit their first safe visual update once `</style>` closes and the first DOM element completes, still saving `1.03 s` on the opening part and `2.63–5.33 s` on SVG-heavy openings (`19`, `21`, `26`).

## Verification

- `swiftc -parse Sources/OkoActions/OkoActionParser.swift Sources/OkoActions/OkoBlockScanner.swift`: **PASSED** (`SWIFT_P4_OK`).
- `node Design/present/canvas/bundle.mjs`: **PASSED** (`10 modules, 131901 bytes; 25 files in manifest.json`).
- `node Design/present/canvas/check.mjs`: **PASSED** (`25` statement cases + `5` partial cases + all doc examples).
- `node evals/visual-formats/measure_streaming.mjs`: **PASSED** (exact table above).

## For design

- None in P4. Prompt guidance that puts compact `<style>` blocks first (or leans on `html-base.js` classes so `<style>` shrinks) will unlock even earlier first-partial paint times on tasks like `51`.
