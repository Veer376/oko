# Harness step 4: sandboxed exec_command

2026-11-17 · branch `codex/custom-harness` · macOS 27.0.1 arm64 · Xcode 27.2.

Implementation is behind `OKO_HARNESS=1`. The model endpoint is OpenAI Responses, execution is Oko's Swift runner, and no Codex process is used for harness commands. Codex remains the default. No step-5 permission tool or additional grants were introduced. Validation results below distinguish synthetic model streams from real OpenAI calls.

## 1. Files and ownership

| Files | Responsibility |
| --- | --- |
| `Sources/Agent/Harness/HarnessCommandTool.swift` | Pinned one-shot function definition; strict local argument validation; working-directory/shell/default selection; unchanged sandbox authority; command timeline payloads. |
| `Sources/Agent/Harness/HarnessCommandOutput.swift` | Codex-style text header, approximate token budget and UTF-8-safe head/tail presentation; typed failure/Stop/timeout/cleanup semantics. |
| `Sources/Agent/Harness/OkoAgentRuntime.swift` | Repeated response/command cycles, sequential calls, single-turn runner ownership, history checkpoints and cancellation/cleanup fences. |
| `Sources/Agent/Harness/HarnessTurnInput.swift`, `HarnessTurnOutput.swift`, `HarnessLaunch.swift` | Freeze user/image input once, encode continuation requests, validate completed call batches, inject runtime settings. |
| `Sources/Agent/AgentInstructions.swift` | Harness-only command capability text and work-folder context; shared voice/presentation text is unchanged by this step. |
| `Tests/Agent/Harness/HarnessCommandTests.swift`, `Tests/Agent/Harness/OkoAgentRuntimeTests.swift` | Deterministic SSE → real runner tests and existing runtime regressions updated for command capability. |
| `Tests/Agent/Harness/HarnessCommandLiveTests.swift`, `scripts/test-harness-commands.py` | Explicitly opted-in real OpenAI workflow runner, temporary task fixtures and independent artifact oracles. |
| `Tests/Agent/Harness/Execution/CommandRunnerTests.swift` | Existing ignored-TERM test receives a one-second startup allowance, preserving its grace-period/partial-output assertions. |
| `scripts/test-integration.sh`, `Oko.xcodeproj/project.pbxproj` | Include new suites and source files in the generated project and integration run. |
| `Resources/HarnessSandboxLicenses/NOTICE.txt`, `docs/HARNESS_PLAN.md`, this evaluation | Source attribution, corrected tool spelling, implementation status and evidence. |

Step 3 remains uncommitted alongside these changes. Its production sandbox/runner files were not changed by step 4. No commit or push was made. The pre-existing voice prompt edit, Fable brief, Parakeet evaluation and Claude worktrees were preserved. No signing, entitlements, TCC, installed application, computer-use driver or authorization implementation was changed.

## 2. Contract and implementation decisions

The source is `openai/codex` **rust-v0.157.0**, commit **00c972ed5d6ff6499317fd41b7f23605b8e6850d**, read from the temporary checkout fetched for step 3. The [schema builder](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/core/src/tools/handlers/shell_spec.rs) and [one-shot transformation](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/core/src/tools/handlers/unified_exec/exec_command.rs) define **`exec_command`**, not the plan's earlier `execute_command`. Aryaveer chose the pinned name. Copied descriptions and schema structure retain Apache provenance.

The model receives `cmd`, `workdir`, `shell`, `timeout_ms` and `max_output_tokens`; only `cmd` is required, `strict` is false, and `additionalProperties` is false. Local decoding rejects unsupported fields, malformed JSON, missing/invalid strings, NULs, fractional/negative budgets and timeouts outside 1–120,000 ms. Login-shell support is disabled using the upstream option. Approval/escalation, environment selection, PTY/yield and session fields are omitted. They never trigger an unsandboxed fallback if supplied anyway.

The default is a non-login shell (`SHELL`, falling back to `/bin/zsh`), invoked as an argument array with `-c`. The runner itself does not parse shell text. Relative working directories resolve against the configured scratch folder; changing cwd adds no authority. Scratch and its `Temporary` child are created if missing and checked for unsupported writable symlinks. Existing folders are reused. `CommandSandboxPolicy.standard` and its environment filter are used unchanged by the production launch factory.

Defaults follow Codex: 10,000 ms and 10,000 approximate output tokens; byte conversion uses its four-bytes-per-token estimate. Oko's agreed limits are 120 seconds per command, a 1 MiB collection ceiling for each of stdout/stderr/combined, and 32 attempted function calls per turn. Invalid/unknown calls count toward the turn limit. Calls exceeding it get explicit non-execution results; no unclosed calls enter the next request.

Output follows the pinned [function-tool text result](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/core/src/tools/context.rs): wall time, genuine exit code when known, output and truncation metadata. It is sent as a Responses `function_call_output` with the original call ID. Oko retains its typed signal, Stop, timeout, startup failure and uncertain-cleanup distinctions rather than assigning a fabricated exit code. Head/tail output is cut at UTF-8 boundaries for presentation. Approximate token counts derive from bytes actually read; unread output after bounded drain cannot be counted. Header/warning text is additional bounded metadata, not an exact token-budget guarantee. Retained raw output uses step 3's lossy UTF-8 behavior rather than Codex's legacy encoding detection.

No output schema is sent to Responses: Codex's `ResponsesApiTool.output_schema` is an internal field marked `serde(skip)`, and the harness is using plain function tools, not code mode.

## 3. Turn lifecycle, history and UI

- All calls are buffered until `response.completed`; a broken/failed stream cannot execute a partially received command. Duplicate/empty call IDs, including IDs already accepted in this chat, reject the response before dispatch. `parallel_tool_calls` stays false, and a returned batch executes in order.
- Each accepted response retains its raw reasoning/message/function items. Every accepted call gets exactly one result, including invalid arguments, unavailable tools, calls stopped before dispatch and calls beyond the limit.
- Completed command exchanges are checkpointed in memory before another request. This changes step 2's all-or-nothing turn history intentionally: Stop or a failed model continuation cannot erase already performed work. Partial assistant streams are still excluded. Images are read once and remain available after their source file is removed.
- One fresh runner belongs to each active turn. Both success and failure await its shutdown before releasing ownership. Stop cancels the HTTP stream or running command; remaining calls close as interrupted and no automatic model continuation is sent. New chat clears history only after the old turn settles through the existing coordinator retirement path.
- A wait/signal issue or unavailable process status marks cleanup unconfirmed, closes remaining calls without execution, reports failure and fences future turns on that runtime. A new chat does not clear this fence. Restarting the app is required.
- `commandExecution` rows reuse the existing Agent-boundary payload shape and UI projection: command/cwd, bounded output, exit code when known, duration and terminal status. Activity says “Running a command.” Command output/reasoning are never passed to speech. Incremental command-output UI and new tool families remain out of scope.

## 4. Offline validation

All process tests used real `/usr/bin/sandbox-exec` outside the enclosing agent sandbox, temporary fixtures and no live credentials. Fresh derived data: `/private/tmp/oko-step4-derived-20261117`.

Focused command:

```sh
xcodebuild test -project Oko.xcodeproj -scheme Oko -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath /private/tmp/oko-step4-derived-20261117 \
  -parallel-testing-enabled NO \
  -only-testing:OkoTests/HarnessCommandTests \
  -only-testing:OkoTests/OkoAgentRuntimeTests \
  -only-testing:OkoTests/ModelClientTests \
  -only-testing:OkoTests/ModelStreamParserTests \
  -only-testing:OkoTests/CommandRunnerTests \
  -only-testing:OkoTests/CommandSandboxTests CODE_SIGNING_ALLOWED=NO
```

**67 passed, zero failures/skips**: 15 new command-loop tests, 6 runtime tests, 5 client tests, 11 parser tests and 30 step-3 process/sandbox tests. Log `/private/tmp/oko-step4-focused.log`; xcresult `Logs/Test/Test-Oko-2026.11.17_01-33-14-+0530.xcresult` under derived data.

The later offline live-oracle regression also passed: `HarnessCommandLiveTests/testArtifactOraclesUseRelativePathsAndRejectMissingOrChangedFiles` checks all three synthetic workflows, correct relative manifest paths, missing baselines, changed content and an incorrect reported line number. Log `/private/tmp/oko-step4-oracles.log`; xcresult `Logs/Test/Test-Oko-2026.11.17_01-41-35-+0530.xcresult`.

Coverage includes sequential batches and multiple model rounds; exact reasoning/call/result replay; schema/default/budget validation; unknown tools; nonzero exit, timeout and truncation; no execution of incomplete/duplicate calls; no repeated mutation after HTTP failure; Stop during a command, between commands and during model continuation; output preserved on Stop; shutdown/reset/New chat; image reuse after deletion; stable request prefixes; command rows and speech isolation; workdir not widening grants; and the 32-call limit with recoverable history.

Initial validation found and fixed an actor-isolation compile error and directory initialization incorrectly recreating an existing `Temporary` folder. One step-3 ignored-TERM test then failed because its 300 ms timeout could elapse before a cold executable reached `main`. Its timeout was increased to one second, still asserting at least 1.2 seconds elapsed, preserved pre-timeout output, reaping and an upper bound. Production grace/timing constants were unchanged.

Full integration command:

```sh
COMPANION_TEST_DERIVED_DATA=/private/tmp/oko-step4-derived-20261117 \
  scripts/test-integration.sh automated
```

**Final run: 787 Swift tests selected, 775 passed, 12 skipped, zero failures. All 63 Python tests passed** (11 + 29 + 23). This includes the acceptance-checker regression added after the first live attempt. The skipped cases require separate live/native/Core ML opt-ins. One pre-existing `SpokenResponseFormatterTests` assertion remains an accepted `XCTExpectFailure`; this step did not change it. Log `/private/tmp/oko-step4-integration-final.log`; xcresult `Logs/Test/Test-Oko-2026.11.17_01-44-08-+0530.xcresult` under derived data. The earlier integration run also passed (774 passed, 12 skipped) before that additional test. `git diff --check`, shell syntax, Python parsing and generated-project plist validation also passed.

## 5. Live acceptance

The three cases adapt TASK-028, TASK-031 and TASK-035's file objectives to shell execution. They are **not passes of the original Finder/CUA workflows**, and do not consume or change the agent-lab queue.

The live runner requires Oko stopped, then uses the existing `ChatGPTAuthorization` owner and its exclusive lock. Normal token refresh stays inside that owner. The runner never reads/copies credential JSON or supplies tokens through the environment/test plan. It uses `OkoAgentRuntime.forLaunch` with `OKO_HARNESS=1`, the standard sandbox and OpenAI `https://api.openai.com/v1/responses`. No local model, Codex child, additional folder grants or command network grant is used. Each case has an isolated temporary work folder, fresh in-memory chat and 180-second acceptance deadline.

The independent oracles check exact hashes/paths for file sorting, source/destination preservation and an additional copy for a filename collision, and unchanged documents plus exact changed-line content/final-newline reporting. Model answers alone cannot satisfy the two mutation cases. Only task-scoped outputs and redacted paths are recorded; request headers, credentials and raw reasoning are not exported.

The first attempt reached OpenAI and sorted the fixture files, then crashed in the acceptance checker: URL enumeration expanded `/var` to `/private/var`, so slicing an absolute prefix produced invalid manifest keys and a forced lookup failed. That attempt is not counted as a pass. The checker now enumerates relative paths, rejects missing keys without crashing and has offline regression coverage. Baselines are saved before the model call, and the script marks an unfinished test process as failed. Retest uses entirely new fixtures. First-attempt logs remain at `/private/tmp/oko-step4-live-20261117`.

**All three shell adaptations passed** with model `gpt-6-luna`, effort `low`, using the actual OpenAI endpoint. The XCTest completed in 75.017 seconds. This is functional acceptance, not a latency benchmark.

| Adaptation | Result | Turn duration | Commands | Independent evidence |
| --- | --- | ---: | ---: | --- |
| TASK-028: sort by extension | Passed | 28.848 s | 5 | Exact expected destination paths and original SHA-256 hashes; source inbox empty. |
| TASK-031: preserve colliding names | Passed | 31.943 s | 5 | Both originals unchanged; `destination/report-copy.pdf` matches the source hash. |
| TASK-035: identify document differences | Passed | 12.498 s | 2 | Both document hashes unchanged; answer correctly identifies line 3, `Budget: 1200` → `Budget: 1450`, and the removed final newline. |

`results.json` contains each prompt, complete bounded command rows, answer, duration and before/after SHA-256 manifests. Build/test logs are in `/private/tmp/oko-step4-live-20261117-2`; live xcresult is `/Users/aryaveer/Library/Developer/Xcode/DerivedData/Oko-fzlgkgipaarqslcwlfsynhgbuliv/Logs/Test/Test-Oko-2026.11.17_01-42-19-+0530.xcresult`. The build used the isolated derived-data directory; Xcode placed the test-without-building result bundle in its default log directory.

The model needed recovery: GNU `find -printf` and `cp --no-clobber` were unsupported; the sandbox denied `/tmp` writes, Perl runtime-library reads, zsh heredoc temporary-file creation and Xcode Python-shim cache writes. It recovered using supported commands and `python3 -c`. Four shell calls exited nonzero. Some compound commands exited zero despite an earlier failed subcommand; timeline status truthfully follows the shell exit, and the output retains those errors. No sandbox grants were changed to get a pass. These observations do not establish the exact cause of the heredoc temporary-path selection and are recorded as compatibility limits.

## 6. Limits and departures

- The one-shot contract, name correction and omission of unsupported escalation were explicitly agreed. Timeout/call ceilings are Oko policy, not claimed upstream defaults. Output is compatible text with explicit Oko failure detail, not byte-identical Codex output.
- Commands remain subject to step 3's documented limits: descendants leaving the process group may survive group Stop but stay sandboxed; parent crash cleanup and resource quotas are not guaranteed. This step adds no new sandbox allowances.
- Rare cleanup failures are represented and fenced, but OS signal/wait faults were not induced against a real running process. The unavailable-status formatter is tested directly.
- Automated tests exercise real processes and model protocol composition. They do not establish signed microphone/speaker, native focus, TCC inheritance or full GUI acceptance. No installed app was replaced. Step 2's signed voice/Stop acceptance remains separate.
- Conversation checkpoints are memory-only; app restart still loses harness history. Disk persistence, crash recovery and permission requests remain later steps.

## 7. Acceptance and rerun command

Step 4's command-loop and live shell acceptance are complete; the final integration rerun includes the acceptance-checker regression. Step 5 has not started. A focused follow-up should give the model explicit macOS and writable-temporary-folder context to reduce observed recovery calls, while retaining the sandbox boundary. Signed voice/Stop acceptance remains separate. To repeat live acceptance after quitting Oko:

```sh
python3 scripts/test-harness-commands.py --live \
  --derived-data /private/tmp/oko-step4-derived-20261117 \
  --output /private/tmp/oko-step4-live-rerun-$(date +%Y%m%d-%H%M%S)
```

The output directory must be new; existing evidence is never overwritten. An unavailable account, active lock or sandbox/network restriction is reported rather than worked around.
