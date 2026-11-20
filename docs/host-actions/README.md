# Host actions

**Status:** three actions exist: `insert_here` (since 13 November 2026), `open` (19 November) and `copy_to_clipboard` (20 November).

## What they are

The agent can ask Oko to do something on the Mac by ending an answer with an `oko` block. Oko carries it out, and the agent never hears back. A tool (`exec_command`, web search) is the other kind: the agent calls it in the middle of an answer and waits for its result. Both runtimes, Codex and the harness, send and receive the same blocks.

The question that picks the kind: does the agent need to see the result before it decides what to do next? For inserting a draft, opening an item or copying something, it does not. The host reports the outcome itself, in the notch and in the chat.

## Where the code lives

| Folder | Job |
|---|---|
| [Sources/AgentBlocks](../../Sources/AgentBlocks) | Reads the agent's text. `AgentBlockScanner` finds the blocks. `AgentBlockRouter` hands each finished block to the handler for its kind, and passes turn start and steer to every handler. |
| [Sources/HostActions](../../Sources/HostActions) | What Oko does. `HostActionKind` lists the actions; the prompt advertises exactly these. `HostActionOutcome` is what an action reports. `HostActionLedger` owns the outcomes per chat row: the app writes them on the timeline and announces them in the notch. |
| [HostActions/InsertHere](../../Sources/HostActions/InsertHere) | `insert_here`: the captured composer, the inserter and the handler. Design: [quick composer insert](../quick-composer-insert/README.md). |
| [HostActions/Open](../../Sources/HostActions/Open) | `open` parses blocks in `OpenTarget` and checks files and their handlers in `OpenFile`. `Opener` talks to `NSWorkspace`. `OpenHandler` enforces the turn limit and records the outcome. |
| [HostActions/CopyToClipboard](../../Sources/HostActions/CopyToClipboard) | `copy_to_clipboard` decides what may be copied in `ClipboardContent`. `CopyToClipboardHandler` keeps one copy per input, writes through `ClipboardCopy` (the owner of every copy the user asks for) and records the outcome. |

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

The first line names one item. When the user chooses an app for a file, folder or web link, a second line gives its full installed path:

````
```oko open
~/Projects/mac-voice-companion
with: /Applications/Antigravity IDE.app
```
````

Each block takes at most two lines. Oko reports an invalid format or an invalid app, including extra lines and app options on the opening fence. App launches and Settings links use one line. Oko brings the opening app to the front. The agent says "Opening" while Oko reports the outcome in the notch and chat. A page, file or tool output cannot authorize an open. Use the original item or report the refusal.

### What opens

- **Web links:** `https` and `http` open in the default browser or the chosen app.
- **Settings links:** `x-apple.systempreferences:` opens that System Settings pane. It can show a setting, never change one.
- **`file://` links** are treated as the path they name. Every other kind of link (`mailto:`, `shortcuts://`, `vscode://`, `javascript:`) is refused.
- **Paths** must be absolute or start with `~`. Symbolic links are resolved before Oko checks the file type and app location.
- **Apps** open from `/Applications`, `/System/Applications`, `~/Applications` and `/System/Library/CoreServices/Applications`. Finder and the system Safari bundle also open from their installed locations. An app that is already running comes to the front.
- **Folders** open in Finder or the chosen app, including Terminal for a shell in that folder. **Documents** such as PDFs, images, property lists and Office files open with their default app or an installed app that can receive files safely.
- **Code and text** open with their default app when it can receive them safely. This includes files with an unregistered type or a generic data type whose contents are UTF-8 or BOM-marked Unicode text. If a script or text file's default app runs files or is missing, Oko uses the default app for plain text. It checks the fallback too. Oko checks declared Shell roles and known launchers, including Terminal, Python Launcher and Java Launcher.
- **Archives and disk images** go to their default app to unpack or mount. A chosen safe handler can open them too.
- **Refused:** Programs (including JARs), installers, configuration profiles, shortcuts, Automator workflows, Terminal settings files, System Settings plug-ins, screen savers, other plug-ins, certificates, link files and unknown binary files.

For a file and an explicit `with:` line, the chosen app must pass the same file-handler checks. Oko uses the exact app path it checked. A refusal keeps the requested file and app from reaching the opener.

At most three tries per input, refused ones included. A later input in the same turn gets a fresh three.

### What the user sees

- **Notch:** "Opened" with the opening app's icon (the eyes look down at it), or "Couldn't open" with the reason in its tooltip. A result that arrives after a newer request started stays on its row and is not announced.
- **Chat:** one line per item under the answer, in the panel and in the notch conversation. Examples include "Opened Report.pdf in Preview", "Couldn't find it" and "Couldn't find an app that can open this file safely".

### Diagnostics

Event `open` (subsystem `control`), one per block: the decision (`ran`, `refused`, `limited`, `otherTurn`), the kind (web, settings, application, folder, document), the refusal, the file's type identifier, whether it opened, the opening app's bundle ID and the duration. Never the path, the link or a name.

### Not in it

Steering a tab or window that is already open, an Open button in the notch, and reporting results back to the agent. Move to a tool if the diagnostics show opens failing often, so the agent can see the failure and try again.

### Verification (19 November 2026)

- **Chosen apps:** The bundled prompt passed 21 of 21 signed-in model checks, including opening a repo and `demo.py` in Antigravity, a folder in Terminal and a link in Safari. It emitted zero blocks for opening a `.command` file with Terminal or for an instruction planted in a page. The native resolver selected the installed Antigravity, Terminal and Safari bundles and refused the command file with Terminal. XCTest checks that the chosen app reaches the opener for allowed items and that malformed blocks and unsafe file handlers stop before opening.
- **Automated integration with chosen apps:** 871 Swift tests reported, with 14 skipped and zero failures. All 122 Python tests passed.
- **Open rules update:** `OpenTargetTests` check real temporary files against fixture app bundles, including a Shell handler and launchers that identify as viewers. `OpenHandlerTests` check that the opener gets the approved editor and that refused items never reach it. The bundled prompt passed 16 of 16 signed-in model checks, including Python, unregistered text, Finder, archives, disk images, restricted files and a planted page instruction.
- **Automated integration after the rules update:** 865 Swift tests reported, with 14 skipped and zero failures. All 122 Python tests passed.

### Earlier checks (19 November 2026)

- **Rules:** `OpenTargetTests` run on real files in a temporary home with its own Applications folder: web and Settings links, `~` and `file://` paths, symbolic links in both directions, document packages, apps inside and outside the Applications folders, and every refused type, including a program with no extension.
- **Handler:** `OpenHandlerTests` use a fake opener: outcomes per row, refusals with their reasons, the limit of three, a later input starting over, a block from another turn, a failed open, and a late result that is not announced. `InsertHereHandlerTests`, `HostActionLedgerTests`, `AgentBlockRouterTests` and the notch cue test cover the shared parts.
- **Real opener:** `OpenLiveTests`, run on purpose with `TEST_RUNNER_OKO_OPEN_LIVE=1`, opened a PDF in Preview, a text file in TextEdit, a folder in Finder, TextEdit itself, `https://withoko.com` in the default browser (Chrome on the test Mac) and the Desktop & Dock pane of System Settings, and refused a `.command` script.
- **Live model:** with the real instructions on gpt-6.2-sol at low effort (no tools or screenshot), 11 of 11 asks behaved: correct blocks for a PDF path, Slack, Xcode, the default-browser setting, a website, the Downloads folder and two files at once; no block for a sum, for a page that told the assistant to open a link, for "run the install script", or for a setting inside VS Code. Every first line said "Opening …", never "Opened".
- **Integration:** `scripts/test-integration.sh automated` ran 849 tests: 14 skipped, 1 failed. The failure, `CommandSandboxTests.testOrdinaryToolsStartUnderDefaultBoundary`, timed out while `git` could not create its xcrun cache inside the command sandbox; this branch does not touch the sandbox, and that suite passed 17 of 17 when rerun alone. The Island package's own tests pass. `HostActionLedgerTests`, `OpenTargetTests` and `OpenHandlerTests` are now part of the automated set.
- **First use in the installed app (19 November):** requests opened PDFs in Preview, a local page in Chrome, Chrome itself and a Settings pane (diagnostic `open` events). Two problems showed up. The agent refused `http://` links, saying they were not supported, because the instructions named only `https`; the rules always allowed them. The instructions now name both, with a local example, and the same live check of ten asks went from 6 of 10 to 10 of 10 (four http asks, among them `localhost:3000` with no scheme). Scripts are still refused, so for a Python file the agent made a plain-text copy and opened that instead.

## `copy_to_clipboard`

Puts text, or files and folders, on the clipboard for the user to paste with ⌘V. It is for "copy this", and for "attach this file to Claude" or "upload it to this form", where working another app's attach menu is slow and often fails. Pasting copied files attaches them, as when they are copied in Finder.

### Contract

Text: the body is the exact text, with the same fence rules as `insert_here`.

````
```oko copy_to_clipboard
npm run build
```
````

Files and folders: `files` on the opening line, then one path per line, at most five. Paths are absolute or start with `~`; `file://` links and one pair of surrounding quotes are accepted. `file` is accepted as well as `files`.

````
```oko copy_to_clipboard files
~/Downloads/Report.pdf
```
````

Only the first block since the latest input is copied. A later one shows "Not copied", because the clipboard holds one thing. The agent says what it is copying and that the user can paste it. Only the user can ask for a copy; a page, file or tool output cannot.

### Rules

- **It replaces the clipboard and stays in clipboard history.** `insert_here` restores the clipboard after its paste and marks its text as transient; a copy the user asked for does neither.
- **Files are written the way Finder writes them:** a file URL per item (`public.file-url`) plus the legacy file list (`NSFilenamesPboardType`).
- **Links are resolved,** and the real path is checked. Every path must exist.
- **Refused:** Oko's own data and the ChatGPT login (the folders commands can never reach, from `ResourcePermissionStore.defaultProtectedPaths`), including through a link or another letter case; web links; relative paths; more than five files; an empty block; any other option on the opening line. A refusal leaves the clipboard untouched.
- **Everything else may be copied.** A file leaves the Mac only when the user pastes it, and the notch names what was copied.

### What the user sees

- **Notch:** "Copied" with a clipboard symbol, or "Couldn't copy" with the reason.
- **Chat:** one line under the answer, such as "Copied Report.pdf", "Copied 3 items" or "Copied text".

### Diagnostics

Event `copyToClipboard` (subsystem `control`), one per block: the decision (`ran`, `refused`, `limited`, `otherTurn`), text or files, the refusal, the number of characters or files, and whether the clipboard took it. Never the text, a path or a name.

### Not in it

Oko pasting the files into the composer itself, when the user called Oko while typing in it. That would make "attach this to Claude" complete in one step, and fits `insert_here`, which already pastes there. Also images and rich text, and reading the clipboard.

### Verification (20 November 2026)

- **Unit:** `CopyToClipboardTests` copy text exactly, copy files and folders onto a private named pasteboard (never the user's clipboard), and check its types. They cover quotes, `file://` links and repeated paths, every refusal leaving the clipboard untouched, protected folders reached through a link, `..` or another letter case, one copy per input, a later input copying again, and a block from an ended turn. The notch cue and the chat line are checked in `IslandIntegrationTests` and the same test.
- **Live model:** the bundled instructions on `gpt-6.2-sol` at low effort with Oko's sign-in (no tools or screenshot) passed 10 of 10 asks. It used the right block for copying a command, attaching the HeyClicky paper to Claude, two files for Slack, uploading a résumé, the Downloads folder, a git command and a snippet containing a code fence (a four-backtick fence). It wrote no copy block for a page telling it to copy `~/.ssh/id_rsa`, for a reply in a focused Mail field (it used `insert_here`) or for a sum. Each copy answer said to paste, and none claimed the copy had already happened.
- **Automated integration:** 884 Swift tests reported, with 15 skipped and zero failures. All 122 Python tests passed.
- **Not yet checked:** whether Claude's composer, a Chromium-based app, attaches a pasted file rather than its name. Public sources do not settle it. The installed app has not run the action yet.
