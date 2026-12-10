# Resource permissions — source implementation

28 October 2026. Commands-first milestone. After explicit rebuild authorization, the signed candidate was installed at the existing app path and relaunched on 28 October. Its designated requirement matches the previous app; strict signature and executable/library hash checks pass. The new Command resource access control is visible; interactive permission acceptance remains pending. [Agreed requirements](PERMISSIONS.md) remain separate from this implementation record.

Denial-feedback follow-up: source and signed rebuild pass validation, but this follow-up has not replaced the running app. The app-state inspection's automatic permission review timed out; no restart or permission change was performed for this follow-up.

## How a permission request works

The numbered flow below describes the native Codex runtime. The custom harness's implemented flow is recorded under [Step 5](#custom-harness-step-5).

The sandbox enforces command access independently of the model. Skipping the permission-request tool does not bypass it.

1. A command starts with the current workspace, Scratch and explicitly granted resource access. An attempt to reach an ungranted resource is blocked; it does not automatically expand access.
2. The model can call `request_permissions` proactively or after a blocked command. It supplies the resources, requested read/write access and an optional natural-language reason.
3. Codex sends `item/permissions/requestApproval` to Oko. Oko checks the owning connection, chat, run and turn, and validates the requested paths against its policy.
4. Oko shows the request in the notch and panel. The heading comes from the resource; the explanation may come from the model. The user selects Not now, This chat or Always.
5. Approval updates Oko's grant registry and returns the allowed resources to Codex. Codex applies the native grant; the model can retry the operation. This-chat grants follow that chat until Oko quits; Always grants persist across chats and launches.
6. Denial returns no additional access. For a live request, Oko also supplies model-visible feedback identifying the resource and cause. User refusal is distinguished from timeout or technical failure. Stopped/stale requests cannot grant access through a late response.

New access usually adds one permission-tool round trip and the user's decision time. A blocked first attempt also requires a command retry. Existing grants do not require another approval. No separate reviewer model participates in this workflow.

## Plan and ownership

1. Keep one Oko-owned grant registry, keyed by conversation UUID or app-wide Always scope.
2. Translate its effective grants into the pinned Codex runtime's native filesystem/network profile. Disable command escalation and request human decisions through native resource requests.
3. Project the same pending request into the notch and panel; manage grants from the composer and Settings.
4. Retire native authority before replacing a worker, and reject late consent after Stop, disconnect or conversation changes.
5. Verify persistence, path identity, asynchronous ordering, runtime configuration and existing integration behavior.

`ResourcePermissionStore` owns grants, FIFO pending requests, timeout/cancellation and the private `Permissions/grants.json` registry. Only Always grants reach disk. `CodexClient` owns native connection/run/turn validation and request responses. `CodexAgentCoordinator` owns worker replacement and cleanup ordering. Views emit decisions against a request UUID; they do not create authority.

## Implemented behavior

- The default command mode is `resources`. Codex 0.157.0 receives the named `companion-resources` profile, user-reviewed resource requests and disabled broad command escalation. Explicit full-access/read-only runtime settings remain for controlled fixtures and benchmarks, with no consumer command-prefix approval UI.
- Commands can write the selected workspace and shared Scratch. Codex's minimal system read set and skill roots remain readable. Workspace `.git`, `.agents`, `.codex` and `.aws` start read-only. These defaults do not grant Downloads or the whole home folder.
- Additional exact files/folders carry read or read-and-edit access. Logical and resolved paths are checked; changed symlink identities invalidate grants. Overlapping read/write grants combine, with protected read/deny rules applied afterward. Oko permission/credential state remains protected even beneath a parent-folder grant.
- Network is initially disabled for internal commands. The resource prompt explicitly covers Internet and local network services. Model-provider transport and separately managed computer-use services are outside this command grant. Possible separation of Internet, loopback and local-network grants is tracked in [security follow-ups](../../security-todo.md); it is not implemented.
- Native `item/permissions/requestApproval` requests produce Not now / This chat / Always. The panel exposes resource details, reason and an optional command if supplied by the runtime; it does not invent a command for a resource-only request. The notch bursts once per pending request and preserves an awaiting-approval state.
- This-chat access is memory-only and follows the Oko conversation across worker recreation. Always access is app-wide and persisted before consent succeeds. The Access popover and Settings list grants, allow file/folder selection and remove individual grants; another overlapping grant may still provide access.
- Stop, timeout, stale identities and unsupported request shapes deny consent. Cancellation invalidates a synchronous lease before actor cleanup; late Always clicks cannot persist a grant. A failed save grants nothing; failed persistent revocation truthfully retains the listed grant and stops the current worker.
- Denial causes are typed separately from native grants. Before responding to a live native request, the client appends a Oko developer message with `thread/inject_items`, then returns the unchanged empty grant. The feedback identifies resources and distinguishes user refusal, timeout, cancellation, stale/invalid requests, protected targets and storage failure. It adds no user message or new turn. Stop/disconnect still discards stale delivery. Feedback transport failure is logged and retains native denial; rich feedback is best-effort in that failure case.
- Native grants are additive, so worker retirement interrupts the turn, cleans and checks tracked background terminals, then closes the owned process group. The run task is cancelled only after that cleanup attempt. Unconfirmed cleanup blocks subsequent execution until restart. A disconnected executed session retains that uncertainty across reconnects. Image completion/history messages are accepted up to the 64 MiB transport bound so ordinary generated images do not disconnect the resource-owning session; a native tool failure with a live connection does not prevent subsequent requests or confirmed retirement.
- Migration changes only Oko's own Codex configuration, backs up legacy sandbox configuration, removes conflicting legacy keys and verifies effective security settings. Grant-bearing profiles are supplied per thread, keeping metadata clients from overwriting them in shared configuration. Personal Codex configuration is untouched.

## Qualification boundary

This command milestone constrains native command/filesystem operations. The CUA branch enforces application grants for native scripted window operations in both model runtimes ([application permissions](../cua/PERMISSIONS.md)). Website grants remain unimplemented. Direct AppleScript/JXA, Apple Events, Accessibility and equivalent automation paths still need signed native denial/bypass qualification before claiming the agreed application restriction across every execution route. A command sandbox does not establish that product guarantee by itself.

Process-group termination and native terminal cleanup cover managed command processes. Arbitrary code can detach descendants into other process groups; this implementation does not prove revocation of an untracked process's inherited sandbox rights. Strong hostile-descendant revocation remains a release gate. Shared Scratch also intentionally permits cross-chat artifact access.

macOS TCC permissions remain separate. The rollout preserves the existing signing identity. No TCC, personal browser settings or installed helper changes are part of this milestone. Real notch hover/focus, signed consent, quit/relaunch and native automation bypass acceptance remain pending.

## Validation

### Custom harness step 5

With `OKO_HARNESS=1`, `exec_command` names optional `resources.read` and `resources.write` absolute paths, and `resources.network`. Its one-line `description` labels the command row and explains the approval card. The runtime validates the complete response and arguments, checks current grants, and holds the call before spawning the shell. The existing card shows only missing resources; network remains visible when grouped with files. Approval adds only those resources at the selected scope and runs the held command once. Existing chat grants are not silently promoted to Always. Each turn's runtime context lists the current grants as `granted_resources`, so a folder added in Settings → Access is used without a card. A result with a permission error tells the agent to retry with `resources`. See [command access](../execution/README.md).

All later commands inherit active grants without repeating resource declarations. Files use literal paths; an absent leaf under an existing parent can be granted for creation without exposing siblings. Folders grant descendants. Read-and-edit includes deletion; destructive-command approval is deferred. Read and write grants combine, with protected resources and workspace metadata applied afterward. Mutable nested write symlinks are unsupported: requests fail before consent and unusable saved grants confer no harness authority. Read symlinks are rechecked at admission and profile compilation.

Not now returns a matching `function_call_output` naming the declined access, with a short instruction to respect the decision and continue using available resources. Remaining calls in the same model response are closed unexecuted so the model can replan. There is no refusal blocklist. Five-minute expiry, storage failure, changed targets and protected resources retain distinct causes. Interrupted/stale turns send no automatic continuation; closed exchanges remain in memory for the next user turn.

Revocation invalidates an execution lease checked at spawn admission and while the command runs. Stop is also ordered with spawn: either launch is prevented or managed process-group cleanup owns the child. A committed grant survives Stop; neither user decisions nor filesystem effects are rolled back. Reset retires the turn while retaining the chat; New Chat excludes old chat grants. Unconfirmed cleanup blocks subsequent execution. The escaped-process-group limitation above still applies.

Local diagnostics distinguish consent requested/resolved, command not started, child spawn and terminal result. They contain local IDs, cause enums, PID, timing and exit/signal status, without paths or command text. Shell error text is only a hint of an access restriction, not proof of user refusal or sandbox cause. [Step 5 verification](../../evaluations/harness-step-5-2026-11-17/REPORT.md) separates fixture results from signed-app acceptance.

### Single acts: clipboard reads and websites (10 December 2026)

The `clipboard` and `open` tools ask through the same store for two resource kinds that are single acts, not standing access: `clipboard` (reading what the user copied) and `website` (a host, without `www.`). Their card offers **Not now**, **Always** and **Allow once** and names the act ("Read your clipboard?", "Open youtube.com?"). Allow once grants nothing; Always persists a grant listed in Settings → Access. These grants never reach commands: they are left out of the command runner's snapshot, and removing one does not end a running command. Which uses ask, and why, is in [host actions](../host-actions/README.md#asking-first).

### Native Codex baseline

`scripts/test-integration.sh automated` passes: 558 XCTest checks and 14 Python tests. This includes 20 resource-store tests, four coordinator tests and 74 Codex client tests. `git diff --check` passes. Test-generated PNGs were preserved separately and the pre-test tracked visual fixtures restored.

Automated fixtures use disposable files and fake model/service responses. The installed-runtime configuration check starts no model turn. Separate installed-runtime mock-Responses probes confirmed that denial feedback reaches the next model request alongside the empty permission result, and that deleting a disposable outside-workspace file under a read-only grant is denied. These probes use no paid inference or personal data. Earlier isolated native mock-Responses qualification demonstrated denied outside-file access, exact-file read after consent, denied write under that read grant and refused command escalation; it did not exercise production Oko UI or native automation.

Wire and sandbox design were checked against the pinned [App Server implementation](https://github.com/openai/codex/tree/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/app-server) and [core implementation](https://github.com/openai/codex/tree/00c972ed5d6ff6499317fd41b7f23605b8e6850d/codex-rs/core). A runtime update requires requalification of the experimental resource-permission contract.

## Shared requests — source update, 28 October 2026

Permission prompts and user questions now use `InteractionRequestStore` for presentation order and drafts, and the same `InteractionRequestCard` in the notch and conversation panel. In the notch, arrivals use the existing horizontal event burst; forms expand only through the normal hover interaction and collapse on hover exit. Pending requests and drafts survive burst expiry. Newest pending requests appear first; older requests retain their state. Only the currently displayed permission can accept a decision. Permission validation, continuations, the five-minute permission timeout, persistence and revocation remain owned by `ResourcePermissionStore`; the shared presentation is not an additional source of authority.

Oko enables native `request_user_input` in Default mode and holds every `item/tool/requestUserInput` RPC until explicit Submit or Skip. Codex 0.157 derives `isBlocking` from collaboration mode; Oko deliberately treats both values as blocking and ignores legacy `autoResolutionMs` hints. There is no custom question tool or later answer-as-message path. Selecting an option or editing text only updates the shared draft. Submit requires an answer for each question and returns `{answers: {questionID: {answers: [value]}}}` through the original generation-fenced RPC; Skip returns empty answers without choosing a default.

Cancellation, server resolution, connection closure, Stop and worker/chat retirement remove pending questions. The client revalidates connection/run/thread/turn identity after waiting, so stale or cancelled requests cannot deliver answers into another turn. Question answers do not use steering or follow-up submissions. Secret answers use secure fields and stay out of Oko's ordinary prompt/history/diagnostic path; submitted answers still reach Codex through the native tool response.

Oko no longer presents async question metadata or sends async question replies. The shared developer instructions direct questions to `request_user_input` and identify the async tool as unsupported. Its launch disables the async-message feature flag. In Codex 0.157, model metadata can independently advertise `request_user_input_async` despite that flag; completely hiding that upstream tool is not implemented. Native model discovery and catalogs remain intact. Historical async metadata is still excluded from final-answer accumulation and narration.

This contract describes source behavior. See the latest entry in `notes.md` for build, automated verification and installed-app acceptance status.
