# Harness step 3: command runner and sandbox

Brief for the agent building step 3 of [HARNESS_PLAN.md](../../HARNESS_PLAN.md). Written 2026-11-17.

## Where things stand

Steps 0 to 2 are on `codex/custom-harness`. The harness answers questions through `OkoAgentRuntime` with an empty tool list. Step 2's signed voice and Stop check is still pending; it does not block this step, because step 3 has no call sites in the app.

Step 4 will give the model a shell. The code from this step is then the only thing between a command the model wrote and the Mac it runs on: first Aryaveer's, later beta users'. That is why it is built now, with no model attached, and why it is judged by tests against the real sandbox and not by reading the code.

## What you deliver

1. A command runner: starts one command, captures its output, ends it on timeout or Stop, and always says how it ended.
2. A sandbox policy type and a generator that turns it into a Seatbelt profile for `/usr/bin/sandbox-exec`.
3. Tests that prove the boundary with real processes.
4. A report at `evaluations/harness-step-3-2026-11-17/REPORT.md` and an updated status line in the plan.

Nothing in the app calls the new code. `OkoAgentRuntime` is not changed, no tool is registered, and the model still has no way to run a command. The plan's rule is that no step gives the model a command tool without this sandbox, so this step must be finished and reviewed first.

## Read first

In this repository:

- [AGENTS.md](../../../AGENTS.md), plan steps 3 to 5, and [PERMISSIONS.md](../../product/PERMISSIONS.md).
- `CodexRuntimeSettings.resourceProfile`, `.environment` and `.commandEnvironmentPolicy` in `Sources/Agent/CodexRuntime.swift`. Together they are the boundary commands run under today.
- `ResourcePermissionSnapshot` in `Sources/Permissions/ResourcePermissions.swift`.
- `Sources/ComputerControl/ComputerUseTransport.swift`, which already starts a child with `posix_spawn`.

## Reference source

Use open-source references. Commands in Oko run inside Codex's Seatbelt sandbox today, so the harness should give the same boundary. That profile also carries years of fixes for tools that fail to start under a tight sandbox. A profile written from memory either leaks or stops `git` and `python` from starting.

**Primary: `openai/codex` at tag `rust-v0.157.0`, the version Oko pins. Apache-2.0.** These paths were checked at that tag on 2026-11-17:

| Path | Why read it |
| --- | --- |
| `codex-rs/sandboxing/src/seatbelt.rs` | How the profile and arguments are built: canonical paths, `-D` parameters, protected subpaths, the rules that stop a protected folder being renamed out of protection |
| `codex-rs/sandboxing/src/seatbelt_base_policy.sbpl`, `seatbelt_network_policy.sbpl`, `seatbelt_read_only_platform_defaults.sbpl`, `seatbelt_preferences_policy.sbpl` | The profile text. Oko's profile uses `":minimal": "read"`; find what that expands to. It appears to be the platform-defaults file. Confirm it. |
| `codex-rs/sandboxing/src/seatbelt_tests.rs` | Cases worth porting |
| `codex-rs/core/src/exec.rs` | Timeout, cancellation, output cap, and the bounded wait for output after the command exits |
| `codex-rs/core/src/spawn.rs` | Why stdin is the null device |
| `codex-rs/utils/pty/src/process_group.rs` | Killing the group, and the macOS retry when a group signal is denied |
| `codex-rs/utils/output-truncation/src/lib.rs`, `codex-rs/protocol/src/exec_output.rs` | How output is cut, and what a result holds |
| `codex-rs/sandboxing/src/denial.rs` | Read only. Detecting a sandbox denial is step 5. |

**Secondary: `anthropics/sandbox-runtime`, Apache-2.0.** Read `src/sandbox/macos-sandbox-utils.ts` and its macOS tests. It is an independent implementation of the same idea. Where it disagrees with Codex, find out why and note it in the report.

How to use them:

- Read the source at the tag. Do not write Seatbelt rules or Codex behaviour from memory. Clone into a temporary folder outside this repository (`git clone --depth 1 --branch rust-v0.157.0 https://github.com/openai/codex`). If you cannot fetch it, stop and say so.
- Port the logic to Swift. The `.sbpl` files may be copied as they are. Keep copied text in its own resource files with a header naming the repository, tag and path, and add the licence notice the way `Resources/VoiceLicenses/` does for other third-party work.
- Leave out what Oko does not need: the network proxy and socket allow-lists, glob deny patterns, the Seatbelt daemon, the legacy policy path, PTY sessions, Linux and Windows.

## The sandbox

**Policy type.** Plain Swift values in Oko's own types: readable folders, writable folders, denied folders, network on or off. No `CodexJSON` in the interface.

**Default policy.** The same boundary as today's `resourceProfile` with no grants: the platform's minimal read set, the work folder (`CodexRuntimeSettings.scratch`, which contains `TMPDIR`) writable, the protected list denied, network off. Skills are out of scope, so the `~/.agents/skills` read root is not carried over.

**One protected list.** The protected list in `resourceProfile` covers Oko's sign-in tokens, the Codex home and the permission store. It must not exist twice. Move it so `resourceProfile` and the new policy read the same list, and show that `resourceProfile`'s output is unchanged.

**Grants.** The policy accepts extra readable and writable folders and a network switch as plain values. Translating `ResourcePermissionSnapshot` into those values is step 5.

Requirements:

- **Deny beats grant.** A grant on a parent of a protected folder opens neither reading nor writing of the protected folder. Prove it with a test. Do not rely on reasoning about rule order.
- **Paths are canonical and passed as parameters.** Resolve symlinks (`/tmp` and `/var` are symlinks on macOS). Pass paths as `-D` parameters; never splice them into the profile text.
- **Only `/usr/bin/sandbox-exec`, by absolute path.**
- **Fail closed.** If the profile cannot be built, a path cannot be resolved or `sandbox-exec` is missing, the command does not run. The runner has no unsandboxed path at all: no flag, no test-only bypass.
- **Name what else the profile allows.** Oko itself holds Accessibility, Screen Recording and Automation grants. A command must not be able to use them. List in the report every Mach service, Apple Event, preference and system call class the profile allows beyond files and network.

## The runner

- **Input.** An argument list (the runner does no shell parsing), working directory, environment, timeout and policy. The environment holds exactly the names in `commandEnvironmentPolicy`, with the values `CodexRuntimeSettings.environment` gives them. Nothing else from the app's environment reaches the command.
- **Start.** Use `posix_spawn`: own process group, `POSIX_SPAWN_CLOEXEC_DEFAULT` so none of the app's open files reach the command (the app holds a credential lock file and sockets), stdin from `/dev/null`, pipes for stdout and stderr. Foundation's `Process` cannot set the process group, and a closed descriptor 0 is reused by the command's first `open`. The plan line has been corrected to match.
- **Output.** Read both pipes while the command runs. Memory stays bounded however much is written: keep the head and the tail and count what was dropped. Invalid UTF-8 neither crashes nor loses the rest. Capture what step 4 needs to produce Codex's tool result at the pinned version.
- **End of command.** The command is over when the direct child exits. A background child can hold the pipes open for ever; wait a short bounded time for remaining output, then stop reading and kill the group.
- **Timeout and Stop.** Both send SIGTERM to the group, wait a short grace period, then send SIGKILL. Stop is Swift task cancellation, as in `ModelClient`. The caller always gets a result: the output so far and one reason from exited with a code, killed by a signal, timed out, stopped, or could not start. Stop must not discard output, because step 4 has to send the model a result for every call.
- **Cleanup.** Send the last group signal before reaping the leader, so the group id cannot have been reused by an unrelated process. Always reap. Leave no zombies and no open descriptors.
- **Threads.** Never block the main actor or Swift's cooperative thread pool on `waitpid` or `read`.
- **Concurrency.** One command at a time is enough. A second concurrent run must either work or be refused explicitly.
- **Quit.** Provide a way to kill the running group for the runtime's `shutdown()`. If the app crashes, the command lives on but stays sandboxed; state this as a known limit unless the references show a macOS answer.
- **Constants.** Grace period, output wait and caps are named constants with a one-line reason each. Timeout and cap defaults belong to step 4's tool schema; here they are parameters.

Not in this step: the tool schema, model wiring, the `request_permissions` tool, consent UI, denial detection, timeline events, live output to the UI, interactive or long-running sessions.

## Tests

Each test runs a real process through the real `sandbox-exec`. Tests use only temporary folders they create and a loopback listener they start. They never touch the real work folder, the home folder, Oko's Application Support folder or `~/.codex`, never use the outside network, and never do anything that could raise a system permission prompt.

Sandbox:

1. A write inside the work folder succeeds.
2. A write outside fails.
3. A read outside the readable set fails. A granted read-only folder can be read and cannot be written.
4. A protected folder under a granted parent can be neither read nor written.
5. A write through a symlink that points outside the work folder fails. Port the reference's rename cases.
6. Folder names with a space, a quote, a parenthesis and non-ASCII characters work and cannot alter the profile.
7. A connection to the loopback listener fails without the network grant and succeeds with it.
8. A child that leaves the process group still cannot write outside.
9. A profile that cannot be built means the command does not run.
10. Under the default policy, ordinary tools start: `/bin/sh`, `/bin/zsh`, `/usr/bin/env`, `ls`, `cat`, a temporary file in `TMPDIR`, and `git --version` and `python3` where installed.

Runner:

11. The exit code and a terminating signal are reported correctly.
12. The timeout holds. A command that ignores SIGTERM is killed after the grace period.
13. Stop kills the whole tree: parent, child and grandchild are gone, and the result is marked stopped with the output so far.
14. `sh -c 'sleep 60 &'` returns promptly.
15. A flood on stdout and stderr at once neither deadlocks nor grows memory; head, tail and dropped count are right.
16. Invalid UTF-8 output is handled.
17. `cat` with no arguments returns at once.
18. The command sees exactly the allowed environment names and only descriptors 0, 1 and 2.
19. After many runs the process has the same number of open descriptors and no zombie children.
20. A missing or non-executable program gives "could not start", distinct from a non-zero exit.
21. Stop before the start and Stop after the end do nothing harmful.

**Nested sandbox.** `sandbox-exec` cannot run inside another Seatbelt sandbox. If you run tests from a sandboxed session, every sandbox test fails for a reason unrelated to your code. Probe once and skip with a clear message. A skipped test proves nothing: the step is done only when these tests pass outside any other sandbox. If you cannot run them that way, give the exact command and stop. Never weaken or mock the sandbox to get a pass.

**Flakiness.** Use generous upper bounds on time, not exact ones. Run the new tests ten times in a row before reporting.

## Rules

- No app call sites. Codex behaviour is unchanged with the flag off, and the existing permission tests pass unchanged.
- No new dependencies. New code goes in `Sources/Agent/Harness/`.
- Prove Seatbelt behaviour with a test on this Mac. It is undocumented, so do not trust a description of it, including the ones in this brief.
- Do not change signing, entitlements or system permissions. If the signed app turns out to need one, stop and report.
- Preserve changes that are not yours: `Resources/prompts/voice.md`, `evaluations/parakeet-context-2026-11-16/`, `.claude/worktrees/`.
- Validate with the focused tests in a fresh derived-data folder, then `scripts/test-integration.sh automated`, because the protected list in `CodexRuntime.swift` is shared with the Codex path.
- Commit only when Aryaveer asks. Do not push.

## Stop and ask when

- The reference source cannot be fetched.
- Ordinary tools (test 10) cannot be made to start without opening the read set wider than Codex does.
- A requirement here conflicts with what the reference does and you cannot tell which is right.
- Anything needs a signing, entitlement or system permission change.

## Report back

1. What was built: files and what each owns.
2. Design decisions, and each place you differ from this brief, the plan or Codex's source, with the reason.
3. What the profile allows beyond files and network.
4. Test results: the command, counts, anything skipped and why, and whether the sandbox tests ran outside any other sandbox.
5. Known limits and anything not proven.
6. What steps 4 and 5 need to know.
7. Exact commands for anything you could not run yourself.

State unknowns as unknown.
