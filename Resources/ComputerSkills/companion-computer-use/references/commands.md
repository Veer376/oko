# Forwarding CLI commands

Every request uses `--session PATH --id UUID COMMAND`. Optional `--args PATH` reads a JSON object; `--args -` reads stdin. Exit 2 means refused, 3 means indeterminate, 1 means a client/transport error (which can include lost delivery), and 0 includes both verified and dispatched results: inspect `outcome`.

| Command | JSON arguments |
|---|---|
| `doctor`, `apps` | `{}` |
| `windows` | `{}` or `{"pid":123}` |
| `snapshot` | `{"windowRef":"…","image":true,"maxNodes":500,"maxDepth":12}` |
| `screenshot` | `{"windowRef":"…","crop":[x,y,width,height]}`; crop is optional and uses source-image pixels |
| `menus` | `{"windowRef":"…"}`; bounded menu-bar tree with exact labels for menu paths |
| `act` | `{"snapshotID":"…","ref":"…","action":"AXPress"}`; use an exposed action |
| `click` | `{"snapshotID":"…","ref":"…"}` or `{"snapshotID":"…","x":420,"y":180}` |
| `edit` | `{"snapshotID":"…","ref":"…","mode":"replaceValue","text":"…"}`; other modes: `replaceSelection`, `insertAtCaret` |
| `type` | `{"snapshotID":"…","text":"…"}`; Unicode key events to the pinned window's focused receiver |
| `key` | `{"snapshotID":"…","key":"command+shift+n"}`; named keys include return, tab, delete, escape, arrows, home, end, pageup, pagedown |
| `paste` | `{"snapshotID":"…","text":"plain fallback","html":"<h1>Rich content</h1>"}`; omit html for plain paste |
| `scroll` | `{"snapshotID":"…","ref":"…","unit":"page","dy":1}` for a supported AX page action; `{"snapshotID":"…","route":"events","dy":300,"dx":0}` for pixel events (positive right/down) |
| `menu` | `{"snapshotID":"…","path":["File","New Note"]}`; labels must match exactly |
| `status` | `{"operationID":"original operation UUID"}`; use a fresh request UUID for the read-only status query |

Mutation commands accept `delivery: "background" | "foreground"`. Background is the default. Foreground requires the current turn's user-selected allowance.

`windows` enumerates native AX windows and returns run-bound `windowRef` handles. `windows_partial` means discovery did not cover every application. Numeric `pid`/`windowID` targeting is accepted only for a unique mapping already discovered in this run. Screenshot association uses an independently gated experimental identity bridge; `windowID=null` means unavailable. Semantic AX operations remain usable without this association.

`snapshot` also accepts the optional `crop` argument. Observations return `snapshotPath` (canonical JSON), `treePath` (readable tree), explicit `focusedElement` evidence and `imagePath` when available. A screenshot-only observation pins its native window when AX permission permits; it has no element references. Missing focus/selection is unknown, not empty text. `editValueComplete=false` means the captured field value cannot authorize a direct replacement.

Click `route` is `auto` (default), `ax`, `events` or `experimental`. `button` is left (default), right or middle; `count` is 1 (default), 2 or 3. `auto` uses an equivalent supported AX action when possible, otherwise events; a possibly dispatched AX action never falls through to events. A text field's focus is not equivalent to placing a caret at a pixel. Experimental event delivery is separately gated. Raw image coordinates are rejected while `visualGroundingEnabled=false`; references remain usable.

Snapshots expire for action use after 30 seconds, and retained AX-window membership, process generation, target geometry/title and element attributes are validated again before input. Input may itself change state; discover windows again and re-observe before the next action. Raw events additionally require matching current AX/Quartz geometry and an exact window-ID association. Background event routes also require the target application's current keyboard window to match the pinned window; no attempt is made to guess or focus another sibling window.

`edit` verifies an exact field readback when supported. Mouse, keyboard, paste, menu and scroll dispatch usually need a separate observation for semantic verification. `dispatchedUnits` counts possible side effects, including foreground activation. Do not interpret a nonzero count as characters typed or clicks consumed.
