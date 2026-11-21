# Agent observability — measured time, not event volume

The Agent Observability tab also shows custom harness turns. It joins each model request to its run, summarizes the input and answer, and follows local commands through consent and termination. [Harness diagnostics](../oko-harness/DIAGNOSTICS.md)

A replacement for these screens is planned in [DASHBOARD_PLAN.md](DASHBOARD_PLAN.md). The measurement rules below still apply to it.

## User question

For each interaction: **Where did the time go, what was slow, and what exactly did the agent/tool do?**
An internal event count is not a performance explanation. Keep raw journals for deep investigation, but do not present the 10–20 bridge messages emitted by one tool call as the main interface.

## Information hierarchy — hybrid waterfall + expandable tree

1. **Overview (default):** a compact waterfall, drawn from measured stage start/end offsets, shows overlaps without summing concurrent stages. Six collapsible, file-tree-style groups are: Activation, Voice capture, Speech recognition, Agent handoff, Agent execution, and Output. Each expandable group displays its measured milestones and substeps. Recording is explicitly user-controlled and must not be flagged as system latency. Unknown spans are omitted from the waterfall and marked unavailable, never fabricated.
2. **Agent Observability (second tab):** an execution transcript with the retained prompt, first observed agent activity, chronologically ordered tool calls with wall durations, and the final agent response. Tool leaves in Overview open the correct call. Each expanded call is **one bounded scroll area**, with highlighted JavaScript/JSON input immediately followed by returned text, errors, or omission notes; no redundant Arguments/Response labels or nested scrollbars. Internal transport/native events stay behind an advanced disclosure. Correlation keys are case-insensitive UUIDs because app and journal sources may use different capitalization.
3. **Evidence:** provenance, completeness, clocks and raw diagnostics on demand; keep low-level capture health separate from user-focused performance.

The selected interaction's request and final agent response are loaded through a separately authenticated detail-only endpoint; no message text is returned in the searchable overview. Keep controls compact: hide the visible Cmd+K hint and use a single filter affordance instead of two large persistent dropdowns.

The data continues collecting locally without a manual capture window. Routine operation stores bounded redacted text/tool payloads, but no raw microphone waveforms or image bytes. Viewer APIs require the existing local private authentication and same-origin boundary.

## Current measurement contract

The first pass uses **one Companion process's events**. Where every row has a process-local `elapsedMilliseconds`, prefer that monotonic clock; use recorded wall-clock times only as a lower-precision fallback. `observedElapsedMS` on buffered first-model signals reflects actual observation, not delayed journal emission. The outer tool-call span uses app-clock request/terminal boundaries; an inner monotonic `durationMS`, when available, is displayed separately as execution time, so the allocation chart does not mix the two. Unknown endpoints show **unavailable**, never zero.

- `Total interaction`: recorded interaction start through recorded completion, **not** confirmed on-screen first/last paint.
- `Shortcut → turn RPC acknowledgment`: shortcut handler's observed start through Codex turn acknowledgment; **not** physical key-down through painted UI feedback. Typed interactions instead use submission acceptance.
- `Voice release → submission`: spans transcription finalization and handoff; includes purposeful user/queue effects and is not inherently a problem.
- `Agent runtime`: turn acknowledgment through recorded completion. This includes tool calls and other runtime time.
- `Tool wall time`: union of completed tool intervals within the agent runtime. Sum of tool durations may exceed wall time because of concurrency/nesting.
- `Runtime outside tools`: agent runtime minus known tool wall time, shown only when all intervals are present. **Not verified thinking, writing, model compute, or idle.**

**Observed success is not verified desktop effect.** Preserve independent oracle evidence only where fixtures provide it.

### Lifecycle waterfall semantics

`server/lifecycle.ts` projects the raw allowlisted app journal into six stages with optional measured substeps. Every duration is expressed relative to the interaction's first observed event using one common clock: process-local monotonic offsets when all records provide them, otherwise explicitly labelled wall-clock fallback. For a live typed request, Voice capture and Speech recognition can be unavailable and must not be rendered as zero-length tasks. For a voice request, recording and streaming transcription can overlap; the agent window contains tool spans; output can overlap the end of agent execution. The overall interaction duration includes finished speech playback when such a terminal event exists, even if speech ends after the agent turn. The six stage durations are **not additive**. Code never infers speech playback or visible response rendering from text receipt alone; missing events stay unavailable. Partial or stopped interactions preserve the observed beginning without inventing an end.

## Next instrumentation before claiming critical-path accuracy

- Add explicit app-owned timing boundaries for physical shortcut observation, UI acknowledged/painted, voice ready/first frame/released, transcription ready, submission queued/dispatched, turn RPC acknowledgment, first visible answer, last answer paint and completed interaction. Use monotonic offsets with clock domain and correlation IDs.
- Capture provider/agent streaming start–end, useful waiting periods and nested tool spans. Distinguish model-deliberation signals from actual compute only when the provider exposes defensible boundaries; never infer thinking from silence.
- Build a meaningful phase waterfall with tools nested in their parent agent window and a critical-path explanation. Anomalies should be compared to verified per-phase baselines/percentiles rather than arbitrary global thresholds.
- Extend the current selected-interaction request/final response view into a semantic message timeline when reliable per-message timestamps and ownership metadata are available, without sending private content through metadata-only overview endpoints.

## Verification boundaries

Viewer synthetic tests verify calculation and confidentiality boundaries, not signed native performance. The installed signed Companion and private viewer must each be deployed before the source changes are visible. Historical traces lacking boundary markers cannot be retroactively enriched.
