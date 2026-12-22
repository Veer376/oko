# Quick composer insert

**Status:** design decided on 13 November 2026. The inserter (slice 1 of [PLAN.md](PLAN.md)), the block parser (slice 2, [BLOCKS.md](BLOCKS.md)) and `insert_here` end to end (slice 3) are coded. Slice 3 has not yet been run against the real agent in a structured test. The buttons and the receipt are not coded. The work is on hold since 14 November 2026 while Aryaveer uses slice 3 in his normal conversations; see PLAN.md for what to pick up. Open items are listed at the end and are not decisions.

## Goal

You invoke Oko on an email or message composer and say "write me an email". The draft goes straight into that composer, and Oko shows Refine, Undo and Copy. It must feel fast and never put text in the wrong place.

This is the "Write this" promise in [the launch checklist](../product/LAUNCH_CHECKLIST.md).

## V1: what we build

### The contract with the agent

The agent ends its reply with a fenced block:

````
```oko insert_here replace=all
Hi Priya,
Thanks for the notes…
```
````

- The fence language is `oko`. The action name follows it. Options sit on the same line.
- The body is the raw text to insert. It is not quoted or escaped.
- `replace=all` is the only option. Without it, the host replaces the selection if there was one at invocation, and otherwise inserts at the cursor.
- The agent supplies only the text. There is no target argument.
- The action is fire-and-forget. The agent gets no result in that turn.
- The agent's spoken or written words stay neutral ("Here's a draft"). It must not claim the text was inserted.

### What the host does

- **Owns the target.** The target is the composer the user invoked Oko on. The host keeps a live handle to it for the turn. Today the capture stores only a description (role, label, ancestors); see [WindowContext.swift](../../Sources/Context/WindowContext.swift).
- **Takes the target from the app's focus.** The composer is the app's focused element, inside its focused window, editable and not protected. It is kept even when that window cannot be tied to the screenshot, in which case the model is shown no field.
- **Tells the agent about the action only in a turn that has a field.** The contract is its own short file, `Sources/Agent/prompts.dictation.md`, added to the turn's instructions when the invocation captured an unprotected focused field (decided 28 November 2026, Aryaveer; until then it sat in the shared prompt for every turn). It tells the agent that a request about the field's text is answered in the field, and that words meant as the field's text (dictation) are typed as said, cleaned the way a careful typist would; that rule was added on 28 November 2026, in a new file beside the earlier `prompts.insert_here.md`, after the [dictation intent eval](../../evals/dictation-intent/README.md) raised intent accuracy from 90–92% to 99–100% on 91 tasks. See [Oko instructions](../agent/OKO_INSTRUCTIONS.md).
- **Inserts only into the composer of the invocation behind the turn.** A request typed in Oko's panel has none, so a block in that turn inserts nothing and the draft is shown with Copy.
- **Checks at the moment of insertion, not at capture:**
  1. The composer still exists.
  2. It still matches the captured description and is editable.
  3. The selection or text is unchanged since capture.

  After the host's own insert into that composer, the third check compares letters and digits only and does not compare the cursor, because editors tidy inserted text and publish the cursor late.
- **Refuses safely.** If a check fails, nothing is inserted. The host shows the draft with a Copy button and records the reason.
- **Picks the method by app.** Native fields are written through the kept handle. Web composers are pasted into, with the paste sent to that app's process and the clipboard restored. A web composer must still be in front and focused.
- **Runs a block once.** A block runs live, when it closes, from the final message of the current turn. It never runs from history. Only the first `insert_here` since the turn's latest input runs.
- **Hides the block** from the timeline and from speech as soon as the fence opens.
- **Reports the outcome itself.** The draft retains the destination or warning in both conversations. The notch briefly says “Inserted” (target app icon, or down arrow), “Check insertion,” or “Couldn’t insert.” These cues are visual and a late result stays on its original draft instead of announcing over a newer interaction.
- **Feeds a receipt into the next turn** so Refine and Undo know what was inserted and where.
- **Refuses password fields.**

### Buttons

- Refine, Undo and Copy appear in the notch.
- The agent sends them as an `oko actions` block whose body is a small JSON list.
- Refine sends words to the agent as if the user had said them. A Refine turn has no fresh capture, so it reuses the target from the previous receipt, with the same three checks.
- Undo is run by the host, with no model step.
- Copy puts the text on the clipboard.

### Code layout

Three pieces, owned by the Swift host. Since 19 November 2026 they sit with the other host actions; see [host actions](../host-actions/README.md).

1. **Parser.** Turns the message stream into blocks. It knows nothing about kinds. The agent client runs it once per message, so every surface receives text with the blocks already removed. See [BLOCKS.md](BLOCKS.md). It lives in `Sources/AgentBlocks` with the router.
2. **One handler per kind.** Each validates its block and runs it, and records its outcome in the shared ledger. A new kind is one new handler. `insert_here` is in `Sources/HostActions/InsertHere`.
3. **Target store.** Holds the live composer handle, runs the checks and produces the receipt.

Unknown kinds are ignored, so kinds can be added one at a time.

## How we got here

### Three ways to give the agent an action

| Channel | Use when | Decision |
|---|---|---|
| Inline block | The host already holds the target and the outcome does not change the reply | Used for `insert_here` and buttons |
| CUA API inside the script tool | The agent must look, act and look again | Kept for driving apps; `app.typeText` stays there |
| Direct tool | A single action whose result the agent must read | Not built. It costs the same round trip as a script call and does less |

The question that picks the channel: does the agent need to see the result before it decides what to do next?

### Where the text goes

We compared typing into whatever composer is active, capturing the composer at invocation and checking before insertion, and executing blindly and reporting failure to the agent. We chose the captured composer with checks at insertion. Because the host holds the target, the agent cannot aim wrong, which is what makes fire-and-forget sound.

### Choices we rejected, and why

- **A JSON string payload.** Emails contain quotes and line breaks, and escaping them is where models slip.
- **A bare fence name or `json`.** The agent also shows real code and real JSON. A dedicated `oko` tag lets the host hide the block before the body streams.
- **A script form** such as `const result = insert_text(text); if (!result) …`. In fire-and-forget the agent never sees `result`, so that logic cannot run. Fallback is the host's job, and real logic belongs in the CUA script tool.
- **Call syntax** such as `insert_here(replace=all)`. Parentheses invite putting the text inside them, which brings back escaping, and they suggest a return value.
- **The names `input_text`, `input_here`, `input_there`, `write_there`.** "Here" says the target is where the user was. `input_text` reads as general typing and collides with CUA's `typeText`. "Insert" already means "replace the selection, or add at the cursor" on macOS.
- **An option named `target: "selected_text" | "all"`.** It is the same as `replace=all` with an implicit default. The word "target" is reserved for *which field* in V2.
- **Always replacing the whole field.** It can destroy formatting and text the user did not ask to change, and it makes Undo larger.

### The wrong-composer case

The agent could run CUA tools for a while and then emit `insert_here` meaning a field it found itself. The three checks prove the captured composer still exists, not that the agent meant it. We considered three defences:

- **A host rule:** if any CUA call ran in the turn, show an Insert button and do not auto-insert. Dropped. It also blocks the legitimate "look this up, then write it here", and a bare Insert button in the notch does not say where the text will go.
- **The agent echoes the composer's signature.** Rejected. The agent has only one signature in context, so echoing it proves nothing about intent, and a miscopied signature would refuse a correct insert.
- **A short host-issued `target_id`.** Deferred to V2.

We accept the rare case in V1. A clear description and the composer context should prevent it, and the damage is small: the text lands in the invoked composer, is never sent, the host says where it went, and Undo removes it.

### Visuals

HeyClicky's drawing program is for marks on the user's screen timed to speech. Buttons, text, code and charts live in Oko's own surface, which is a different job. Text and code are already the assistant's normal reply. So V1 adds only the `actions` block. Charts, cards, on-screen marks, HTML and video are parked.

## V2: experiments, one at a time

- **`target_id`.** The host issues a short id per captured field and the agent passes it back. Try it when a turn can have more than one possible field, or if logs show the wrong-composer case happening.
- **In-app controls.** Float the same buttons beside the composer instead of in the notch. The work is following window moves, scrolling, spaces and focus without taking focus.
- **Background insertion in web composers.** V1 needs a web composer in front and focused. Test whether a paste sent to the browser's process lands while the browser is in the background, and what Chrome does with it.
- **Retry and queued insert.** When an insert fails because the composer is not focused, the host keeps the text. A host-run Retry button brings the app forward and inserts the same text, or the insert is queued and runs as soon as the user returns to that composer. No model turn is needed.
- **Send to the page, not just the browser.** Once a browser extension exists, insert into the exact page and field through it.
- **Offer the action per turn.** Send the `insert_here` contract with a turn only when that turn captured a composer, and say whether there is a selection. This needs the per-turn instruction packet to carry more than the response style, and to be put together after the capture finishes and not when the shortcut is pressed. Try it if the agent writes blocks in turns with no composer, or misses them in apps where the window context shows no field.
- **Move to a tool call if failures grow.** If the V1 failure log shows inserts failing often, give the agent the result so it can react. This does not make the insert itself more reliable.

## Open, not decided

- **How the text physically gets in, per app.** Measured for TextEdit, a Chrome test page and Gmail in [VALIDATION_RESULTS.md](VALIDATION_RESULTS.md); Notes, Mail and WhatsApp are unmeasured. The build order is in [PLAN.md](PLAN.md).
- **The Undo rule.** Proposed: the host stores the text it replaced and restores it only if the inserted text is still there unchanged; otherwise Undo is disabled.
- **Plain text or rich text.** V1 was proposed as plain text only; this is still being discussed.

## Separate track

Foreground delivery, desktop coordinates, browser control and whether the driver's own script tool replaces Oko's wrapper are CUA decisions and are not part of this design.
