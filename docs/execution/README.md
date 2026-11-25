# Command execution access

What the agent's shell commands (`exec_command`, harness mode) can touch, and why. For now this is deliberately simple: plain read and write grants, with the edge cases parked below.

## How it works

- Every command runs in a macOS sandbox (Seatbelt) that **allows by default and blocks what protects the user**. macOS tools quietly need system services and files no allow-list anticipates, so the sandbox names the risks instead:

  | Blocked | What that means |
  |---|---|
  | **Your files** | Inside the home folder, external drives (`/Volumes`) and the per-user temp folder, a command reads only the workspace, grants, the skills folder and git config, and writes only the workspace and write grants. |
  | **The Internet** | No IP traffic in or out, no Unix sockets (DNS, local daemons such as Docker) and no system downloader, unless the network is granted. |
  | **Background jobs** | No launchd jobs: they would run outside the sandbox. Launching apps and opening URLs work. |
  | **Oko's own permissions** | No permission service (microphone, camera, accessibility, contacts, and the consent that lets one app script another), clipboard or keychain. |

  Everything else, such as system files, Spotlight and macOS frameworks through `osascript` (PDFKit, text layout, Word and HTML conversion), works as on any Mac. The rules live in `SeatbeltProfile.swift`; `CommandSandboxTests` checks each block.
- Oko uses `zsh -f` to skip user startup files and runs commands with its supplied environment.
- Oko sets `TMPDIR` and zsh's `TMPPREFIX` inside `Scratch/Temporary` so tools and shell here-documents can create temporary files within the workspace.
- **Grants** open more. A grant names a file or folder (read, or read and edit) or network access, scoped to *this chat* or *always*. All current grants apply to every command, with no further asking.
- Grants come from two places:
  - **Settings → Access → Add file or folder.** Use this to give the agent a place to work freely, e.g. `~/Projects` with *Read and edit · Always*.
  - **An approval card.** The model lists what it needs in the command's `resources`, and Oko asks before running.
- The model is told what it can use: the runtime context carries `granted_resources` (read paths, write paths, network).
- **A failed command explains itself:**
  - permission-error output adds "retry with it in `resources`";
  - a failure while Internet is off adds "Internet is off for commands … retry with `resources.network`". Oko states this from its own setting, because the sandbox gives the program no reason.
- Oko reports the shell's exit status. The tool asks the agent to chain writes with artifact checks using `&&` so an earlier failure reaches that status.
- Some folders can never be granted: Oko's own data and Codex home (which holds the ChatGPT login).

## Decisions

1. **Ask in the user's terms: folders and Internet, never commands.** An Oko user can't judge `npm install`, but can judge "change files in Projects".
2. **The model says what it needs; Oko enforces; the user decides.** Oko can't work out a command's folders from its text, and the path a command was blocked on is a symptom, not the need. So Oko doesn't ask automatically after a block. It tells the model how to ask.
3. **The user's files stay closed without a grant.** Opening them would remove most cards, but everything a command reads goes to the model provider.
4. **The network stays behind a card.** Open files plus the Internet would let a prompt injection send files anywhere, and `npm install` or `curl … | sh` would run strangers' code.
5. **`.git` is ordinary content.** In a folder the user lets the agent edit, the agent can commit and add hooks the user asks for. A planted hook is no worse than a planted `package.json` script, which that same permission already allows.
6. **One `description` per command** labels the command row and explains the approval card.
7. **Harness only.** Codex mode is being left behind.
8. **Allow by default, block the risks** (25 Nov 2026). The earlier deny-by-default profile broke ordinary tools one by one and silently: Spotlight returned nothing, `osascript` couldn't load, `textutil` couldn't save, HTML conversion failed. Blocking named risks instead keeps the guarantees that matter (your files, the Internet, background jobs, Oko's permissions) and lets everything else work. Launching apps and opening URLs were unblocked the same day: blocking them made the agent give up on ordinary requests. The cost: a block list is only as complete as its list. A system service that fetches from the Internet on a command's behalf would be a hole, so each known one (DNS, the background downloader, WebKit's network process) is blocked and tested, and new ones join the list when found. Spotlight shows where files are and which mention a word, never their text.

## Parked (revisit together, as a proper security design)

- **Code the user runs later.** In an editable folder the agent can change things that later run outside the sandbox, as the user:
  - git hooks, including folders set by `core.hooksPath` such as `.husky/`;
  - `package.json` scripts and Makefiles;
  - `.envrc`, editor tasks and CI workflows.

  Options: per-folder "protect run-later files", or reviewing changes before they apply.
- **Approval model.** Folder-and-network grants versus per-command approval (as in Claude Code), or a mix.
- **Exact denial reasons.** The system log records what the sandbox blocked (path or network target). Reading it would replace the text-matching hint and give the exact path to ask for. Not yet known: whether Oko can read it reliably and quickly.
- **False hints.** "Permission denied" from a non-sandbox cause (e.g. a file owned by another user) still suggests asking for access. The Internet-off line appears on every failure while Internet is off, even an unrelated one.
- **git push and pull.** These need the Internet card and the user's stored git credentials (keychain); not supported.
- **Git config includes.** If `~/.gitconfig` includes or references a file elsewhere, commands may not be able to read it.
- **xcrun noise.** Apple's `git` wrapper prints "couldn't create cache file … Operation not permitted" in the sandbox. It is harmless, but it can trigger the permission hint.
- **Tools that sandbox themselves** (`qlmanage`) fail inside Oko's sandbox: macOS refuses a second sandbox.
- **Background processes** (servers, watchers). Commands run to completion, at most 120 s, and their children are killed. To be designed together with scheduling.

Code: `Sources/Agent/Tools/ExecCommand/` (schema, consent, result text), `Sources/Agent/Execution/` (sandbox), `Sources/Permissions/ResourcePermissions.swift` (grants), `Sources/Agent/AgentPrompts.swift` (runtime context).
