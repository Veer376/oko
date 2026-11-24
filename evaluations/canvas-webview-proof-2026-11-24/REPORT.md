# Canvas in a WebKit web view: the proof, 2026-11-24

**Question.** Can native Oko draw a canvas body with the JS renderer in [Design/present/canvas](../../Design/present/canvas/README.md), inside a locked-down WebKit web view? We judge it against "What would change it" in [canvas.md](../../docs/oko-alive/canvas.md#how-native-oko-draws-it):
- a first part more than about a second late;
- too much memory;
- a web view that can't behave in a panel that never takes focus.

**Verdict: go.** None of the three holds:
- **Speed.** The first part paints 225–261 ms after the first canvas statement when nothing of WebKit is running yet. A warm one paints in 20–40 ms.
- **Memory.** WebContent uses 20–22 MB with the renderer loaded, and 95–100 MB with ten canvases on screen.
- **Focus.** The app in front kept the keyboard in every run kept here.
- **Security.** In WebKit's lockdown, 84 hostile cases made no HTTP request and ran no script.

Five things must be settled before shipping, listed at the end. The largest is that clicks beside a canvas don't reach the app underneath unless the panel steps aside on purpose.

## How it was measured

- **Machine.** Apple M5 MacBook Air, macOS 27.0.1, built-in display at 60 Hz (no ProMotion), not in Low Power Mode.
- **Host.** An opt-in suite inside a test copy of Oko: `scripts/test-integration.sh native-canvas`, code in [Tests/Stage/CanvasWebView](../../Tests/Stage/CanvasWebView/).
  - Recorded answers come from `evals/visual-formats/runs/2026-11-24-all51-html-sol`.
  - `OkoActionParser` parses each statement.
  - Canvas statements go to the web view.
  - A mark at a name, such as `ring(at: "atom.picture:#nucleus")`, is resolved by the page and drawn by the existing `StageOverlayController` and `StagePenRenderer`.
- **The app in front.** A disposable work window ([Tests/CanvasWorkWindow](../../Tests/CanvasWorkWindow/main.swift)) stands in for the app the user works in. It holds a focused text field and logs every activation change, key-window change, click and key press. The canvas panel stands over its right side.
- **The lockdown.** Each layer as [the README](../../Design/present/canvas/README.md#in-native-oko) asks:
  - The page's own JavaScript is off. The renderer and its libraries run as user scripts in their own content world (`oko-canvas`).
  - A content rule list blocks every load except the app's own page, stylesheets and fonts (`oko-canvas://app/`).
  - A content security policy goes out as a header and is repeated in [native.html](../../Design/present/canvas/native.html): `default-src 'none'; style-src oko-canvas: 'unsafe-inline'; font-src oko-canvas:`.
  - The data store is non-persistent, and navigations and new windows are refused.
- **The libraries are vendored locally, not loaded from jsDelivr.** [bundle.mjs](../../Design/present/canvas/bundle.mjs) fetches the classic builds of Mermaid 11.4.1, marked 12.0.2 and KaTeX 0.16.11 once. It checks them against pinned SHA-256 hashes and packs [native.js](../../Design/present/canvas/native.js) with everything it imports into one 123 KB script. Nothing in `Design/` was rewritten in Swift.
- **Injection.** marked and KaTeX go in with the page. Mermaid (2.5 MB) goes in when the first diagram asks for it.
- **Raw numbers** are in [results/](results/): `suite/` holds one run of every test plus the reruns of tests 3, 5 and 6, and `cold-repeats/` holds four fresh-process cold starts.

## 1. Time to the first part

"Cold" means WebKit had never run in the process. In that case, `canvas()` and the first part arrive at once, which is the worst case. "Painted" is when the page reports that the frame after the render has gone out.

| Case | First part painted after the first statement |
| --- | --- |
| Cold: the web view, page and renderer start from nothing | 225, 229, 236, 243, 261 ms in five fresh processes. One earlier run, the first launch right after a build, took 644 ms; its file was replaced by a rerun |
| A new web view, with WebKit already running in the process | 112–131 ms (3 per process, 5 processes) |
| Warm: a new answer's canvas and first part, in a web view kept from earlier | 20–40 ms for a chart, html, card or diagram (medians about 30). The web view's first diagram takes 100–125 ms, of which injecting Mermaid is 61–68 ms |
| At the recorded pace (test 2), statement to painted | 8–40 ms; 70 ms for the first diagram |

Where a cold start goes, in a typical run:
- making the web view: 43–67 ms;
- page loaded: 154–221 ms;
- renderer ready: 188–225 ms;
- first part painted: 225–261 ms.

The renderer's own `apply` takes 2–14 ms.

Timing doesn't matter much in practice. In the four recorded answers, the first part arrived 2.0–9.9 s after `canvas()` and 2.5–10.5 s after the first statement. If Oko starts the web view at the turn's first statement, the cold start is hidden. If it keeps one web view warm, the cold start never happens.

## 2. Memory

Each figure is a phys_footprint reading from macOS.

| State | WebContent | All of WebKit (+ GPU, networking) |
| --- | --- | --- |
| Renderer loaded, no canvas | 20.3 MB | 35.3 MB |
| 1 canvas (task 08, a chart) | 26.4 MB | 43.3 MB |
| 3 canvases (08, 21, 26) | 33.3 MB | 50.3 MB |
| 4 canvases (+ 47, the first diagram: Mermaid comes in) | 65.8 MB | 83.0 MB |
| 10 canvases (+ 51, 13, 23, 33, 40, 43) | 99.5 MB | 116.7 MB |
| Ten canvases after settling | 94.6 MB | 111.8 MB |
| Canvases cleared (`reset`) | 90.9 MB | 110.2 MB |
| 30 s after closing the web view | 102.7 MB, still running | 118.9 MB |

- Two earlier runs, replaced by this one, settled at 98 and 112 MB of WebContent.
- Mermaid's first diagram adds 30–40 MB. Each canvas after that adds about 2–12 MB.
- The GPU process holds 11–15 MB and networking 4–5 MB.
- Clearing the canvases gives back almost nothing.
- Closing the web view didn't end its WebContent process within 30 s. It held about 100 MB and woke about 4 times a second, more often than while it was drawing ten canvases. It isn't established whether WebKit's process cache or a reference the test still held kept it alive. The next web view in the same process never reused it.

## 3. Idle wakeups

These are per-second averages over 20 s, or 10 s with the animation; the ten canvases are the same ones as in section 2.

| State | WebContent wakeups/s (idle + interrupt) | GPU | CPU |
| --- | --- | --- | --- |
| Renderer loaded, no canvas | 1.4 + 2.4 | 0.4 + 0.5 | 0.03 % |
| Ten canvases on screen, nothing moving | 0.45 + 0.95 | 0.3 + 0.35 | 0.01 % |
| The same plus one infinitely spinning CSS animation | 1.6 + 3.1 | 2.0 + 2.4 | 0.04 % |
| After closing the web view (process still alive) | 4.0 + 6.8 | 2.2 + 4.0 | 0.09 % |

A canvas at rest costs next to nothing. The spinner's transform runs on the compositor, so even a model-written infinite animation stays cheap. The test host's own wakeups (Oko plus XCTest, 4–8 per second) didn't change with the web view.

## 4. Frames during `add()` transitions (task 51, bubble sort)

The display runs at 60 Hz; no ProMotion display was available. Each of the six `add()` calls was sampled for 900 ms:
- in the page, by `requestAnimationFrame`, along with each tile's position;
- in Oko, by a display link.

| Settle mode | Page frames per 900 ms | Dropped (page / Oko) | Largest one-frame step, as a share of the tile's move |
| --- | --- | --- | --- |
| `measure`: a settled transition only re-measures (native.js) | 55–56 | 0–1 / 0 | 0.07, once 0.12 next to a 35 ms frame |
| `render`: the viewer's way, a full re-render on `transitionend` | 55–56 | 0–1 / 0 | **0.22–0.25** |

A smooth 0.55 s ease moves a tile at most about 7% of its distance per frame. The viewer's way makes the tiles jump a quarter of their move in one frame, part-way through each swap.

The cause is that `render.js` rebuilds every canvas when any transition ends. In this answer, the border-colour fade ends at 0.25 s while the 0.55 s slide is still running. The rebuild moves the part's node, and WebKit cancels the slide.

native.js avoids this by re-measuring only. The viewer would gain the same fix.

## 5. Focus and clicks

**Keyboard focus.** In every kept run, the work window stayed active and key throughout. That covers all six tests and the four cold repeats. The test host never became active, and the panel never became key.

In two earlier runs, since replaced, the work window lost focus. The focus watcher only saw one of them: Chrome had been activated from outside the test at that moment, and the test host never became active. The watcher wasn't yet installed for the other.

**Clicks beside the panel.** The panel is wider and taller than its canvas: it keeps a transparent margin for the shadow and the gaps between canvases. I asked the window server which window a mouse-down at four points would hit (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`):

| Point | AppKit's default (transparent pixels) | Pointer-following panel |
| --- | --- | --- |
| Canvas title bar | panel | panel |
| Panel margin left of the canvas | **panel** | work window |
| Panel margin below the canvas | **panel** | work window |
| Work window outside the panel | work window | work window |

In the pointer-following mode, the panel ignores the mouse unless the pointer is over a canvas the page reported. Without that, AppKit's pass-through on transparent pixels doesn't hold for a transparent web view, and the margins swallow clicks.

Real clicks were not made: computer-use access to the work window was declined this session. The test can wait for real ones: `OKO_CANVAS_PROOF_CLICK_WAIT=120`. One person-run pass should confirm the window server's answer and that typing still reaches the work window after clicking the canvas.

## 6. Hostile canvas text

The corpus is [hostile.json](../../Design/present/canvas/fixtures/hostile.json), 84 cases. It covers:
- outside `url()`, `image-set()`, `image()` and `@import`, including CSS escapes such as `u\72l(`;
- `@font-face`, custom properties, `@media`, `@supports` and `@keyframes`;
- images, links, iframes, objects, media and `<base>`;
- SVG `<image>`, `<use>`, `feImage` and `<animate attributeName="href">`, including a trailing space, upper case and `xlink:href`;
- inline scripts, event handlers and `javascript:` URLs;
- `<noscript>` re-parse and mutation-XSS tricks;
- Mermaid HTML labels, clicks and `themeCSS`;
- KaTeX `\href` and `\includegraphics`.

Every outside URL points at a local recorder. Every script, if it ran, would mark the page, fetch from the recorder and post to a page-world probe.

| Configuration | Cases that made a request | Cases that ran script | Navigations refused | Blocked by the policy |
| --- | --- | --- | --- | --- |
| Open: positive control, no lockdown, no sanitizer | 51 (61 requests) | 11 | 6 | – |
| WebKit lockdown only, sanitizer bypassed | 0 HTTP requests | 0 | 2 | 104 |
| Shipping: WebKit lockdown and sanitizer | 0 HTTP requests | 0 | 0 | 4 |
| Sanitizer only, WebKit open | 1: a Mermaid HTML label's `<img>` | 0 | 0 | – |

**WebKit's lockdown alone stopped every HTTP request and every script** in three full runs. That includes the Mermaid label image, which the html.js sanitizer never sees because Mermaid writes it. The sanitizer is a real second layer, but it doesn't cover diagrams.

**Open item: a bare connection.** In three full runs, the recorder once accepted a TCP connection over which nothing was sent: no HTTP request, no bytes.
- It came during a locked configuration, about half a second into one CSS case.
- It came only after another configuration had already run the whole corpus in the same process.
- It never came in a fresh process's first locked configuration, in single cases, in an 8-case subset, or with the recorder alone.

The likely source is WebKit's shared networking process opening a connection to a host it had already seen. No content leaves. But a connection to a model-chosen host would reveal the user's address and timing, so this needs closing before shipping. One way would be to give each turn's web view its own networking session and confirm the connection stops.

## Before shipping

1. **Clicks.** Use the pointer-following panel, or one panel per canvas sized to it. Then confirm once with real clicks.
2. **Settle without re-rendering.** native.js already only re-measures. The viewer's `render.js` should do the same, or its animated `add()`s jump in WebKit.
3. **The web view's lifetime.** Keep one web view for the app and clear it between turns. A closed web view's ~100 MB process outlived it by at least 30 s, and a new web view didn't reuse it. Find out what held it before relying on "close it when idle".
4. **The bare connection.** Find what opens it and stop it.
5. **Mermaid's cost.** The first diagram adds 30–40 MB and about 65 ms. Injecting it only when a diagram arrives keeps it out of the cold start; keep doing that.

## Limits of this proof

- The display was 60 Hz only.
- The host was a Debug test copy of Oko under XCTest, not a signed Release build, and the timings exclude Oko's own launch.
- Everything ran on one Mac.
- Debug-only shortcuts that a shipping build would replace:
  - the WebContent process id comes from `_webProcessIdentifier`;
  - the transparent background uses the `drawsBackground` key;
  - WebKit's processes are found with `responsibility_get_pid_responsible_for_pid`.
- A snapshot of the transparent web view came back blank. So the pen marks' placement is shown by numbers, not pictures: every name resolved, and each mark's corner landed within 0.0001 pt of the rect the page reported. The overlay's 12/1000 minimum mark size widens marks under about 15 pt.
- Only these numbers are measured; nothing here estimates.

## Rerun

Quit your own Oko first; the suite runs in a test copy.

```sh
COMPANION_TEST_DERIVED_DATA=<a new folder> OKO_CUA_BUILD_DIR=<a verified ComputerUse/build/native> \
OKO_CANVAS_PROOF_RESULT=<absolute folder> scripts/test-integration.sh native-canvas
```

- `OKO_CANVAS_PROOF_ONLY=test6HostileCorpus` runs one test.
- `OKO_CANVAS_PROOF_CASES=a,b` runs only those hostile cases.
- `OKO_CANVAS_PROOF_CLICK_WAIT=120` waits for real clicks.
