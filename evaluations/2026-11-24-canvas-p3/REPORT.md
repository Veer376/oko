# Canvas P3 — HTML Update Engine

**Date:** 2026-11-24
**Branch:** `canvas-eng` (worktree `/Users/aryaveer/Projects/oko-canvas-eng`)

## Summary of Changes

1. **Later `add()` style precedence regardless of earlier specificity (`Design/present/canvas/html.js`)**
   - **Problem:** Previously, every later `add()` chunk marked its declarations `!important`, which beat normal inline styles and chunk 0, but a later `add()` rule with lower selector specificity (e.g., `.item`) still lost to an earlier `add()` rule with higher specificity (e.g., `#box .item.hi`).
   - **Fix:** Wrapped stylesheets inside each HTML part's shadow root in CSS Cascade Layers (`@layer`):
     - `HTML_PART_BASE` sits in `@layer base`.
     - Chunk `0` (`html()`) sits in `@layer c0` (normal declarations; beats `base`).
     - Each later `add()` chunk `k` (`k >= 1`) promotes its declarations with `importantCss` (leaving `@keyframes` untouched) and wraps them in `@layer c{k}`.
     - A `<style data-oko-layers>` declaration at the top of the shadow root maintains `@layer base, cN, ..., c2, c1, c0;`. Because `!important` cascade layers invert precedence (earlier layer in the list wins regardless of selector specificity), chunk `k` always beats chunks `k-1 ... c0` and earlier inline styles.
     - `void kept.node.offsetHeight;` runs before updating the layer order and appending new chunks so CSS transitions continue to run smoothly.
     - Sanitization (`sanitizeFragment`, `safeSheet`, `safeDeclarations` with `inertDoc`) remains unchanged and runs before layer wrapping.

2. **In-place update by `id` anywhere in a chunk (`Design/present/canvas/html.js`)**
   - Updated `append()` to replace top-level elements matching an existing `id` in the shadow root first (moving entire subtrees cleanly), then walk remaining descendants (`[id]`) to replace any nested element whose `id` is already shown.
   - Plain, attribute-free wrapper elements left empty after their nested `[id]` descendants are moved are pruned so no stray empty wrappers are appended.

3. **Browser check harness & recorded HTML extractor (`Design/present/canvas/test-html-browser.{js,html}`, `evals/visual-formats/extract_html_sequences.mjs`)**
   - Added `extract_html_sequences.mjs` to extract all recorded `html()` + `add()` sequences across `evals/visual-formats/runs/` (21 sequences, 52 chunks across all recorded runs).
   - Added `test-html-browser.js` and `test-html-browser.html` to verify layer override precedence, `@keyframes` preservation, nested `id` replacement + empty wrapper pruning, `transitionend` settlement, and replay of all recorded HTML sequences in Chromium and WebKit.

4. **Bug fix in `Design/present/canvas/render.js`**
   - Fixed `settleSoon()` referencing undefined `PAD` instead of `MARGIN`.

## Verification

- `node Design/present/canvas/bundle.mjs`: **PASSED** (`10 modules, 126838 bytes; 25 files in manifest.json`).
- `node Design/present/canvas/check.mjs`: **PASSED** (`25` fixture cases + all doc examples).
- `node evals/visual-formats/extract_html_sequences.mjs`: **PASSED** (`21` sequences, `52` chunks extracted).

## For design

### Proposal: Element Removal Syntax in `html()` Parts (`spec.json`)
Currently, `html()` parts can append inside `#id` (`add(to: "c.p:#list", ...)`) and replace an existing `#id` in place, but cannot remove an element without hiding it via `display: none`.

Two options for `Design/present/canvas/spec.json`:
1. **Extend `clear()` to accept `#id` inside an HTML part (recommended — zero new function names):**
   ```oko
   clear(on: "c.p:#old_step")
   ```
   - Reuses `clear()` (already in `spec.json`), removes `shadow.getElementById("old_step")` if present, and reports an issue if `#old_step` is missing.
2. **Dedicated `remove(from: "c.p:#old_step")` function:**
   - Explicit for DOM removal, at the cost of adding one new top-level function to the prompt vocabulary.

No edits were made to `spec.json` or any prompt files.
