# Computer Use P3 — Unlocked signed-GUI acceptance continuation

**Date:** November 4, 2026 (Asia/Kolkata)
**Repository:** `.worktrees/p2-diagnostics` (changes intentionally uncommitted)
**Disposition:** **Partial acceptance — a signed-app recovery defect remains.**

This addendum supplements `COMPUTER_USE_P3_ACCEPTANCE_2026-11-03.md`. It does
not rewrite or discard earlier failed/locked-session evidence.

## Preconditions actually verified

- macOS reported `kCGSSessionOnConsoleKey = 1`, with no
  `CGSSessionScreenIsLocked` key. On this OS, the key was **present with value
  1 when locked**, but **absent when unlocked**. A missing key alone is not
  evidence of a locked desktop.
- Installed signed `/Applications/Companion.app` passed `codesign --verify
  --strict`; its actual process and macOS Accessibility **Companion** panel
  were accessible. Installed image UUID from app diagnostics:
  `2D7AE803-F590-3A4F-A193-41DB0CFC74D8`.
- The disposable signed fixture in this cohort initially had PID `98207`,
  window A `49392`, window B `49394`, and counters A=0, B=0. It was active
  when the native observation preflight ran.
- The same **read-only signed native AX observation** which errored in the
  locked session now reported `isError=false` and `recognized=true`,
  independently confirming fixture accessibility.

## Actual signed-Companion GUI attempts

These were submitted through the installed app's real AX composer and **Send
message** button, not an XCTest model stub. The fixture oracle is authoritative;
the agent's response text alone is never considered proof of desktop effect.

| Attempt | Independent result | Notes |
| --- | --- | --- |
| `signed-gui-001` — click B | **PASS:** A=1, B=1 from A=1, B=0 | Real Codex → Computer Use → signed driver; app interaction `187CA188-4083-47B6-AEEA-447A2D723CDA` completed |
| `signed-gui-002` — GUI Stop before tools | **PASS:** `Stop` appeared and was pressed within ~0.15 s, A/B unchanged | Interaction `38A18884-8C59-4962-B0B5-A1AFC3C1A675` entered interrupted phase; 0 `computerUseToolStarted` events |
| `signed-gui-003` — fresh click A **in the interrupted conversation** | **FAIL:** A/B stayed 1/1; no native tool started | Interaction `00A7D1DB-5FC1-4D85-A3DF-18478ECC9F01` had `preparationStarted → preparationFailed(outcome=cancelled) → interrupted` |
| `signed-gui-004` — new conversation, click A | **PASS:** A=2, B=1 from A=1, B=1 | Interaction `060E1D9B-B36C-44A3-AE98-9803D4D053EE` completed; same installed app recovered on a **new conversation**, not within the stopped one |

**Result: 3 passed / 1 failed (4 distinct GUI checks).** These are different
scenarios; do not infer a meaningful population reliability rate from four
purpose-chosen cases. Stop-before-dispatch is not Stop-after-native-admission;
the latter was independently tested in the November 3 native cohort.

**Important product defect:** A real signed-app request immediately following
Stop **in the same conversation** was cancelled during Codex metadata
preparation. Opening a new conversation avoided the failure. The source
worktree contains additional preparation/account-notification recovery logic
that was not deployed into this installed signed application for these tests.
The precise causal relationship between that source change and the signed-app
failure remains to be verified with a signed candidate build. Do **not**
mark same-conversation recovery fixed based on the new-conversation success.

## Signed-GUI diagnostic capture

App journal exists at:

`~/Library/Application Support/MacVoiceCompanion/Diagnostics/events-518D3741-F0B0-496C-AA98-52D36CF967FB-00002.jsonl`

`status.json` showed zero dropped records, encoding failures, rotation errors,
write failures and omitted records. A source-joined read for GUI-001 found
the expected linked app/backend tool records, but `selectionIncomplete=true`
on the backend inspection and `incomplete=true` overall. Therefore it is
**incorrect** to advertise 100% complete signed-GUI traces for this run.
See private scratch `signed-gui-001/timeline.json` and
`signed-gui-001/timeline-selected.json` for the exact capture limitation.

## Fixed-build Codex evaluation (unlocked)

The updated compiled headless XCTest candidate ran against this same
disposable fixture:

- `p3-unlocked/fixed-12/trial-001`: **PASS**, exact click A once, sibling B
  unchanged; 8,865 ms local submission-to-verdict, joined trace complete.
- `trial-002`: **INCONCLUSIVE test infrastructure**. The Xcode test-host app
  launched but did not enter the test body or create an interaction report.
  The parent test runner timed out; there is no evidence of native input.
  Preserve this attempted trial in the denominator; do not silently replay it.
  The fixed-candidate scorecard at
  `~/.local-system/scratch/2026-11-04/p3-unlocked/fixed-12/scorecard.json`
  correctly reports **1 passed / 0 failed / 1 inconclusive** across two
  attempts (one of twelve planned scenarios was successfully evaluated).
- A separate one-case source `stop-fresh-a` attempt exposed a defective
  XCTest runner temp plan: `mktemp` used `XXXXXX.xctestrun`, which macOS did
  not randomize. A subsequent attempt placed the plan inside a subdirectory,
  causing Xcode to resolve the test product at the wrong location. The script
  now uses a random filename **in `Build/Products`**, adding `.xctestrun`
  without changing the parent directory. The affected attempts failed before
  the test body and must not be counted as task successes.
- `headless-stop-fresh-003`: the corrected test plan resolved the test app
  successfully, but Xcode launched the test host without entering the test
  body. The host logged `com.apple.linkd.autoShortcut` registration error
  `NSCocoaErrorDomain 4097`; there was no private interaction result. The
  test-only process was stopped after the startup stall and its identity was
  checked before cleanup. **Inconclusive infrastructure**, not a pass or a
  detected native-tool failure.

The XCTest runner's **intermittent test-host startup stall** remains a
separate acceptance blocker until a fixed 12-case candidate finishes with
all trials recorded. One good trial does not establish repeatability.

## Source changes and outstanding P3 gates

- The live XCTest harness and the fixed-cohort CLI now require an on-console
  session not explicitly marked locked; unlike the old guard, they allow the
  legitimate **absent lock flag** observed on this unlocked Mac.
- The XCTestrun temporary-file bug was corrected without changing the signed
  installed Companion/driver. Preserve the installed binary's identity.
- No user applications, production driver, TCC grants or private data were
  deleted or replaced. Tests and documents remain uncommitted for review.
- `bash -n` and `git diff --check` passed. The latest standalone P3
  regression run passed **3 fixed-cohort safety tests, 8 scoring tests,
  29 reliability tests and 9 timeline tests** (49 total). The scorer now
  retains a runner-start gap inside a fixed candidate rather than rejecting
  the manifest or silently excluding the missing trial. The newly generated
  debug XCTest candidate compiled; its GUI test-host startup reliability
  remains unsolved.

P3 release acceptance is **not closed** until all of the following are
independently verified: signed-app **same-conversation Stop → new request**
recovery; a complete fixed-candidate repeatability cohort without an Xcode
runner stall; and joined app/backend trace coverage, without a backend
selection/capture gap. The deterministic native 12/12 and admitted Stop 3/3
findings from November 3 remain valid as a **separate** cohort.
