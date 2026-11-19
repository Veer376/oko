# Harness step 5: resource consent on exec_command

2026-11-17 · branch `codex/custom-harness` · macOS arm64 · Debug `OKO_HARNESS=1`.

## 1. Result

Implemented and passed automated acceptance. One command call can wait for the existing permission card, run once after approval, and return a normal Responses function result. Every later command inherits grants active for its chat. Decline is a tool result without a refusal blocklist. A user run on the installed signed build verified the read-to-edit approval and reuse flow (section 7). The remaining signed acceptance cases and general model decision quality are not established.

Final focused run: **95 passed, zero failed or skipped**. Full automated integration: **792 Swift passed, 12 opt-in skips, zero failures; 63 Python passed**. Results are also recorded in `results.json`.

## 2. Files and ownership

| Files | Step 5 responsibility |
| --- | --- |
| `Sources/Permissions/ResourcePermissions.swift` | Typed request/result/snapshot; sole grant registry; missing-only cards; preserve existing grant scopes; revocation lease and resource validation. |
| `Sources/Agent/CodexResourcePermissions.swift` | Existing Codex request parsing, result encoding, denial feedback and snapshot fingerprint moved out of the permission feature into the agent boundary. |
| `Sources/Agent/Harness/HarnessCommandConsent.swift` | Hold a validated command for consent, recheck ownership and current grants, attach execution authority; metadata-only consent/process diagnostics. |
| `Sources/Agent/Harness/HarnessCommandTool.swift`, `HarnessCommandOutput.swift` | Optional resource/reason contract, strict local validation, truthful non-execution and possible-access-error feedback. |
| `Sources/Agent/Harness/CommandSandboxPolicy.swift`, `SeatbeltProfile.swift` | Fresh effective grant policy; exact files/new leaves; additive user grants; protected paths applied last. |
| `Sources/Agent/Harness/CommandRunner.swift`, `CommandProcess.swift` | Serialize Stop/revocation against spawn; report actual spawn; stop managed processes when access is revoked. |
| `Sources/Agent/Harness/OkoAgentRuntime.swift`, `HarnessLaunch.swift` | Inject store/diagnostics; retain one result per accepted call; close declined batches for replanning; preserve interrupted history and cleanup fencing. |
| `Sources/Agent/CodexAppServer.swift`, `Sources/AppCoordinator.swift` | Wire the existing store; fence harness admission synchronously on retirement; reuse the same in-memory runtime across grant changes. |
| `Sources/Agent/AgentInstructions.swift`, `Sources/Diagnostics/DiagnosticModels.swift` | Correct harness capability instructions and add a typed permission-cause field. |
| `Tests/Agent/Harness/HarnessPermissionTests.swift` | 16 production-client/parser → real-store → real-sandbox tests, including a real coordinator lifecycle. |
| `Tests/Permissions/ResourcePermissionTests.swift`, `CodexClientTests.swift`, `OkoAgentRuntimeTests.swift`, `HarnessCommandTests.swift` | Shared missing-only regression, typed native fixture, test injection and extended schema assertion. |
| `scripts/test-integration.sh`, `Oko.xcodeproj/project.pbxproj` | Include the suite and generated source references. Existing recursive `project.yml` source configuration already includes the new files. |
| `docs/HARNESS_PLAN.md`, `docs/product/PERMISSIONS_IMPLEMENTATION.md`, `docs/INTEGRATION_TESTING.md`, sandbox NOTICE | Current behavior, signed acceptance procedure and provenance. |

Existing step 3/4 edits and unrelated user changes remain uncommitted and preserved. No commits, pushes, signing-identity/entitlement changes, TCC changes, direct credential access or computer-use driver updates were performed. The signed installation follow-up is recorded below.

## 3. Contract and edge cases

- `exec_command` adds optional `resources` containing `read` / `write` absolute-path arrays and a Boolean `network`, plus optional `reason`. Up to 32 resources per request; ordinary command defaults and 32-call turn limit remain unchanged. Workdir confers no access.
- Existing resources need no new card. Combined requests expose network in the visible summary. Approval grants only missing resources; a prior This chat grant is not silently promoted to Always. Timeout accounting starts at command execution, after consent.
- A file grant matches one literal path; an absent leaf under an existing parent can be created. It cannot authorize siblings or creating a directory at that name. Folder grants cover descendants. Read and edit includes deletion. Atomic editors that require a sibling temporary file need the relevant folder grant; Oko never broadens a file grant automatically.
- All commands inherit the current effective snapshot, including network. User read/write grants are additive, protected/read-only resources remain authoritative, and nested mutable write symlinks fail validation. Changed/unrepresentable saved grants confer no harness access.
- Not now returns the declined resource and short guidance to respect the decision and continue with available resources. Remaining calls in that model response receive explicit non-execution results. The model receives all results in the next continuation and may replan; no blocklist is created.
- Expiry, changed target, invalid request, restriction and storage failure are separate from user refusal. No command starts after a failed approval. Earlier commands in the turn are not undone. A shell error containing an access-related phrase is labeled only a possible restriction, never a proven sandbox denial.
- Stop invalidates pending consent and closes unstarted calls. If approval committed first, the grant remains. After dispatch, Stop or revocation terminates the managed group and preserves partial output. Interrupted work sends no automatic continuation. New user turns receive the closed command history.
- Revocation is serialized against process spawn through a lease; the runner also checks it during execution. Coordinator retirement synchronously cancels the harness before awaiting cleanup. Unconfirmed cleanup remains a runtime failure and fences further execution.
- Diagnostics use local call IDs, consent cause, actual PID, duration and truthful terminal status. Arguments, paths and resource names are absent from these new records. This closes the earlier ambiguity between stopping before command launch and stopping a running command.

## 4. Verification

Tests use deterministic SSE responses through the production ModelClient/parser and real macOS Seatbelt child processes. Filesystem contents and counts are checked independently; network checks connect only to a disposable loopback listener. No local model or live OpenAI model was substituted for fixture transport.

Coverage includes single execution after Allow, no command while a card is pending, silent grant reuse, exact-file sibling isolation, read-only deletion rejection, new-file creation, folder/child overlap, protected resources, mixed network consent/reuse, missing-only persistence, read-to-edit upgrades, expiry, storage failure, invalid schemas, symlink retargeting, no replay after partial failure, late Always after Stop, Stop after committed Allow, revocation before/during launch, stale context, coordinator reset/New Chat, stable request prefixes, speech isolation and command-history recovery.

Final focused command:

```sh
xcodebuild test -project Oko.xcodeproj -scheme Oko -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /private/tmp/oko-step5-tests-kduZbl \
  -parallel-testing-enabled NO \
  -only-testing:OkoTests/HarnessPermissionTests \
  -only-testing:OkoTests/HarnessCommandTests \
  -only-testing:OkoTests/CommandSandboxTests \
  -only-testing:OkoTests/CommandRunnerTests \
  -only-testing:OkoTests/ResourcePermissionTests \
  -only-testing:OkoTests/ResourcePermissionCoordinatorTests \
  -only-testing:OkoTests/OkoAgentRuntimeTests CODE_SIGNING_ALLOWED=NO
```

95 passed in 14.5 seconds of test execution, zero failures/skips. Log: `/private/tmp/oko-step5-tests-kduZbl/focused-complete.log`.

Required full suite, run once at the end:

```sh
COMPANION_TEST_DERIVED_DATA=/private/tmp/oko-step5-tests-kduZbl scripts/test-integration.sh automated
```

804 Swift cases: 792 passed, 12 skipped, zero failed, 78.8 seconds of test execution. Python suites: 11 + 29 + 23 = 63 passed. Skips are the existing explicitly opted-in live benchmark/shell workflows, visible native UI and local speech checks. Log: `/private/tmp/oko-step5-tests-kduZbl/integration.log`. Fresh derived data was used; tests ran outside the enclosing agent sandbox. `git diff --check` passes.

Intermediate tests exposed Foundation's differing alias normalization for present and absent files. The final implementation normalizes the existing parent first, preserves the registry's prior path representation, and passes both the original symlink regression and a delete/recreate oracle. No assertion was weakened to accept broader access.

## 5. Deviations and acceptance limits

- The planned interfaces and consent flow are implemented. Shared typed-store cleanup necessarily moves native encoding out of `Sources/Permissions`; missing-only presentation and scope-preserving commits also apply to native consent. Native tool names, default runtime, grant storage format and credential ownership remain unchanged.
- Validation rejects dangling links, special filesystem objects and nonexistent parent directories. Exact-file creation does not create missing parents. These are fail-closed restrictions, not implicit folder grants.
- The existing escaped-process-group limitation remains: detached descendants retain their inherited sandbox and are outside managed group cleanup/revocation guarantees. This step adds no escalation or persistent process sessions.
- The user exercised approval and reuse in section 7. Exact notch/panel presentation and focus, decline, Stop, revocation, grant lifetime and the rest of the signed checklist in `docs/INTEGRATION_TESTING.md` are outside that observation. No claim about general live model decision quality, TCC bypass prevention or voice latency is made.
- Step 6 was not started.

## 6. Signed installation follow-up

At Aryaveer’s explicit request, a fresh Debug build succeeded at `/private/tmp/oko-step5-signed-Y7qUEb`. Deep/strict signature validation passed. The designated signing requirement and entitlements match the previous installed app. Oko was quit through its application menu; the previous bundle was retained at `/private/tmp/oko-step5-install-yl7b8rvi/Previous-Oko.app`.

Replaced `/Applications/Oko.app` and launched that exact path with `OKO_HARNESS=1`. Verified PID **62250**, launch ID **DA9397F2-EF4E-4387-BEFA-2CC8ACB09810**, and the installed code SHA-256 **a972d224202509fb4ac677a9d18757ee07f0e12a23d0f67fa93978d1e66f1d3a**. The running process’s main-image UUID matches the installed binary. The conversation UI is ready and its existing draft was left untouched. No test message or consent decision was submitted on the user's behalf. This is installation/startup evidence, not completed manual permission acceptance.

## 7. User-run signed permission check

In one chat, the user asked Oko to read a folder, create a harmless file there, then create another. The harness recorded one approval on the read turn, one approval before the first create, and no prompt before the second create. Each write command spawned once and exited 0. Both regular files exist; their filesystem birth timestamps match the respective commands. The user identified the second card as Read and edit; diagnostics do not retain the card's exact path or button choice. See the [interaction review](../interaction-reviews/4C1EB56E-4FEF-49B4-9341-C72D0C9B0C36/report.md).
