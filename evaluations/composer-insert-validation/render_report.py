"""Render the current, explicitly incomplete measurement snapshot."""
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path

root = Path(__file__).resolve().parent
repo = root.parent.parent
if not (root / 'results.jsonl').is_file():
    raise SystemExit('Local results.jsonl is required to regenerate the report. See the checked-in VALIDATION_RESULTS.md for the recorded findings.')
rows = [json.loads(line) for line in (root / 'results.jsonl').read_text().splitlines()]
preflight = json.loads((root / 'preflight.json').read_text())
notes_preflight_path = root / 'notes-preflight.json'
notes_preflight = json.loads(notes_preflight_path.read_text()) if notes_preflight_path.exists() else None
notes_blocked = notes_preflight is not None and notes_preflight['status'] == 'STOPPED_PERMISSION_GATE'
terminal_preflight_path = root / 'gmail-terminal-preflight.json'
terminal_preflight = json.loads(terminal_preflight_path.read_text()) if terminal_preflight_path.exists() else None
bridge_preflight_path = root / 'gmail-bridge-preflight.json'
bridge_preflight = json.loads(bridge_preflight_path.read_text()) if bridge_preflight_path.exists() else None
gmail_rows = [row for row in rows if row.get('surface') == 'gmail']
gmail_auto = [row for row in gmail_rows if row.get('gmailReopen')]
gmail_autocells = {(a['method'], a['textCase'], a['operation'], a['situation'], a['repetition']) for a in gmail_auto}
gmail_f_complete = gmail_autocells == {(m, t, o, 'F', r) for m, t in [('A', 'T1'), ('A', 'T2'), ('B', 'T1'), ('B', 'T2'), ('C1', 'T1'), ('C2', 'T1'), ('D', 'T1'), ('D', 'T2')] for o in ['O1', 'O2', 'O3', 'O1-empty'] for r in range(1, 4)}
gmail_log_path = root / 'gmail-bridge.jsonl'
saved_renderings = [event for line in gmail_log_path.read_text().splitlines()
                    if (event := json.loads(line)).get('stage') == 'gmail_saved_rendering'] if gmail_log_path.exists() else []
gmail_pending = []
for path in (root / 'pending').glob('*.json'):
    record = json.loads(path.read_text())
    if record.get('surface') == 'gmail' and 'classification' not in record:
        gmail_pending.append(record)
surfaces = [
    ('TextEdit', 'com.apple.TextEdit', None),
    ('Chrome fixture: input', 'com.google.Chrome', 'input'),
    ('Chrome fixture: textarea', 'com.google.Chrome', 'textarea'),
    ('Chrome fixture: contenteditable', 'com.google.Chrome', 'editable'),
    ('Notes', 'com.apple.Notes', None),
    ('Mail', 'com.apple.mail', None),
    ('Gmail in Chrome', 'com.google.Chrome', 'gmail'),
    ('Slack', 'com.tinyspeck.slackmacgap', None),
    ('WhatsApp', 'net.whatsapp.WhatsApp', None),
]
methods = [('A', 'T1'), ('A', 'T2'), ('B', 'T1'), ('B', 'T2'), ('C1', 'T1'), ('C2', 'T1'), ('D', 'T1'), ('D', 'T2')]
operations = ['O1', 'O2', 'O3', 'O1-empty']
counts = Counter(row['classification'] for row in rows)
out = [
    '# Composer insertion validation — measurement snapshot', '',
    '**Status: incomplete.** Foreground TextEdit and Chrome fixture measurements are recorded. '
    + ('Notes stopped at preflight in the resumed Codex context. ' if notes_blocked else '')
    + ('Gmail testing resumed through Local System after its separate permission preflight. ' if bridge_preflight else '')
    + (f'Reviewed Gmail attempts: {len(gmail_rows)}. ' if gmail_rows else 'No Gmail delivery result is classified yet. ')
    + ('Gmail’s 96-trial foreground matrix is complete; the initial Terminal trial remains a separate skip. ' if gmail_f_complete else '')
    + (f'{len(gmail_pending)} Gmail attempt(s) await verification or classification. ' if gmail_pending else '')
    + 'The 60-second delay and both focus-switch scenarios remain unmeasured.', '',
    f'Raw log: {len(rows)} attempts; ' + ', '.join(f'{value} {key}' for key, value in counts.items()) + '. '
    f'Recorded interval: {min(x["recordedAt"] for x in rows)} to {max(x["recordedAt"] for x in rows)} (UTC; local zone Asia/Kolkata).', '',
    'These measurements come from a scratch executable, **not the signed Oko app**. '
    'The measurement run made no product edits or changes to permissions or signing, requested no permissions, and used no Send actions or Return/Enter keyboard events.', '',
    '## Environment', '', '| Component | Observed value |', '|---|---|',
    f'| macOS / architecture | {preflight["macOS"]}; {preflight["architecture"]} |',
    '| Toolchain | Swift 6.4.2; Xcode 27.2 SDK |',
]
for app in preflight['apps']:
    out.append(f'| {app["name"]} | ' + (f'{app["version"]} ({app["build"]}); `{app["bundleID"]}`' if app['installed'] else f'Not installed / LaunchServices lookup unavailable; `{app["requestedBundleID"]}`') + ' |')
out += [
    '| Initial effective permission checks | Accessibility, Screen Recording and event posting: true for the initial scratch process |',
    '| Actual TCC permission holder | Unknown. Public preflight APIs expose effective access, not the responsible TCC identity. |',
    '| Observed ancestry | Scratch binary → Codex CLI → `/Applications/ChatGPT.app` (`com.openai.codex`) → launchd |', '',
    'The full environment, signing metadata and process ancestry were recorded in the local `preflight.json`. '
    'The identity of the process whose permission grant supplies inherited access remains unproven.', '',
    '## Measurement and interpretation', '',
    '- Each attempt captures an AX element, window, PID/launch identity, selection, range and settable flags. '
    'Insertion uses the retained element. V1 starts from a new AX application, traverses the captured window path and rejects a different element.',
    '- V2 is an exact-window ScreenCaptureKit image cropped to the editor. All classified screenshots were visually inspected. '
    'Current code obtains crop bounds through fresh AX lookup before and after capture; two earlier clipped crops remain SKIPPED.',
    '- The fixture model updates only on `input` events. Its labelled status separately reports current DOM text, the event-backed model and event counters. '
    'A visible DOM change without a corresponding model update is AX-ONLY under the requested definition.',
    '- Setup uses a paste with a full in-memory pasteboard snapshot, or Command-A/Backspace for an empty baseline. '
    'Each paste attempts and verifies clipboard restoration; failures are recorded. Private clipboard contents are never logged. '
    'The pasteboard change count necessarily increments; content equality governs the restoration check.',
    '- Native TextEdit and the initial input/textarea measurements reseeded the same control. They are three reset-baseline repetitions, '
    '**not three newly created document/DOM objects**. All contenteditable B/C1/C2/D trials and A/T2 plus A/T1-empty reload the exact local fixture first, creating a fresh DOM and undo history. '
    'The initial nine contenteditable A/T1 nonempty trials reused a control. This deviation limits any strict fresh-field acceptance claim.',
    '- T1 is 62 ASCII characters. T2 is 922 Unicode code points in three paragraphs, including quotes, an apostrophe, an emoji and Hindi. '
    'C1/C2 use only T1; their O3 setup is pasted, and their multiline same-method undo restoration is skipped.',
    '- API-call timing includes range setting where applicable; D includes its deliberate 400 ms consumption wait and clipboard restoration. '
    'Timing excludes setup, post-call settling, screenshots, visual review and undo. These are local observations, not signed-app performance claims.',
    '- The FAIL classification also records a delivery with a side-effect finding. Five D attempts delivered correct text but observed pointer changes. '
    'Their cause is unknown; the log does not establish whether the app, hardware, user or another process caused them.', '',
    '## Matrices', '',
    'Each row below is one method/payload/situation; columns are operations. `PASS 3/3` is a recorded evidence result, subject to the fresh-field limitation above. '
    '`FAIL n/n` means no attempt passed; mixed counts are explicitly flaky. All original trials and retakes remain included. '
    '`SKIPPED H` means the later hardware stage has not run; `SKIPPED R` means that real-app measurement has not run; '
    '`SKIPPED S` means single-line input cannot support the required multiline setup/payload; `SKIPPED U` means Slack is unavailable. '
    'C1/C2 T2 is prohibited and absent from every matrix.', '',
]
if notes_blocked:
    position = out.index('| Actual TCC permission holder | Unknown. Public preflight APIs expose effective access, not the responsible TCC identity. |')
    out.insert(position, '| Notes continuation permission checks | Accessibility, Screen Recording and event posting: false for resumed scratch process |')
    out[out.index('## Measurement and interpretation'):out.index('## Measurement and interpretation')] = [
        f'The Notes continuation preflight (`notes-preflight.json`) '
        f'ran at {notes_preflight["recordedAt"]} (UTC) and exited 77. The `composer-insert-validation` executable '
        f'(PID {notes_preflight["harness"]["pid"]}) lacked effective access in this execution context. '
        'Process ancestry was unavailable in this preflight. The harness did not activate or inspect Notes, '
        'post input, read the clipboard, request permission or attempt escalation.', '',
    ]
    out[-2] += ' `SKIPPED P` means the resumed harness failed its permission preflight before Notes was accessed.'
if terminal_preflight is not None:
    permissions = terminal_preflight['permissions']
    position = out.index('| Actual TCC permission holder | Unknown. Public preflight APIs expose effective access, not the responsible TCC identity. |')
    out.insert(position, '| User-launched Terminal preflight | ' + '; '.join(
        f'{label}: {str(permissions[key]).lower()}' for label, key in [
            ('Accessibility', 'accessibilityTrusted'), ('Screen Recording', 'screenRecordingTrusted'),
            ('event posting', 'eventPostingTrusted')]) + ' |')
    position = out.index('## Measurement and interpretation')
    out[position:position] = [
        f'The Gmail Terminal preflight (`gmail-terminal-preflight.json`) '
        f'ran at {terminal_preflight["recordedAt"]} (UTC) under `com.apple.Terminal` and reported '
        f'`{terminal_preflight["status"]}`. No composer was accessed and no input was posted by this check. '
        'The Gmail launcher checks effective permissions again in the process that will perform the trial.', '',
    ]
if bridge_preflight is not None:
    position = out.index('| Actual TCC permission holder | Unknown. Public preflight APIs expose effective access, not the responsible TCC identity. |')
    permissions = bridge_preflight['permissions']
    out.insert(position, '| Local System launch preflight | ' + '; '.join(
        f'{label}: {str(permissions[key]).lower()}' for label, key in [
            ('Accessibility', 'accessibilityTrusted'), ('Screen Recording', 'screenRecordingTrusted'),
            ('event posting', 'eventPostingTrusted')]) + ' |')
    position = out.index('## Measurement and interpretation')
    out[position:position] = [
        'Local System preflight (`gmail-bridge-preflight.json`): '
        f'{bridge_preflight["recordedAt"]} (UTC), `{bridge_preflight["status"]}`. '
        'The connector started the same scratch executable under its existing macOS access. '
        'The calling process checks permissions again before app activation. No permission settings changed.', '',
    ]
for name, app, fixture in surfaces:
    subset = [row for row in rows if row['app'] == app and
              (row.get('surface') == 'gmail' if fixture == 'gmail' else
               row.get('surface') != 'gmail' and row['capture'].get('fixture') == fixture)]
    out += [f'### {name}', '', '| Method / text | Situation | O1 caret | O2 selection | O3 all | O1 empty |', '|---|---|---|---|---|---|']
    for method, text in methods:
        for situation in ['F', 'L', 'W1', 'W2']:
            cells = []
            for operation in operations:
                matching = [row for row in subset if (row['method'], row['textCase'], row['operation'], row['situation']) == (method, text, operation, situation)]
                if matching:
                    primary = [a for a in matching if a.get('gmailReopen')] if fixture == 'gmail' else matching
                    earlier = len(matching) - len(primary)
                    if not primary:
                        value = f'SKIPPED {earlier} pilot; matrix unrun'
                    else:
                        c = Counter(row['classification'] for row in primary)
                        value = ', '.join(f'{key} {amount}/{len(primary)}' for key, amount in c.items())
                        if len(c) > 1: value += ' (mixed outcomes)'
                        if len(primary) < 3: value += f' ({3-len(primary)} unrun; cell incomplete)'
                        if earlier: value += f'; {earlier} earlier Terminal skip'
                elif fixture == 'input' and (text == 'T2' or operation == 'O3'): value = 'SKIPPED S'
                elif app == 'com.tinyspeck.slackmacgap': value = 'SKIPPED U'
                elif app == 'com.apple.Notes' and notes_blocked: value = 'SKIPPED P'
                elif fixture == 'gmail' and any((row['method'], row['textCase'], row['operation'], row['situation']) ==
                                               (method, text, operation, situation) for row in gmail_pending):
                    value = 'Unclassified (verification pending)'
                elif situation == 'F': value = 'SKIPPED R'
                else: value = 'SKIPPED H'
                cells.append(value)
            out.append(f'| {method} / {text} | {situation} | ' + ' | '.join(cells) + ' |')
    out.append('')
out += [
    '### Best observed foreground methods', '',
    'Candidates below use only operations with all three recorded repetitions classified PASS. '
    'They are not recommendations for unmeasured apps or background delivery. The strict fresh-field qualification still applies.', '',
    '| App / surface | F candidate and measured coverage | W1 | W2 |', '|---|---|---|---|',
    '| TextEdit | A or B; T1/T2, all operations; restoration and one Cmd-Z verified | Unknown | Unknown; the specified different-app TextEdit decoy cannot also be the TextEdit target |',
    '| Chrome input | B; T1, O1/O2/empty. Native Cmd-Z did not undo B writes | Unknown | Unknown |',
    '| Chrome textarea | B; T1/T2, all operations. Native Cmd-Z did not undo B writes | Unknown | Unknown |',
    '| Chrome contenteditable | D; T1/T2, all operations. Empty-string restoration failed. C1/C2 also passed all T1 delivery operations | Unknown | Unknown |',
    '| Notes, Mail, Slack, WhatsApp | None established | Unknown | Unknown |',
]
gmail_candidates = []
for method, text_case in methods:
    passed = []
    for operation in operations:
        group = [a for a in gmail_rows if (a['method'], a['textCase'], a['operation'], a['situation']) == (method, text_case, operation, 'F')
                 and a.get('gmailReopen', {}).get('matchesExpected') is not None]
        if len(group) == 3 and {a['repetition'] for a in group} == {1, 2, 3} and all(a['classification'] == 'PASS' for a in group):
            passed.append(operation)
    if passed: gmail_candidates.append(f'{method}/{text_case}: {", ".join(passed)}')
out += [
    '| Gmail | ' + ('; '.join(gmail_candidates) if gmail_candidates else 'No 3/3 cell established') + ' | Unknown | Unknown |', '',
    '## AX-ONLY results', '',
    'The 24 fixture results are contenteditable method B, four operations × two payloads × three repetitions. '
    'Fresh AX, the screenshot and DOM contained the expected text, while the input-event model retained its baseline. '
    'This proves the fixture’s event-driven model did not consume these AX writes; it does not prove how Gmail or any other web app behaves.', '',
    '| Attempt | Surface | Operation | Text | Repetition |', '|---|---|---|---|---|',
]
for row in rows:
    if row['classification'] == 'AX-ONLY': out.append(f'| `{row["id"]}` | {row["capture"].get("fixture") or row.get("surface") or row["app"]} | {row["operation"]} | {row["textCase"]} | {row["repetition"]} |')
if gmail_rows or gmail_pending:
    out += ['', '## Gmail evidence', '',
            'The first launcher invocation stopped before input: the confirmed empty Gmail body exposed one layout newline in AX. '
            'The launcher now accepts exactly that empty-body representation and logs it separately; comparisons preserve nonempty payloads.', '',
            '| Attempt | Method / operation / text | Fresh AX | Visual review | Drafts reopen | Insert ms | Classification |',
            '|---|---|---|---|---|---:|---|']
    for row in gmail_rows + gmail_pending:
        out.append(f'| `{row["id"]}` | {row["method"]} / {row["operation"]} / {row["textCase"]} | '
                   f'{row["V1"].get("matchesExpected")} | {row["V2"].get("matchesExpected", "Pending")} | '
                   f'{row.get("gmailReopen", {}).get("matchesExpected", "Unverified" if "classification" in row else "Pending")} | '
                   f'{row["insertMS"]:.3f} | {row.get("classification", "Unclassified")} |')
    for row in gmail_rows:
        if row.get('V3', {}).get('matchesExpected') is None:
            out += ['', f'`{row["id"]}`: {row["V3"]["evidence"]} '
                    'The insertion screenshot shows the full marker and the fresh AX value matches; clipboard contents were restored. '
                    'The original Terminal result remains SKIPPED alongside the autonomous retakes.']
    if bridge_preflight:
        out += ['', 'The first connector attempt stopped during synthetic subject setup because the original clipboard fingerprint did not round-trip. '
                'No measured body insertion ran in that attempt. Recovery could not prove restoration of the earlier clipboard bytes. '
                'Subsequent trials tag subjects with process-targeted single-line input and first verify clipboard restorable item/type bytes on a private pasteboard. '
                'A failed precheck leaves the general clipboard untouched.']
    if gmail_f_complete:
        out += ['', 'All 96 connector trials used fresh compose editors (one preopened and confirmed, 95 opened by the harness). '
                'For T1, B, C1, C2 and D each passed 12/12 across all four operations. A returned success but left the body unchanged in all 24 A trials. '
                'For T2, B was AX-ONLY 12/12 and D was FAIL 12/12 under the exact-value rule. D rendered the payload in all 12 screenshots; its AX readback differed both before and after reopening. '
                'B matched before close; the post-reopen AX readback differed. These findings do not establish a loss of the visible payload or the contents of Gmail’s server-side representation.', '',
                'Undo is separate: short B restored 12/12 but Cmd-Z did not return to the inserted text. C1 and C2 restored and reverted 9/9 each; their remaining three O3 restorations require prohibited multiline key input. '
                'Short D restored and reverted 9/9 nonempty baselines; all three empty paste restores failed. Clipboard restoration verified on every measured D insertion.']
    for rendering in saved_renderings:
        if rendering.get('equalsExpectedWithEmojiAsLineFeeds') and rendering.get('screenshot'):
            name = Path(rendering['screenshot']).name
            out += ['', f'Extra saved rendering check, `{rendering["id"]}`: the reopened '
                    f'editor crop (`screenshots/{name}`, local evidence) visibly retained the emoji and all three paragraphs. '
                    'The exact AX read equaled the expected text only after substituting two line feeds for that emoji. '
                    'The supplemental screenshot does not change the original AX-ONLY classification. '
                    'A second supplemental check for an earlier D draft could not locate its subject in the currently exposed Drafts list; its initial reopen evidence is intact.']
out += ['', '## WRONG-PLACE results', '',
        'None observed in the completed F attempts. W1/W2 have not run, so this is not evidence of background-target safety.', '',
        '## Side effects and retakes', '',
        '| Attempt | Finding |', '|---|---|']
for row in rows:
    if row['sideEffectChanges']:
        out.append(f'| `{row["id"]}` | {row["capture"].get("fixture")}; D/{row["operation"]}/{row["textCase"]}/r{row["repetition"]}; pointer `{row["before"]["pointer"]}` → `{row["after"]["pointer"]}`; correct text, classified FAIL |')
out += ['',
    'Textarea D/T1-empty original results were two SKIPPED crops and one pointer FAIL. The three retakes were two PASS and one pointer FAIL. '
    'Textarea D/T2-O1 original results were one pointer FAIL and two PASS; three retakes passed. '
    'Retakes do not erase the original findings. No insertion-time app, focus or clipboard-content change was recorded in the classified attempts.', '',
    '## Readability, timing and undo', '',
    f'{sum(all(row["capture"].get(k) is True for k in ("valueReadable", "selectionReadableCorrectly", "rangeReadableCorrectly")) for row in rows)}/{len(rows)} captured attempts reported correct readable value, selected text and range before insertion. '
    'Chrome advertised all three writing attributes as settable even when A ignored writes or B failed to update the contenteditable model.', '',
    '| Surface / method / text | PASS count | PASS insert time min / median / max, ms | Same-method restoration / one Cmd-Z |', '|---|---:|---|---|',
]
timing_groups = defaultdict(list)
for row in rows:
    if row['classification'] == 'PASS':
        timing_groups[(row['app'], row['capture'].get('fixture') or row.get('surface'), row['method'], row['textCase'])].append(row)
for (app, fixture, method, text), group in timing_groups.items():
    times = [row['insertMS'] for row in group]
    restored = sum(row.get('undo', {}).get('restoreVerifiedByFreshAX') is True for row in group)
    reverted = sum(row.get('undo', {}).get('commandZRevertedToInsertedValue') is True for row in group)
    out.append(f'| {fixture or app} / {method} / {text} | {len(group)} | {min(times):.3f} / {statistics.median(times):.3f} / {max(times):.3f} | {restored}/{len(group)} restored by fresh AX; {reverted}/{len(group)} Cmd-Z returned to inserted value |')
out += ['',
    'Restore and Cmd-Z screenshots were also examined. TextEdit A/B restored and reverted correctly. '
    'D could not restore an empty TextEdit or contenteditable field by pasting an empty string; no Cmd-Z was attempted after a failed restoration. '
    'Contenteditable C1/C2 empty restoration also failed the exact AX comparison. '
    'C1/C2 O3 restoration and Cmd-Z were skipped because the prior baseline contains a prohibited newline for key typing. '
    'Chrome C1/C2 nonempty restoration commonly left Cmd-Z removing only the final character. '
    'Chrome B’s Cmd-Z revisited keyboard/paste history rather than undoing the AX write; reused-control trials could reconstruct earlier synthetic edits. '
    'In reloaded contenteditable B trials, Cmd-Z left the restored baseline unchanged. '
    'These native undo results are separate from delivery classification.', '',
    '## Skips, harness corrections and remaining unknowns', '',
    '- Two textarea D/T1-empty screenshots were unverified because the old capture-time rectangle became stale after scrolling. '
    'IDs: `OKO-7F3A-24217FF0-20FE-4950-B89B-995A8F01FB54`, `OKO-7F3A-DA93E43A-0717-43C2-A714-423221BAC1B6`. '
    'The fresh-bounds fix was compiled and the affected cells repeated; originals remain SKIPPED.',
    '- A stopped Chrome setup revealed asynchronous selection caching; setup now polls the selected range before capture. '
    'An overlong canonical PTY input was rejected without execution; subsequent sessions use noncanonical stdin. '
    'Partial batches are recovered from per-attempt pending files rather than replayed.',
    '- The contenteditable batch stopped after nine completed A/T1 trials when deleting its multiline baseline left a one-character AX value. '
    'A read-only diagnostic recorded length one; the remaining content was not assumed to be an empty field. '
    'Subsequent trials reload the verified file and require its new field to read empty.',
    '- Notes was confirmed but blocked by the Codex-context preflight. Mail and WhatsApp remain unmeasured; Slack is unavailable.',
    '- Gmail was moved ahead at the user’s request. After confirmation of the safe Gmail Drafts view, the connector runs trials on new recipient-free drafts. '
    'It saves and reopens each exact draft by a unique synthetic subject, reads persistence before attempting undo, and leaves the drafts for the user to discard. '
    'Unrun or unverified Gmail cells are not passes.',
    '- L, W1 and W2 have not run. No retained-handle lifetime, wrong-field behavior, inactive-window screenshot or decoy-cleanliness conclusion is available. '
    'The current W1 harness gate does not yet track a safe alternate field; background trials require that check before any key posting.',
    '- Optional HTML-flavour Mail/Gmail paste was not run. Formatting, attachment handling, active input methods, rich-text preservation, '
    'permission changes, app restarts and signed Oko behavior are unproven.', '',
    '## Artifacts and rerun', '',
    '- Harness: [ComposerInsertValidation.swift](../../evaluations/composer-insert-validation/ComposerInsertValidation.swift) and '
    '[AXHarness.swift](../../evaluations/composer-insert-validation/AXHarness.swift), and '
    '[GmailValidation.swift](../../evaluations/composer-insert-validation/GmailValidation.swift).',
    '- Gmail: connector run events are saved locally to `gmail-bridge.jsonl`. Launch `serve --bundle com.google.Chrome` through the already-authorized connector. '
    'After a user confirms the Gmail Drafts page with one new blank recipient-free compose, send `confirm` with `gmail: true`, then `gmailAutoBatch` with `useConfirmedEmptyDraft: true` for the first batch '
    'and up to 12 explicit F steps. Following batches create their own new drafts. Run `reviews` after inspecting the composer crops; the reopen comparison is persisted before screenshots or undo.',
    '- Fixture: [fixture.html](../../evaluations/composer-insert-validation/fixture.html). '
    'It has no network requests, forms, Send action or persistent storage; Enter is additionally prevented by its keydown listener.',
    '- Raw evidence is local to `evaluations/composer-insert-validation/` and excluded from Git: `results.jsonl`, preflight JSON, `pending/`, `setups/`, `screenshots/`, and `review-sheets/`. '
    'The checked-in report preserves the measurements and limitations for readers without those files.',
    '- With local results present, `python3 evaluations/composer-insert-validation/summarize_results.py` regenerates `summary.json` and `attempt-index.csv`; '
    '`python3 evaluations/composer-insert-validation/render_report.py` regenerates this report.', '',
    'Build from the repository root:', '',
    '```sh',
    'mkdir -p evaluations/composer-insert-validation/.build',
    'xcrun swiftc -parse-as-library \\',
    '  evaluations/composer-insert-validation/ComposerInsertValidation.swift \\',
    '  evaluations/composer-insert-validation/AXHarness.swift \\',
    '  evaluations/composer-insert-validation/GmailValidation.swift \\',
    '  -o evaluations/composer-insert-validation/.build/composer-insert-validation',
    'evaluations/composer-insert-validation/.build/composer-insert-validation preflight',
    'evaluations/composer-insert-validation/.build/composer-insert-validation serve --bundle com.google.Chrome',
    '```', '',
    'Proceed only after the present user confirms the correct safe composer and keeps hands off. '
    'The serve process accepts newline-delimited JSON on **process stdin**; these newlines are not UI key events. '
    'For large PTY batches, launch it after `stty -icanon -echo`. Never treat elapsed time as a user confirmation.', '',
    'Example commands, each sent separately to the process:', '',
    '```json',
    '{"command":"confirm","presentUserConfirmedSafeComposer":true,"fixture":"textarea"}',
    '{"command":"prepare","method":"D","operation":"O2","textCase":"T2","situation":"F","repetition":1}',
    '{"command":"capture"}',
    '{"command":"insert"}',
    '```', '',
    '`insert` persists evidence and collects separate undo evidence when fresh AX matches. '
    'Inspect the saved screenshot and model before sending a `review` with the actual ID and an explicit `screenMatches` boolean or null. '
    'Real web-app model evidence must be supplied separately. Only reviewed attempts enter `results.jsonl`. '
    'On STOPPED, inspect pending files before retrying; a batch may have completed earlier attempts. '
    'Use `quit` only after all pending attempts are reviewed. No command permits Return/Enter keycodes or multiline C1/C2 payloads.', '',
    'Synthetic TextEdit documents and fixture contents may be discarded after testing. '
    'Any future Notes, Mail, Gmail or chat drafts must also be discarded at the end of their run.', '',
]
(repo / 'docs/quick-composer-insert/VALIDATION_RESULTS.md').write_text('\n'.join(out))
print(f'Wrote measurement snapshot for {len(rows)} attempts')
