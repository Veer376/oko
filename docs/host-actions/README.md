# Host actions

**Status:** built on 19 November 2026 on branch `claude/host-actions-open`. Two actions exist: `insert_here` (since 13 November) and `open`.

## What they are

The agent can ask Oko to do something on the Mac by ending an answer with an `oko` block. Oko carries it out, and the agent never hears back. A tool (`exec_command`, web search) is the other kind: the agent calls it in the middle of an answer and waits for its result. Both runtimes, Codex and the harness, send and receive the same blocks.

The question that picks the kind: does the agent need to see the result before it decides what to do next? For inserting a draft or opening an item, it does not. The host reports the outcome itself, in the notch and in the chat.

## Where the code lives

| Folder | Job |
|---|---|
| [Sources/AgentBlocks](../../Sources/AgentBlocks) | Reads the agent's text. `AgentBlockScanner` finds the blocks. `AgentBlockRouter` hands each finished block to the handler for its kind, and passes turn start and steer to every handler. |
| [Sources/HostActions](../../Sources/HostActions) | What Oko does. `HostActionKind` lists the actions; the prompt advertises exactly these. `HostActionOutcome` is what an action reports. `HostActionLedger` owns the outcomes per chat row: the app writes them on the timeline and announces them in the notch. |
| [HostActions/InsertHere](../../Sources/HostActions/InsertHere) | `insert_here`: the captured composer, the inserter and the handler. Design: [quick composer insert](../quick-composer-insert/README.md). |
| [HostActions/Open](../../Sources/HostActions/Open) | `open`: `OpenTarget` holds every rule and opens nothing, `Opener` is the only code that touches `NSWorkspace`, and `OpenHandler` maps a block to a target, opens it and records the outcome. |

## Adding an action

1. Add a case to `HostActionKind`.
2. Add a folder under `HostActions/`. Keep the action itself a typed function that knows nothing about blocks, so a notch button or a tool could call it later. The handler conforms to `AgentBlockHandler`, turns the block into that call and records the outcome in the ledger.
3. Register the handler in `AppCoordinator`, next to the others.
4. Add the contract to [Sources/Agent/prompts.md](../../Sources/Agent/prompts.md). `AgentInstructionTests` checks that every advertised action has one.
5. Add the notch words in `HostActionKind.cue` in `IslandActivitySource`.

## `open`

### Contract

The agent says in a few words what it is opening, then ends the answer with one block per item, at most three:

````
```oko open
~/Downloads/Report.pdf
```
````

The body is one item on one line. Oko opens it with the user's default app and brings that app to the front, as a double-click in Finder would. The agent gets no result, so it says "Opening", never "Opened".

### What opens

- **Web links:** `https` and `http` open in the default browser.
- **Settings links:** `x-apple.systempreferences:` opens that System Settings pane. It can show a setting, never change one.
- **`file://` links** are treated as the path they name. Every other kind of link (`mailto:`, `shortcuts://`, `vscode://`, `javascript:`) is refused.
- **Paths** must be absolute or start with `~`. Symbolic links are resolved first, so a "paper.pdf" that leads to a script is judged as the script.
- **Apps** open only from `/Applications`, `/System/Applications` or `~/Applications`. An app that is already running comes to the front.
- **Folders** open in Finder. **Documents**, meaning anything macOS counts as content (PDF, images, text, Office and iWork files, audio, video), open in their default app.
- **Refused**, because opening them runs, installs or unpacks something: scripts and programs (including one with no extension), installers, disk images, archives, configuration profiles, shortcuts, Terminal settings and workflows. Link files and files of unknown type are refused too. The file's type decides, not its extension alone, and a refusal always wins over an allow: macOS calls scripts and profiles text.

At most three tries per input, refused ones included. A later input in the same turn gets a fresh three.

### What the user sees

- **Notch:** "Opened" with the opening app's icon (the eyes look down at it), or "Couldn't open" with the reason in its tooltip. A result that arrives after a newer request started stays on its row and is not announced.
- **Chat:** one line per item under the answer, in the panel and in the notch conversation: "Opened Report.pdf in Preview", "Couldn't find it", "Oko doesn't open scripts, installers or archives".

### Diagnostics

Event `open` (subsystem `control`), one per block: the decision (`ran`, `refused`, `limited`, `otherTurn`), the kind (web, settings, application, folder, document), the refusal, the file's type identifier, whether it opened, the opening app's bundle ID and the duration. Never the path, the link or a name.

### Not in it

Opening with a chosen app ("open this in VS Code"), steering a tab or window that is already open, an Open button in the notch, and reporting results back to the agent. Move to a tool if the diagnostics show opens failing often, so the agent can see the failure and try again.
