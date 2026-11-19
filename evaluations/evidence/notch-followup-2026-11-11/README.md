# Notch follow-up — 11 November 2026

This revision addresses the native feedback reported after the first signed signature build. The website at `http://127.0.0.1:4173` remains the original reference, including the selectable Working variants; it has not been redesigned to conceal the differences.

## Causes and ownership

| Report | Source-derived cause | Correction |
| --- | --- | --- |
| Slow-scroll flicker | The reader treated positions within 24 pt of the bottom as following, then rewrote the clip origin on every layout. Scroll → metrics → SwiftUI layout could snap a two-point upward gesture back to the bottom. | The native reader detaches on upward movement, rewrites origin only for real geometry changes, and preserves the mounted document. A cancellable 300 ms return-to-bottom action restores following. |
| Bottom greeting/short thread | The document host explicitly placed short content at `viewportHeight - measuredHeight`. | Host origin stays at zero; height retention and content alignment are independent. |
| Small/cluttered layout | 400 pt content width, 64 pt minimum reader, 10 pt undifferentiated spacing, 10 pt bottom padding. | 448 pt width, 144–360 pt reader, 14 pt reply gaps, 26 pt new-turn gaps and 24 pt end padding; larger screen-bounded native backing. |
| One-line editor/scrollbar flash | The notch ignored the editor's measured height and fixed it at 26 pt while enabling a scroller. | The editor grows 28–132 pt; the scrollbar exists only when natural content exceeds the maximum. Default composer ink is 8%, hover 12%; human bubbles use 10%. |
| Missing commands | Notch used a separate eight-item menu and prefix-only parser. | App notch and panel share the existing caret parser/catalog plus a common executor. Skills, files/images, model/thinking choices, refresh actions and nested searchable history are available. Opening the notch command menu prepares history/skills without opening the panel. |
| Inline commands failing | Deferred native selection publication could let SwiftUI restore an older caret. | Native caret changes publish before render; programmatic synchronization suppresses delegate feedback. IME marked ranges remain native-owned. |
| Request layout | Disclosure animated its own changing size before the reader measured it. Question actions occupied a separate full row. | Disclosure lays out its final size once and animates ink; reader/shell animate the target. Single-question Send sits at the answer field's right, with quiet Skip in the heading. |
| Delivery badges persist | Transport state was rendered permanently as message detail. | Presentation owns a three-second deadline for Delivered/Ingested, separate from canonical state. Redraw/reopening never restarts it; Sending remains until acknowledgement. |
| Code block traps vertical scrolling | A nested horizontal Markdown scroller could consume wheel events. | Reader-local event routing owns the vertical axis for descendants, including gesture endings; horizontal events and sibling command lists retain their own owner. |

Greeting now includes the requested wave. The custom scroll-to-latest glyph is a downward shaft landing on a tray. Eyes, icon acting-part animation, button feedback and Reduce Motion behavior remain part of the native implementation.

## Flow checks

| Flow | Owner and ordering |
| --- | --- |
| Slow upward scroll during streaming | Reader records detachment before publishing metrics. A new content generation measures once, preserves offset, and rejects earlier async geometry callbacks. |
| Return animation interrupted by a wheel gesture | Reader cancels its animation task before passing the event to AppKit. Identity change and dismantling also cancel it; no late callback restores the old offset. |
| `/model` or `/history` inside prose | Editor provides UTF-16 caret range; only that token is replaced. A rejected/busy model selection leaves the token intact. History navigation uses the existing draft-transfer owner. |
| File picker finishes after draft change | Shared executor retains the original draft lease; existing staging rejects the stale result. |
| Question cancelled/resolved while editing | Request store owns completion. Reader identity/held height survive; retired request focus is released by the island controller. No cancellation becomes consent. |
| Delivered → Ingested → reopen | Presentation replaces the deadline on a real delivery transition only. Label task cancellation does not reset the deadline; history from another conversation is already expired. |

## 17:14 IST freeze — unresolved

Failing launch: `8F3ACB59-E471-4D3F-9B83-E5CAB8AD6107`; interaction `704249D2-C2C7-459C-89E7-1F91E7379D2A`. Its last recorded transition was `awaitingInput` at **11:43:42Z (17:13:42 IST)**, followed by panel layout observations. The next launch began at 11:44:53Z. No matching macOS crash/hang report or main-thread stack was found. These facts do not establish whether the main actor stalled, the native host stopped drawing, or hover state remained expanded.

The reader now emits paired `notchReaderLayoutStarted`/`notchReaderLayoutEnded` records with generation, dimensions and duration only. `uiState.notchState` distinguishes actual notch expansion/hover/exit scheduling from the existing panel `expanded` field. Together with the existing main-actor heartbeat, the next occurrence can distinguish an unfinished synchronous layout from a healthy process with stale presentation. If it recurs, sample the process before relaunch and retain that launch's status/events. No message text is added to ordinary diagnostics. This instrumentation is not a claimed freeze fix.

## Validation

| Check | Result |
| --- | --- |
| `scripts/test-integration.sh automated` | 665 XCTest cases, 3 opt-in skips, 0 failures; Python 11 + 29 + 23 passed. |
| `swift test --package-path Packages/MVCIsland` | UI 38 cases, 1 optional burst-recording skip, 0 failures; core 29 passed. Includes two-point scroll, stream preservation, code-block axis routing, return-animation interruption and diagnostic pairing. |
| `swift test --package-path Packages/DynamicNotchKit` | 8 passed. |
| Final command wiring | 51 focused tests passed after adding notch-only catalog preparation, without opening the panel. |
| Generated sources / whitespace | Tokens and signature icon checks passed; `git diff --check` clean. |
| Signed build | Build passed; deep/strict signature verification passed; designated requirement matches the previous installed app. |
| Installation | Installed at `/Applications/Companion.app`, then explicitly relaunched. Fresh PID 31303, launch `6B4B37F4-368C-43BD-A572-14A2ACDD2E47`; healthy main-actor heartbeat and no diagnostic drops/write failures. Installed executable/dylibs match the staged bundle byte for byte. Debug code UUID `99029140-8D73-3C55-8179-E1D4D900712B`, SHA-256 `31522c970e519f61d1c4c488585937ed48997534634b1994877a25efdda47b5c`. |

Staged bundle: `build/notch-followup-2026-11-11/Companion.app`. Rollback: `build/notch-followup-2026-11-11/rollback-20261111-130953Z/Companion.app`.

[Question](question.png), [resolved receipt](receipt.png), [composer](composer.png), [commands](commands.png), [retained empty greeting](reader-greeting-expanded.png), [Markdown](reader-markdown-expanded.png) are synthetic native renders from the current tests. They are not captures of the installed app. The installed app's backing window was observed after relaunch; UI automation did not expand its physical notch, so hands-on hover, slow trackpad scrolling and access-detail motion are not claimed as signed acceptance. No live model, microphone, speech or new permission test was run.

The reference server started from `.claude/launch.json` remains running independently of the build/test shell. HTTP 200 was verified after installation.
