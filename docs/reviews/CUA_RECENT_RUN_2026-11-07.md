# Recent Companion CUA run: semantic and failure review

Reviewed 7 November 2026. Investigation only: no UI actions, message sends, provider requests, production changes or deployment.

## Run and evidence boundary

- Goal: send a short WhatsApp greeting. A blocking question later confirmed the self-chat destination.
- Model: claude-opus-4-6-thinking, from retained turn context.
- Codex thread: 01a1b255-244d-7133-8f96-429dfb62fcb0.
- Interaction: AF8B9439-FDA6-4001-BE29-0B47C46D5DA1.
- Host run: F00D014D-66FD-4CB5-805D-23EFEED7B183.
- Execution: approximately 00:58:06–01:01:16 IST on 7 November; runtime reports 189,770 ms. UTC source times: 6 November 19:28:06–19:31:16.
- App metadata: 249 fully paged interaction records; no reader warnings.
- Native journal: 253 correlated records, 24 CUA calls, four failed calls. Cleanup completed with cleanup_confirmed.
- Captured text: session EA3A8820-F803-47AF-99E3-043D826B52C1, artifact text, 46,436 committed bytes at inspection. Session still active/incomplete, not an independently finalized archive.
- Native journal: ~/Library/Application Support/CompanionComputerUse/upstream-native/diagnostics/c778fd7c-7f67-4dbd-b6db-238b61c823ae/events.jsonl.
- Transcript: ~/Library/Application Support/MacVoiceCompanion/Codex/sessions/2026/11/07/rollout-2026-11-07T00-58-06-01a1b255-244d-7133-8f96-429dfb62fcb0.jsonl.
- Launch image UUID: 1D776BEF-620F-393C-8373-997708B6BA11.
- Native runtime build: 10689d898d7578263a1d47b7542a3d1821b50fad5ddd9e78b417b51da08d993a.
- Current source supports mechanism analysis; byte identity with the deployed source was not established.

Unrelated chat text, screenshots, credentials and raw transcripts are not copied into this report.

## Outcome: effect observed, final reporting failed

At 01:01:08 the agent issued Enter. At 01:01:16 the next AX observation contained the outgoing greeting in a message bubble and a composer with no value. This supports message presence in the application's UI, not independently verified recipient/network delivery.

That verification cell then threw "state.find is not a function": getAXState returns text, not an element array. The outer turn subsequently terminated with "exceeded retry limit, last status: 429 Too Many Requests" and no final assistant message. The JavaScript error and provider terminal error are separate; causation between them is unproven.

Do not resend merely because the overall run is marked failed. Inspect current application state first.

## Prioritized findings

### P1, confirmed: action effect and final execution status diverge

The send key completed and a subsequent observation contains the outgoing message, but the turn ends failed without a final explanation. Native receipts correctly distinguish completed dispatch from independently verified effect.

Correction: retain action receipts and observations when later verification/model reporting fails. Show that an action may already have completed; do not automatically replay or turn arbitrary AX text into authoritative success. Test external action followed by verifier exception, provider 429, and interrupted final response.

### P1, confirmed: diagnostic capture drops text tool results

Sources/Agent/CodexClient.swift:25–39 accepts only content item type "text". Sources/ComputerControl/ComputerUseBridge.swift:342–346 converts native text to "inputText". Captured tool responses therefore become "nontext_omitted", including error explanations. The retained Codex transcript still contains the text.

Correction: recognize canonical Codex text items while preserving redaction, size limits and image exclusion. Test AX text, native errors, images and truncation, then verify both the saved artifact and viewer output.

### P2, confirmed: wrong argument and return-shape assumptions

The agent filtered listWindows results on nonexistent displayName (actual keys include app/title), read ss.axState instead of ss.state, and finally used find/filter on a string. pressKey("f", {modifiers:["command"]}) failed before dispatch; keyboard chords belong in the key string.

The injected nativeDocumentation in ComputerUse/src/native/contract.ts:150 lists methods but omits complete signatures and return shapes. This is a contract gap; it does not prove that documentation alone caused every model error.

Correction: publish compact, tested signatures, option fields, return shapes and shortcut examples matching the adapter, such as pressKey("super+f"). Validation errors should identify accepted options. Keep textual AX output unless a separate structured API is deliberately designed.

### P2, confirmed: uncertain input recovery omitted a fresh observation

At 00:59:40 typeText returned window_not_key, delivery unknown, recovery fresh_observation. The next cell directly used setValue(6, ...) without observing again. A later observation showed the intended search value; no duplicate send was observed.

Correction: observe the current target/value/capabilities after unknown effects before a replacement write. Test partial input and lost responses, not just clean refusals. Background typing focus limitations are evidenced; the exact reason earlier clicks did not focus search is unresolved.

### P2, confirmed: duplicate observation emission

Seven tool responses contained byte-identical repeated text: 58,530 redundant bytes out of 168,202 tool-text bytes. The agent explicitly wrote observations that already emit; it also explicitly re-emitted screenshots in some cells.

Correction: use automatic emission OR emit:false followed by explicit output. Document and test one pattern. Do not silently deduplicate intentional output without a defined contract.

### P2, confirmed occurrence; contribution unquantified: context churn

One compaction occurred at 01:01:03, immediately before the send. The resumed agent remembered the pending draft but later assumed the wrong AX return type. There were 27 model-response usage records; cumulative input 893,374 tokens, cached input 689,940 tokens, output 4,097 tokens. These are cumulative counters, not one request's context size or a billing estimate.

Correction: retain concise API contracts and unresolved action/verification state across compaction. Test continuation at draft-ready, send-issued and effect-unknown boundaries. Duplicated observations and full snapshots plausibly contribute to context pressure; no causal attribution to compaction or the 429 is established.

### P3, confirmed: unsupported explanation of an empty filter

The agent attributed its empty window filter to hidden Unicode, although its predicate used a missing field. Hidden Unicode was present in the app name, but the filter result did not establish it as the cause. Initial binding only reported multiple-or-no windows.

Correction: explain observed schema/errors accurately. Prefer stable bundle ID or exact pid/windowId. Use a bidi-marked app-name fixture with actual app/title fields.

## Four CUA failures

1. 00:58:29 — ambiguous/missing app window; no dispatch. Enumeration and exact-window binding recovered.
2. 00:59:07 — unsupported modifiers option; no dispatch.
3. 00:59:40 — window_not_key during typing; effects unknown.
4. 01:01:16 — state.find evaluation error; preceding observation completed and contains post-send evidence.

## What worked

- Exact-window binding recovered the initial refusal.
- Blocking request_user_input returned "Send to myself" through its tool response; the agent waited before continuing.
- Targeted setValue followed by readback established the search value.
- The agent attempted post-send verification and did not falsely announce completed delivery.
- Native errors distinguished no dispatch from unknown effects; cleanup was confirmed.

## Efficiency, uncertainty and next checks

The 24 CUA cell durations sum to 13,419 ms, including admission/tool work. Overall elapsed time was about 190 seconds, including model responses, user-answer wait, compaction and provider recovery. Do not assign all remaining time to model inference; components overlap and are not separately timed.

The terminal 429 is confirmed; its precise provider quota/rate-limit cause is not recorded. No live reproduction or resend was attempted. Priorities: restore captured tool text, expose exact API contracts, observe before recovery, and distinguish action outcome from final run failure.
