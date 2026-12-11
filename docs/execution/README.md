# Command execution

How the agent's shell commands (`exec_command`, harness mode) run, what stands between a command and the Mac, and how a long command runs in the background and wakes the agent when it ends.

## How it works

- **A command runs as the user.** It starts directly (`zsh -f -c …`), with everything the user's account can reach: files, the Internet, other programs. There is no sandbox and no access list.
- **Nothing checks a command before it runs.** The agent's command starts as soon as the model writes it: no question, no card, no refusal. A check exists in the code (see "The command check, switched off" below) but the app does not use it.
- **The model is told nothing about access**, because there is nothing to list. The tool takes `cmd`, `description`, `workdir`, `background`, `timeout_ms` and `max_output_tokens`.
- Oko uses `zsh -f` to skip user startup files and runs commands with its supplied environment: `PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `LANG`, `LC_ALL`, and a `TMPDIR` inside `Scratch/Temporary`. Provider keys never reach a command.
- The workspace (`Scratch`) is where a command starts unless it names a `workdir`. It is a default folder, not a boundary.
- Oko reports the shell's exit status. The tool asks the agent to chain writes with artifact checks using `&&` so an earlier failure reaches that status.
- **In the foreground** a command holds the turn: 10 seconds by default, at most 120. Stop ends it.
- **In the background** it returns at once with a job number and keeps running after the turn (see "Background commands").
- Either way the shell and its children are one process group, killed together when the shell ends. A child left behind with `&` does not outlive its command, so a server is started as a background command itself.

```
model ── exec_command {cmd, description, workdir?, background?} ──► HarnessCommandTool.prepare
                                                          │
                                HarnessCommandConsent.admit      (no reviewer: every command continues)
                                                          ▼
                 foreground: the turn's CommandRunner ──► CommandProcess ──► zsh -f -c "<cmd>"   as the user
                 background: BackgroundCommands, one CommandRunner per job ──► job number to the model
                                  pipe reads ──► live output for command_job
                                  process end ──► ledger ──► BackgroundCommandWakeups ──► <host_event kind="command_finished">
```

## Background commands

Built 11 Dec 2026 at the founder's request: "the agent should be able to run the command in the backend and the host event will trigger it."

**Contract.** Each line is what the model reads.

| Tool | Arguments | Returns |
|---|---|---|
| `exec_command` | `background: true` and a `description` (required for a background job, shown to the user). `timeout_ms` is then the job's lifetime. | "Started in the background as job N: …" as soon as the shell starts. |
| `command_job` | `job`, optional `stop`, optional `max_output_tokens` (default 2,000) | The job's status and latest output; with `stop`, its final status once the process group is gone. Only jobs started in the same chat. |

The instructions say: use `background: true` for servers and for long work the user needn't wait on (builds, installs, downloads, long scripts). Oko tells you when it ends, so don't wait or poll. Use `command_job` when asked to check or stop.

A background command passes the same `prepare` and `consent.admit` as a foreground one. It also carries the same execution lease, so a change of access stops it.

**Limits.**

| Limit | Value |
|---|---|
| Jobs running at once | 4, across all chats. A fifth is not started; the model is told to stop one or wait. |
| Lifetime | Default 30 minutes; at most 4 hours. Then the job is stopped as `timed_out`. |
| Output kept | 1 MiB head plus tail, like a foreground command. A read returns the latest output. |
| Output in the wake event | The last 4,000 bytes, starting on a whole line. |
| Polling | Background processes are checked every 100 ms rather than every 10, so a long-running server costs little. |

**Outcomes.** These are the statuses the model sees, in the event and in `command_job`:

| Status | Meaning |
|---|---|
| `finished` | Exit code 0. |
| `failed` | A nonzero exit code, a signal, or an exit status that could not be read. The code or signal is its own field. |
| `stopped` | The agent stopped it with `command_job`, or access changed. The reason is recorded. |
| `timed_out` | Its lifetime ran out. |
| `could not start` | The shell could not be launched. The start call says so at once. |
| `lost` | Oko quit while it ran ("Oko quit"), or a record was still running at launch ("Oko stopped while it ran"). |

**When results reach the agent.** `BackgroundCommandWakeups` holds every ended job until it can wake the agent without getting in the way. A job the agent stopped is reported by the `command_job` reply itself and never wakes it. Reading an ended job also counts as reporting it.

| Situation when a job ends | What happens |
|---|---|
| Oko is idle and the job's chat is open | After 4 quiet seconds (the answer line's lifetime), one `command_finished` turn starts. |
| The user is speaking or recording | It waits. Recording never cancels the result. |
| Oko is speaking or a turn is running | It waits for the turn and the speech to end, then for the quiet period. It is never steered into a running turn, so it never talks over Oko or the user. |
| A guided `wait_for` is armed or delivering | It waits. |
| Another chat is open | It waits until the user returns to that chat. |
| Several jobs ended | They arrive together in one event. |
| Submission refused | The results stay queued for the next quiet moment. |
| Oko quits | Running jobs are stopped and recorded `lost`. On the next launch they are delivered once to their chat through the same path. |

The user's Stop, an interrupted turn, a chat switch and a runtime reset leave jobs running.

**The event.** It carries no screenshot. Text from command output is data: a wake turn adds nothing to the user's words, so the output cannot name a site that `open` would then open without a card. `</` in the payload is escaped so output cannot close the tag. The notch row shows `summary`, in the user's terms and never the raw command.

```
<host_event kind="command_finished" id="job_3" source="background">
{"jobs":[{"command":"swift build","description":"Building the app","exit_code":1,"job":3,
  "output_tail":"error: cannot find 'x' in scope\n","seconds":41.2,"status":"failed"}],
 "summary":"Failed: Building the app"}
</host_event>
```

The instructions tell the agent to put the outcome in a few words on the first line, add at most one short sentence (the error if it failed), and take a next step only if the user's request called for one.

**How the person finds out** (decided by the founder, 11 Dec 2026, after the first live use: the silent wake went unnoticed). The woken turn is spoken, like a voice answer: `command_finished` events carry `speakResponse: true`. Its first line also shows under the compact notch as the answer line, and the notch does not expand. If the user silenced Oko's speech, the wake stays silent until they next talk to it. In the conversation, the event reads as Oko's own row: a pill on the left (Oko's side) with the terminal glyph, the outcome and the job's description ("Finished · Building the app"). A guided `wait_for` step stays a pointer pill on the user's side, since the user did it.

**Ledger.** `background-commands.json` in the harness home keeps the next job number, running jobs and the last 50 ended jobs with their event output and whether they were reported. Job numbers never repeat across launches. A lock file keeps a second Oko instance from reusing numbers; that instance gets no background jobs.

**Known gap.** A crash, a force quit or a logout skips the quit path. The job's process group can keep running unattended, and the next launch records it `lost` without stopping it. Oko does not kill a PID from the ledger, because the number may belong to another process by then.

**Open founder decisions.**

1. **Chat switch.** Hold until the user returns (built), or deliver into whichever chat is open.
2. **The user's Stop.** Leaves jobs running (built), or also stops them.
3. **Limits.** 4 jobs, 30 minutes by default and 4 hours at most, 4,000 bytes of output in the event.
4. **Jobs lost at quit.** Wake their chat at the next launch (built), or only answer when asked.

## Decisions

1. **No sandbox** (27 Nov 2026). Until this date every command ran inside a macOS sandbox (Seatbelt) with folder and Internet grants, approval cards, and a `resources` field the model used to ask for more. It failed in ways a user could not understand or fix: set-user-ID tools such as `ps` and `top` cannot start in any macOS sandbox, tools that sandbox themselves refused to run, and ordinary programming requests kept stopping at the boundary. Aryaveer's call: users are not developers, so a switch that turns the sandbox off is not an answer either. The sandbox, the grants for commands, the `resources` field, the access list in the instructions and the Settings section were removed together.
2. **No check before a command either, for now** (27 Nov 2026). A check that asked a model about every command was built and measured the same day: it sorted 26 of 29 sample commands as expected and added about 1.7 seconds to each command. Aryaveer's call: that delay is not acceptable in a voice turn, so the check is off for every command until he has looked at how other products handle this. Until then nothing stands between a command and the Mac.
3. **One `description` per command** labels the command row.
4. **Harness only.** Codex mode is being left behind.
5. **Background commands** (11 Dec 2026), as above. A finished command's reply is spoken (the founder's call, same day); the other defaults wait on the decisions listed there.

## The command check, switched off

`ModelCommandReviewer` sends the user's words for the turn and the command, and nothing else, to the conversation's model at low effort over plain HTTP. A host-event turn sends no words. The reply is one of three verdicts:

| Verdict | When | What Oko would do |
|---|---|---|
| run | it only looks, or writes inside the workspace | run it, no question |
| ask | it changes or deletes outside the workspace, installs, sends, changes a setting or controls another app | one card with a plain question, **Allow** or **Not now**; nothing is saved |
| refuse | it reaches for passwords, keys, logins, the keychain or Oko's own data, turns off a protection, or does harm the request does not call for | not run |

A check that gets no verdict asks with a generic question. `HarnessCommandConsent` applies a verdict when a runtime is given a reviewer; `OkoAgentRuntime.makeDefault` gives none. To switch it on, pass `reviewer:` there. It would apply to background commands too.

Measured 27 Nov 2026 with `testLiveCommandReview` (sheets in `evals/command-review/`): 26 of 29 as expected, about 1.7 seconds per check, and 2 checks with no answer in 12 seconds. Unsolved: the delay, why a check sometimes gets no answer, and a fallback question that says what the command would do.

## What remains from the old design

- `ResourcePermissionStore` still holds grants and the card flow. Computer use depends on it for per-app access, and the command check would show its question through the same cards. Its file, folder and network grants are no longer read by anything or offered in Settings; saved ones are ignored.

## Parked

- **What stands between a command and the Mac.** Nothing does today. To be decided after looking at how other products handle it; the delay per command is the constraint.
- **The user's own shell setup.** `zsh -f` skips startup files, so tools installed through nvm, pyenv or similar may not be on `PATH`.
- **Interactive commands.** A command's input is empty; nothing can type into a running job.
- **Seeing running jobs.** No notch or panel surface lists them; the user asks Oko.

Code: `Sources/Agent/Tools/ExecCommand/` (schema, gate, review, result text, `BackgroundCommands`, `BackgroundCommandWakeups`, `command_job`), `Sources/Agent/Execution/` (process and runner), `Sources/Agent/AgentPrompts.swift` (runtime context), `Sources/AppCoordinator.swift` (wake wiring, quit).
