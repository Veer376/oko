# Canvas Round 2 — Item 2 (P3 Verification, Before/After Screenshot Diff & HTML Text Accounting)

Date: 2026-11-24
Branch: `canvas-eng`

## 1. Fixed `test-html-browser.js` Transition Timing

`Design/present/canvas/test-html-browser.js` previously read `getComputedStyle()` immediately after `parts.build()`, while the base stylesheet's CSS transitions were still interpolating from the previous chunk's values (causing `add1-beats-inline-and-c0` and `add2-low-specificity-beats-add1-high-specificity` to fail in both Chromium and WebKit).

- Added `waitForTransitions(shadowRoot)` (waits two animation frames, awaits `Promise.allSettled(shadowRoot.getAnimations().map(a => a.finished))`, and one final frame) before asserting computed styles.
- Verified with `node evals/visual-formats/check_p3.mjs --out /tmp/oko-canvas-p3-diff`:
  - **Chromium**: **6/6** unit checks passed (`add1-beats-inline-and-c0`, `add2-low-specificity-beats-add1-high-specificity`, `keyframes-in-add-layer`, `nested-id-replaces-in-place`, `empty-wrapper-pruned`, `transitionend-fires-on-add`), **21/21** recorded sequences replayed with 0 failures and 0 duplicate IDs.
  - **WebKit**: **6/6** unit checks passed, **21/21** recorded sequences replayed with 0 failures and 0 duplicate IDs.

## 2. Before-P3 vs After-P3 Screenshot Comparison (All 21 Recorded Sequences)

Rendered all 21 recorded `html()` + `add()` sequences (`52` chunks total) step-by-step to their settled final state using the pre-P3 `HtmlParts` engine (commit `c0a2c9b6`: unlayered CSS + top-level `#id` replacement only) versus the post-P3 `HtmlParts` engine (cascade layers `@layer base, cN, ..., c1, c0` + nested `#id` replacement and empty-wrapper pruning) in both Chromium and WebKit, and diffed every screenshot pair with Pillow (`channel_tol = 8`):

| Engine | Sequences Compared | Changed Screenshots | Max Pixel Diff | Size Mismatches |
| --- | ---: | ---: | ---: | ---: |
| Chromium | 21 | 0 / 21 | 0.000% | 0 |
| WebKit | 21 | 0 / 21 | 0.000% | 0 |

Result: **Zero regressions** across all 21 recorded `html()`/`add()` sequences in both Chromium and WebKit.

## 3. Accounting for 21 Sequences / 52 Chunks vs 57 HTML Texts

Audited every answer JSON across all 5 directories under `evals/visual-formats/runs/`:

| Run Directory | `html()` | `add()` to `html()` | Extracted Chunks | HTML-bearing `add()` to `card()` | Notes |
| --- | ---: | ---: | ---: | ---: | --- |
| `2026-11-24-all51-html-sol` | 5 | 11 | 16 (5 seq) | 0 | Included in `extract_html_sequences.mjs` |
| `2026-11-24-baseline2-html-vs-mermaid` | 16 | 20 | 36 (16 seq) | 0 | Included in `extract_html_sequences.mjs` |
| `2026-11-24-words-md-vs-html` (`mermaid-html`) | 0 | 0 | 0 | 5 | Left out: targets `card()`, not `html()` |
| `2026-11-24-baseline-sol` / `baseline2-sol` | 0 | 0 | 0 | 0 | No HTML statements |
| **Total** | **21** | **31** | **52** | **5** | **52 + 5 = 57** |

- **Why the 5 texts are left out of `extract_html_sequences.mjs`:** Those 5 chunks are `add()` statements in `2026-11-24-words-md-vs-html` (format `mermaid-html`) that append HTML markup into **`card()`** parts rather than `html()` parts:
  1. `04-mermaid-html-1.json` → `add(to: "brew.recipe", ...)` (×2)
  2. `36-mermaid-html-1.json` → `add(to: "crash.cause", ...)` (×1)
  3. `47-mermaid-html-1.json` → `add(to: "sort.merges", ...)` (×2)
- Cards in `mermaid-html` render through `render.js` (`sanitizeHtml` inside a card node), not through `HtmlParts` (`html.js` cascade layers / `#id` replacement), so `extract_html_sequences.mjs` intentionally scopes to `html()` + `add()`-to-`html()` sequences (0 `html()` or `add()`-to-`html()` statements were skipped due to parse or validation errors).
