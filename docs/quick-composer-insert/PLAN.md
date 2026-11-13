# Quick composer insert: implementation plan

**Status:** plan written on 13 November 2026 from the design in [README.md](README.md) and the measurements in [VALIDATION_RESULTS.md](VALIDATION_RESULTS.md). Nothing is implemented.

## What the validation settled

| Surface | Method | Evidence |
|---|---|---|
| Native text views | Write the selected text through accessibility | TextEdit passed every operation in about 5 ms. Notes and Mail are unmeasured |
| Chrome and Electron composers | Paste, with the clipboard saved and restored | Gmail: short text passed 12 of 12. Long text appeared correctly in all 12 screenshots |

Three findings shape the build:

1. **Never trust an accessibility write in Chrome.** The selected-text write returned success and changed nothing in all 24 Gmail attempts. Chrome also reports every attribute as writable.
2. **Gmail's read-back is not the inserted text, character for character.** With paragraphs and an emoji, the text on screen was right but the accessibility value differed. Post-insert verification must compare loosely.
3. **Paste goes to whatever is focused.** The host must prove the captured composer is the focused element immediately before pasting.
4. **The tested paste was sent system-wide.** V1 sends Command-V to the captured app's process instead. Process-targeted typing passed in Gmail, but process-targeted paste is unmeasured, so slice 1 must confirm it.

Still unmeasured, and covered by slice 1: how long a kept handle survives, process-targeted paste, Notes, Mail, WhatsApp, and behaviour inside the signed Oko app.

## V1 scope

- **Invocation is by the shortcut, with the composer focused.** A request typed in Oko's panel captures no composer, so `insert_here` is not offered in that turn.
- **A web composer must still be in front and focused when the text arrives.** Insertion after the user has switched away is V2.
- **A native composer is written through its kept handle.** This is expected to work after the user has switched away, but that is unmeasured, so slice 1 records what happens.
- **A failed insert shows the draft with Copy only.** There is no Retry in V1. The host records the reason for every failure.

## Slices

Each slice is usable and testable on its own. Do them in order.

### Slice 1: the inserter, with no agent involved

This slice answers the remaining unknowns before any contract work.

- **Keep the live handle.** The capture in [NativeWindowContext.swift](../../Sources/Context/NativeWindowContext.swift) already finds the focused element; keep it, with the app's process id and the captured text and selection, for the lifetime of the turn. The owner is the invocation lease in [InvocationContextLease.swift](../../Sources/Context/InvocationContextLease.swift).
- **Target store.** Holds the handle and runs the three pre-checks: exists, still matches and editable, text or selection unchanged.
- **Inserter.** Chooses the method by app family: paste for Chrome-family and Electron apps, selected-text write elsewhere, with paste as the fallback when the field reads unchanged afterwards.
- **Focus guard for paste.** The captured app must be frontmost and its focused element must be the kept handle. If not, do not paste.
- **Paste is sent to the captured app's process,** never system-wide. If slice 1 shows Chrome ignores a process-targeted Command-V, fall back to the system-wide key behind the same focus guard and record that.
- **Clipboard.** Snapshot every item and type, paste, then restore only if nothing else changed the clipboard in between.
- **Failure record.** Every refused or failed insert logs its reason (composer gone, changed, not focused, not editable, write ignored, clipboard) and the app, with no field text. This is the data for the V2 decisions.
- **Loose verification.** After inserting, the field must have changed and must contain the start and end of the inserted text once whitespace and emoji are ignored. Outcomes are inserted, could not insert, and inserted but unconfirmed.
- **Operations.** Insert at cursor, replace selection, replace all.
- **A debug trigger** that inserts a fixed sentence into the last captured composer.

Done when, in the signed app, the debug trigger works in TextEdit, Notes, Mail and Gmail, including after a 30 second wait, and each refused case inserts nothing and logs its reason (composer closed, text edited meanwhile, another app's text field focused). Record the results, including whether a native composer accepts text after the user has switched away.

### Slice 2: the block parser

- A pure, streaming parser for ```` ```oko <kind> <options> ```` blocks: fence opens, kind, options, raw body, fence closes. It honours longer fences and ignores unknown kinds.
- Hook it where assistant text is accumulated, in [CodexNarrationAccumulator.swift](../../Sources/Agent/CodexNarrationAccumulator.swift) and [CodexTimelineReducer.swift](../../Sources/Agent/CodexTimelineReducer.swift), so a block is never spoken and never shown as raw text.
- Blocks are acted on only from a live, final-phase message. Commentary and replayed history produce no action.

Done when unit tests cover a split fence across deltas, an unterminated block, a block inside commentary, two blocks in one turn, a body containing a code fence, and a replayed conversation.

### Slice 3: `insert_here` end to end

- **Contract.** Describe `insert_here` in the agent prompt. The per-turn packet built in [AgentInstructions.swift](../../Sources/Agent/AgentInstructions.swift) offers it only when an editable composer was captured, and marks the selection.
- **Handler.** Parser output goes to the `insert_here` handler, which calls the inserter when the block closes. Only the first block in a turn runs.
- **Outcome.** The host shows "Inserted in <app>", "Couldn't insert" with Copy, or "Inserted, please check". The draft is shown in the timeline in place of the block.
- **Cancellation.** Stop, a new invocation, or a superseded turn before the block closes means no insert.

Done when "write a reply" inserts into Gmail and Mail by voice, a selection is replaced, `replace=all` rewrites a draft, and a cancelled turn inserts nothing.

### Slice 4: buttons and the receipt

- **`oko actions` handler** rendering Refine, Undo and Copy in the notch, reusing the button style in [InteractionRequestCard.swift](../../Sources/Presentation/InteractionRequestCard.swift).
- **Receipt.** What was inserted, what it replaced, and where. It is added to the next turn's packet.
- **Refine** sends its words as a new turn and reuses the receipt's target with the same checks.
- **Undo** restores the replaced text only if the inserted text is still there unchanged. Restoring to an empty field deletes the inserted range and does not paste an empty string, which failed in testing.

Done when Refine rewrites the same draft twice in a row and Undo returns the field to its original text in TextEdit and Gmail.

### Slice 5: acceptance and documents

- Focused tests for each slice, then `scripts/test-integration.sh automated`.
- Manual acceptance in the signed app for TextEdit, Notes, Mail, Gmail and WhatsApp, recorded with skips stated.
- Update the behaviour documents and move this design from proposal to implemented.

## Assumption to confirm in slice 1

**Which apps count as "paste first".** Chrome, Edge, Brave, Arc, Safari and any Electron app. Everything else tries the accessibility write first and pastes only if the field reads unchanged afterwards.

## Not in this plan

Everything listed under V2 in [README.md](README.md), rich text, and all CUA work.
