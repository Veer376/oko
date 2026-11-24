# Canvas Round 2 — Item 6 (P5.1): Chromium vs WebKit Specimens & Viewer Screenshot Diff

Date: 2026-11-24
Branch: `canvas-eng`

## What Changed

Added a single repeatable cross-engine verification script, `evals/visual-formats/check_engines.mjs`, that:
1. Launches `evals/visual-formats/serve.py` on an ephemeral localhost port.
2. Opens the specimens page (`Design/present/canvas/index.html`) in both headless **Chromium** and **WebKit** (auto-discovering installed Playwright and cached browser binaries under `~/Library/Caches/ms-playwright`), waits for fonts, Mermaid diagrams, and transitions to settle, and captures every `.specimen .frame`.
3. Opens the eval viewer (`evals/visual-formats/viewer/#run=...&task=...&mode=html&repeat=1&zoom=canvases`) across 8 representative recorded answers from `2026-11-24-all51-html-sol` (covering all 5 `html()` answers plus card, diagram, and screen-mark answers), jumps to the settled end state (`#toEnd`), and captures `#stages` in both engines.
4. Computes per-screenshot pixel differences (`channel_tol = 8`) and dimension mismatches with Pillow (`PIL.ImageChops.difference`), writing `report.json` and diff PNGs into `--out`.

## Measured Results (`node evals/visual-formats/check_engines.mjs --out /tmp/oko-canvas-engines-diff`)

### Specimens (`Design/present/canvas/index.html` — 11 / 11 captured)

- **Size mismatches:** `0 / 11` (Chromium and WebKit matched to the exact pixel: `[1100, 688]` / `[1100, 689]`).
- **Max pixel diff:** `4.846%` (Mermaid diagrams specimen `07`, from SVG/font anti-aliasing differences between Skia and CoreGraphics).

| Specimen | Diff % | Chromium Size | WebKit Size |
| --- | ---: | --- | --- |
| `00-cards-stacked-markdown-classes-and-tones` | 2.324% | 1100×688 | 1100×688 |
| `01-a-diagram-placed-cards-circles-arrows-by-name` | 1.279% | 1100×688 | 1100×688 |
| `02-charts-rows-by-name-levels-and-ranges` | 1.442% | 1100×688 | 1100×688 |
| `03-screen-marks-and-arrows-from-a-canvas-to-the-screen` | 2.048% | 1100×688 | 1100×688 |
| `04-several-canvases-linked` | 1.465% | 1100×688 | 1100×688 |
| `05-what-oko-reports` | 0.993% | 1100×688 | 1100×688 |
| `06-html-parts-html-format-...` | 1.369% | 1100×689 | 1100×689 |
| `07-diagrams-mermaid-format-...` | 4.846% | 1100×688 | 1100×688 |
| `08-prompt-example-chart` | 1.011% | 1100×688 | 1100×688 |
| `09-prompt-example-2` | 0.979% | 1100×689 | 1100×689 |
| `10-prompt-example-3` | 1.168% | 1100×688 | 1100×688 |

### Eval Viewer (`evals/visual-formats/viewer/` — 8 / 8 captured, 0 page errors)

| Answer (`2026-11-24-all51-html-sol`) | Diff % | Chromium Size | WebKit Size | Page Errors (C / W) |
| --- | ---: | --- | --- | --- |
| `05-html-1.json` | 5.715% | 808×754 | 808×752 | 0 / 0 |
| `18-html-1.json` | 2.364% | 808×754 | 808×752 | 0 / 0 |
| `19-html-1.json` | 72.028% | 808×754 | 808×752 | 0 / 0 |
| `21-html-1.json` | 6.353% | 808×754 | 808×752 | 0 / 0 |
| `26-html-1.json` | 3.936% | 808×754 | 808×752 | 0 / 0 |
| `33-html-1.json` | 5.015% | 808×754 | 808×752 | 0 / 0 |
| `41-html-1.json` | 7.610% | 808×754 | 808×752 | 0 / 0 |
| `51-html-1.json` | 1.817% | 808×754 | 808×752 | 0 / 0 |

### Notable Cross-Engine Observation

- Every viewer stage is 2 px taller in Chromium (`808×754`) than WebKit (`808×752`) due to slight header/control line-height differences in the viewer chrome.
- `19-html-1.json` showed a `72.028%` pixel difference between Chromium and WebKit (while the other 7 answers were `1.8%`–`7.6%`), indicating a genuine layout/zoom or CSS rendering divergence on task 19 that the diff script surfaces automatically via `/tmp/oko-canvas-engines-diff/viewer/2026-11-24-all51-html-sol__19-html-1.diff.png`.
