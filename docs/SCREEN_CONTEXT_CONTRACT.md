# Invocation screen context — implemented prompt contract

`WindowContextPacket` is the local acquisition/diagnostic record. Its model
projection is `ScreenContextModel` in `Sources/Context/WindowContext.swift`.
This is an observation taken at invocation, **not** a live element handle,
authorization to input, or an assertion that a field remains focused later.

## Compact model data

The model receives `app` (`bundle`, `pid`, and `windowId` only when an exact
invocation window is known), and one of:

- `focusedField`: an editable focused AX field (`role`, and available `name`,
  `id`, `placeholder` or labeled `within` ancestors), bounded `text`, optional
  `selected` **or** UTF-16 `caret`, and `partial: true` only if text is
  incomplete. It describes focus at invocation, not current focus.
- `selection`: text selected in an independently observed non-editable AX
  element (`text`, `role`, optional `partial: true`). When present,
  `focusedField` is omitted.
- Neither, when a field/selection is absent, protected, inconsistent or cannot
  be associated with the invocation window.

When a window image is available, `screenshot` has a **local file path**,
`scope: "window"`, and `pixels: [width,height]`. The saved `window.png` is
not added as a `localImage` input. Explicit image attachments retain their
normal behavior. Screenshots are historical visual context, **not** CUA
coordinate-click capture tokens.

Avoid flooding model context: no `schemaVersion`, `captureId`, launch time,
debug AX status, complete AX tree, geometry or native capability flags in the
model projection. Omit missing and false optional fields instead of sending
null placeholders or `partial: false`.

## Local safety and compatibility

Capture retains its original process launch identity, AX membership checks,
selected ranges, screenshot/AX association, verification and local nodes in
`diagnostics.json` and `nodes.json`. Original window identity is bound before
Companion steals focus. A window switch or selection change invalidates the
affected observation. Protected field text is never projected.

Outside selections are sought through bounded AX reads on the focused element
or an unambiguous, focus-related tree node. Inaccessible web/PDF selections
are **unknown**, not empty; no clipboard-copy or OCR fallback is implied.

Conversation metadata uses the compact projection; decoding it reconstructs
only a **display-only** packet for the timeline. It does not recreate an AX
element handle or a validated process/window binding. Legacy evidence and
original local packet manifests remain decodable.

**CUA limitation:** `cua.getApp({pid,windowId})` binds an exact live window and
`app.query({role,name,text})` can resolve a matching current element. The
currently pinned native Driver/Companion facade does **not** yet implement
structured `id`, `placeholder`, `within` or AX path selectors. The compact
signature improves the model's target information, but does not promise
one-call disambiguation of duplicate/unnamed controls. Do not treat capture
AX node IDs as CUA element indices or allow a fallback to the frontmost field.

Primary regression suite: `MacVoiceCompanionTests/WindowContextTests`, plus
`CodexTimelineTests` and `SidePanelComposerTests` for attachment round trips.

For signature sufficiency, background edits, independent oracles and
adversarial testing, see [Screen Context Reliability Lab](SCREEN_CONTEXT_RELIABILITY_LAB.md).
