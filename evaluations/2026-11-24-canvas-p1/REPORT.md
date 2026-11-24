# Canvas P1 — Proof Open Items Closure

**Date:** 2026-11-24
**Branch:** `canvas-eng` (cut from `visual-formats-canvas` at `1a382324`)
**Machine & conditions:** Apple M5 MacBook Air, macOS 27.0.1, 60 Hz display, **Low Power Mode ON** (caps WebKit `requestAnimationFrame` to 30 Hz / ~33 ms). User was actively switching windows (`Claude`, `Chrome`) during the full suite run, causing focus-retention assertions in `test2` and `test3` to fail externally while all functional measurements completed.

## Summary of Changes

1. **Pointer-following click pass-through (`Tests/Stage/CanvasWebView/CanvasPanel.swift`)**
   - Switched default `passThrough` from `.transparentPixels` to `.outsideCanvases` (pointer-following over actual canvas rects).
   - Added `.scrollWheel` to global and local event monitors so scrolling over transparent panel margins passes through to the work window underneath.
   - **Measured (`test5ClicksAndKeys`):** Passed (`4.199 s`). In `outsideCanvases` mode, all 4 hit-test targets matched expectations (`canvas title bar` -> `panel`; `panel margin left`, `panel margin below`, `work window outside` -> `work window`), with `workWindowFrontmost: true` and `workWindowLosses: []`.

2. **Animated `add()` settle without full re-render (`Design/present/canvas/render.js`)**
   - Added `settleSoon()` on `Stage` and switched `htmlParts.build(..., () => this.settleSoon())` so `transitionend` only re-measures part rects/heights and redraws ink, instead of calling `this.render()` (`replaceChildren()`).
   - **Measured (`test4TransitionFrames`, task 51, 6 animated `add()` steps):** Both `measure` and `render` modes now produce identical step smoothness — `largestStepShare` **0.133–0.144** across all moving steps (`pageLongestMs`: 34–37 ms at 30 Hz Low Power Mode; `jsApplyMs`: 2–7 ms), down from the **0.22–0.25** visible jump in the proof baseline.

3. **Web view teardown & lifetime (`Tests/Stage/CanvasWebView/CanvasWebView.swift`)**
   - Updated `close()` to explicitly remove script message handlers from the named `"oko-canvas"` content world (`removeAllScriptMessageHandlers(from: world)`) and call `removeAllContentRuleLists()`.
   - **Measured (`test3MemoryAndWakeups`):**
     - `renderer loaded, no canvas`: `20.16 MB` WebContent (`37.03 MB` all WebKit), `0.95` idle wakeups/s.
     - `10 canvases, settled`: `98.42 MB` WebContent (`117.74 MB` all WebKit), `0.30` idle wakeups/s, `0.02%` CPU.
     - `after reset (no canvases)`: `102.09 MB` WebContent (`121.86 MB` all WebKit).
     - `30 s after closing the web view`: `100.86 MB` WebContent (`117.47 MB` all WebKit) — WebKit keeps a warm `WebContent` process cached for >30 s after teardown (earlier tests' `WebContent` processes did exit before `test3` began, leaving only `WebKit.GPU` at `13.92 MB`).
   - **Decision for P2:** Keep a single warm web view while canvases are open and tear it down after an idle timeout (rather than recreating per turn), since idle overhead is `0.30` wakeups/s and `reset()` does not shrink JS heap.

4. **Network isolation and speculative preconnect fix (`Design/present/canvas/html.js`, `Tests/Stage/CanvasWebView/CanvasWebView.swift`)**
   - **Root cause:** `safeDeclarations()` parsed inline CSS via `document.createElement('div').style` on the live document. In WebKit, parsing the `css-image-set` test case on a live document triggered a speculative TCP preconnect (`connected, sent nothing`) ~700 ms later even though the property was removed on the next line.
   - **Fix:** Parse inline CSS declarations in a cached inert document (`document.implementation.createHTMLDocument('')`) with no browsing context or network session. Added defense-in-depth `ProxyConfiguration` on `WKWebsiteDataStore.nonPersistent()` when `lockdown.ruleList` is enabled.
   - **Measured (`test6HostileCorpus`, targeted run on `css-image-set,html-img,script-inline`):**
     - `WebKit lockdown only, sanitizer bypassed`: `0` requests, `0` bare connections, `0` scripts.
     - `shipping: WebKit lockdown and sanitizer`: `0` requests, `0` bare connections, `0` scripts.
     - `sanitizer only, WebKit open`: `0` requests, `0` bare connections, `0` scripts.
     - `open: positive control`: `3` requests (`css-image-set`, `html-img`, `script-inline`), `1` script (`script-inline`).

5. **Keep Mermaid lazy + bundler re-export fix (`Design/present/canvas/bundle.mjs`)**
   - Added `export { ... } from './x.js'` re-export support to `bundle.mjs` (avoiding duplicate `const` declarations when a module both imports and re-exports the same symbol, as `html.js` does for `HTML_PART_BASE` from `html-base.js`).
   - **Measured (`test1ColdAndWarmFirstPart`):** Passed. Cold first part painted: `670.4 ms` (Low Power Mode; `rendererReadyMs`: `590 ms`, `firstPartJsMs`: `15 ms`). Warm median: `49.9–59.5 ms` (`js`: `3–5 ms`). Mermaid injected lazily once on first `diagram()` (`mermaidInjectionMs: [86]`, `0` injections for charts, cards, and HTML).

## What's Open

- Full unattended 6-test `native-canvas` run (without desktop window switching) and a real human click/scroll pass over canvas margins once P2 puts canvases into the app.
- Full 84-case `test6HostileCorpus` re-run after the `inertDoc` fix (targeted 3-case verification including the previously failing `css-image-set` passed with `0` requests/connections).

## For design

- None in P1. All changes stayed inside engineering-owned files (`render.js`, `html.js`, `bundle.mjs`, `Tests/Stage/CanvasWebView/`).
