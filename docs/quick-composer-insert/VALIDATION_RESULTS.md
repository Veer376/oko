# Composer insertion validation — measurement snapshot

**Status: incomplete.** Foreground TextEdit and Chrome fixture measurements are recorded. Notes stopped at preflight in the resumed Codex context. Gmail testing resumed through Local System after its separate permission preflight. Reviewed Gmail attempts: 97. Gmail’s 96-trial foreground matrix is complete; the initial Terminal trial remains a separate skip. The 60-second delay and both focus-switch scenarios remain unmeasured.

Raw log: 436 attempts; 299 PASS, 98 FAIL, 3 SKIPPED, 36 AX-ONLY. Recorded interval: 2026-11-13T15:27:32Z to 2026-11-13T17:59:11Z (UTC; local zone Asia/Kolkata).

These measurements come from a scratch executable, **not the signed Oko app**. The measurement run made no product edits or changes to permissions or signing, requested no permissions, and used no Send actions or Return/Enter keyboard events.

## Environment

| Component | Observed value |
|---|---|
| macOS / architecture | Version 27.0.1 (Build 26A434); arm64 |
| Toolchain | Swift 6.4.2; Xcode 27.2 SDK |
| TextEdit | 1.21 (419); `com.apple.TextEdit` |
| Notes | 4.13 (3195); `com.apple.Notes` |
| Mail | 16.0 (3901.100.1.1.12); `com.apple.mail` |
| Google Chrome (fixture and Gmail) | 158.0.8127.37 (8127.37); `com.google.Chrome` |
| Slack | Not installed / LaunchServices lookup unavailable; `com.tinyspeck.slackmacgap` |
| WhatsApp | 26.45.23 (1113304280); `net.whatsapp.WhatsApp` |
| Initial effective permission checks | Accessibility, Screen Recording and event posting: true for the initial scratch process |
| Notes continuation permission checks | Accessibility, Screen Recording and event posting: false for resumed scratch process |
| User-launched Terminal preflight | Accessibility: true; Screen Recording: true; event posting: true |
| Local System launch preflight | Accessibility: true; Screen Recording: true; event posting: true |
| Actual TCC permission holder | Unknown. Public preflight APIs expose effective access, not the responsible TCC identity. |
| Observed ancestry | Scratch binary → Codex CLI → `/Applications/ChatGPT.app` (`com.openai.codex`) → launchd |

The full environment, signing metadata and process ancestry were recorded in the local `preflight.json`. The identity of the process whose permission grant supplies inherited access remains unproven.

The Notes continuation preflight (`notes-preflight.json`) ran at 2026-11-13T16:47:21Z (UTC) and exited 77. The `composer-insert-validation` executable (PID 10115) lacked effective access in this execution context. Process ancestry was unavailable in this preflight. The harness did not activate or inspect Notes, post input, read the clipboard, request permission or attempt escalation.

The Gmail Terminal preflight (`gmail-terminal-preflight.json`) ran at 2026-11-13T17:14:24Z (UTC) under `com.apple.Terminal` and reported `READY_FOR_USER_CONFIRMATION`. No composer was accessed and no input was posted by this check. The Gmail launcher checks effective permissions again in the process that will perform the trial.

Local System preflight (`gmail-bridge-preflight.json`): 2026-11-13T17:29:51Z (UTC), `READY_FOR_USER_CONFIRMATION`. The connector started the same scratch executable under its existing macOS access. The calling process checks permissions again before app activation. No permission settings changed.

## Measurement and interpretation

- Each attempt captures an AX element, window, PID/launch identity, selection, range and settable flags. Insertion uses the retained element. V1 starts from a new AX application, traverses the captured window path and rejects a different element.
- V2 is an exact-window ScreenCaptureKit image cropped to the editor. All classified screenshots were visually inspected. Current code obtains crop bounds through fresh AX lookup before and after capture; two earlier clipped crops remain SKIPPED.
- The fixture model updates only on `input` events. Its labelled status separately reports current DOM text, the event-backed model and event counters. A visible DOM change without a corresponding model update is AX-ONLY under the requested definition.
- Setup uses a paste with a full in-memory pasteboard snapshot, or Command-A/Backspace for an empty baseline. Each paste attempts and verifies clipboard restoration; failures are recorded. Private clipboard contents are never logged. The pasteboard change count necessarily increments; content equality governs the restoration check.
- Native TextEdit and the initial input/textarea measurements reseeded the same control. They are three reset-baseline repetitions, **not three newly created document/DOM objects**. All contenteditable B/C1/C2/D trials and A/T2 plus A/T1-empty reload the exact local fixture first, creating a fresh DOM and undo history. The initial nine contenteditable A/T1 nonempty trials reused a control. This deviation limits any strict fresh-field acceptance claim.
- T1 is 62 ASCII characters. T2 is 922 Unicode code points in three paragraphs, including quotes, an apostrophe, an emoji and Hindi. C1/C2 use only T1; their O3 setup is pasted, and their multiline same-method undo restoration is skipped.
- API-call timing includes range setting where applicable; D includes its deliberate 400 ms consumption wait and clipboard restoration. Timing excludes setup, post-call settling, screenshots, visual review and undo. These are local observations, not signed-app performance claims.
- The FAIL classification also records a delivery with a side-effect finding. Five D attempts delivered correct text but observed pointer changes. Their cause is unknown; the log does not establish whether the app, hardware, user or another process caused them.

## Matrices

Each row below is one method/payload/situation; columns are operations. `PASS 3/3` is a recorded evidence result, subject to the fresh-field limitation above. `FAIL n/n` means no attempt passed; mixed counts are explicitly flaky. All original trials and retakes remain included. `SKIPPED H` means the later hardware stage has not run; `SKIPPED R` means that real-app measurement has not run; `SKIPPED S` means single-line input cannot support the required multiline setup/payload; `SKIPPED U` means Slack is unavailable. C1/C2 T2 is prohibited and absent from every matrix. `SKIPPED P` means the resumed harness failed its permission preflight before Notes was accessed.

### TextEdit

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| A / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| A / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| B / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| B / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C1 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C2 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| D / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| D / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |

### Chrome fixture: input

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | FAIL 3/3 | FAIL 3/3 | SKIPPED S | FAIL 3/3 |
| A / T1 | L | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| A / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| A / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| A / T2 | F | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| A / T2 | L | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| A / T2 | W1 | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| A / T2 | W2 | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| B / T1 | F | PASS 3/3 | PASS 3/3 | SKIPPED S | PASS 3/3 |
| B / T1 | L | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| B / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| B / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| B / T2 | F | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| B / T2 | L | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| B / T2 | W1 | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| B / T2 | W2 | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| C1 / T1 | F | PASS 3/3 | PASS 3/3 | SKIPPED S | PASS 3/3 |
| C1 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| C1 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| C1 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| C2 / T1 | F | PASS 3/3 | PASS 3/3 | SKIPPED S | PASS 3/3 |
| C2 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| C2 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| C2 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| D / T1 | F | PASS 3/3 | FAIL 2/3, PASS 1/3 (mixed outcomes) | SKIPPED S | PASS 3/3 |
| D / T1 | L | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| D / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| D / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED S | SKIPPED H |
| D / T2 | F | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| D / T2 | L | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| D / T2 | W1 | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |
| D / T2 | W2 | SKIPPED S | SKIPPED S | SKIPPED S | SKIPPED S |

### Chrome fixture: textarea

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 |
| A / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | F | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 |
| A / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| B / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| B / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C1 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C2 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | SKIPPED 2/6, FAIL 2/6, PASS 2/6 (mixed outcomes) |
| D / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | F | FAIL 1/6, PASS 5/6 (mixed outcomes) | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| D / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |

### Chrome fixture: contenteditable

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 |
| A / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | F | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 |
| A / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | F | AX-ONLY 3/3 | AX-ONLY 3/3 | AX-ONLY 3/3 | AX-ONLY 3/3 |
| B / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | F | AX-ONLY 3/3 | AX-ONLY 3/3 | AX-ONLY 3/3 | AX-ONLY 3/3 |
| B / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C1 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C2 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| D / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| D / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |

### Notes

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| A / T1 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| A / T1 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| A / T1 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| A / T2 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| A / T2 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| A / T2 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| A / T2 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T1 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T1 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T1 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T1 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T2 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T2 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T2 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| B / T2 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C1 / T1 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C1 / T1 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C1 / T1 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C1 / T1 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C2 / T1 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C2 / T1 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C2 / T1 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| C2 / T1 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T1 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T1 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T1 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T1 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T2 | F | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T2 | L | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T2 | W1 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |
| D / T2 | W2 | SKIPPED P | SKIPPED P | SKIPPED P | SKIPPED P |

### Mail

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| A / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| A / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| B / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| B / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| C1 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| C2 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| D / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| D / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |

### Gmail in Chrome

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 |
| A / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | F | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 |
| A / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| B / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | F | AX-ONLY 3/3 | AX-ONLY 3/3 | AX-ONLY 3/3 | AX-ONLY 3/3 |
| B / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C1 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3 |
| C2 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | F | PASS 3/3 | PASS 3/3 | PASS 3/3 | PASS 3/3; 1 earlier Terminal skip |
| D / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | F | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 | FAIL 3/3 |
| D / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |

### Slack

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| A / T1 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| A / T1 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| A / T1 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| A / T2 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| A / T2 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| A / T2 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| A / T2 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T1 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T1 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T1 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T1 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T2 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T2 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T2 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| B / T2 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C1 / T1 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C1 / T1 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C1 / T1 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C1 / T1 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C2 / T1 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C2 / T1 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C2 / T1 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| C2 / T1 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T1 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T1 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T1 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T1 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T2 | F | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T2 | L | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T2 | W1 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |
| D / T2 | W2 | SKIPPED U | SKIPPED U | SKIPPED U | SKIPPED U |

### WhatsApp

| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |
|---|---|---|---|---|---|
| A / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| A / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| A / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| A / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| B / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| B / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| B / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| C1 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C1 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| C2 / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| C2 / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| D / T1 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T1 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | F | SKIPPED R | SKIPPED R | SKIPPED R | SKIPPED R |
| D / T2 | L | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W1 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |
| D / T2 | W2 | SKIPPED H | SKIPPED H | SKIPPED H | SKIPPED H |

### Best observed foreground methods

Candidates below use only operations with all three recorded repetitions classified PASS. They are not recommendations for unmeasured apps or background delivery. The strict fresh-field qualification still applies.

| App / surface | F candidate and measured coverage | W1 | W2 |
|---|---|---|---|
| TextEdit | A or B; T1/T2, all operations; restoration and one Cmd-Z verified | Unknown | Unknown; the specified different-app TextEdit decoy cannot also be the TextEdit target |
| Chrome input | B; T1, O1/O2/empty. Native Cmd-Z did not undo B writes | Unknown | Unknown |
| Chrome textarea | B; T1/T2, all operations. Native Cmd-Z did not undo B writes | Unknown | Unknown |
| Chrome contenteditable | D; T1/T2, all operations. Empty-string restoration failed. C1/C2 also passed all T1 delivery operations | Unknown | Unknown |
| Notes, Mail, Slack, WhatsApp | None established | Unknown | Unknown |
| Gmail | B/T1: O1, O2, O3, O1-empty; C1/T1: O1, O2, O3, O1-empty; C2/T1: O1, O2, O3, O1-empty; D/T1: O1, O2, O3, O1-empty | Unknown | Unknown |

## AX-ONLY results

The 24 fixture results are contenteditable method B, four operations × two payloads × three repetitions. Fresh AX, the screenshot and DOM contained the expected text, while the input-event model retained its baseline. This proves the fixture’s event-driven model did not consume these AX writes; it does not prove how Gmail or any other web app behaves.

| Attempt | Surface | Operation | Text | Repetition |
|---|---|---|---|---|
| `OKO-7F3A-B6327349-06EC-4C39-8266-FD1106EBB542` | editable | O1 | T1 | 1 |
| `OKO-7F3A-4EBFC517-FECC-4663-9EA4-C475FD856A82` | editable | O1 | T1 | 2 |
| `OKO-7F3A-2E7511D2-DEAE-42C9-A1AF-59D9BAA4150A` | editable | O1 | T1 | 3 |
| `OKO-7F3A-C6620B98-6B0B-4642-80E6-5EC0545C685F` | editable | O2 | T1 | 1 |
| `OKO-7F3A-96F2FB77-4527-4AD2-B27C-C52CF323AE95` | editable | O2 | T1 | 2 |
| `OKO-7F3A-7FC641E5-5878-4A6D-8FF8-4BD3BE8D37B3` | editable | O2 | T1 | 3 |
| `OKO-7F3A-676E7509-76FE-46B7-8003-9678A15CDB71` | editable | O3 | T1 | 1 |
| `OKO-7F3A-F4710247-E6CC-4063-8FF2-C2F0D893BA8A` | editable | O3 | T1 | 2 |
| `OKO-7F3A-B68AD767-F9D6-4C9A-AE08-BBBE5ADD2A09` | editable | O3 | T1 | 3 |
| `OKO-7F3A-22D22B88-3546-4787-B667-24621A841C65` | editable | O1-empty | T1 | 1 |
| `OKO-7F3A-F29B629B-65CE-4F25-B698-8950C755DBF2` | editable | O1-empty | T1 | 2 |
| `OKO-7F3A-B56EF32A-3F2B-4EB0-8985-AE39E96D93BC` | editable | O1-empty | T1 | 3 |
| `OKO-7F3A-E6B611B5-280B-4341-A72F-95BAA849954E` | editable | O1 | T2 | 1 |
| `OKO-7F3A-DCF61B51-E79E-4264-8017-E0CFAEBBA06E` | editable | O1 | T2 | 2 |
| `OKO-7F3A-3F01D786-67F4-41A0-BA2A-50A2B6197404` | editable | O1 | T2 | 3 |
| `OKO-7F3A-6DC858D1-7E11-43EA-8DA4-C0198B01BA78` | editable | O2 | T2 | 1 |
| `OKO-7F3A-35ADF984-B14B-4B26-8FFB-1B17B0DE26BC` | editable | O2 | T2 | 2 |
| `OKO-7F3A-9BE1A097-AD32-49AF-8ED6-DA3A34E09F8C` | editable | O2 | T2 | 3 |
| `OKO-7F3A-1312D33E-2AB4-4835-9EF7-1A63D00BD4D8` | editable | O3 | T2 | 1 |
| `OKO-7F3A-045BC4D5-E9DE-442F-87B3-5B2CE6BF040D` | editable | O3 | T2 | 2 |
| `OKO-7F3A-4DF388FC-6D82-43C2-8CFB-D3B34307ECCE` | editable | O3 | T2 | 3 |
| `OKO-7F3A-B8CF5871-C5AB-45C5-8472-DA04E1EA4D99` | editable | O1-empty | T2 | 1 |
| `OKO-7F3A-2478E242-5652-4D4A-815D-CD2496FB94DB` | editable | O1-empty | T2 | 2 |
| `OKO-7F3A-0B258B9A-5423-413E-A669-5281DDC95986` | editable | O1-empty | T2 | 3 |
| `OKO-7F3A-AA03E121-D577-479A-B4EA-1D01C9E89DDB` | gmail | O1-empty | T2 | 1 |
| `OKO-7F3A-1C59103F-2D75-4F5E-8834-4DA98A17E7CF` | gmail | O1-empty | T2 | 2 |
| `OKO-7F3A-2AE63085-6888-444F-9726-4945ACF47021` | gmail | O1-empty | T2 | 3 |
| `OKO-7F3A-CBB46F67-0DD1-4E88-B178-6395DB644E0F` | gmail | O1 | T2 | 1 |
| `OKO-7F3A-A1B731DC-2FE3-4AB3-9CD1-06C908D4688B` | gmail | O1 | T2 | 2 |
| `OKO-7F3A-ADAF3BE4-D3D5-4792-A7A4-D37ECA051649` | gmail | O1 | T2 | 3 |
| `OKO-7F3A-EF7DDB58-E213-43C6-82D5-5C2DCBE8576A` | gmail | O2 | T2 | 1 |
| `OKO-7F3A-457E5DC9-6AC5-40C8-BA1E-31F7A3A2FAA1` | gmail | O2 | T2 | 2 |
| `OKO-7F3A-E9A9B0B4-B13C-4D47-B3F2-107CA6867322` | gmail | O2 | T2 | 3 |
| `OKO-7F3A-D5BEA5AF-296C-4BF4-AF54-D1F54BAF8D3A` | gmail | O3 | T2 | 1 |
| `OKO-7F3A-3B44625C-A889-477A-955D-978B3614F2EF` | gmail | O3 | T2 | 2 |
| `OKO-7F3A-85F65561-D298-4CFC-820E-B43D47A317F9` | gmail | O3 | T2 | 3 |

## Gmail evidence

The first launcher invocation stopped before input: the confirmed empty Gmail body exposed one layout newline in AX. The launcher now accepts exactly that empty-body representation and logs it separately; comparisons preserve nonempty payloads.

| Attempt | Method / operation / text | Fresh AX | Visual review | Drafts reopen | Insert ms | Classification |
|---|---|---|---|---|---:|---|
| `OKO-7F3A-945EB4AA-B296-4925-90B3-0FDBF8217F6C` | D / O1-empty / T1 | True | True | Unverified | 418.506 | SKIPPED |
| `OKO-7F3A-73FDC4B6-8E70-42ED-B756-0615673EA7DD` | C1 / O1-empty / T1 | True | True | True | 329.141 | PASS |
| `OKO-7F3A-2421E0B3-5BC7-4E89-A395-341C7218C77A` | C1 / O1-empty / T1 | True | True | True | 307.580 | PASS |
| `OKO-7F3A-23192313-CE7E-4669-8B2B-486936185B95` | C1 / O1-empty / T1 | True | True | True | 308.560 | PASS |
| `OKO-7F3A-0F1C59ED-82F6-489F-A916-9FE9021A536F` | D / O1-empty / T1 | True | True | True | 405.695 | PASS |
| `OKO-7F3A-054C5419-9C9F-42D4-92A5-38939A0CE501` | D / O1-empty / T1 | True | True | True | 405.234 | PASS |
| `OKO-7F3A-CE5496EF-A189-40A9-9E7B-2CCD181B1BB3` | D / O1-empty / T1 | True | True | True | 409.823 | PASS |
| `OKO-7F3A-8C10EB55-8FDF-49F8-896D-A6BF326FA80C` | C2 / O1-empty / T1 | True | True | True | 307.719 | PASS |
| `OKO-7F3A-5CBD5B10-A466-47BA-A0B7-7C55EFC28239` | C2 / O1-empty / T1 | True | True | True | 307.700 | PASS |
| `OKO-7F3A-F90BC8B7-D77F-4A85-B13A-F9381A02C7FC` | C2 / O1-empty / T1 | True | True | True | 310.848 | PASS |
| `OKO-7F3A-D6807F65-D3B8-43C6-B1AE-DF5C109D26D8` | B / O1-empty / T1 | True | True | True | 0.029 | PASS |
| `OKO-7F3A-9CD30BAB-8AF1-4244-AC97-4157EC037B3F` | A / O1-empty / T1 | False | False | False | 0.062 | FAIL |
| `OKO-7F3A-01D9C580-57B6-4395-A4B5-CA75DEF930DC` | A / O1-empty / T1 | False | False | False | 0.069 | FAIL |
| `OKO-7F3A-4C3600EF-C265-4891-BBB4-B62D044D2134` | A / O1-empty / T1 | False | False | False | 0.066 | FAIL |
| `OKO-7F3A-8BE77DEC-F627-4FEE-91F3-FD88F34DBC71` | B / O1-empty / T1 | True | True | True | 0.038 | PASS |
| `OKO-7F3A-165FCB10-BED8-496B-9DAD-703BE7BE91D7` | B / O1-empty / T1 | True | True | True | 0.041 | PASS |
| `OKO-7F3A-6B9C2F7F-DEE0-4340-A5E2-AB3D1A20F6E5` | A / O1-empty / T2 | False | False | False | 0.079 | FAIL |
| `OKO-7F3A-AA03E121-D577-479A-B4EA-1D01C9E89DDB` | B / O1-empty / T2 | True | True | False | 0.039 | AX-ONLY |
| `OKO-7F3A-D83ADDE0-495D-4793-BF2B-F33292FE7104` | A / O1-empty / T2 | False | False | False | 0.082 | FAIL |
| `OKO-7F3A-1C59103F-2D75-4F5E-8834-4DA98A17E7CF` | B / O1-empty / T2 | True | True | False | 0.044 | AX-ONLY |
| `OKO-7F3A-EBD050BA-3683-455E-8A65-036ABBF7F39F` | D / O1-empty / T2 | False | True | False | 405.843 | FAIL |
| `OKO-7F3A-76EB564C-140A-4092-88A2-855290C54B7C` | A / O1-empty / T2 | False | False | False | 0.074 | FAIL |
| `OKO-7F3A-2AE63085-6888-444F-9726-4945ACF47021` | B / O1-empty / T2 | True | True | False | 0.040 | AX-ONLY |
| `OKO-7F3A-4FF2AAE1-94D8-405B-AFFD-25F5C60EBE4A` | D / O1-empty / T2 | False | True | False | 411.971 | FAIL |
| `OKO-7F3A-F958F81A-A4F1-446D-B9FC-096F885BE153` | D / O1-empty / T2 | False | True | False | 409.573 | FAIL |
| `OKO-7F3A-5E1749DA-11D3-4B4E-94AA-B6B24A0E9103` | D / O3 / T1 | True | True | True | 408.509 | PASS |
| `OKO-7F3A-F5A4FD65-89BC-4090-B81C-E6CB226EDA8A` | D / O3 / T1 | True | True | True | 408.365 | PASS |
| `OKO-7F3A-C8BA59FB-CDEB-4994-8C08-FD183787968D` | D / O3 / T1 | True | True | True | 409.041 | PASS |
| `OKO-7F3A-41E4795A-69B6-42FA-9720-2AB11E2C35CC` | D / O3 / T2 | False | True | False | 407.840 | FAIL |
| `OKO-7F3A-D935AE3F-D877-48CD-A576-7B35E99AE557` | D / O3 / T2 | False | True | False | 409.149 | FAIL |
| `OKO-7F3A-7FD944CF-AE66-4D1E-BC60-A20AD09BA7A0` | D / O3 / T2 | False | True | False | 411.284 | FAIL |
| `OKO-7F3A-189342A4-CCE2-4AA5-9F67-AD6E28C366F8` | A / O1 / T1 | False | False | False | 0.074 | FAIL |
| `OKO-7F3A-75F7B2BC-32CE-4FE2-BF65-235682863D19` | B / O1 / T1 | True | True | True | 0.042 | PASS |
| `OKO-7F3A-809E4EE4-6EBE-451C-881C-AD0029BA421A` | C1 / O1 / T1 | True | True | True | 311.623 | PASS |
| `OKO-7F3A-6D75D2F0-61CD-4A25-8059-661A3AA88049` | C2 / O1 / T1 | True | True | True | 308.567 | PASS |
| `OKO-7F3A-1A6F4D0B-65CC-448B-85B2-45E6478FDFCF` | A / O1 / T1 | False | False | False | 0.076 | FAIL |
| `OKO-7F3A-05000243-3576-468B-B29D-8756D7F4B096` | B / O1 / T1 | True | True | True | 0.028 | PASS |
| `OKO-7F3A-55FE18B8-BD56-4532-9457-E8C441C51B83` | C1 / O1 / T1 | True | True | True | 307.346 | PASS |
| `OKO-7F3A-D447F172-4D6E-4811-82FE-78BFF614C4F7` | C2 / O1 / T1 | True | True | True | 308.327 | PASS |
| `OKO-7F3A-1DB7730C-2978-4D3A-A5BD-3EB256695C5E` | A / O1 / T1 | False | False | False | 0.070 | FAIL |
| `OKO-7F3A-99283F09-C610-410C-B9F5-583804639817` | B / O1 / T1 | True | True | True | 0.034 | PASS |
| `OKO-7F3A-9F5BE5A8-C077-4659-A329-31158D9F6D6B` | C1 / O1 / T1 | True | True | True | 305.685 | PASS |
| `OKO-7F3A-A563BBA7-1881-482B-8E67-475324CC7EA1` | C2 / O1 / T1 | True | True | True | 311.498 | PASS |
| `OKO-7F3A-FBDCE423-3018-40D5-9FBD-9F7D9CBC9120` | D / O1 / T1 | True | True | True | 406.106 | PASS |
| `OKO-7F3A-8DF938F2-6B22-4C0A-B594-9D9FAF5A0902` | D / O1 / T1 | True | True | True | 411.106 | PASS |
| `OKO-7F3A-EB7499B3-3222-4A0F-9615-E0813F22E595` | D / O1 / T1 | True | True | True | 410.941 | PASS |
| `OKO-7F3A-5FFB016B-7025-4385-96DF-1774039983A4` | A / O1 / T2 | False | False | False | 0.069 | FAIL |
| `OKO-7F3A-CBB46F67-0DD1-4E88-B178-6395DB644E0F` | B / O1 / T2 | True | True | False | 0.033 | AX-ONLY |
| `OKO-7F3A-9FC63EF7-90DA-4003-90E9-958C8A2840AA` | D / O1 / T2 | False | True | False | 411.588 | FAIL |
| `OKO-7F3A-E6E58F93-8F85-4EE6-B3DE-9CD304260915` | A / O1 / T2 | False | False | False | 0.070 | FAIL |
| `OKO-7F3A-A1B731DC-2FE3-4AB3-9CD1-06C908D4688B` | B / O1 / T2 | True | True | False | 0.038 | AX-ONLY |
| `OKO-7F3A-E6962AB8-738C-4B4D-B30A-51D2759990B0` | D / O1 / T2 | False | True | False | 411.248 | FAIL |
| `OKO-7F3A-BB9FD5D8-A15B-4C0B-8AFE-CBED771FCFAE` | A / O1 / T2 | False | False | False | 0.066 | FAIL |
| `OKO-7F3A-ADAF3BE4-D3D5-4792-A7A4-D37ECA051649` | B / O1 / T2 | True | True | False | 0.037 | AX-ONLY |
| `OKO-7F3A-A55BC8E5-B0EE-410A-9135-77A926786B00` | D / O1 / T2 | False | True | False | 411.948 | FAIL |
| `OKO-7F3A-06D2A2AB-B1BE-4A69-B666-51AB9016BD68` | A / O2 / T1 | False | False | False | 0.067 | FAIL |
| `OKO-7F3A-96413C28-2475-4674-937A-C23B332DD9AF` | B / O2 / T1 | True | True | True | 0.026 | PASS |
| `OKO-7F3A-DBBE9A1F-7753-44F6-88FE-10366513F321` | C1 / O2 / T1 | True | True | True | 305.476 | PASS |
| `OKO-7F3A-4838B482-E984-40F7-AA23-22268DB0C871` | C2 / O2 / T1 | True | True | True | 310.120 | PASS |
| `OKO-7F3A-062711BB-7D37-4A8F-80C1-A90D25CEBFA6` | D / O2 / T1 | True | True | True | 410.978 | PASS |
| `OKO-7F3A-B5BB4D82-E642-4152-B79F-F1E06F98F2C0` | A / O2 / T1 | False | False | False | 0.072 | FAIL |
| `OKO-7F3A-7B1FAFFA-DDCA-47C4-B9BC-428C02F7C463` | B / O2 / T1 | True | True | True | 0.040 | PASS |
| `OKO-7F3A-1B701A9A-C2F1-489B-9C6B-0A305AA20973` | C1 / O2 / T1 | True | True | True | 307.893 | PASS |
| `OKO-7F3A-9E254E0C-72DD-4FF7-9445-61046D1987B3` | C2 / O2 / T1 | True | True | True | 305.566 | PASS |
| `OKO-7F3A-B9C26B13-9B47-4005-9879-36008497DA47` | D / O2 / T1 | True | True | True | 411.322 | PASS |
| `OKO-7F3A-A5D8D8B1-9902-4083-BA4D-FD9A2BE4F9D9` | A / O2 / T1 | False | False | False | 0.074 | FAIL |
| `OKO-7F3A-EE4E31BD-E7BD-4A44-8735-EF54530FB37A` | B / O2 / T1 | True | True | True | 0.031 | PASS |
| `OKO-7F3A-8601E95A-D599-4A61-9730-BC1932CF250C` | C1 / O2 / T1 | True | True | True | 305.924 | PASS |
| `OKO-7F3A-119E0CD1-F7E3-4061-8CC2-37E01812BB78` | C2 / O2 / T1 | True | True | True | 315.291 | PASS |
| `OKO-7F3A-293399AD-E729-4F80-A28E-FF117AD6109F` | D / O2 / T1 | True | True | True | 409.759 | PASS |
| `OKO-7F3A-A31C923F-7D69-443E-A683-BE54BF16DE32` | A / O2 / T2 | False | False | False | 0.079 | FAIL |
| `OKO-7F3A-EF7DDB58-E213-43C6-82D5-5C2DCBE8576A` | B / O2 / T2 | True | True | False | 0.040 | AX-ONLY |
| `OKO-7F3A-6B33C253-67C4-4BE1-AF5E-946B52C544A1` | D / O2 / T2 | False | True | False | 407.884 | FAIL |
| `OKO-7F3A-B0CBC1F5-4E23-4B6B-AF5B-FF079EDD8E8D` | A / O2 / T2 | False | False | False | 0.074 | FAIL |
| `OKO-7F3A-457E5DC9-6AC5-40C8-BA1E-31F7A3A2FAA1` | B / O2 / T2 | True | True | False | 0.038 | AX-ONLY |
| `OKO-7F3A-9FE0F932-789C-47BE-8F88-BA8BA7C27DF9` | D / O2 / T2 | False | True | False | 411.283 | FAIL |
| `OKO-7F3A-26ADE599-B517-49C3-9743-5E701644FFB0` | A / O2 / T2 | False | False | False | 0.074 | FAIL |
| `OKO-7F3A-E9A9B0B4-B13C-4D47-B3F2-107CA6867322` | B / O2 / T2 | True | True | False | 0.034 | AX-ONLY |
| `OKO-7F3A-B68B0A76-32C6-4F33-A49A-4EABFBF62EFA` | D / O2 / T2 | False | True | False | 410.035 | FAIL |
| `OKO-7F3A-8259D303-240C-46A4-96F2-CD399FA14711` | A / O3 / T1 | False | False | False | 0.100 | FAIL |
| `OKO-7F3A-930C06A5-58FE-4E8A-8656-0A7B0E74C768` | B / O3 / T1 | True | True | True | 0.024 | PASS |
| `OKO-7F3A-765EAA6D-CC00-4B3F-8077-E402B8EFE742` | C1 / O3 / T1 | True | True | True | 309.309 | PASS |
| `OKO-7F3A-77C38874-4C83-4949-94AA-8E22F8F73B61` | C2 / O3 / T1 | True | True | True | 307.411 | PASS |
| `OKO-7F3A-AAA8A392-8D2F-43E3-8BA1-B0172851A7DF` | A / O3 / T1 | False | False | False | 0.118 | FAIL |
| `OKO-7F3A-ADA2BBF3-BC05-4161-9571-633B5422D031` | B / O3 / T1 | True | True | True | 0.028 | PASS |
| `OKO-7F3A-A1D5180E-2D1C-41D9-AE74-D107D2F602F1` | C1 / O3 / T1 | True | True | True | 307.928 | PASS |
| `OKO-7F3A-DDF56064-D876-4C16-B49D-E68557EB12C0` | C2 / O3 / T1 | True | True | True | 307.399 | PASS |
| `OKO-7F3A-8672749F-9803-499B-AB6A-7CA9FC5724E6` | A / O3 / T1 | False | False | False | 0.119 | FAIL |
| `OKO-7F3A-3666DE9A-2CEE-41EB-9939-00D0387FDF28` | B / O3 / T1 | True | True | True | 0.029 | PASS |
| `OKO-7F3A-B0BEA8F3-C799-46DD-B1EC-3ACC418F49BD` | C1 / O3 / T1 | True | True | True | 320.792 | PASS |
| `OKO-7F3A-ACB718A1-2C23-4FDB-A78F-BF0702014EB5` | C2 / O3 / T1 | True | True | True | 304.231 | PASS |
| `OKO-7F3A-7CD6DE33-7C8A-433F-B3EC-07583DD71B2B` | A / O3 / T2 | False | False | False | 0.114 | FAIL |
| `OKO-7F3A-D5BEA5AF-296C-4BF4-AF54-D1F54BAF8D3A` | B / O3 / T2 | True | True | False | 0.032 | AX-ONLY |
| `OKO-7F3A-02A3B0B7-0BE2-4B3B-88CA-551E147ECA57` | A / O3 / T2 | False | False | False | 0.115 | FAIL |
| `OKO-7F3A-3B44625C-A889-477A-955D-978B3614F2EF` | B / O3 / T2 | True | True | False | 0.033 | AX-ONLY |
| `OKO-7F3A-86FD24B5-7BBC-4667-AA6A-0311D779E58A` | A / O3 / T2 | False | False | False | 0.110 | FAIL |
| `OKO-7F3A-85F65561-D298-4CFC-820E-B43D47A317F9` | B / O3 / T2 | True | True | False | 0.036 | AX-ONLY |

`OKO-7F3A-945EB4AA-B296-4925-90B3-0FDBF8217F6C`: User attempted to reopen the draft from Drafts. The harness stopped before recording persistence because it could not uniquely match the AX window to a screenshot window. Undo did not run. The insertion screenshot shows the full marker and the fresh AX value matches; clipboard contents were restored. The original Terminal result remains SKIPPED alongside the autonomous retakes.

The first connector attempt stopped during synthetic subject setup because the original clipboard fingerprint did not round-trip. No measured body insertion ran in that attempt. Recovery could not prove restoration of the earlier clipboard bytes. Subsequent trials tag subjects with process-targeted single-line input and first verify clipboard restorable item/type bytes on a private pasteboard. A failed precheck leaves the general clipboard untouched.

All 96 connector trials used fresh compose editors (one preopened and confirmed, 95 opened by the harness). For T1, B, C1, C2 and D each passed 12/12 across all four operations. A returned success but left the body unchanged in all 24 A trials. For T2, B was AX-ONLY 12/12 and D was FAIL 12/12 under the exact-value rule. D rendered the payload in all 12 screenshots; its AX readback differed both before and after reopening. B matched before close; the post-reopen AX readback differed. These findings do not establish a loss of the visible payload or the contents of Gmail’s server-side representation.

Undo is separate: short B restored 12/12 but Cmd-Z did not return to the inserted text. C1 and C2 restored and reverted 9/9 each; their remaining three O3 restorations require prohibited multiline key input. Short D restored and reverted 9/9 nonempty baselines; all three empty paste restores failed. Clipboard restoration verified on every measured D insertion.

Extra saved rendering check, `OKO-7F3A-D5BEA5AF-296C-4BF4-AF54-D1F54BAF8D3A`: the reopened editor crop (`screenshots/OKO-7F3A-D5BEA5AF-296C-4BF4-AF54-D1F54BAF8D3A-saved-rendering.png`, local evidence) visibly retained the emoji and all three paragraphs. The exact AX read equaled the expected text only after substituting two line feeds for that emoji. The supplemental screenshot does not change the original AX-ONLY classification. A second supplemental check for an earlier D draft could not locate its subject in the currently exposed Drafts list; its initial reopen evidence is intact.

## WRONG-PLACE results

None observed in the completed F attempts. W1/W2 have not run, so this is not evidence of background-target safety.

## Side effects and retakes

| Attempt | Finding |
|---|---|
| `OKO-7F3A-7B25E540-075D-4A95-8E86-3A4EEE526F0D` | input; D/O2/T1/r1; pointer `{'x': 172.40234375, 'y': 377.52734375}` → `{'x': 64.359375, 'y': 304.05859375}`; correct text, classified FAIL |
| `OKO-7F3A-B47D6574-F41E-43F5-B99B-939F949D204A` | input; D/O2/T1/r2; pointer `{'x': 62.40234375, 'y': 235.08203125}` → `{'x': 65.29296875, 'y': 235.08203125}`; correct text, classified FAIL |
| `OKO-7F3A-1C601953-B6CE-49DF-BFB8-2BBA370329D2` | textarea; D/O1-empty/T1/r3; pointer `{'x': 152.1015625, 'y': 473.546875}` → `{'x': 158.3203125, 'y': 484.46875}`; correct text, classified FAIL |
| `OKO-7F3A-260E588E-2DDB-45A6-B35E-98E809402A08` | textarea; D/O1/T2/r1; pointer `{'x': 158.3203125, 'y': 484.46875}` → `{'x': 159.359375, 'y': 479.87890625}`; correct text, classified FAIL |
| `OKO-7F3A-40880A13-DCDE-4600-A138-9541FEA41069` | textarea; D/O1-empty/T1/r1; pointer `{'x': 65.64453125, 'y': 492.015625}` → `{'x': 60.82421875, 'y': 586.30859375}`; correct text, classified FAIL |

Textarea D/T1-empty original results were two SKIPPED crops and one pointer FAIL. The three retakes were two PASS and one pointer FAIL. Textarea D/T2-O1 original results were one pointer FAIL and two PASS; three retakes passed. Retakes do not erase the original findings. No insertion-time app, focus or clipboard-content change was recorded in the classified attempts.

## Readability, timing and undo

436/436 captured attempts reported correct readable value, selected text and range before insertion. Chrome advertised all three writing attributes as settable even when A ignored writes or B failed to update the contenteditable model.

| Surface / method / text | PASS count | PASS insert time min / median / max, ms | Same-method restoration / one Cmd-Z |
|---|---:|---|---|
| com.apple.TextEdit / A / T1 | 12 | 2.961 / 4.749 / 5.725 | 12/12 restored by fresh AX; 12/12 Cmd-Z returned to inserted value |
| com.apple.TextEdit / A / T2 | 12 | 3.973 / 5.796 / 28.038 | 12/12 restored by fresh AX; 12/12 Cmd-Z returned to inserted value |
| com.apple.TextEdit / B / T1 | 12 | 2.376 / 3.119 / 7.092 | 12/12 restored by fresh AX; 12/12 Cmd-Z returned to inserted value |
| com.apple.TextEdit / B / T2 | 12 | 3.046 / 4.018 / 6.833 | 12/12 restored by fresh AX; 12/12 Cmd-Z returned to inserted value |
| com.apple.TextEdit / C1 / T1 | 12 | 304.117 / 306.416 / 311.961 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| com.apple.TextEdit / C2 / T1 | 12 | 302.787 / 306.770 / 310.578 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| com.apple.TextEdit / D / T1 | 12 | 407.995 / 409.840 / 411.841 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| com.apple.TextEdit / D / T2 | 12 | 404.629 / 409.322 / 412.262 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| input / B / T1 | 9 | 0.061 / 0.078 / 0.160 | 9/9 restored by fresh AX; 0/9 Cmd-Z returned to inserted value |
| input / C1 / T1 | 9 | 305.409 / 306.952 / 309.397 | 9/9 restored by fresh AX; 3/9 Cmd-Z returned to inserted value |
| input / C2 / T1 | 9 | 302.529 / 306.405 / 310.082 | 9/9 restored by fresh AX; 3/9 Cmd-Z returned to inserted value |
| input / D / T1 | 7 | 404.654 / 408.124 / 411.030 | 7/7 restored by fresh AX; 7/7 Cmd-Z returned to inserted value |
| textarea / B / T1 | 12 | 0.039 / 0.083 / 0.115 | 12/12 restored by fresh AX; 0/12 Cmd-Z returned to inserted value |
| textarea / B / T2 | 12 | 0.073 / 0.091 / 0.126 | 12/12 restored by fresh AX; 0/12 Cmd-Z returned to inserted value |
| textarea / C1 / T1 | 12 | 304.960 / 306.718 / 309.041 | 9/12 restored by fresh AX; 3/12 Cmd-Z returned to inserted value |
| textarea / C2 / T1 | 12 | 303.802 / 306.621 / 310.965 | 9/12 restored by fresh AX; 3/12 Cmd-Z returned to inserted value |
| textarea / D / T1 | 11 | 403.384 / 406.112 / 408.410 | 11/11 restored by fresh AX; 11/11 Cmd-Z returned to inserted value |
| textarea / D / T2 | 14 | 404.148 / 407.386 / 412.523 | 14/14 restored by fresh AX; 14/14 Cmd-Z returned to inserted value |
| editable / C1 / T1 | 12 | 302.784 / 306.405 / 309.270 | 6/12 restored by fresh AX; 0/12 Cmd-Z returned to inserted value |
| editable / C2 / T1 | 12 | 303.727 / 308.269 / 312.604 | 6/12 restored by fresh AX; 0/12 Cmd-Z returned to inserted value |
| editable / D / T1 | 12 | 403.355 / 407.078 / 411.383 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| editable / D / T2 | 12 | 403.354 / 406.803 / 409.345 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| gmail / C1 / T1 | 12 | 305.476 / 307.911 / 329.141 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| gmail / D / T1 | 12 | 405.234 / 409.400 / 411.322 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| gmail / C2 / T1 | 12 | 304.231 / 308.023 / 315.291 | 9/12 restored by fresh AX; 9/12 Cmd-Z returned to inserted value |
| gmail / B / T1 | 12 | 0.024 / 0.030 / 0.042 | 12/12 restored by fresh AX; 0/12 Cmd-Z returned to inserted value |

Restore and Cmd-Z screenshots were also examined. TextEdit A/B restored and reverted correctly. D could not restore an empty TextEdit or contenteditable field by pasting an empty string; no Cmd-Z was attempted after a failed restoration. Contenteditable C1/C2 empty restoration also failed the exact AX comparison. C1/C2 O3 restoration and Cmd-Z were skipped because the prior baseline contains a prohibited newline for key typing. Chrome C1/C2 nonempty restoration commonly left Cmd-Z removing only the final character. Chrome B’s Cmd-Z revisited keyboard/paste history rather than undoing the AX write; reused-control trials could reconstruct earlier synthetic edits. In reloaded contenteditable B trials, Cmd-Z left the restored baseline unchanged. These native undo results are separate from delivery classification.

## Skips, harness corrections and remaining unknowns

- Two textarea D/T1-empty screenshots were unverified because the old capture-time rectangle became stale after scrolling. IDs: `OKO-7F3A-24217FF0-20FE-4950-B89B-995A8F01FB54`, `OKO-7F3A-DA93E43A-0717-43C2-A714-423221BAC1B6`. The fresh-bounds fix was compiled and the affected cells repeated; originals remain SKIPPED.
- A stopped Chrome setup revealed asynchronous selection caching; setup now polls the selected range before capture. An overlong canonical PTY input was rejected without execution; subsequent sessions use noncanonical stdin. Partial batches are recovered from per-attempt pending files rather than replayed.
- The contenteditable batch stopped after nine completed A/T1 trials when deleting its multiline baseline left a one-character AX value. A read-only diagnostic recorded length one; the remaining content was not assumed to be an empty field. Subsequent trials reload the verified file and require its new field to read empty.
- Notes was confirmed but blocked by the Codex-context preflight. Mail and WhatsApp remain unmeasured; Slack is unavailable.
- Gmail was moved ahead at the user’s request. After confirmation of the safe Gmail Drafts view, the connector runs trials on new recipient-free drafts. It saves and reopens each exact draft by a unique synthetic subject, reads persistence before attempting undo, and leaves the drafts for the user to discard. Unrun or unverified Gmail cells are not passes.
- L, W1 and W2 have not run. No retained-handle lifetime, wrong-field behavior, inactive-window screenshot or decoy-cleanliness conclusion is available. The current W1 harness gate does not yet track a safe alternate field; background trials require that check before any key posting.
- Optional HTML-flavour Mail/Gmail paste was not run. Formatting, attachment handling, active input methods, rich-text preservation, permission changes, app restarts and signed Oko behavior are unproven.

## Artifacts and rerun

- Harness: [ComposerInsertValidation.swift](../../evaluations/composer-insert-validation/ComposerInsertValidation.swift) and [AXHarness.swift](../../evaluations/composer-insert-validation/AXHarness.swift), and [GmailValidation.swift](../../evaluations/composer-insert-validation/GmailValidation.swift).
- Gmail: connector run events are saved locally to `gmail-bridge.jsonl`. Launch `serve --bundle com.google.Chrome` through the already-authorized connector. After a user confirms the Gmail Drafts page with one new blank recipient-free compose, send `confirm` with `gmail: true`, then `gmailAutoBatch` with `useConfirmedEmptyDraft: true` for the first batch and up to 12 explicit F steps. Following batches create their own new drafts. Run `reviews` after inspecting the composer crops; the reopen comparison is persisted before screenshots or undo.
- Fixture: [fixture.html](../../evaluations/composer-insert-validation/fixture.html). It has no network requests, forms, Send action or persistent storage; Enter is additionally prevented by its keydown listener.
- Raw evidence is local to `evaluations/composer-insert-validation/` and excluded from Git: `results.jsonl`, preflight JSON, `pending/`, `setups/`, `screenshots/`, and `review-sheets/`. The checked-in report preserves the measurements and limitations for readers without those files.
- With local results present, `python3 evaluations/composer-insert-validation/summarize_results.py` regenerates `summary.json` and `attempt-index.csv`; `python3 evaluations/composer-insert-validation/render_report.py` regenerates this report.

Build from the repository root:

```sh
mkdir -p evaluations/composer-insert-validation/.build
xcrun swiftc -parse-as-library \
  evaluations/composer-insert-validation/ComposerInsertValidation.swift \
  evaluations/composer-insert-validation/AXHarness.swift \
  evaluations/composer-insert-validation/GmailValidation.swift \
  -o evaluations/composer-insert-validation/.build/composer-insert-validation
evaluations/composer-insert-validation/.build/composer-insert-validation preflight
evaluations/composer-insert-validation/.build/composer-insert-validation serve --bundle com.google.Chrome
```

Proceed only after the present user confirms the correct safe composer and keeps hands off. The serve process accepts newline-delimited JSON on **process stdin**; these newlines are not UI key events. For large PTY batches, launch it after `stty -icanon -echo`. Never treat elapsed time as a user confirmation.

Example commands, each sent separately to the process:

```json
{"command":"confirm","presentUserConfirmedSafeComposer":true,"fixture":"textarea"}
{"command":"prepare","method":"D","operation":"O2","textCase":"T2","situation":"F","repetition":1}
{"command":"capture"}
{"command":"insert"}
```

`insert` persists evidence and collects separate undo evidence when fresh AX matches. Inspect the saved screenshot and model before sending a `review` with the actual ID and an explicit `screenMatches` boolean or null. Real web-app model evidence must be supplied separately. Only reviewed attempts enter `results.jsonl`. On STOPPED, inspect pending files before retrying; a batch may have completed earlier attempts. Use `quit` only after all pending attempts are reviewed. No command permits Return/Enter keycodes or multiline C1/C2 payloads.

Synthetic TextEdit documents and fixture contents may be discarded after testing. Any future Notes, Mail, Gmail or chat drafts must also be discarded at the end of their run.
