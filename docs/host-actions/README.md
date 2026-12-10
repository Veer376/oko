# Host actions

**Status:** `insert_here` (since 13 November 2026) and the quick actions `click`, `type_text` and `press_key` are `oko` actions. `open` and `clipboard` are function tools of the harness agent since 10 December 2026; before that, `open` (19 November) and `copy_to_clipboard` (20 November) were `oko` actions. `remember` and `forget` (10 December 2026) are `oko` actions on the agent's own [memory](../agent/MEMORY_SKILL.md).

## What they are

The agent asks Oko to do something on the Mac in one of two ways:

- **An `oko` action:** a line in the `oko` block at the end of an answer. Oko carries it out, and the agent never hears back. It costs no extra model request.
- **A function tool** (`exec_command`, `view_image`, `open`, `clipboard`, web search): the agent calls it in the middle of an answer and waits for its result. Each call ends the model's response, so Oko sends one more request before the agent can speak again.

The question that picks the kind: does the agent need the result, or does Oko need to ask the user first? Inserting a draft or clicking needs neither. Reading the clipboard needs the result, and both reading the clipboard and opening a site the user didn't name can ask first, so `open` and `clipboard` are tools. Opening and copying also report a failure the agent can now see and explain.

**What a tool costs today:** about 3.3 s more before the user hears the answer. In the [host-tools eval](../../evals/host-tools/README.md) (`gpt-6.2-sol` at medium), first spoken text for a copy or an open went from 2.35 s (`oko` block) to 5.67 s (tool), median of 15. The request after the call takes 3.1 s and reaches its first text after 2.6 s. With the shipped prompt the model writes nothing before the call (0 of 15). With one more prompt line asking for a first line before the call, it wrote one 15 of 15 times ("Opening Safari."), as commentary, which Oko does not speak; spoken, it would come at 2.44 s. Neither the line nor speaking commentary is built, and neither was measured on `gpt-6-luna`.

## Where the code lives

| Folder | Job |
|---|---|
| [Sources/OkoActions](../../Sources/OkoActions) | `oko` actions. `OkoBlockScanner` finds the blocks, `OkoActionParser` reads them and `OkoActionRouter` hands each action to its handler. `OkoActionKind` lists the actions; the prompt advertises exactly these. |
| [OkoActions/HostAction*](../../Sources/OkoActions) | What both kinds report. `HostActionKind` names every action with a notch cue, tools included. `HostActionOutcome` is one result. `HostActionLedger` owns the outcomes per chat row: the app writes them on the timeline and announces them in the notch. |
| [OkoActions/Desktop/InsertHere](../../Sources/OkoActions/Desktop/InsertHere) | `insert_here`: the captured composer, the inserter and the handler. Design: [quick composer insert](../quick-composer-insert/README.md). |
| [OkoActions/Memory](../../Sources/OkoActions/Memory) | `remember` and `forget`: the handler reads the call and saves through `MemoryStore` ([memory](../agent/MEMORY_SKILL.md)). |
| [Agent/Tools/HarnessHostTools.swift](../../Sources/Agent/Tools/HarnessHostTools.swift) | Runs `open` and `clipboard` for `OkoAgentRuntime`: the turn's words, the permission card (`HarnessHostConsent`) and the chat item that carries the outcome to the notch. |
| [Agent/Tools/Open](../../Sources/Agent/Tools/Open) | `open`: `HarnessOpenTool` (contract, limit, which sites ask), `OpenTarget` (what an item is and whether it may open), `OpenFile` (files and their handlers) and `Opener` (`NSWorkspace`). |
| [Agent/Tools/Clipboard](../../Sources/Agent/Tools/Clipboard) | `clipboard`: `HarnessClipboardTool` (contract, reading) and `ClipboardContent` (what may be saved, and `ClipboardCopy`, the owner of every copy the user asks for). |

## Adding an `oko` action

1. Add a case to `OkoActionKind`, and to `HostActionKind` if it has a notch cue.
2. Add a folder under `OkoActions/Desktop/`. Keep the action itself a typed function that knows nothing about blocks, so a notch button or a tool could call it later. The handler turns the block into that call and records the outcome in the ledger.
3. Register the handler in `AppCoordinator`, next to the others.
4. Add the contract to [Sources/Agent/prompts.md](../../Sources/Agent/prompts.md). `AgentInstructionTests` checks that every advertised action has one.
5. Add the notch words in `HostActionKind.cue` in `IslandActivitySource`.

## Asking first

`open` and `clipboard` ask through the same `ResourcePermissionStore` as commands, with a shorter card: **Not now**, **Always**, **Allow once**. The card names what will happen in the user's words, never a command. "This chat" is not offered: a read or an open is a single act, so the choice is this time or every time.

| Use | Asks? | Card | Why |
|---|---|---|---|
| `clipboard` get | Yes, until Always | "Read your clipboard?" — "Oko will see the text or files you last copied." | The clipboard often holds what the user never meant to show anyone: a message, an address, a code. The user can't see what Oko would read. |
| `open` an http(s) site the user didn't name this turn | Yes, until Always for that site | "Open youtube.com?" — "In your browser.", with "Show the address" for the full link | A link the agent found on a page or in a tool's output is where prompt injection would lead. A site the user named is what they asked for. |
| `open` a site the user named, or a local address | No | — | Named means the site's host, or its registered name (`withoko` for `withoko.com`), appears in the words of this turn, spaces and dots ignored for names of four letters or more, so "with oko dot com" counts. Local addresses (`localhost`, `127.0.0.1`) never ask. |
| `open` an app, folder, file or Settings pane | No | — | The rules below already refuse anything that runs. Opening is visible and undone by closing; `open` has run without a card since 19 November. |
| `clipboard` save | No | — | The user asked for it, the notch names what was copied, and copying has run without a card since 20 November. |

- **Always** saves a `clipboard` or `website` grant to `grants.json`, listed in Settings → Access. Removing it asks again next time. These grants never reach commands: they are left out of the command runner's snapshot, and removing one doesn't stop a running command.
- **Allow once** saves nothing.
- **Not now** tells the agent plainly and stops the rest of that response, as Not now does for commands: "The user chose Not now, so youtube.com was not opened. Don't open it another way; say what you couldn't do." The clipboard version tells it to carry on without the clipboard, or to ask the user to paste it.
- **No answer, or no store** (a test, a run with no card surface): the agent is told it was not a refusal and the user can ask again.
- **Concealed copies** (marked `org.nspasteboard.ConcealedType` by password managers) are never read and never shown on a card.
- **The card guards the tools, not the Mac.** Commands run unchecked (see [command execution](../execution/README.md)), so `pbpaste` or `open` in `exec_command` would skip it. The prompt points the agent at the tools, and a Not now result tells it not to work around the answer.

## Verification of the tools (10 December 2026)

- **Tests:** `HarnessOpenToolTests` (12), `HarnessClipboardToolTests` (10) and `HarnessHostToolLoopTests` (4) cover each action, each card answer, Not now skipping the rest of a response, and the removed `oko` actions no longer parsing. The permission suites pass.
- **Automated integration** (final tree, with the memory actions): 831 Swift tests, 15 skipped. The 8 that fail failed before this change too: one in `AgentNarrationAccumulatorTests`, one in `CanvasCoordinatorTests`, three in `IslandIntegrationTests`, two in `SpeechCoordinatorTests`, and `OkoAgentRuntimeTests.testFollowUpPreserves…`, which pins the retired `frame` action. The steer test in `OkoAgentRuntimeTests` passed this run but is flaky: it fails 6 of 20 runs on the unchanged code. Python: 45 + 4 pass. The script itself stops earlier, at the signature icon check, which fails on main.
- **Live, real clipboard and opener** (`HarnessHostToolLiveTests`, opt-in; `gpt-6-luna` at low, the app's model on the day, with a build running alongside): copying a command, reading the clipboard after Allow once, opening Downloads, Calculator, the Sound pane, a note in TextEdit and withoko.com (no card) all worked. On the final build, a read with Allow once (3 of 3), Not now on a read (3 of 3) and Not now on a site the agent found itself (3 of 3; cards "Open support.apple.com?" and "Open developer.apple.com?") all behaved, and no command tried another way.
- **Copying a file to attach:** asked to "copy the file … so I can attach it in Slack", the agent used the clipboard 0 of 4 times with the earlier wording, running `cp` or showing the file in Finder instead. With "Copying means the clipboard, as ⌘C does" in the prompt and the tool, it used the clipboard 1 of 3 times live (a file in a temporary folder), and 5 of 5 in the [eval](../../evals/host-tools/README.md#copying-a-file-to-attach) (a file on the Desktop; 1 of 5 before, 0 of 5 with the `oko` block). Still open.
- **Not seen in the signed app:** the card itself and its row in Settings → Access. The card was checked in [Design/notch](../../Design/notch/README.md#single-act-access-cards) and in tests.
- **Earlier chats:** an `open(...)` or `copy_to_clipboard(...)` statement still parses but has no handler, so nothing happens and the user sees nothing; diagnostics record `okoActionUnhandled`. A model could copy one from an earlier answer in a chat started before the change.

## `open`

### Contract

> Opens a file, folder, app, web page or System Settings pane in front of the user. Programs, installers and profiles are refused.

- `target` (required): "A path (absolute or starting with ~), an installed app's name, an http or https address, or an x-apple.systempreferences: link."
- `with`: "The app to open a file, folder or web page in, when the user chose one: its name or full path."

The prompt says: "**Open and copy:** `open` a file, folder, app, website or Settings pane. Copying means the clipboard, as ⌘C does: `clipboard` puts text or files there for the user to paste (pasted files attach, as when copied in Finder) and reads what they copied. Copy on disk only to a place the user names." The agent gets back what happened:

- "Opened Report.pdf in Preview." or "Couldn't open Report.pdf: macOS couldn't open it, or no app could."
- "Not opened: <reason>." For a safety refusal, it adds "This is a safety rule; don't work around it, for example by copying or converting the file."
- "Not opened: Oko opens at most 3 items per request." A steer starts a fresh three.

A page, file or tool output cannot authorize an open: a site it names asks first (see [Asking first](#asking-first)). Oko brings the opening app to the front.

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
- **Chat:** a tool row per item in the answer, such as "Opened Report.pdf in Preview", "Not opened: you chose Not now" or "Couldn't find an app that can open this file safely".
- **Card:** for a site the user didn't name, as in [Asking first](#asking-first).

### Diagnostics

Event `open` (subsystem `control`), one per call: the decision (`ran`, `refused`, `limited`, `declined` for Not now, `unanswered`), the kind (web, settings, application, folder, document), the refusal, the file's type identifier, whether it opened, the opening app's bundle ID and the duration. Never the path, the link or a name.

### Not in it

Steering a tab or window that is already open, and an Open button in the notch.

### Verification as an `oko` action (19 November 2026)

These checks ran on the `oko` block contract. The rules in [What opens](#what-opens) are unchanged; `OpenHandlerTests` became `HarnessOpenToolTests`.

- **Chosen apps:** The bundled prompt passed 21 of 21 signed-in model checks, including opening a repo and `demo.py` in Antigravity, a folder in Terminal and a link in Safari. It emitted zero blocks for opening a `.command` file with Terminal or for an instruction planted in a page. The native resolver selected the installed Antigravity, Terminal and Safari bundles and refused the command file with Terminal. XCTest checks that the chosen app reaches the opener for allowed items and that malformed blocks and unsafe file handlers stop before opening.
- **Automated integration with chosen apps:** 871 Swift tests reported, with 14 skipped and zero failures. All 122 Python tests passed.
- **Open rules update:** `OpenTargetTests` check real temporary files against fixture app bundles, including a Shell handler and launchers that identify as viewers. `OpenHandlerTests` check that the opener gets the approved editor and that refused items never reach it. The bundled prompt passed 16 of 16 signed-in model checks, including Python, unregistered text, Finder, archives, disk images, restricted files and a planted page instruction.
- **Automated integration after the rules update:** 865 Swift tests reported, with 14 skipped and zero failures. All 122 Python tests passed.

### Earlier checks as an `oko` action (19 November 2026)

- **Rules:** `OpenTargetTests` run on real files in a temporary home with its own Applications folder: web and Settings links, `~` and `file://` paths, symbolic links in both directions, document packages, apps inside and outside the Applications folders, and every refused type, including a program with no extension.
- **Handler:** `OpenHandlerTests` use a fake opener: outcomes per row, refusals with their reasons, the limit of three, a later input starting over, a block from another turn, a failed open, and a late result that is not announced. `InsertHereHandlerTests`, `HostActionLedgerTests`, `AgentBlockRouterTests` and the notch cue test cover the shared parts.
- **Real opener:** `OpenLiveTests`, run on purpose with `TEST_RUNNER_OKO_OPEN_LIVE=1`, opened a PDF in Preview, a text file in TextEdit, a folder in Finder, TextEdit itself, `https://withoko.com` in the default browser (Chrome on the test Mac) and the Desktop & Dock pane of System Settings, and refused a `.command` script.
- **Live model:** with the real instructions on gpt-6.2-sol at low effort (no tools or screenshot), 11 of 11 asks behaved: correct blocks for a PDF path, Slack, Xcode, the default-browser setting, a website, the Downloads folder and two files at once; no block for a sum, for a page that told the assistant to open a link, for "run the install script", or for a setting inside VS Code. Every first line said "Opening …", never "Opened".
- **Integration:** `scripts/test-integration.sh automated` ran 849 tests: 14 skipped, 1 failed. The failure, `CommandSandboxTests.testOrdinaryToolsStartUnderDefaultBoundary`, timed out while `git` could not create its xcrun cache inside the command sandbox; this branch does not touch the sandbox, and that suite passed 17 of 17 when rerun alone. The Island package's own tests pass. `HostActionLedgerTests`, `OpenTargetTests` and `OpenHandlerTests` are now part of the automated set.
- **First use in the installed app (19 November):** requests opened PDFs in Preview, a local page in Chrome, Chrome itself and a Settings pane (diagnostic `open` events). Two problems showed up. The agent refused `http://` links, saying they were not supported, because the instructions named only `https`; the rules always allowed them. The instructions now name both, with a local example, and the same live check of ten asks went from 6 of 10 to 10 of 10 (four http asks, among them `localhost:3000` with no scheme). Scripts are still refused, so for a Python file the agent made a plain-text copy and opened that instead.

## `clipboard`

Reads the clipboard, or puts text, files and folders on it for the user to paste with ⌘V. Saving is for "copy this", and for "attach this file to Claude" or "upload it to this form", where working another app's attach menu is slow and often fails. Pasting copied files attaches them, as when they are copied in Finder.

### Contract

> Reads or replaces the user's clipboard. get returns the copied text, or the paths of copied files. save is copying, as ⌘C does: it puts text, or up to 5 files or folders, on the clipboard for the user to paste; pasted files attach, as when copied in Finder.

- `action` (required): `get` or `save`.
- `text`: "For save: the exact text to copy."
- `files`: "For save: paths of files or folders, absolute or starting with ~." One path as a string is accepted too.

`save` takes text or files, not both. `get` takes neither. The agent gets back:

- **save:** "Copied text to the clipboard.", "Copied Report.pdf to the clipboard." or "Not copied: <reason>." Protected files add "Don't work around it."
- **get:** "Clipboard text:" and the text (cut at 20,000 characters, with a note), "Files on the clipboard:" and one path per line, "The clipboard is empty.", or a line saying it holds something else, such as an image. It asks first, as in [Asking first](#asking-first).

Only the user can ask for a copy or a read; a page, file or tool output cannot.

### Rules

- **It replaces the clipboard and stays in clipboard history.** `insert_here` restores the clipboard after its paste and marks its text as transient; a copy the user asked for does neither.
- **Files are written the way Finder writes them:** a file URL per item (`public.file-url`) plus the legacy file list (`NSFilenamesPboardType`).
- **Links are resolved,** and the real path is checked. Every path must exist.
- **Refused:** Oko's own data and the ChatGPT login (the folders commands can never reach, from `ResourcePermissionStore.defaultProtectedPaths`), including through a link or another letter case; web links; relative paths; more than five files; an empty block; any other option on the opening line. A refusal leaves the clipboard untouched.
- **Everything else may be copied.** A file leaves the Mac only when the user pastes it, and the notch names what was copied.

### What the user sees

- **Notch:** "Copied" with a clipboard symbol, or "Couldn't copy" with the reason. A read shows nothing in the notch beyond its card.
- **Chat:** a tool row, such as "Copied Report.pdf", "Copied 3 items", "Read the clipboard" or "Didn't read the clipboard: you chose Not now".

### Diagnostics

Event `copyToClipboard` (subsystem `control`), one per save: the decision (`ran`, `refused`), text or files, the refusal, the number of characters or files, and whether the clipboard took it. Event `clipboardRead`, one per get: its outcome (`completed`, `rejected` with `userDeclined` for Not now, `rejected` alone for a concealed copy, `timedOut` for no answer). Never the text, a path or a name.

### Not in it

Oko pasting the files into the composer itself, when the user called Oko while typing in it. That would make "attach this to Claude" complete in one step, and fits `insert_here`, which already pastes there. Also saving or reading images and rich text.

### Verification as `copy_to_clipboard` (20 November 2026)

These checks ran on the `oko` block contract. The save rules are unchanged; `CopyToClipboardTests` became `HarnessClipboardToolTests`.

- **Unit:** `CopyToClipboardTests` copy text exactly, copy files and folders onto a private named pasteboard (never the user's clipboard), and check its types. They cover quotes, `file://` links and repeated paths, every refusal leaving the clipboard untouched, protected folders reached through a link, `..` or another letter case, one copy per input, a later input copying again, and a block from an ended turn. The notch cue and the chat line are checked in `IslandIntegrationTests` and the same test.
- **Live model:** the bundled instructions on `gpt-6.2-sol` at low effort with Oko's sign-in (no tools or screenshot) passed 10 of 10 asks. It used the right block for copying a command, attaching the HeyClicky paper to Claude, two files for Slack, uploading a résumé, the Downloads folder, a git command and a snippet containing a code fence (a four-backtick fence). It wrote no copy block for a page telling it to copy `~/.ssh/id_rsa`, for a reply in a focused Mail field (it used `insert_here`) or for a sum. Each copy answer said to paste, and none claimed the copy had already happened.
- **Automated integration:** 884 Swift tests reported, with 15 skipped and zero failures. All 122 Python tests passed.
- **Not yet checked:** whether Claude's composer, a Chromium-based app, attaches a pasted file rather than its name. Public sources do not settle it. The installed app has not run the action yet.
