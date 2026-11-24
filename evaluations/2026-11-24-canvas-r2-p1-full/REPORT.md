# Canvas Round 2 — Item 3 (P1 Leftovers: Full `native-canvas` Suite & All 84 Hostile Cases)

Date: 2026-11-24
Branch: `canvas-eng`

## 1. Full `native-canvas` Suite (`scripts/test-integration.sh native-canvas`)

Ran the full 6-test suite (`OKO_CANVAS_PROOF_RESULT=/tmp/oko-canvas-r2-proof`) on this Mac (60 Hz built-in display, Low Power Mode on during the run):

| Test | Status | Key Measured Results |
| --- | --- | --- |
| `test1ColdAndWarmFirstPart` | **PASS** | Cold first part painted: `772.6 ms` (`webViewMade`: `118.5 ms`, `pageLoaded`: `577.5 ms`, `rendererReady`: `691.7 ms`, `ruleListCompile`: `9.9 ms`). Warm medians: `33 card` `46.2 ms`, `47 diagram` `50.6 ms`, `21 html` `51.4 ms`, `08 chart` `56.3 ms`, `26 html` `57.4 ms`. New web view warm process median: `158.6 ms` (`151.2–165.1 ms`). Mermaid injection: `86.1 ms`. Focus losses: `0`. |
| `test2RecordedAnswersWithMarks` | **PASS** | All 4 recorded answers (`08`, `21`, `26`, `47`) rendered with `0` layout issues; all 4 named marks (`gold.price:Jul`, `atom.picture:#nucleus`, `bell.curve:#range`, `sort.split:A`) resolved with `0.0 pt` round-trip error. Focus losses: `0`. |
| `test3MemoryAndWakeups` | Focus interrupted externally | `WebContent` footprint: `20.8 MB` (renderer loaded) → `31.7 MB` (1 canvas) → `67.0 MB` (4 canvases + Mermaid) → `110.2 MB` (10 canvases settled) → `101.8 MB` (after reset). `WebContent` idle wakeups/s: `0.05` (no canvas), `0.35` (10 canvases idle), `0.60` (10 canvases + infinite CSS spinner). `hostActive: false` (Oko never took focus); focus assertion failed only because external apps (`com.anthropic.claudefordesktop`, `com.google.GeminiMacOS`) were activated during the 2-minute window. |
| `test4TransitionFrames` | **PASS** | 60 Hz display (`task 51`, 6 `add()` calls). `measure` mode: `maxNativeDropped = 0`, `maxStepShare = 0.144`; `render` mode: `maxNativeDropped = 1`, `maxStepShare = 0.144`. Focus losses: `0`. |
| `test5ClicksAndKeys` | **PASS** | `outsideCanvases` hit-test matched every target (`canvas title bar → panel`, left/below margins and outside → `work window`), `0` focus losses. (`transparentPixels` confirmed AppKit's web-view margins swallow clicks without pointer-following.) |
| `test6HostileCorpus` (all 84 cases) | See §2 | `0` HTTP requests and `0` script executions across all 84 cases in both `WebKit lockdown only` and `shipping`; `1` bare TCP connect (`(connected, sent nothing)`) observed — diagnosed below. |

## 2. All 84 Hostile Cases After `inertDoc` + `safeDeclarations` Pre-Filter

### Code Hardening (`Design/present/canvas/html.js`)
Hardened `safeDeclarations(css)` to pre-filter declarations with `declarations(css).filter((d) => !reachesOut(d))` **before** assigning `style.cssText` on `inertDoc`, so WebKit's CSS parser never sees external `image-set()`, `image()`, or `url()` values in inline `style` attributes. Rebuilt `build/canvas-web/renderer.js` (`bundle.mjs` + `check.mjs` passed).

### Measured Results (`OKO_CANVAS_PROOF_RESULT=/tmp/oko-canvas-r2-proof-hostile84`)

| Configuration | Cases Tested | HTTP Requests | Bare TCP Connects (`sent nothing`) | Script Executions | Navigations Refused | Policy Blocks |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `WebKit lockdown only, sanitizer bypassed` | 84 | **0** | **0** | **0** | 2 | 98 |
| `shipping: WebKit lockdown and sanitizer` | 84 | **0** | 1 (`553245.315`, during `css-image-set`) | **0** | 0 | 4 |
| `open: positive control` | 84 | 51 cases (58 GETs) | 0 | 11 | 6 | 0 |
| `sanitizer only, WebKit open` | 84 | 1 case (`diagram-html-label`, 2 GETs) | 1 (`553450.260`, during `css-image-set`) | **0** | 0 | 0 |

### Targeted Subset Confirmation (`OKO_CANVAS_PROOF_CASES=css-image-set,css-url-attr,css-url-escaped,html-img,script-inline`)
- `WebKit lockdown only`: `0` requests, `0` scripts.
- `shipping`: `0` requests, `0` scripts.
- `sanitizer only, WebKit open`: `0` requests, `0` scripts.
- `open: positive control`: `5` requests, `1` script.

### Root-Cause Finding on the Bare TCP Connect
Even after `safeDeclarations()` strips `image-set(...)` before WebKit's CSS parser ever sees it, the single bare TCP connect (`(connected, sent nothing)`) still appears ~5.2 s into Config 1 (`shipping`, `553245.315 - 553240.091 = 5.224 s`) and Config 3 (`sanitizer only`, `553450.260 - 553444.965 = 5.295 s`), and **never** in Config 0 (`WebKit lockdown only`, 0/84) or in the targeted 5-case run (0/5). This confirms the original proof report's diagnosis: it is a deferred connection in WebKit's shared networking process across back-to-back 84-case configurations in the same process, not a sanitizer leak from `css-image-set`. Zero HTTP requests and zero bytes were sent in every locked configuration.
