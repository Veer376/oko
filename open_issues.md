---
maintenance: Keep one short, self-contained bullet per problem. Record observed behavior and impact only. Leave solutions for later discussion. Cite incidents by ID or link when needed. Check for duplicates, update matching entries, and remove resolved ones.
---

# Open issues

- Oko’s `type_text` rejects drafts over 500 characters before typing. The journal records `quickActionRejected` without the rejection reason.
- `canvas/SKILL.md` enforces ~600-character opening `html()`, ~300-character `add()` beats, and a fixed semantic token palette with no custom colors; on figurative illustration prompts, low-reasoning models collapse into crude geometric blobs while high-reasoning models sometimes invoke external tools (`rsvg-convert`) to compensate (`Resources/Skills/canvas/SKILL.md`, observed in session `AE09E939`).
- `say()`-before-`add()` beat ordering plus splitting complex opening scenes into 3 sequential `add()` chunks under the 300-char rule produces 1-full-beat voice-to-screen lag, empty-canvas narration, and 3.3–5.0s dead-air voice stalls (`Design/present/canvas/timeline.js` / `Resources/Skills/canvas/SKILL.md`, observed in `2026-11-25-extreme-5` Tasks 59, 60, 62, 63).
- A guided shortcut that contains Command + Option (Finder’s Copy as Pathname ⌥⌘C, Force Quit ⌥⌘Esc, Hide Dock ⌥⌘D) uses Oko’s own talk keys: the talk gesture samples modifiers only and cannot tell that a third key follows, so holding ⌘⌥ on the way to the shortcut should start listening, cut Oko’s speech and disarm the armed `wait_for(event: "key")` step. Read from the design, not yet reproduced on the running app (`docs/voice/COMMAND_OPTION_SHORTCUT.md` “Delivery boundaries”, `Sources/ModifierShortcut.swift`, `Sources/Stage/StageActionWatcher.swift`; found 27 Nov 2026 while planning the shortcut launch video).
- The canvas eval audit reports `issues: 0` and `overflow: 0` on runs with `position: absolute` bounding-box collisions, voice stalls, 1-beat AV desync, `noFillNone` stroked paths, and low-contrast fills (`evals/visual-formats/`, observed across `2026-11-25-extreme-15`).
