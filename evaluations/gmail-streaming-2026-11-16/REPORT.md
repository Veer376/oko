# Gmail composer streaming simulation — 16 November 2026

General streaming through the current insertion path is not ready to ship. My revised engineering estimate for Gmail is **4/10**. This rating is judgment, not a measured success percentage.

## Live results

24 cases delivered 227 chunks into one new recipient-free Gmail draft in Chrome 158.0.8127.37 on macOS 27.0.1. Twenty cases compared ordinary payload delivery, including one complete-paste control; four exercised interruptions. Exact copied-text comparison determined correctness. A successful insertion receipt alone did not count as a pass.

| Payload and delivery | Exact payload matches | Chunks delivered | Finding |
|---|---:|---:|---|
| ASCII, word boundaries, around 24 characters per chunk | 9/9 | 63 | Correct at requested start intervals of 0, 250 and 500 ms, three runs each |
| ASCII, arbitrary 24-character boundaries | 0/3 | 27 | A space was displaced in one run; a paragraph newline was dropped in two |
| ASCII, arbitrary four-character boundaries | 0/3 | 42 | Spaces moved to the wrong positions |
| ASCII, one character at a time | 1/1 | 57 | Correct, but took 13.263 seconds, about 4.3 characters per second |
| Mixed Hindi, emoji, combining accent and paragraphs, word boundaries | 0/3 | 21 | A whole text block moved from near the beginning to the end |
| Mixed Hindi/emoji payload, one complete paste | 1/1 | 1 | Exact copied payload matched |

The first fixed-size run produced `Second paragraphkeeps` instead of `Second paragraph keeps` and gained a trailing nonbreaking space. All nine insertion calls nevertheless reported `inserted`.

In each mixed-language stream, the block beginning `Hello, Gmail. Hindi:` and ending `Combining:` moved after the final `END` marker. The same supplied characters remained present, in the wrong order. The cause is **unconfirmed**; this experiment does not isolate Unicode, paragraph layout, selection publication or clipboard handling as the cause.

## Interruption results

Each intervention happened after three successful word-boundary chunks.

| Intervention | Observed result |
|---|---|
| Focus the draft's subject field | Next chunk refused with `notFocused`; body retained the exact three-chunk prefix |
| Move the body caret to the start | Current code kept inserting at the new position; final text was out of order |
| Move the caret with an additional probe-only caret guard | Probe stopped before the fourth write; exact three-chunk prefix remained |
| Simulate additional user text | Next ordinary chunk refused with `textChanged` |

The extra caret guard exists only in the probe. The simulated user edit used an extra insertion while deliberately retaining the previous target snapshot. These are scripted interventions, not physical user-input acceptance tests. Application switching and actual Oko Stop were not exercised.

## Timing and verification

- Median full production inserter call was 208 ms for the ASCII word-boundary cases. This includes its settling read; its internal `durationMS` excludes that read.
- Median observed chunk-start gaps were 233, 280 and 530 ms for requested gaps of 0, 250 and 500 ms. The probe's window checks add overhead. Zero means no added pacing delay, not concurrent dispatch.
- Clipboard snapshots were restored in the observed paste/copy operations. No concurrent clipboard-change case was tested.
- AX text and character-count success are insufficient to prove exact text, spacing or ordering. The probe used the editor's select-all/copy text as a second oracle and retained expected/actual synthetic text pairs.
- Exact comparison did not normalize whitespace, emoji, accents or Unicode. Separate normalization and character-set fields are diagnostic only and were not counted as passes.

## Method and scope

`GmailStreamingProbe.swift` compiled the unchanged production files `ComposerInserter.swift`, `ComposerInsertOS.swift` and `ComposerTarget.swift` under Swift 6. Small capture/context/diagnostic adapters made those files usable outside Oko. Each stream used one captured target, inserted the first chunk with replace-all, then awaited each insertion and used its refreshed target for the next chunk. No whole-field replacement occurred on later chunks.

The same owned draft was reused. Before replacement, its copied text had to equal the probe's last verified synthetic body. Failed runs were retained only after verifying the supplied letters or character set. Corruption was still recorded as a failed exact comparison. The probe's ownership check refused later requests after the first unexpected mixed-language result until that synthetic draft was explicitly inspected.

The first fixed-size run predates the final result-row logging: its summary row is derived from its chunk events, later independent verification event and persisted expected/actual text. `summary.json` marks this with `derivedFromPersistedCopy`. A preliminary word-boundary attempt refused before its first write because the probe reset selection asynchronously before capture; it is retained in the event log and excluded from completed-case counts. Other preflight, empty-copy and ownership refusals are also retained. The harness corrections are recorded in `provenance.json`.

The source of the stream was deterministic synthetic text. This did not test live model deltas, block parsing/routing, signed Oko integration, real Stop/cancellation, Undo, Gmail server persistence or draft reopening, rich formatting, other Chrome profiles, other browsers, or other applications. The clipboard oracle proves the editor's copied text, not Gmail's server representation. No root-cause or broad reliability percentage is claimed.

## Cleanup and artifacts

The owned test draft was discarded after its final copied text matched the saved synthetic body. No message was sent. The dedicated test window was closed and its absence verified independently. The Companion controller was released. No production source, installed application, driver, signing, credentials or permissions changed.

- `events.jsonl`: raw measurement receipts, results, refusals and draft cleanup.
- `summary.json`: all result rows, grouped exact-match counts and timings.
- `*.expected.txt` / `*.actual.txt`: known synthetic payloads and editor copy results. For interruption cases the expected file contains the full planned payload; the result row separately evaluates the expected stopped prefix/intervention state.
- `provenance.json`: source hashes, Git HEAD, environment and harness iteration notes.
- `GmailStreamingProbe.swift`: measurement probe; its PID/window/subject bindings intentionally pin it to this completed session.

Keep complete-payload insertion as the default. Before adopting streaming, diagnose the text-block ordering failure and require exact text/caret continuity. ASCII word-boundary buffering is promising evidence for a constrained implementation, not cross-content acceptance.
