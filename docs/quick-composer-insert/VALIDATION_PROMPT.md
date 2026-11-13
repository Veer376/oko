# Validation prompt: how text gets into a composer

Paste everything below the line into Codex. It is written to Codex.

---

You are validating one question for Oko, the macOS voice companion in this repository. Read [docs/quick-composer-insert/README.md](README.md) first for the design this supports.

## The question

For each app below, which method lets a host process put text into a composer that was captured earlier, and how do we know the text really arrived?

Answer it for three operations and four situations, with evidence. Do not change product code. This is a measurement, not an implementation.

## Rules that are not negotiable

1. **Never send anything.** Never press Return or Enter in any app. Never click a Send button. In chat apps a newline typed as a key is a send.
2. **Use only safe destinations.** A new email draft with no recipient. Slack: the user's direct message to themself. WhatsApp: the user's "message yourself" chat. If a safe destination is not available, skip that app and say so.
3. **Do not change permissions.** If the harness is not trusted for Accessibility, stop and tell the user which process needs it. Do not prompt, edit TCC, re-sign anything or touch `CuaDriverLocal.app`.
4. **Do not modify `Sources/`, `Tests/`, `ComputerUse/` or `project.yml`. Do not commit.** Build the harness in `evaluations/composer-insert-validation/`.
5. **Insert only synthetic text.** Every inserted string contains a unique marker such as `OKO-7F3A-<run id>`. Log only your own synthetic text and markers. Do not record the contents of other fields, other chats or other windows.
6. **Restore the clipboard** after any method that uses it, and verify it was restored.
7. **The user must be present.** Before each app, ask the user to open the safe composer and confirm. Ask them to keep hands off during a run. At the end, ask them to discard the drafts.
8. **Report truthfully.** A skipped or unverifiable cell is reported as such. Never infer a pass.

## What is already known (treat as hypotheses to test)

- Oko's capture finds the focused field through the Accessibility API and asks Electron apps to expose their tree by setting `AXManualAccessibility`. See `Sources/Context/NativeWindowContext.swift`. Your harness must do the same, or Chrome and Electron fields may not appear.
- The CUA driver's `type_text` sets `kAXSelectedText`, and falls back to synthetic key typing for Chromium and Electron. Its own notes say an accessibility read-back is not proof that a web page saw the text, and that WebKit ignores `AXValue` writes.
- Another product inserts into Chrome through the pasteboard and reports focus loss and pasteboard failure as distinct errors.

## The harness

Write a small Swift command-line tool. It must mirror the product flow in two separate steps:

1. **Capture.** Find the focused text element of the frontmost app, keep the live `AXUIElement`, and record its role, subrole, label, identifier, placeholder, value, selected text, selected range and which attributes are settable.
2. **Insert, later.** Using only the kept handle, apply one method and one operation.

It writes one JSON line per attempt to `evaluations/composer-insert-validation/results.jsonl`.

### Methods

| Id | Method |
|---|---|
| A | Set `kAXSelectedTextAttribute` on the kept element (after setting `kAXSelectedTextRangeAttribute` when the operation needs it) |
| B | Set `kAXValueAttribute` to the full new value |
| C1 | Unicode key events posted to the app's process id |
| C2 | Unicode key events posted to the system event tap (needs the field focused) |
| D | Save the pasteboard, write the text, post Command-V, restore the pasteboard |

For C1 and C2, use single-line text only. Never emit a Return key.

### Operations

| Id | Operation | Setup |
|---|---|---|
| O1 | Insert at the cursor | Field holds `before | after` with the cursor at the bar |
| O2 | Replace the selection | Field holds three words with the middle one selected |
| O3 | Replace everything | Field holds two lines |

Also run O1 once on an empty field.

### Text cases

- **T1:** one short line with the marker.
- **T2:** about 900 characters in three paragraphs, with quotes, an apostrophe, an emoji and one line of Hindi. Use T2 only with methods A, B and D, and never in Slack or WhatsApp with a method that types keys.

### Situations

| Id | Situation |
|---|---|
| F | The composer is still focused; insert immediately |
| L | The composer is still focused; insert 60 seconds after capture |
| W1 | Another window or tab of the same app is in front |
| W2 | A different app is in front, with a decoy text field focused (an empty TextEdit document) |

In W1 and W2, first record whether the kept handle is still valid, and the exact error if not.

## How to verify

An API success code is not evidence. For every attempt collect all of these:

- **V1, fresh read-back.** Look the element up again from the app, do not reuse the kept handle, and read its value.
- **V2, screenshot.** Capture only the target window and look at it. The marker must be visible in the right place.
- **V3, the app's own model.** Use the strongest available:
  - Fixture page (below): the on-page event counters and mirrored value.
  - Gmail: the draft still holds the text after the compose window is closed and reopened from Drafts.
  - Slack and WhatsApp: switch to another chat and back, and the draft is still there. Do not send.
  - Native apps: V1 and V2 are enough.
- **Decoy check (W2 only).** The decoy field must be unchanged. Text in the decoy is the worst possible result; flag it loudly.
- **Side effects.** Record the frontmost app, the focused element, the pointer position and the clipboard before and after. Any change is a finding.

Classify each attempt:

| Result | Meaning |
|---|---|
| PASS | V1, V2 and V3 all agree, the decoy is clean, and nothing else changed |
| AX-ONLY | The Accessibility read says yes but the screen or the app's model says no. This is a false positive and must be listed separately |
| WRONG-PLACE | Text appeared anywhere other than the target |
| FAIL | The text did not arrive |
| REFUSED | The call returned an error; record the code |
| SKIPPED | Not run; give the reason |

Run each cell three times on a fresh field. A cell passes only at three out of three. Report anything flaky.

Also record for each PASS:

- **Time** in milliseconds for the insert call. This matters for T2 with key typing.
- **Readability.** Whether the value, selection and range could be read correctly before the insert. The design's safety checks depend on this.
- **Undo.** First, restore the previous text with the same method and verify it. Second, press Command-Z once in the app and record what it reverted.

## The fixture page

Create `evaluations/composer-insert-validation/fixture.html` and open it in Chrome from disk. It contains an `<input>`, a `<textarea>` and a `contenteditable` div. A script counts `beforeinput`, `input`, `keydown` and `paste` events for each and shows the counts and the current value in a visible, labelled status line. This separates "Chrome ignores this method" from "Gmail ignores this method".

## Order of work

Stop and report if a stage fails in a way that means the harness is wrong.

1. **Preflight.** Confirm Accessibility and Screen Recording trust for the harness process and record which process holds them. Record the macOS version and each app's version and bundle id.
2. **Prove the harness.** TextEdit and the Chrome fixture page, situation F, every method and operation. If method A fails in TextEdit, the harness is broken; fix it before going on.
3. **Real apps, situation F.** Notes, Mail (new message body), Gmail compose body in Chrome, Slack, WhatsApp. Every applicable method and operation.
4. **Situations L, W1 and W2.** Only for app and method pairs that passed F.
5. **Optional, last.** In Mail and Gmail, paste an HTML flavour through method D and record whether bold and a link survive.

## What to deliver

Write `docs/quick-composer-insert/VALIDATION_RESULTS.md` containing:

1. An environment table.
2. One matrix per app: method by operation by situation, with the classification.
3. A table of the best method per app for F and for W1/W2, built only from PASS cells.
4. Every AX-ONLY and WRONG-PLACE result.
5. Everything skipped or unknown, with the reason.
6. The harness path, how to rerun it, and the path of the raw log.

Say plainly what this run does not prove: it measures the methods from a scratch tool, not from the signed Oko app.
