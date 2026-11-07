# Foreground Chrome tab: shortcut-time CUA integration

## Implemented source contract (2026-11-07)

1. When voice input begins, `AppCoordinator` synchronously captures the
   **focused Chrome window's AXDocument**, process PID and launch timestamp,
   invoking no AppleScript, activation, tab switching, or permission prompts.
   A missing permission, non-Chrome app, changed document/window or unsupported
   URL yields no browser snapshot.
2. One immutable `BrowserInvocationSnapshot` follows its voice invocation
   into the accepted `CodexAgentCoordinator.Submission`. Stop, a cancelled
   submission, a new conversation, and turn retirement discard the snapshot.
3. The app sends the captured URL and process identity **only on its inherited
   authenticated host-control channel**, as part of the CUA turn's `begin`.
   These values are not added to the model prompt or diagnostic events.
4. The server schema validates the host observation and stores it inside the
   current `HostAuthority` lease. It becomes unavailable on Stop/expiry/end.
   Model-authored code cannot create or override it.
5. Under the **explicit isolated Chrome QA profile mode**, the official
   Playwright extension provides the browser transport within the existing
   `cua_repl_js` session. `cua.browser.currentTab()` matches the recorded
   shortcut document to **exactly one** Playwright tab. When no host record
   exists, the native helper reads the currently focused Chrome tab directly.
   Every subsequent browser snapshot/input rechecks that binding. Unknown,
   duplicate, unsupported and wrong-profile selections fail closed.
6. The paired mode refuses model-initiated arbitrary tab selection or opening
   new tabs. Its `tabs({action:"list"})` returns only the resolved invocation
   tab rather than exposing the extension's browser-wide tab catalogue.

## Limits and privacy

- This is an isolated-source integration, **not installed or enabled** in the
  signed production Companion or the user's regular Chrome. The official
  extension grants broad browser permission after pairing; production pairing
  requires explicit approval and a separate profile-specific acceptance.
- As of this validation, `--no-tab-group` is present at official upstream
  commit `404be8eb89abecff77a55152b6d843d140c78372` but not in the
  pinned published `@playwright/mcp@0.0.84`. Production must not ship a
  floating unpublished build without reviewing the release pin.
- The official MCP tab list exposes URL and index, **not browser-native tab
  IDs or macOS-window-to-Chrome-window mapping**. Unique URL matching is
  therefore conservative and can refuse duplicates. **Production blocker
  (P0):** it cannot prove that a closed tab was not replaced with another tab
  at the same URL. A stable browser-native tab ID is required before enabling
  paired Chrome control outside disposable QA profiles.
- Tab-list entries are checked as an entire, contiguous response and malformed
  lines (including synthetic multiline-title injection) are rejected. This
  remains a defensive parser, not a substitute for a structured extension API.
- A captured shortcut URL is valid for **at most 3 minutes**. Process identity
  is rechecked, including its command-line user-data directory and launch
  timestamp. This deliberately refuses late or ambiguous binding.
- Browser navigation or a click that changes the original URL may require
  another invocation; no fallback silently authorizes a different tab.
- Steering a new captured Chrome tab while another agent turn is active is
  refused; it never silently inherits the earlier turn's browser target.
- Chrome Beta/Dev/Canary and non-HTTP(S)/oversized document URLs are omitted
  from trusted host admission so native Computer Use remains available.
- Browser action failure messages are generic, because raw MCP error text can
  contain private page content or URLs. Page-side effects may be uncertain.
- The read-only native helper `ComputerUse/src/browser/foreground-chrome.swift`
  is compiled for isolated tests. No personal Chrome process is patched or
  launched with remote debugging by the implementation.

## Verification

| Layer                                          | Evidence                                                                                                                                                                                                                                     |
| ---------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Native AX reader                               | 100/100 synthetic-foreground samples; median **17.6 ms**, p95 **21.7 ms** (standalone native lookup, excluding MCP startup)                                                                                                                  |
| Warm CUA `currentTab` and browser interactions | Passed real isolated official-extension E2E: exact tab selection, snapshot, typing, clicking, foreground A/B switching, wrong-profile refusal, Stop preventing a delayed click; 10 warm CUA measurements median **39.1 ms**, p95 **55.1 ms** |
| Swift invocation ownership                     | Debug build and targeted XCTest; nine new deterministic capture cases including tab/window switching and Stop ownership                                                                                                                      |
| CUA regression suite                           | `npm run check`: TypeScript/lint/format/build, **284 passed / 3 skipped** JS tests, **25 Python tests passed**                                                                                                                               |
| Host-only shortcut record                      | Unit test validates trusted schema, host lease association, revocation, and inability of later turns to inherit it; process/profile verification accepts the disposable Chrome PID and rejects stale/restarted/wrong PID                     |

**Not verified:** A signed Companion shortcut-to-Playwright test in a
personally approved Chrome profile. A later extended QA attempt was blocked
when the prior disposable profile gained unrelated tabs, so it was not reused.
A fresh isolated profile running Chrome 158 refused the unpacked extension.
Those checks are **not counted as passes**. The reported E2E measurements
precede the host-transport extension and do not prove this last handoff through
the signed GUI.

The full isolated QA harness and logs are under
`~/.local-system/scratch/2026-11-07/current-tab-qa`.
