# Oko Diagnostics — P4 developer-only inspector

This local developer tool reads Oko's runtime diagnostics, including Codex, the custom harness and Computer Use. Its overview uses metadata. The authenticated Agent Observability tab can also show retained prompt, response and tool content for the selected interaction. [Harness investigation guide](../../docs/oko-harness/DIAGNOSTICS.md)

## Run on this Mac

Requires Node 24+ and an Oko diagnostics directory or native export. Historical P2/P3 evidence is optional. In Terminal:

```bash
cd /Users/aryaveer/Projects/mac-voice-companion/DeveloperTools/DiagnosticsViewer
npm ci
npm run check
npm start
```

The terminal prints a **private, per-process login URL** beginning with
`http://127.0.0.1:<port>/session/...`. Open that exact URL on the **same Mac**.
It sets a local HttpOnly session cookie and redirects to the dashboard. Do
not share the login URL or copy it into public issue trackers. Keep the
terminal running during use; Ctrl-C stops the viewer. The HTTP port is
selected dynamically to avoid interfering with existing services. You may
override it with `P4_PORT` if necessary. The app binds **only** to
`127.0.0.1`; it is not an internet service, a LAN service, or a new plugin.

During development the `npm run dev` script builds and launches the **same
private server** rather than exposing an unauthenticated Vite development
server with no diagnostics API.

## What the four screens mean

**API Explorer (current checked-out P5 source).** The read-only API browser
lists the available MCP tools, `cua` discovery methods, bound-app methods,
output helpers, and low-level native calls, with searchable signatures,
parameters, examples, guarded or refused operations, and source locations.
Use the availability/category filters to distinguish implemented native calls
from intentionally unavailable browser integration, drag, and paste. Contract
tests ensure the catalog's callable names match the current facade and native
method declarations; a mismatch fails `npm run check`. API documentation is
**not a live installed-runtime probe**: an older signed Oko may have a
different source release, and driver readiness or macOS permissions must be
checked separately. Clicking a method never executes computer-use input.
The API Explorer also shows the installed backend release and whether its
recorded server digest matches the checkout's compiled `dist/server.js`.
This comparison is not an active driver, permission, or deployed-source probe.

**Tool Call Inspector (continuous local content).** Oko records
bounded and redacted `cua_repl_js`/`js_reset` arguments and
text responses inside the existing private diagnostic capture, with exact
`interactionID` and `toolCallID` correlation. It excludes screenshot/image
bytes and arguments from unrelated providers. **Delete captured content**
clears these records together with other captured content. The installed
signed Oko must first be built from this new source to capture these
extra fields; historical metadata-only interactions cannot supply them.

Start the private viewer using `npm start`. Select a live interaction →
**Agent Observability**. A compact execution timeline shows the recorded prompt,
first agent activity, chronological tool calls and final response. Tool rows
show their measured wall time; expanding one reveals a **single scrollable
surface** with highlighted JavaScript/JSON input followed by its output and
errors. There are no redundant Arguments/Response headings or nested code
scrollbars. Selecting a tool leaf in Overview opens its corresponding expanded
row. Captured details load automatically; there is no capture toggle, manual
load button or `P4_TOOL_CONTENT` environment switch. The viewer still requires
its private authenticated, same-origin login session; ordinary overview and
timeline endpoints never load content.
It never treats nearby Codex timestamps as an exact correlation. JavaScript,
arguments, bounded text responses, outcomes and metadata timing are shown in
readable, copyable blocks. This mode may reveal private document/page text:
it is continuously collected locally, subject to private permissions,
redaction, bounded retention and the **Delete captured content** action.

**Agent Observability — compact lifecycle waterfall.** The selected live
interaction opens with a six-stage, measured waterfall: Activation, Voice
capture, Speech recognition, Agent handoff, Agent execution, and Output.
Each stage expands into a file-tree-style list of actually recorded milestones,
wall durations and context. Stages can overlap (recording and streaming STT,
tools within agent execution); their durations are never summed. Microphone
startup is separate from user-controlled speaking time. Missing begin/end
timestamps remain unavailable, rather than rendered as fabricated zero-length
bars. Tool leaves open the **Agent Observability** tab at their matching call,
where code, arguments, results, errors and detailed timing are available. Source events and
correlation/provenance remain available in **advanced** details; **Evidence**
retains its separate source-completeness view.

The interaction list now keeps search and filters compact; the ⌘K shortcut
still focuses search without consuming space as a permanent label. Native
viewing continues to depend on the signed Oko's installed version.

**Interaction-first workspace (November 4 UX revision).** On desktop the
navigation is an icon rail by default, with an accessible Expand navigation
control. Trace Explorer deliberately has no large KPI cards: the saved P3
metrics belong in **Evaluations**, not above the work area. The trace list
and detail region scroll independently, and the compact detail header keeps
the selected task/status/trace identity visible. **Expand trace** temporarily
hides the list to devote the full width to one interaction. Missing/unobserved
stages are hidden by default but accessible through **Show unavailable**;
the original trace completeness and independent-effect classifications are
never altered. Interpretation and clock notes are under **Why this status?**.
At narrower widths the list and details stack with normal page scrolling.

**Scrolling and keyboard interaction.** In desktop-width windows, the main
trace workspace stays in view; the **interaction list and trace details
scroll independently**, including long expanded native-event stages. The
trace header stays visible, and detail tabs remain available while scrolling.
On macOS systems with normally hidden scrollbars, a **More interactions** or
**More details** control appears until its pane reaches the bottom. Click it
to advance within that pane, use the trackpad/mouse wheel over the pane, or
Tab into a labeled scroll region and use Page Down/arrow keys. Search uses
⌘K, and filtering resets the interaction list to the first matching item.
Selecting another trace resets its detail scroll position. At narrower
widths (900 px and below), details are stacked full-width below the bounded
interaction picker; selecting an interaction brings its detail into view.
That mode uses natural **page scrolling**, intentionally, without extra
inner scroll regions in the event table.

See [`UX_AUDIT_2026-11-04.md`](UX_AUDIT_2026-11-04.md) for the layout root
cause, fixes and browser-verification boundaries.

**Evaluations.** Uses the saved signed-GUI P3 scorecard; keeps the 12
repeatability tasks and 12 distinct workflows separate. The repeatability
latency endpoint is *send → fixture effect*. The distinct-workflow latency
endpoint is *send → app terminal*. Do **not** pool or sum them, and do not
extrapolate 24/24 controlled fixture successes into a production success
rate. The original 12+12 source records remain the authority.

**Capture health.** Shows bounded metadata from the active Oko
diagnostic writer's `status.json`, including omitted/dropped/encoding/write
counters where present. Current source health is **not** a certificate that
every historical backend trace was retained. A live trace may be
**incomplete** or **unverified** even if the app writer has zero errors.

## Turn records, Turns screens and the journal report

The [dashboard plan](../../docs/diagnostics/DASHBOARD_PLAN.md) replaces the old interaction screens with one record per turn. Slices 2 and 3 build the server side and the **Turns** and **Turn** screens:

| File | Owns |
|---|---|
| [server/journal.ts](server/journal.ts) | Every retained launch, read once per file change. Finds records lost to retention (a missing first segment) and while writing (a skipped `sequence`). |
| [server/turns.ts](server/turns.ts) | One record per turn on the launch's one clock: voice, preparation, each model call, commands with consent, the answer, Mac actions, speech, steering, tokens. Then the evidence check: the events each kind of turn must have, and for each missing one the likeliest cause (retention, dropped, quit, not recorded). |
| [server/turn-text.ts](server/turn-text.ts) | Captured question and answer text from `sessions/*/text.jsonl` (retained 24 hours), served only through the authenticated text endpoints. |
| [server/report.ts](server/report.ts) | The journal report: turns by kind and outcome, missing events by cause, bytes per day and per event. |
| [src/turns/model.ts](src/turns/model.ts) & [pricing.json](pricing.json) | Pure client calculations: timeline segments, lane ordering, stage and per-call times, usual-time medians, why-chips, and API-equivalent cost from checked-in OpenAI Standard rates (unknown models show as unknown, never zero). |
| [src/turns/TurnsList.tsx](src/turns/TurnsList.tsx) | Sortable **Turns** table (`#/turns`) with period (`Today`, `7 days`, `All retained`) and source (`My use`, `Tests`) pickers, filter chips (including **Expensive**), question search, Cost column, API-equivalent total, and why-chips. |
| [src/turns/TurnPage.tsx](src/turns/TurnPage.tsx) & [src/turns/Timeline.tsx](src/turns/Timeline.tsx) | **Turn** page (`#/turn/<id>`): single-clock waterfall with key-down / key-release toggle and clickable segment details, API-equivalent cost tile and per-call cost, per-call cards compared against usual, ordered transcript, and evidence check with copyable events. |

Four authenticated endpoints serve turns behind the existing session cookie:
- `GET /api/turns` — every turn summary (newest first) plus unsent interactions; metadata only.
- `GET /api/turns/<interactionID>` — one turn with its event rows; metadata only.
- `GET /api/turns/text` — first 240 characters of each retained question for the list and search.
- `GET /api/turns/<interactionID>/text` — one turn's question and final answer.

**Hide text** in the header skips both text endpoints and clears captured text from the UI for screen sharing. **Evaluations**, **API explorer**, **Capture health**, and the legacy P3 trace explorer remain accessible from the top navigation.

Print the report for this Mac (counts, event names and IDs only; no captured text):

```bash
npm run report        # last 7 days
npm run report -- 1   # last day
```

Until Oko records the launch kind and build (plan, slice 5), the viewer infers them. A launch is a test when it acted on the fixture app, pressed the shortcut without starting the microphone, or never pressed the shortcut or started audio ducking (the XCTest host). Only the launch writing `status.json` knows its build.

## Read-only data flow

For P5.1 source builds, the backend `execution_end` event can carry a bounded
`failureOrigin` (`kind`, `stage`). Saved trace evaluation projections explicitly
allowlist those two fields, and the Trace Explorer displays them alongside
the tool outcome. This is **diagnostic classification**, not confirmation of
desktop effects. Live app-only traces cannot claim the backend classification
when no correlated backend record is available. `npm run check` builds the
static client before exercising the HTTP test; a fresh checkout has no `dist/`
until then.

```text
                          P4 private local server (Node)
P3 result.json ─┐           ┌── bounded, sanitized overview ─┐
P3 timeline.json├─ read ────┤                                 ├── React viewer
P3 scorecard.json┘           └── individual trace projections ┘

Oko events-*.jsonl ─── journal index ─┬─ live metadata (interaction list)
                                      └─ turn projection ── /api/turns
Oko status.json ────── read-only ──────── health counters
CUA diagnostics.py via existing computer-use-timeline.py
                   └── allowlisted, read-only live trace projection
```

No raw journal, arbitrary file path, microphone recording, screenshot,
native code payload, authentication token, or captured prompt is returned
by the overview. The server only serves known sanitized fields, bounded by
record count and size. It uses regular-file/no-symlink checks for local
reads and requires a randomly generated session cookie for **all** data
endpoints. It rejects foreign Origin/Host, cross-site API requests, and all
POST/PUT/PATCH/DELETE methods. Only same-origin GET and HEAD are served.

Default locations:

- P3 archive: `~/.local-system/scratch/2026-11-04/p3-final`
- Live Oko app: `~/Library/Application Support/Oko/Diagnostics`
- CUA backend: `~/Library/Application Support/CompanionComputerUse/upstream-native/diagnostics`

For a local test environment, override these only in the launching shell:

```bash
P4_EVIDENCE_ROOT=/private/path/to/p3 \
P4_APP_DIAGNOSTICS=/private/path/to/app-diagnostics \
P4_BACKEND_DIAGNOSTICS=/private/path/to/backend-diagnostics \
npm start
```

## Interpretation rules

An app `runCompleted` or CUA `tool_end(completed)` proves **execution
reported completion**, not that a requested desktop effect happened. The
P3 archive contains an independent fixture oracle; those tasks may be
marked **Verified**. Ordinary live app records are **Unverified** without
an oracle. A failed or missing trace stays incomplete; the viewer never
reconstructs missing native events or infers a successful action.

The P3 screenshot workflow retains its original failed scorer record and
separate signed audit. The viewer only marks it verified when the original
expected vs. observed state and authenticated audit agree. The P3
after-Stop recovery trace has a verified desktop effect but **incomplete
retrospective backend capture** because journal rotation could not certify
the older records. Both facts are displayed separately.

Process-local durations can overlap and do not share a guaranteed monotonic
clock across Oko, Node and native driver. The stage timeline shows
individual observed durations and labels the longest recorded event; it is
**not** an invented end-to-end stage waterfall. Additional cross-process
clock instrumentation would be required for a truly synchronized waterfall.

Live view reads **every retained launch** through the journal index (up to
64 MiB, 4 MiB per segment, newest first) and lists the 90 newest interactions. Frequent playback and layout events are excluded
from each interaction's retained event budget so they cannot hide the latest
Computer Use results or terminal status. The selected live trace is refreshed
every 3 seconds while visible; the interaction list refreshes about every 8
seconds. It does not require or trigger a Oko/backend restart. The live
activity card displays the last observed phase, event recency, pending tool,
counts of completed versus failed tool calls and, where instrumented, the
gap from turn acknowledgment to the first recorded model/tool event. A large
gap is an observed symptom, **not** proof of provider, network, or inference
latency. It cannot expose Codex's
private reasoning or certify unrecorded native-driver effects.

## Verification

```bash
npm run check
```

This performs TypeScript type checking, the Node tests and a production
Vite build. The tests cover turn projection over fixture journals (every
kind of turn and every cause of a missing event), the journal index,
the report, content sanitization, oracle vs. tool receipts,
symlink/traversal refusal, missing data, live unverified semantics, old
partial journals (never falsely marked still active), localhost
session authentication, same-origin API access, and read-only method checks.

Browser verification was performed against the **real local server**, with
live P3 data, using Playwright: navigating through the trace explorer,
evaluation cards, capture-health counters, searching and filtering,
expanding tool-call events and evidence references, and a narrow layout.

**Intended audience:** engineering/developer use only. No settings tab or
public-facing UI is added to the macOS Oko application.
