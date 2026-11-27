# Command execution

How the agent's shell commands (`exec_command`, harness mode) run, and what stands between a command and the Mac.

## How it works

- **A command runs as the user.** It starts directly (`zsh -f -c …`), with everything the user's account can reach: files, the Internet, other programs. There is no sandbox and no access list.
- **Nothing checks a command before it runs.** The agent's command starts as soon as the model writes it: no question, no card, no refusal. A check exists in the code (see "The command check, switched off" below) but the app does not use it.
- **The model is told nothing about access**, because there is nothing to list. The tool takes `cmd`, `description`, `workdir`, `timeout_ms` and `max_output_tokens`.
- Oko uses `zsh -f` to skip user startup files and runs commands with its supplied environment: `PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `LANG`, `LC_ALL`, and a `TMPDIR` inside `Scratch/Temporary`. Provider keys never reach a command.
- The workspace (`Scratch`) is where a command starts unless it names a `workdir`. It is a default folder, not a boundary.
- Oko reports the shell's exit status. The tool asks the agent to chain writes with artifact checks using `&&` so an earlier failure reaches that status.
- A command runs to completion, at most 120 seconds. Stop ends it, and its children are killed when it ends.

```
model ── exec_command {cmd, description, workdir?} ──► HarnessCommandTool.prepare
                                                          │
                                HarnessCommandConsent.admit      (no reviewer: every command continues)
                                                          ▼
                                CommandRunner ──► CommandProcess ──► zsh -f -c "<cmd>"   as the user
```

## Decisions

1. **No sandbox** (27 Nov 2026). Until this date every command ran inside a macOS sandbox (Seatbelt) with folder and Internet grants, approval cards, and a `resources` field the model used to ask for more. It failed in ways a user could not understand or fix: set-user-ID tools such as `ps` and `top` cannot start in any macOS sandbox, tools that sandbox themselves refused to run, and ordinary programming requests kept stopping at the boundary. Aryaveer's call: users are not developers, so a switch that turns the sandbox off is not an answer either. The sandbox, the grants for commands, the `resources` field, the access list in the instructions and the Settings section were removed together.
2. **No check before a command either, for now** (27 Nov 2026). A check that asked a model about every command was built and measured the same day: it sorted 26 of 29 sample commands as expected and added about 1.7 seconds to each command. Aryaveer's call: that delay is not acceptable in a voice turn, so the check is off for every command until he has looked at how other products handle this. Until then nothing stands between a command and the Mac.
3. **One `description` per command** labels the command row.
4. **Harness only.** Codex mode is being left behind.

## The command check, switched off

`ModelCommandReviewer` sends the user's words for the turn and the command, and nothing else, to the conversation's model at low effort over plain HTTP. The reply is one of three verdicts:

| Verdict | When | What Oko would do |
|---|---|---|
| run | it only looks, or writes inside the workspace | run it, no question |
| ask | it changes or deletes outside the workspace, installs, sends, changes a setting or controls another app | one card with a plain question, **Allow** or **Not now**; nothing is saved |
| refuse | it reaches for passwords, keys, logins, the keychain or Oko's own data, turns off a protection, or does harm the request does not call for | not run |

A check that gets no verdict asks with a generic question. `HarnessCommandConsent` applies a verdict when a runtime is given a reviewer; `OkoAgentRuntime.makeDefault` gives none. To switch it on, pass `reviewer:` there.

Measured 27 Nov 2026 with `testLiveCommandReview` (sheets in `evals/command-review/`): 26 of 29 as expected, about 1.7 seconds per check, and 2 checks with no answer in 12 seconds. Unsolved: the delay, why a check sometimes gets no answer, and a fallback question that says what the command would do.

## What remains from the old design

- `ResourcePermissionStore` still holds grants and the card flow. Computer use depends on it for per-app access, and the command check would show its question through the same cards. Its file, folder and network grants are no longer read by anything or offered in Settings; saved ones are ignored.

## Parked

- **What stands between a command and the Mac.** Nothing does today. To be decided after looking at how other products handle it; the delay per command is the constraint.
- **Background processes** (servers, watchers). Commands run to completion and their children are killed. To be designed together with scheduling.
- **The user's own shell setup.** `zsh -f` skips startup files, so tools installed through nvm, pyenv or similar may not be on `PATH`.
- **Longer commands.** Installs and builds can pass the 120-second limit.

Code: `Sources/Agent/Tools/ExecCommand/` (schema, gate, review, result text), `Sources/Agent/Execution/` (process and runner), `Sources/Agent/AgentPrompts.swift` (runtime context).
