# Command access

How Oko decides what the agent's shell commands (`exec_command`, harness mode) can touch, and why.

## How it works

- Every command runs in a macOS sandbox (Seatbelt). By default it can read and write only the **workspace** (Oko's scratch folder) and read the user's skills folder. Reading anywhere else, writing elsewhere and the Internet are all blocked.
- **Grants** open more. A grant names a file or folder (read, or read and edit) or network access, scoped to *this chat* or *always*. All current grants apply to every command automatically. The model doesn't need to ask again.
- Grants come from two places:
  - **Settings → Access → Add file or folder.** Use this to give the agent a place to work freely, e.g. `~/Projects` with *Read and edit · Always*.
  - **An approval card.** The model lists what it needs in the command's `resources`, and Oko asks before running.
- The model is told what it can use: the runtime context carries `granted_resources` (read paths, write paths, network).
- When a command fails with a permission error, its result says how to ask: run it again with the path in `resources`.
- Some folders can never be granted: Oko's own data and Codex home (which holds the ChatGPT login).

## Decisions

1. **Ask in the user's terms: folders and Internet, never commands.** Codex and Claude Code show the command for approval; that suits developers. An Oko user can't judge `npm install`, but can judge "change files in Projects".
2. **Oko can't work out a command's folders from its text.** `ls ~` looks like it needs the whole home folder, and `python build.py` hides its paths inside the script. So the model, which knows its intent, says what it needs. Oko enforces it (sandbox), and the user decides (card).
3. **Oko doesn't ask automatically after a block.** The blocked path is a symptom (`/Users/me` for a stray `ls`), not the need. And re-running a command that may have already changed things is unsafe. Instead the result tells the model how to ask, and the model retries.
4. **Reads stay closed for now.** Codex and Claude Code let commands read anywhere and gate only writes and network. Opening reads would remove most approval cards, but everything a command reads goes to the model provider. We chose the defensible default and will revisit.
5. **The network stays behind a card.** With open reads plus the Internet, a prompt injection could send files anywhere. Open at most one of the two.
6. **No extra protected read list** (`~/.ssh`, keychains, browser profiles). It would never be complete, and it only matters if reads open. Revisit with decision 4.
7. **Lean tool schema.** Field descriptions are short and state the real limits (`timeout_ms` max 120000). The model can't pick the shell.

## Known gaps

- **`title` and `reason` overlap.** Both are model-written text for the user. Plan: show `title` on the approval card and drop `reason`.
- **Codex mode doesn't list grants** to the model. Its instructions are fixed when a thread starts, so a later grant would make that list untrue.
- **The blocked-command hint is a guess** from the output text ("Operation not permitted"). The exact blocked path is in the system's sandbox log, but Oko doesn't read it yet.
- **`.git` at the root of a write grant is read-only**, so commits fail when a single repository is granted directly. This guards against rewriting git hooks, which run outside the sandbox. Granting the parent folder (e.g. `~/Projects`) avoids it.

Code: `Sources/Agent/Harness/Tools/ExecCommand/` (schema, consent, result text), `Sources/Agent/Harness/Execution/` (sandbox), `Sources/Permissions/ResourcePermissions.swift` (grants), `Sources/Agent/AgentPrompts.swift` (runtime context).
