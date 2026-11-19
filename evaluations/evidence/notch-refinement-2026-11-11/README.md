# Notch refinement — 11 November 2026

Installed and relaunched the signed app after the command-overflow screenshot and icon feedback. The reference page remains available at `http://127.0.0.1:4173/`, using `.claude/launch.json`'s server command. The gallery now separates hover controls from live tool sequences.

## Corrections and ownership

| Report | Mechanism and correction | Verification |
| --- | --- | --- |
| ArrowDown draws command rows in the notch shoulders | The SwiftUI menu had a fixed height but no explicit clip. Both its scroll viewport and the containing entrance-transition viewport now clip. | Native fixture advances selection through the full catalog and checks that header/composer bands contain no command pixels. |
| One filtered result sits far from the composer | The lazy stack used its natural height at the top of a taller scroll viewport. Its minimum height now equals the viewport, with bottom alignment and standard top-to-bottom ordering. | A single-result native fixture checks empty space above and readable text at the bottom. |
| Composer changes colour on hover | Removed the hover-owned fill state. The field keeps 8% ink. | Source and native composer fixture; website matches. |
| Skills use the tool icon | Skill and refresh-skills commands now select the dedicated sparkle artwork. | Native menu render. |
| Scroll control and streaming | `IslandReaderScrollView` owns one cancellable animation that follows the current bottom with a 70 ms response constant, instead of snapping at each content resize. New stream deltas update the target. Manual upward movement cancels following. Conversation replacement and retirement cancel old animation work. Reduce Motion follows immediately. | Tests exercise intermediate animation frames, further growth during motion, convergence, two-point upward detachment, new-conversation replacement, Reduce Motion and late metric delivery after retirement. |
| Arrow visibility and hover | Wheel activity reveals the simple down arrow when content remains below. An owned 850 ms stillness task clears activity. Hover keeps the target available and separates the arrowhead from its stem. | Activity/retirement tests and native pose render. |
| Search, pointer, file and tool designs | Shared SVG artwork includes pivots; shared motion data generates both Swift poses and CSS keyframes. Search sweeps glass before moving its handle. Pointer moves down and clicks before two brief stem movements; its unrelated external corner is removed. File becomes a folded page with reading lines; generic tools use a wrench. | Native poses, phase-order and Reduce Motion assertions, generator drift check, browser inspection of the live sequences. |

The reader retains the existing native scroll/document pair and content-generation guards. Upward gestures stop its motion before AppKit handles the event; a late resize from replaced content cannot move the next conversation. The scroll-stillness and animation tasks are cancelled at retirement, along with the existing metrics/layout deliveries and wheel monitor.

## Results

- `swift test --package-path Packages/MVCIsland`: 71 cases, 70 passed, 1 opt-in burst-capture skip. Log: `/tmp/notch-refine-island.log`.
- `scripts/test-integration.sh automated`: 666 XCTest cases, 663 passed, 3 opt-in skips; 63 Python tests passed. Log: `/tmp/notch-refine-integration.log`.
- Total: 796 passed, 4 skipped, 0 failures. The initial fixture compile rejected a read-only SwiftUI environment override; the override was removed before this successful run.
- Icon/token generation checks and `git diff --check` passed.
- Signed Debug build passed. Log: `/tmp/notch-refine-build.log`.
- Native renders: [one match](single-command.png), [keyboard at the last command](commands-keyboard-bottom.png), [composer](composer.png), [icon poses](icons.png). Icon columns are rest, hover, and live samples at 0.8, 1.85 and 3.2 seconds.

## Installed identity

- `/Applications/Companion.app`, relaunched at 14:15:29 UTC; verified PID `55193`, launch `ECF0CFB3-C866-44A9-9D8F-7B292A588FEB`.
- Actual code image `MacVoiceCompanion.debug.dylib`: UUID `1472F273-0482-3B36-BF55-7F41C2D72F15`; SHA-256 `b07346a762f7b7f6e75f6ae7593e542c39f1e2b3a9b6d9143b7ac078e606cdf9`.
- Staged and installed hashes match; strict signature verification passed and the designated requirement matches the previous installation.
- Rollback: `build/notch-refinement-2026-11-11/rollback-20261111-141528Z/Companion.app`.
- Fresh main-actor heartbeat and diagnostic collection verified without reported drops or write failures. Existing capture preference starts a fresh capture after relaunch.

These checks cover source behavior, native fixtures and installed build identity. They do not measure physical trackpad smoothness or complete signed-desktop acceptance. The earlier 17:14 IST expanded-notch freeze remains unresolved and has its capture plan in `notes.md`; no claim here treats these changes as its fix. No live provider, microphone or speaker test was run.
