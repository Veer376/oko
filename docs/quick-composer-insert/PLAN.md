# Quick composer insert: implementation plan

**Status:** plan written on 13 November 2026 from the design in [README.md](README.md) and the measurements in [VALIDATION_RESULTS.md](VALIDATION_RESULTS.md). Slice 1 is coded and passes its fixture tests (14 November 2026). Its signed-app checks have been run six times and are recorded below; the items left open are listed under "Robustness pass: after slice 5, before V2". Slice 2 is coded and passes its unit tests (14 November 2026). Slice 3 is coded and passes its unit tests (14 November 2026); neither has been run against the real agent. Slices 1 to 3 are committed on `feat/quick-composer-insert` (slice 3 is `328f54c`) and are in the installed signed build.

**On hold since 14 November 2026 (Aryaveer).** He is using slice 3 in his normal conversations first, and work resumes after he has seen how it behaves. Slices 4 and 5 are not started. What to do on resuming is under "On hold: what to pick up".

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

#### Slice 1 status

The code is in [Sources/HostActions/InsertHere](../../Sources/HostActions/InsertHere): `ComposerTarget.swift` (handle, pre-checks, store), `ComposerInserter.swift` (method choice, verification, failure record) and `ComposerInsertOS.swift` (accessibility writes, paste key, clipboard). Fixture tests are in [ComposerInsertTests.swift](../../Tests/ComposerInsertTests.swift). They prove the logic, not any real app.

To run the signed-app checks:

1. Turn the debug menu on with `defaults write <bundle ID> ComposerInsert.debugMenu -bool YES` (the bundle ID is the `OKO_BUNDLE_ID` of your `Configuration/Local.xcconfig`) and restart Oko.
2. Click into a composer, press and release the shortcut, then open the Oko menu. Click a command directly in the **Composer insert test** section. Each command waits 3 or 30 seconds before inserting, which leaves time to switch away or edit the field.
3. Reopen the Oko menu to read the result below **Composer insert test**. It shows the outcome, method, target age and duration, and when no composer was captured, why. The same facts, without any text, are in the diagnostics as the `composerInsert` event.
4. **Paste key goes to** switches between the app's process and the whole system, to compare the two in Chrome.

The same checks can be run by a script, with no shortcut and no menu. While the debug menu is on, Oko listens for the distributed notification `dev.macvoicecompanion.composerInsert.debug`. Its object is one of four fixed command names and it never carries text:

- `capture` keeps the focused composer of the frontmost app, as an invocation does, with no recording, screenshot or stored attachment. Every capture, by shortcut or by this command, records a `composerCapture` event with the app, the field's role, which readings and writes the field offers, or why no composer was kept.
- `sentence`, `paragraphs` and `replaceAll` run the matching menu command with no wait.

The script brings a scratch target to the front first (a text file in TextEdit, or a local page with an editable area in Chrome), then posts `capture` and the insert commands about two seconds apart, and reads the `composerInsert` events.

#### Slice 1 results, first signed-app run (14 November 2026)

Read from the `composerInsert` diagnostics of 34 attempts. Mail was not tested; "email" in this run was Gmail in Chrome.

| App | Insert at cursor | Three paragraphs | After 30 s or more | Replace all | Second insert, same invocation | After switching away |
|---|---|---|---|---|---|---|
| TextEdit | Inserted, accessibility, 17 to 35 ms | Inserted | Inserted (38 s) | Inserted | Not tried | Not tried |
| Notes | Inserted, accessibility, 38 ms | Not tried | Not tried | Not tried | Not tried | Not tried |
| Gmail in Chrome | Inserted, paste to process, 86 to 137 ms | Inserted | Inserted (34 s and 48 s) | Refused 2 of 2, `selectionRefused` | Refused 2 of 2, `textChanged` | Refused 3 of 3, `notFocused` |
| Codex (`com.openai.codex`) | Inserted, paste after an ignored accessibility write, 388 to 491 ms | Inserted | Not tried | Refused 4 of 4, `selectionRefused` | Refused 7 of 7 after a three-paragraph insert, worked once after a sentence | Not tried |
| Claude desktop | Refused once, `composerChanged`, 9 s after capture | | | | | |

- **Process-targeted Command-V works in Chrome.** Every paste used it and the clipboard was restored every time. The system-wide key was not needed and not tried.
- **Refusing a web composer that is not in front is the V1 design.** Retry and queued insert are V2.
- **Notes captured no composer in the first attempts** and did capture one later, in an existing note and in a new one. The reason for the early misses was not recorded.
- **Not yet tried:** Mail, a native composer after switching away, composer closed, text edited meanwhile.

#### Changes after the first run

Covered by fixture tests only. Each needs a second signed-app run.

- **Second insert refused in web editors.** The field was read back straight after the paste, before the editor had published its new text and cursor. After a paste the inserter now waits for two readings that agree, up to 0.8 s.
- **Replace all refused in web editors.** A selection range was set and checked at once. It is now checked for up to 0.3 s. If the composer is in front and focused and still does not report the range, the inserter presses Command-A and then pastes. A replace-all that leaves other text in the field is reported as "please check".
- **Codex was not recognised as Electron** because its framework has another name. A field captured inside a web area is now pasted into whatever its app, which removes the 300 ms wait.
- **Refusals now say which part differed.** `textChanged` records value or selection, and `composerChanged` records role, subrole, label, identifier or placeholder. The Claude desktop refusal is not fixed: its cause has to be read from this record first.
- **A missing composer now says why** in the debug status line (no focus, focus outside the window, not editable with its role, or protected).

#### Slice 1 results, second signed-app run (14 November 2026)

Read from the `composerInsert` diagnostics of 27 attempts after the changes above.

| App | First insert of an invocation | Replace all, when the checks passed | Second insert, same invocation |
|---|---|---|---|
| Gmail in Chrome | Inserted 3 of 4, 99 to 506 ms; refused once, `textChanged`, in the first invocation after Oko started | Inserted 2 of 2, once by range and once by Command-A (506 ms) | Refused in the third invocation, inserted in the fourth |
| Codex | Inserted 2 of 2, 123 to 135 ms | Inserted 1 of 1 by range | Refused in the first invocation, inserted in the second |
| Claude desktop | Inserted 2 of 3, 130 to 137 ms; refused once, `notFocused` | Inserted 2 of 2 by range | Refused in the first two invocations, inserted four times running in the third |
| Notes | Inserted 2 of 2, accessibility | Inserted 2 of 2 | Refused in the first invocation (after three paragraphs), inserted four times running in the second |

- **Replace all and the direct paste into Codex work.** Codex dropped from about 400 ms to about 130 ms.
- **All 7 text refusals are the same one:** `textChanged` with both value and selection different. Six came on the insert after Oko's own insert. They happened only in the first one to three invocations on each app after Oko started, and stopped after that.
- **The cause is inferred, not measured.** The record said that value and selection differed, not by how much. The likely cause is that the app changed the text or its accessibility reading after Oko read it back: tidied spacing, quotes or line breaks, a cursor published late, or an accessibility tree still being built in the first seconds after Oko first reads an app.
- **The Claude desktop `composerChanged` refusal did not recur.**
- **Still not tried:** a second insert in TextEdit, Mail, a native composer after switching away, composer closed, text edited meanwhile.

#### Changes after the second run

Covered by fixture tests only.

- **The check after Oko's own insert is looser.** Against the capture at invocation, text and selection must still match exactly. After Oko's own insert, the check passes while the field holds the same letters and digits, and the cursor is not compared. New words typed by the user still refuse. A moved cursor no longer refuses: the next insert goes where the cursor is now.
- **The inserter works from the field as it reads at insertion,** not from the kept copy, so a tidied field is selected and compared correctly.
- **`textChanged` now records sizes and positions,** never content: the change in length, whether the letters are the same, whether a reading failed, and the selection before and after. A tolerated difference is recorded on the successful insert as `tolerated:…`. The next run will show whether the inferred cause is right.

#### Slice 1 results, third run (14 November 2026)

- **The user's run captured nothing.** The Window context setting was off in the installed app, so no invocation captured a composer and no insert was attempted. How it came to be off is not known. Window context is now always on: the setting is removed and nothing is stored (Aryaveer's direction, 14 November).
- **Scripted run, straight after a relaunch,** using the debug commands above:

| Target | Result |
|---|---|
| Scratch text file in TextEdit | Inserted 7 of 7 by accessibility, 5 to 18 ms: sentence, sentence, three paragraphs, sentence, replace all, sentence, replace all, all in one capture |
| Local page with an editable area in Chrome | Inserted 8 of 8 by paste to the process, 79 to 121 ms, clipboard restored every time: the same sequence plus one more sentence, replace all by range both times |

- **No difference was tolerated in either target,** so this run does not show whether the looser check fixes the refusals seen in Gmail, Codex, Claude desktop and Notes. A plain editable area does not reproduce them. Those four apps have not been rerun since the change.
- **The scripted run does not cover** the shortcut, the context attachment, Gmail's or an Electron app's own editor, Notes or Mail.

#### Slice 1 results, fourth run (14 November 2026)

Read from the diagnostics of the user's run on the build with the looser check. WhatsApp was added to the scope.

| App | Result |
|---|---|
| Gmail in Chrome | Inserted 5 of 5: a second insert 3 s after the first, an insert after 33 s, replace all by Command-A, and an insert after the cursor had moved (tolerated) |
| Codex | Inserted 5 of 5, including a second insert with a moved cursor and replace all twice; then refused once, `notFocused` |
| Claude desktop | First insert worked. The next 3 were refused, `composerChanged: placeholder` |
| Notes | 7 invocations and no insert attempted. Two left a context packet showing an editable text area was read. Four stored no context at all |
| WhatsApp | 2 inserts reported "inserted, please check" by accessibility in 5 ms; replace all refused, `selectionRefused` |
| Unknown app | 2 invocations with a very small context and no insert attempted |

- **The looser check fixed the second insert** in Gmail and Codex. Two inserts passed with a cursor that had moved.
- **Claude desktop:** its placeholder shows only while the composer is empty, so it was gone after Oko's own insert and the composer no longer matched its description.
- **Notes:** a capture in Notes takes 700 to 950 ms. When the shortcut is released sooner and nothing was said, the request is dropped and the capture is cancelled, so no composer is kept. Nothing recorded this. The two invocations that did keep a context were followed by no insert attempt, and the log does not say why.
- **WhatsApp:** a read-only capture shows its field does not let its text be read or its selected text be set, but does report a character count and a cursor. The accessibility write reported success without a way to check it, so whether those two inserts landed is not known.

#### Changes after the fourth run

- **A placeholder is not compared after Oko's own insert.** Against the capture at invocation it still is.
- **Every capture is recorded** as a `composerCapture` event: the app, the field's role, which readings and writes it offers, or why no composer was kept. A cancelled or failed capture now reports `captureCancelled` or `captureFailed`, and a capture that finished keeps its composer even when its request was dropped.
- **A field that says its selected text cannot be set is pasted into directly,** when it is in front and focused.
- **A field whose text cannot be read is judged by its character count or cursor.** If neither moves, nothing went in: an ignored accessibility write falls back to paste, and an ignored paste is reported as failed. If the count grows by the length of the text, the insert is confirmed. Otherwise it is "please check".
- **Replace all in a field with unreadable text** selects by the character count, or presses Command-A when the field is in front and focused.
- **Capture focused composer in 3 s** is a new debug menu command. It captures without the shortcut, so no recording starts and a quick release cannot cancel it.

Limit: after Oko's own insert into a field with unreadable text, nothing detects that the user has typed since.

Scripted rerun on the final build: the Chrome test page (now with a placeholder that goes when the field has text) inserted 4 of 4, and a scratch TextEdit file inserted 4 of 4. One TextEdit capture reported `focusOutsideWindow` because the script had rewritten the file under the open document; it passed on a fresh file. A read-only capture in Notes kept its composer with everything readable and settable. WhatsApp, Claude desktop, Codex, Gmail and Notes inserts have not been rerun on this build.

#### Slice 1 results, fifth run (14 November 2026)

Read from the `composerCapture` events of the user's run. Gemini's desktop app was added to the scope.

| App | By the shortcut | By the debug capture command |
|---|---|---|
| Notes, in a new note | No composer kept: `windowChanged` twice, `captureCancelled` once | Captured; 2 inserts by accessibility in 52 ms and 30 ms |
| Gemini | No composer kept: `windowAssociationUnavailable` | Captured; insert by accessibility in 57 ms |

- **Cause.** On the shortcut, the capture first ties the app's focused window to the window in the screenshot (same id, bounds and title). When that fails it returned before reading the focused field, so there was no composer. The debug command takes no screenshot, skips that comparison, and so captured.
- **Not known:** why a new note in Notes reads as a changed window, and why Gemini's window bounds differ between the two readings. In both apps the model still gets no focused-field context, because that part of the rule is unchanged.
- **`captureCancelled`** is the quick-release case from the fourth run: the shortcut was let go before the capture finished and nothing was said.

#### Changes after the fifth run

- **The composer is kept even when the window cannot be tied to the screenshot.** It is the app's own focused element, checked to be inside the app's focused window, editable and not protected. The context sent to the model still shows no field in that case.
- A capture that fails for another reason (source changed, no focused window, permission) keeps no composer, as before.

Checks on this build: the full automated run executed 656 tests; the only failures were one panel test that received a real keystroke during the run, and it passed when rerun alone (19 of 19). The scripted rerun inserted 4 of 4 in a scratch TextEdit file and 3 of 3 in the Chrome test page. The shortcut itself cannot be scripted, so Notes, Gemini, Claude desktop and WhatsApp by the shortcut have not been rerun on this build.

#### Slice 1 results, sixth run (14 November 2026)

Read from the diagnostics of the user's run on the build with the fifth-run change. Captures were by the shortcut unless stated.

| App | Capture | Inserts |
|---|---|---|
| Notes | Captured; its text was not readable this time, its count and cursor were | 3 of 3 by accessibility, one with a tolerated moved cursor |
| Gemini | `captureCancelled` once on a quick release, then captured | 4 of 4 by accessibility, replace all twice |
| WhatsApp | Captured, by the debug command | 3 of 3 by paste, including replace all |
| Claude desktop | Captured 3 times by the shortcut; `noFocus` twice by the debug command | 4 of 7 by paste. Failed: `writeIgnored` once (paste posted, field unchanged after 1 s), `notFocused` twice |

- **Notes and Gemini now capture by the shortcut.**
- **Claude desktop is the unreliable one.** The three failures and the two `noFocus` captures have no confirmed cause. The debug commands are clicked in the menu bar, which takes focus from the app, so some of this may come from the test trigger and not from the inserter. That is not established.

#### Robustness pass: after slice 5, before V2

Decided on 14 November 2026 (Aryaveer): slice 1 is committed as it stands and the slices continue. These items are done together after slice 5 and before any V2 work. Slice 3's acceptance inserts into real apps by voice, so it may meet some of them first.

- **Capture the composer apart from the screenshot, as near the shortcut press as possible** (Codex's review). Today it is read inside the same capture, after the window readings.
- **A deliberate focus switch during capture,** to show the kept composer is the one the user invoked on.
- **Claude desktop's failures,** rerun without the menu-bar trigger once slice 3 gives a voice path.
- **Slice 1's own "done when" items not yet run in the signed app:** Mail, composer closed, text edited meanwhile, another app's text field focused, and a native composer after switching away.
- **Why Notes and Gemini fail the window comparison,** which still leaves the model without focused-field context there.
- **A quick release cancels a slow capture** (Notes, Gemini), so no composer is kept.

### Slice 2: the block parser

The architecture is in [BLOCKS.md](BLOCKS.md). It replaces the first idea of one hook in the speech accumulator and one in the timeline, which would have run separate parsers and missed the compact answer.

- **Scanner.** A pure, streaming parser for ```` ```oko <kind> <options> ```` blocks: fence opens, kind, options, raw body, fence closes. It honours longer fences and knows nothing about kinds. Code: [Sources/AgentBlocks](../../Sources/AgentBlocks).
- **Client.** `CodexClient` keeps one scanner per message and emits visible text only, plus one event per block. Whole-message text is scanned where it becomes a timeline row, which is also the history path.
- **Gate.** In `CodexAgentCoordinator`. Blocks are forwarded for action only from a live answer of a running turn. Commentary, a stopped turn and replayed history produce no action.
- **Router.** One handler per kind. Slice 2 registers none, so every block is hidden, recorded and ignored.

Done when the unit tests listed in [BLOCKS.md](BLOCKS.md) pass: every split of a fence across deltas, an unterminated block, a block inside commentary, two blocks in one turn, a body containing a code fence, a replayed conversation, and no surface showing or speaking a block.

**Status, 14 November 2026:** built, and all of those tests pass in the automated suite (695 tests, 8 skipped, 0 failures). The app's behaviour is unchanged, because no handler is registered and the agent prompt does not mention blocks. Not done: a run against the real agent, which first happens in slice 3. What changed from the first design is listed in BLOCKS.md.

### Slice 3: `insert_here` end to end

- **Contract.** Describe `insert_here` in the agent prompt, for every turn. Offering it only in a turn that captured a composer is V2 (decided 14 November 2026, Aryaveer).
- **Handler.** Parser output goes to the `insert_here` handler, which calls the inserter when the block closes. Only the first block since the turn's latest input runs.
- **Outcome.** The host shows "Inserted in <app>", "Couldn't insert" with Copy, or "Inserted, please check". The draft is shown in the timeline in place of the block.
- **Cancellation.** Stop, a new invocation, or a superseded turn before the block closes means no insert.

Done when "write a reply" inserts into Gmail and Mail by voice, a selection is replaced, `replace=all` rewrites a draft, and a cancelled turn inserts nothing.

#### Slice 3 status (14 November 2026)

Coded and covered by unit tests: the automated suite ran 696 tests with 8 skipped and 0 failures, and the 6 handler tests, added to the suite list afterwards, pass. The signed build is installed. Not yet run with the real agent, so the "done when" above is still open.

After that run the contract in the agent prompt was cut to about half its length (one lead sentence, the example and three bullets), at Aryaveer's request, and the signed build was rebuilt and installed with it. `AgentInstructionTests` and `CodexClientTests` pass with the shorter text (99 tests, 0 failures); the full suite was not rerun for that change.

- **Contract.** A paragraph, one example and five rules in section 3 of [agent.md](../../Resources/prompts/agent.md). It is part of the shared instructions sent when a chat starts or resumes. The agent learns whether there is a field, a selection or a caret from the window context attached to the request. A chat that is already open keeps its old instructions until it is resumed, which happens when Oko restarts.
- **Handler.** [InsertHereHandler.swift](../../Sources/HostActions/InsertHere/InsertHereHandler.swift). The target is the composer captured for the voice invocation that the running turn last took in. The target store now records which invocation its composer belongs to, and the handler inserts only when the two match. `replace=all` is the only option read; any other option is ignored and counted.
- **Outcome.** The answer row shows the draft as plain text in a card, with the host's line and a Copy button, in the panel and in the notch. The notch also shows the line as a notice. Nothing about the outcome is spoken. The outcome is kept in memory only, so a reopened chat shows the draft and Copy without it.
- **Cancellation.** Stop and a superseded turn are refused by the gate from slice 2. Pressing the shortcut again gives up the earlier composer at once, so a draft still being written for it is not inserted and is shown with Copy.
- **A follow-up taken into a running turn** lets a block run again. A spoken one moves the turn to the composer captured for it; a typed one keeps the composer the turn had.
- **Every block that reaches the handler is recorded** as an `insertHere` event: ran, duplicate, empty, no composer or superseded, with no text. The insert itself is recorded as `composerInsert`, as before.

Not built in this slice:

- **A "Drafting…" line while the block is being written.** The answer's own words show, then the draft appears when the block closes.
- **A typed request never inserts,** as in the V1 scope above. The agent now knows the block in every turn, so it may write one there; the draft is then shown with "Couldn't insert" and Copy.
- **A reply that is only a block** shows its draft card in the panel and the notch conversation, but has no text for the notch's one-line preview or for speech.

Tests: `InsertHereHandlerTests` in [ComposerInsertTests.swift](../../Tests/ComposerInsertTests.swift) (insert, `replace=all`, typed turn, no composer, new invocation, first block only, follow-ups, refused insert), one wiring test in [CodexAgentCoordinatorTests.swift](../../Tests/CodexAgentCoordinatorTests.swift) from the gate to the handler, the prompt check in `AgentInstructionTests`, and a reducer test for the notch's Copy.

#### On hold: what to pick up

The work stopped here on 14 November 2026 so that slice 3 can be used in ordinary conversations before anything is built on it. No structured voice test was run. On resuming:

- **Read the diagnostics from that use:** `insertHere`, `composerInsert`, `agentBlock` and `composerCapture`. They hold no text.
- **Check the main unknown:** whether the agent writes the block from the short prompt, or edits the field with computer use, or says the text was inserted. Fix the wording before slice 4, because Refine and Undo depend on the block.
- **Check for blocks in turns with no composer** (typed requests show "Couldn't insert" with Copy). If they are common, the per-turn offer listed under V2 in README.md moves up.
- **Record the slice 3 "done when" results** here, then continue with slice 4.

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
