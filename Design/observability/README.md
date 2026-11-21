# Observability study

Open `/observability/` on the [design preview](../README.md). This study is slice 1 of the [dashboard plan](../../docs/diagnostics/DASHBOARD_PLAN.md): the Overview, Turns and Turn screens, drawn over made-up turns before anything is built in the [Diagnostics Viewer](../../DeveloperTools/DiagnosticsViewer/README.md). Nothing here reads real diagnostics or real prices.

## What to review

| Screen | Route | What it answers |
|---|---|---|
| Overview | `#/` | How Oko is doing: headline numbers, turns worth a look, every turn on one chart, where time and cost go, daily trends with a build marker. |
| Turns | `#/turns` | Every turn, sortable, with filters (slow, expensive, stopped or failed, commands, web search, missing evidence) and search over questions still retained. |
| Turn | `#/turn/<id>` | One turn: the timeline from key-down, a card per model call, what happened in order, and the evidence check. |

The **Study** panel at the bottom is not part of the dashboard. It turns on a running turn (the live strip), an empty period, and links to each scenario: text answer, command with consent, web search, three model calls, stopped, missing evidence, cache miss and failed. The header's **Hide text** is part of the dashboard: it removes questions, answers, commands and search queries for screen sharing.

## Files

| File | Owns |
|---|---|
| [data.js](data.js) | Made-up turn records in the shape the viewer server will build (documented at the top), the study's made-up prices and builds. |
| [model.js](model.js) | Everything derived: timeline segments, stage times, cost, usual times, why-chips, summaries. Pure functions, written to be reused by the viewer. |
| [charts.js](charts.js) | The tooltip and chart pieces: timeline, segmented bar, bar list, scatter, trend. |
| [app.js](app.js) | Routing, the three screens, filters and the study panel. |
| [observability.css](observability.css) | Layout and the stage colours. Surfaces and ink come from `oko.css`; icons from `icons/`. |

## Decisions made while drawing

- **Usual times** compare a turn with turns of the same kind (answer only, with web search, with commands) on the same build, from at least four such turns. Mixing builds made a fast new turn look slow against the old build. A model call is compared with the same call in similar turns, so call 2 is compared with other second calls.
- **A stage is slow** at more than twice its usual time and at least 0.5 s longer. Each why-chip names the stage, its time and the usual time. Waiting for consent is the person's time and gets its own amber chip.
- **"Worth a look"** ranks by the most serious reason first: failures, missing evidence, slowness by how long the turn took, then waits and cost.
- **Colour means a stage, nothing else.** Voice, Oko on the Mac, uploading, three blue steps for OpenAI (accepting, thinking, writing), web search and amber for waiting on you. Every other chart is monochrome ink, so colour always means the same thing. Every pair of neighbouring stage colours passes the dataviz validator's colour-blind checks in light and dark, against `#FFFFFF` and `#0D0D0E`. Labels never wear a stage colour; light fills carry their names in the legend and tooltips.
- **Text expires.** Turns older than 24 hours show their shape and time instead of their question, as the real dashboard will.
- **Evidence folds away** when nothing is missing. Missing events lead with their likely cause.

## Checked

In the in-app browser at 1280 and 390 pixels, light and dark: every screen and scenario renders without console errors or sideways scrolling, keyboard focus stays on the control after it redraws, and **Hide text** leaves no question, answer, command or query on the page. Charts redraw on resize. Not checked: screen readers beyond labels and live regions, and real diagnostics, which arrive in slice 3.
