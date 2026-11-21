# Agent observability dashboard: plan

**Status:** November 21, 2026. All 8 slices are built and verified: design study in [Design/observability/](../../Design/observability/README.md), server turn records and text endpoints, Turns and Turn screens, public `gpt-` model recording and API-equivalent cost (`pricing.json`), Slice 5 Swift recording gaps with evidence-contract tests, the Slice 6 Overview screen and culprits, the Slice 7 live running-turn strip with 3-second auto-refresh, and the Slice 8 90-day/32 MiB turn ledger, Benchmark source import, and side-by-side Compare screen. The dashboard replaces the interaction screens of the [Diagnostics Viewer](../../DeveloperTools/DiagnosticsViewer/README.md); the measurement rules in [AGENT_OBSERVABILITY.md](AGENT_OBSERVABILITY.md) still apply.

## What it is for

Picture this: you use Oko for an afternoon and one answer took 14 seconds. You want to open the dashboard and see that turn, then see where the 14 seconds went, what the agent did, what it cost, and whether that turn was unusual or Oko is always like that.

The dashboard answers five questions, in this order:

1. **How is Oko doing lately?** Time to the first word, total time, cost per turn and failures, over a day or a week.
2. **Which turns were slow or expensive?** Every turn on one chart, with the outliers you can click.
3. **Where did this turn's time go?** One timeline from key-down to the last spoken word: voice, preparation, each model call, each command and search, the answer and speech.
4. **Where did this turn's cost go?** Tokens per model call, fresh against cached, and what made the request big: screenshots, instructions, history or command output.
5. **What did the agent actually do?** The question, each step's text, the commands with their output, the web searches, the answer and the actions Oko took on the Mac.

A sixth question comes after those work: **did a change help?** Compare two builds or two periods.

## What's wrong today

Checked on this Mac on November 20 against the real diagnostics folder.

**The viewer hides real turns.**
- It reads only the five newest journal files. Oko writes one file per launch, and 33 of the 75 launches on disk are test hosts with three events or fewer. So the newest five are mostly empty, and a morning of real use drops out of the list.
- Almost every live row is titled "Oko interaction", with no duration and the status "Unknown". Rows can't be told apart without opening each one.
- The list mixes your turns with 25 Computer Use fixture traces from November 4.

**It can't explain time or cost.**
- Model calls sit behind a collapsed "recorded model requests" line, as text, not a timeline.
- There is no cost anywhere, no view across turns, and no way to find outliers.
- The model is recorded as `openai-native` for gpt-6.2-sol, because the allowlist in [HarnessTurnDiagnostics](../../Sources/Agent/Harness/HarnessTurnDiagnostics.swift) only knows `gpt-6-luna`, `gpt-6-sol` and `gpt-6-astra`. Without the model, a turn can't be priced.

**History is short.**
- The metadata journal keeps seven days or 16 MiB, and captured text keeps 24 hours. The size limit comes first: November 20 wrote 6.8 MiB, so 16 MiB holds about 2.4 days. 41% of those bytes came from test runs, which write into the same journal.
- UI state, `audioSent` and notch layout events are 35% of the journal's bytes. They fill the 16 MiB budget faster than agent events do.

**What already exists and is good.** The data is better than the viewer suggests:

| Recorded today | Event |
|---|---|
| Each model call: connect, OpenAI's `response.created`, first text and finish, all in milliseconds from the call's start | `harnessModelCall` |
| Each call's tokens: input, cached, cache write, output, reasoning | `harnessModelCall` |
| Each call's request: bytes, images, history items, tool results, socket or HTTP, reused connection, retries | `harnessModelCall` |
| The turn: outcome, last stage, preparation time, first answer, tokens, images sent with pixel size | `turnSummary` |
| Commands: consent asked and answered, process started and ended, exit code, duration | `harnessConsent*`, `harnessCommand*` |
| Screen capture time (about 240 ms) | `sceneCapture*` |
| Mac actions: open, insert, copy, with their result | `open`, `insertHere`, `copyToClipboard` |
| Voice and speech milestones: key down and up, mic ready, transcription done, first audio, playback end | voice and speech events |
| The question, the transcript and the final answer, for 24 hours | content capture |

All app events in one launch share one monotonic clock (`elapsedMilliseconds`), so a timeline across voice, model calls and speech is exact within a launch.

**Are events missing?** Slice 2's evidence check says no. Your 97 turns since November 19, 16:07, all have the events their kind should have: 92 completed and 5 stopped. Three more questions looked like turns that never ran; they were steering, asked while another turn was running, and Oko folds them into that turn. No records were lost to retention or while writing. The gaps are **fields that are never recorded**, listed under slice 5, and the check now runs on every turn, so a future gap shows on the turn itself.

## Cost: what can be known

Oko signs in with ChatGPT. Its requests count against the person's ChatGPT plan, not an API bill, so there is no per-request charge to fetch. OpenAI's usage and cost reports cover API-key organizations, which Oko's turns are not part of.

So the dashboard shows the **API-equivalent cost**: what the same tokens would cost at OpenAI's published API prices. It's the right number for comparing turns and builds, and it's labelled as such.

```
fresh input = input − cached − cache write
cost = fresh input × input price
     + cached × input price × read rate        (0.05 for gpt-6.2-sol)
     + cache write × input price × write rate  (1.25 for the 30-minute cache)
     + output × output price                   (reasoning is already part of output)
```

- **Prices** live in one checked-in file, with the source link and the date they were checked, per model. A model missing from the file shows cost as unknown, never zero.
- **Plan usage** is a separate question: Codex shows how much of the plan window is used. Slice 5 checks whether Oko's route reports it; if it does, each turn shows its share.

## The screens

Three levels, each one click deeper. Light by default with dark supported, Oko's tokens, and plain SVG charts in the style of the [benchmark dashboard](../oko-harness/benchmark/results/2026-11-20-harness-updated/comparison/dashboard.html).

### 1. Overview

A period picker (today, 7 days, since a build) and a source picker: **My use** by default, **Benchmark**, and **Tests** hidden unless asked for.

- **Headline:** turns, median and 90th-percentile time to the first word, median total time, API-equivalent cost per turn and in total, failed or stopped turns, turns with missing evidence.
- **Every turn on one chart:** a dot per turn, time across, cost up. Colour shows the outcome. The five slowest and five costliest are labelled. Clicking a dot opens the turn.
- **Where the time goes:** one bar per kind of turn, split into the median of each stage (listed under the turn page). It shows which stage dominates, such as uploading or reading the request.
- **Where the cost goes:** fresh, cached, cache-write and output tokens, and what the input was made of (screenshots, instructions, history, command output).
- **Trend:** the daily median first word and cost per turn, with a mark where a new build was installed.

### 2. Turns

A table, newest first. Each row shows:
- the first words of the question, or "text expired" after 24 hours;
- voice or typed, the time;
- first word, total, model calls, commands and searches;
- tokens, cached share, cost;
- outcome, and an evidence badge.

Sort by any column. Filters: slow, expensive, failed or stopped, has commands, has web search, missing evidence. Search covers the question text while it's retained.

**Why-chips** sit on unusual rows, so the culprit shows before you open the turn:
- *Upload slow: 3.1 MB, 9 images*;
- *Cache miss: 0% cached*;
- *Command waited 6 s for consent*;
- *Model call 3 of 3*.

A chip appears when one stage takes more than twice its usual time and at least 500 ms longer. "Usual" means the median for turns of the same kind (answer only, with web search, or with commands) on the same build, from at least four such turns; a model call is compared with the same call in similar turns. There's no hidden scoring: each chip names the stage, its time and the usual time.

### 3. Turn

The page that explains one turn.

**Header:** the question and the answer, outcome, first word, total, cost, tokens and cached share, model and effort, build.

**Timeline**, from key-down to the end of speech, on one time axis:

| Row | Segments |
|---|---|
| Voice | key held (the person's time, never counted as slowness), transcription finishing |
| Preparation | screen capture, image encoding, building the request |
| Model call 1, 2, … | connecting · uploading · OpenAI accepting · reading and thinking · writing, with any web search marked inside the call |
| Command | waiting for consent · running |
| Answer | shown on screen, Mac actions (open, insert, copy) |
| Speech | preparing speech · first audio · playing |

- The **critical path** (the chain that decided the total) is drawn solid and everything else lighter.
- A gap no event explains is drawn as *unaccounted 320 ms*, not hidden.
- Hovering shows exact milliseconds, and clicking a segment opens its details.

**Steps:** one card per model call with:
- what it sent: bytes split into instructions, history, screenshots and command output, and how many images;
- tokens: fresh, cached, cache write, output and reasoning, plus cost;
- transport: socket or HTTP, reused or new, retries;
- what came back: text, a command, a web search;
- **against usual:** each segment next to its median for this kind of turn.

**Transcript:** what happened, in order. The question → the screenshot's size (never the image) → each step's text → each command, its exit code and output → each search query → the answer → Mac actions and their results. Captured text expires after 24 hours; the timing and counts stay for the journal's seven days.

**Evidence:** the events this kind of turn should have, ticked or missing. A missing one says which of four causes is likely:
- never recorded on this code path;
- dropped (writer health was above zero);
- removed by retention;
- the app quit mid-turn (the launch has no clean stop).

The raw events sit behind a disclosure, with copy.

### Live

While a turn runs, a thin strip at the top shows its stage, elapsed time and current step. The new turn appears in the list when it ends. Polling continues as today, about every three seconds while visible.

## How it is built

```
Oko app (Swift)                     Diagnostics Viewer server (Node, localhost only)          Browser
───────────────                     ────────────────────────────────────────────────          ───────
events-*.jsonl  (7 days) ─┐
                          ├─ journal index ─ turn projection ─ evidence check ─┐
status.json  (health)  ───┘   all launches    one record per turn             ├─ /api/turns     ─ Overview, Turns
                                                    │                          ├─ /api/turns/:id ─ Turn page
sessions/*/text.jsonl (24 h) ─ content (authenticated, per turn) ──────────────┘   /api/turns/:id/content
pricing.json (checked in) ─── cost ──────────────────┘
```

- **Keep the server, replace the client.** The viewer's server already does the hard, safe parts: localhost only, a per-process login, read-only, bounded reads, no symlinks, and content behind its own endpoint. The React client's interaction screens are what get replaced. API Explorer and Evaluations stay as secondary items for Computer Use; the November 4 fixture traces move under Evaluations.
- **The turn record is the core.** One normalized object per interaction, built from events by `interactionID`: identity, source, kind, one-clock segments, calls, tools, tokens, cost, outcome and evidence. Every screen reads it. Unit tests pin it with fixture journals.
- **Read every retained launch.** Drop the five-file cap; index files incrementally by size and modification time. All 21,500 events on disk today (9.8 MB) parse in about 50 ms.
- **Anchor the clock.** A harness run starts at `turnSummary`'s time minus its duration; a call starts at the run start plus `startedAtTurnMS`; each call's segments are offsets from there.
- **Design first.** The screens are drawn as a study in `Design/observability/` with made-up turn records of the real shape, checked at desktop and narrow widths in both themes, then ported to the client.

## Slices

Each slice ends usable. Stop after slice 4 and use the dashboard for a week before building more.

### Slice 1: design study

Overview, Turns and Turn page in `Design/observability/`, using made-up turn records for a text answer, a command with consent, a web search, a two-call turn, a stopped turn and one with missing evidence.

**Done when:** you have reviewed it at desktop and narrow widths in light and dark, and keyboard focus works on every control.

Drawn on November 20: all six scenarios plus a cache miss and a failed turn, checked at 1280 and 390 pixels in both themes. Decisions made while drawing are in the [study's README](../../Design/observability/README.md#decisions-made-while-drawing). Waiting on your review.

### Slice 2: turn records and the evidence check

1. A journal index over all retained launches, without the five-file cap.
2. The turn projection and its evidence contract: the events each kind of turn must have, with the four causes of a gap.
3. A one-off report over the last seven days: turns by kind, gaps by event, and the share of bytes per event name.

**Done when:** fixture journals cover each kind of turn and each cause of a gap, `npm run check` passes, and the report has run on this Mac's real journal.

Built on November 20 in the [viewer's server](../../DeveloperTools/DiagnosticsViewer/README.md#turn-records-and-the-journal-report): `journal.ts`, `turns.ts`, `report.ts`, the `/api/turns` endpoints and `npm run report`. `npm run check` passes with nine new tests over fixture journals. On this Mac's journal, all 85 launches index in about 80 ms and 5 ms once cached. They hold 97 of your turns: 68 spoken and 29 typed, 53 answers, 22 with web search and 22 with commands. 294 more turns came from tests and stay separate.

What the real journal showed:
- **No build per launch.** Only `status.json` names a build, and only for the launch writing it. "Usual" can't compare builds on past turns until slice 5 records it.
- **Steering is invisible after it's sent.** Three of your questions became steers of a running turn. Nothing records whether the model saw them.
- **No quit event.** "The app quit mid-turn" is inferred: the launch's last turn never finished and the launch wrote nothing for 10 minutes.
- **Mac actions carry no turn.** Open, insert and copy carry only the launch, so they're joined to the agent block a moment before. Screen captures join through their scene ID.
- **Test launches are inferred.** A launch counts as a test if it acted on the fixture app, pressed the shortcut without the microphone, or never pressed the shortcut or started audio ducking (the XCTest host).
- **What fills the journal:** layout and UI state 25%, agent events 23%, audio frames, playback and ducking 22%, voice input 16%, speech 10%.

### Slice 3: Turns and the turn page

The new client for those two screens on real data: the list with sorting and filters, the timeline, steps, transcript and evidence. It replaces the old Interactions screen. Question text loads through the authenticated content endpoint, with a **Hide text** switch for screen sharing.

**Done when:** today's real turns all appear with their questions, timings and outcomes, and clicking a slow turn shows its timeline. Checked in the browser against the real local server. Test hosts stay out of **My use** (from slice 5 by an explicit launch tag; until then by an empty launch).

Built on November 21 in the [Diagnostics Viewer](../../DeveloperTools/DiagnosticsViewer/README.md#turn-records-turns-screens-and-the-journal-report): `server/turn-text.ts`, `/api/turns/text` and `/api/turns/<id>/text`, `src/turns/model.ts`, `src/turns/TurnsList.tsx`, `src/turns/TurnPage.tsx`, `src/turns/Timeline.tsx`, `src/turns/turns.css`, and hash routing + **Hide text** + theme switcher in `src/main.tsx`. TypeScript, Vite build, and all turn/model tests pass; ready for live browser check against this Mac's real journal via `npm start`.

### Slice 4: cost

1. Record the real model name. Replace the fixed allowlist with OpenAI's public pattern (`gpt-` followed by a version and an optional family). Model names are public, so this keeps the journal free of private data.
2. Add `pricing.json` with the source and date, and cost on every call, turn and total.

**Done when:** a gpt-6.2-sol turn shows its model and cost, an unknown model shows cost as unknown, and focused Swift tests plus integration pass. A signed Debug build is installed and relaunched.

Built and verified on November 21: `HarnessTurnDiagnostics.diagnosticModel(_:)` (shared with `CodexRuntimeSettings.diagnosticModel`) and `.agents/skills/.diagnose/scripts/diagnostics.py` allow public `gpt-` model slugs while redacting non-matching names to `openai-native`; `DeveloperTools/DiagnosticsViewer/pricing.json` checks in OpenAI Standard API rates (checked 2026-11-21) with source URLs; `model.ts`, `TurnsList.tsx`, and `TurnPage.tsx` show API-equivalent cost per call, turn, and period (unknown models show as unknown, never zero). Verified with `npm run check` (49/49 tests), focused `OkoAgentRuntimeTests` (22/22), `scripts/test-integration.sh automated` (907 Swift + 124 Python tests, 0 failures), live browser screenshots on this Mac's real journal (1280 px and 390 px, light and dark, zero console errors or overflow), and a signed Debug build installed and relaunched at `/Applications/Oko.app`.

### Slice 5: fill the recording gaps (Swift)

Each item answers a question the timeline can't answer today.

| Add | Where | Why |
|---|---|---|
| When the request finished sending | `harnessModelCall.sentMS` | Splits uploading from OpenAI's wait. Today both hide inside "created". |
| When the last text arrived | `harnessModelCall.lastTextMS` | Separates writing from the end of the response. |
| Request bytes by part: instructions, history text, screenshots, command output | `harnessModelCall.composition` | Shows what made a request big. Bytes are exact; OpenAI doesn't split tokens by part. |
| Which model call asked for each command | `modelCallIndex` on consent and command events | Puts the command between the right two calls. |
| Command output size, and whether it was cut | `harnessCommandEnded` | Large output makes the next call slow. |
| Each web search's start and end within its call | `harnessModelCall.webSearches` | The progress events reach Oko today and are dropped. |
| Why a turn stopped: Stop, a new turn, an error | `turnSummary.cancelReason` | "Cancelled" alone can't tell the person's Stop from a failure. |
| Image encoding time and bytes, request-building time | `turnSummary` preparation | Splits preparation, which is one number today. |
| Launch kind (app, test host, benchmark) and build | `captureStarted` | Keeps tests out of **My use**, and lets "usual" compare like with like. Today only the running launch knows its build. |
| What happened to a steer: sent, kept for the next turn, or dropped | an event on the running turn | 3 of 97 turns were steered; nothing says whether the model saw the question. |
| The interaction on Mac actions | `open`, `insertHere`, `copyToClipboard` | They're joined to a turn by time today. |
| Test hosts write their own journal | `DiagnosticStore` in the XCTest host | Tests wrote 41% of November 20's bytes into your 16 MiB. |
| Command line and bounded output, search queries, each step's text | content capture, 24 hours, redacted | Fills the transcript. Today only the question and final answer are kept. |
| Plan usage, if the route reports it | `harnessModelCall` | Check first; record only if present. |

Plus an integration test with the fake model server that drives every kind of turn (text answer, command, consent refused, web search, retry, failure, Stop) and asserts each one writes its evidence contract. A future change that drops an event then fails the test instead of leaving a quiet gap.

**Done when:** the focused tests and `scripts/test-integration.sh automated` pass, a signed Debug build is relaunched, and one real turn of each kind shows a complete timeline with no unaccounted gap above 100 ms.

Built on November 21: Swift now records `sentMS`, `lastTextMS`, `composition` (instructions, history text, screenshots, command output), `webSearchIntervals`, and HTTP `planUsage` (`x-codex-primary-used-percent` / `x-codex-secondary-used-percent` when present, nil on WebSocket) on `harnessModelCall`; `modelCallIndex`, `byteCount`, and `outputTruncated` on command/consent events; `cancelReason` and preparation split (`imageEncodeMS`, `encodedImageBytes`, `requestBuildMS`) on `turnSummary`; `launchKind` (`app`, `testHost`, `benchmark`) and `build` on `captureStarted`; `turnSteered` (`sent`, `queued`, `dropped`) on the running turn; `interactionID` on `open`, `insertHere`, and `copyToClipboard`; isolated XCTest-host diagnostics under temporary storage (`DiagnosticStore.sharedDirectory`); and 24-hour redacted content capture for command lines/output (`toolCall`/`toolResult`), search queries (`webSearchQuery`), and intermediate steps (`agentStep`). Covered by `OkoAgentRuntimeTests.testSlice5EvidenceContractAcrossAllTurnKinds` across all seven turn kinds and wired into the Diagnostics Viewer (`turns.ts`, `turn-text.ts`, `model.ts`, `TurnPage.tsx`).

### Slice 6: overview and culprits

The Overview screen and the why-chips, from the turn records.

**Done when:** on a day of real use, the five slowest turns each show a chip naming their slow stage, and opening them confirms it.

Built and verified on November 21 in the [Diagnostics Viewer](../../DeveloperTools/DiagnosticsViewer/README.md): added Overview aggregations (`p90`, `overviewSummary`, `overviewTimeByKind`, `overviewSpend`, `overviewDaily`, `buildMarkers`, `latestBuild`, `niceTicks`) and command-output context on slow `think` chips in `src/turns/model.ts`; created `src/turns/OverviewPage.tsx` (headline tiles, Worth a look / 5 slowest culprits, plain SVG Every turn scatter labelling the 5 slowest and 5 costliest turns, Where the time goes stacked median bars by kind, Where the cost goes token and request-composition bars, and By day SVG trend charts with build markers); wired `#/overview` as the default tab alongside `Turns` plus a `Since build` period filter in `src/main.tsx` and `src/turns/TurnsList.tsx`; and ported Overview/chart styles to `src/turns/turns.css`. Verified with `npm run check` (52/52 Node tests + TypeScript + Vite build) and live Playwright browser checks on this Mac's real journal (100 turns across Nov 19–21) at 1280 px and 390 px in light and dark themes (0 console errors, 0 horizontal overflow): all 5 slowest turns show slow-stage why-chips (`Sending` / `Thinking` / `Command` + consent waits and payload sizes) and clicking through to the Turn page confirms them on the timeline.

### Slice 7: live

The running-turn strip and automatic refresh.

Built and verified on November 21 in the [Diagnostics Viewer](../../DeveloperTools/DiagnosticsViewer/README.md): added `liveTurnState` and `findRunningTurn` in `src/turns/model.ts`; created `src/turns/LiveStrip.tsx` (breathing dot, stage, step, ticking elapsed time, animated signature hairline, click-through to the running turn, and a brief `Finished · Added to Turns` transition when the turn ends); updated `src/main.tsx` to poll `/api/turns` every 3 seconds while visible (plus immediate refresh on `visibilitychange`) and `src/turns/TurnPage.tsx` to silently live-refresh open running turns; and added `.obs-live` styles with `prefers-reduced-motion` support to `src/turns/turns.css`. Verified with `npm run check` (53/53 Node tests + TypeScript + Vite build) and live Playwright screenshots in light and dark themes at 1280 px and 390 px (0 console errors, 0 horizontal overflow), including live running-to-finished transition and populated `gpt-6.2-sol` scatter dots.

### Slice 8: history and comparison

1. **A turn ledger in the app.** `DiagnosticStore` keeps the turn-level events (summaries, model calls, tool ends) in a separate stream for 90 days within 32 MiB. About 3 KB a turn, so 100 turns a day fit. The full journal keeps its seven days.
2. **Compare** two builds or two periods side by side, with differences as in the benchmark dashboard.
3. **Import benchmark runs** as the **Benchmark** source, using the same turn record.

**Done when:** a build from a week ago can be compared with today's on real turns.

Built and verified on November 21: `DiagnosticStore` and `DiagnosticLimits` now maintain a separate `ledger-<launchID>-<seg>.jsonl` stream for turn-level events (`ledgerEvents`, excluding per-frame audio/UI noise and test hosts) retained for 90 days within 32 MiB alongside the 7-day / 16 MiB full journal; `server/journal.ts` reads `ledger-*.jsonl` as a fallback for launches whose full `events-*.jsonl` segments have aged out; `server/benchmarks.ts` imports `docs/oko-harness/benchmark/results/*/results.json` into the same `TurnDetail`/`TurnTextResult` schema as the `Benchmark` source (425 turns across 3 recorded benchmark commits); and `src/turns/ComparePage.tsx` + `availableBuilds`/`compareCohorts` in `src/turns/model.ts` compare builds or periods (`Today vs yesterday`, `Last 7 days vs previous 7`, `Last 30 days vs previous 30`) side by side with green/red delta indicators, per-stage median bars, and turn-kind breakdowns, plus a `30 days` period filter in `main.tsx`/`TurnsList.tsx`. Verified with `npm run check` (55/55 Node tests + TypeScript + Vite build), focused `DiagnosticStoreTests` (including `testTurnLedgerRetainsTurnEventsSeparatelyFromNoisyMetadata`), `./scripts/test-integration.sh automated` (908 Swift + 124 Python tests, 0 failures), live Playwright screenshots of Compare and Benchmark Overview in light and dark themes at 1280 px and 390 px (0 console errors, 0 horizontal overflow), and a signed Debug build installed and relaunched at `/Applications/Oko.app` (confirmed writing `ledger-*.jsonl` on launch).

## Checking each slice

- Viewer: `npm run check` (types, Node tests, build), then the browser against the real local server at desktop and narrow widths. The `diagnostics-viewer` entry in `.claude/launch.json` starts it on port 4177.
- App changes: focused Swift tests, `scripts/test-integration.sh automated`, then a signed Debug build installed and relaunched.
- Synthetic records prove calculations and layout. They don't prove that a real turn is recorded completely; slice 5's test and a real turn of each kind do.

## Rules that stay

- Local only. Nothing is uploaded; the server binds to `127.0.0.1` and needs the per-process login.
- Screenshots and audio are never kept; the dashboard shows image size and count only.
- Unknown is shown as unknown, never as zero. Overlapping stages are never summed.
- Captured text is private. It loads only through the authenticated content endpoint, and **Hide text** covers screen sharing.
- Codex mode shows its outer timeline only; new detail is built for the harness.

## Out of scope

- Uploading telemetry, hosted dashboards, OpenTelemetry.
- Data from other people's Macs. The existing metadata export still covers a user's report.
- Computer Use steps inside a harness turn. They join when the harness drives Computer Use ([CUA plan](../cua/PLAN.md)).
- Judging answer quality. The benchmark's checks stay in the benchmark.

## Still unknown

- Whether Oko's sign-in route reports plan usage.
- Whether OpenAI publishes API prices for every model Oko uses. A missing price shows as unknown.
- Whether to thin the journal before slice 8. Slice 2 measured it: 16 MiB holds about 2.4 days at November 20's rate. Without the tests it would hold about 4 days; also dropping per-chunk `audioSent` and repeated `uiState` (a third of your bytes) gives about 6. Until then, the week of use after slice 4 shows about the last two days in full.
