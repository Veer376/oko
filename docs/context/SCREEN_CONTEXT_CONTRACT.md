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

When there is a picture, the local record has a `screenshot` with its **file
path**, `pixels: [width,height]` and `scope`: `"display"` for a voice request,
which shows the whole display, or `"window"` for `/context`. The file is called
`window.png` in both cases. The model gets the picture as an image, without
this part of the record. Explicit image attachments retain their normal
behavior. Screenshots are historical visual context, **not** CUA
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

**CUA locator:** `cua.getApp({pid,windowId})` pins the exact live window.
The Companion adapter now supports `app.query({role,name,text,id,within})`.
`id` must equal the native AXIdentifier, and `within` must match an ordered
suffix of named AX ancestors. On a supporting native Driver, both are filtered
before a fresh actionable element token is returned. When an installed older
Driver ignores the fields, the adapter rejects its returned matches for lack
of `selector_verified` proof; it never silently falls back to role/name. The
`placeholder` and structural indexed AX path hints are **not** direct query
selectors. No captured snapshot-local AX index is a valid CUA action index.
Even exact ID/ancestry cannot establish continuity if a different field is
recreated with the **same** metadata; fail closed when identity is uncertain.

Primary regression suite: `OkoTests/WindowContextTests`, plus
`CodexTimelineTests` and `SidePanelComposerTests` for attachment round trips.

For signature sufficiency, background edits, independent oracles and
adversarial testing, see [Screen Context Reliability Lab](../computer-use/SCREEN_CONTEXT_RELIABILITY_LAB.md).
