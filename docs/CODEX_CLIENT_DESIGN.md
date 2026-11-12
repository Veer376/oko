# Companion Codex client design

**Design and implementation record — 12 October 2026.**

**28 October source update:** [resource permissions](PERMISSIONS_IMPLEMENTATION.md) supersede this document's historical full-access default and pending approval UI. The command runtime now requests file/folder/network consent with This chat / Always scopes. Application/website enforcement and signed acceptance remain pending. Historical foundation decisions below describe their original milestone.

The user authorized implementation, confirmed the scratch folder, selected full access for this development phase and removed the whole-turn time cutoff. The foundation passed automated validation and was installed/relaunched with explicit approval. Window capture was subsequently implemented in source; its native acceptance is tracked in [SCENE_CAPTURE.md](SCENE_CAPTURE.md). Live agent acceptance, approval UI and application-specific instructions remain pending. Sections describing future capabilities are proposals, not implemented behavior.

The subsequent [Paper & Ink panel increment](SIDE_PANEL.md) implements single-thread history presentation, a native composer, structured streamed items/tools and staged image/file inputs. The panel owns presentation and draft state; the coordinator owns the conversation timeline and accepted inputs. The current presentation increment unifies compact/expanded content, ordinary history, native next-message skills and structured Working/file activity. New chats use Scratch; workspace selection is Coming soon and historical folder bindings remain. Human-message editing is removed. Voice-origin replies speak automatically while composer replies use manual Speak. Video analysis and explicit global-instruction bridging remain deferred. Panel build/test evidence and signed acceptance are recorded in that document independently of the foundation deployment below.

This document explains the Codex foundation before we design screen context, application instructions or computer actions. The latest user choices below are the current contract; the implementation record at the end distinguishes delivered behavior from enhancements.

## 1. What we are building

Companion will own a native Swift client connected to a Companion-owned Codex App Server process over stdio. Codex supplies the agent loop, model communication, built-in tools and conversation persistence. Companion supplies the interface, runtime configuration, conversation selection, user decisions and any native tools we later expose.

The initial development runtime uses the installed Codex executable. Distribution can supply a tested executable through the same launch settings. We are integrating the existing harness, rather than reimplementing its reasoning loop.

OpenAI recommends App Server for interactive product clients. The official TypeScript SDK is useful for programmatic workflows, but adding a Node bridge does not simplify our native lifecycle requirements. A Swift library wrapping App Server would still use this same architecture. [Official integration comparison](https://developers.openai.com/blog/codex-as-a-platform#choose-the-right-integration-layer)

**Scope now:** runtime ownership, configuration, authentication, typed protocol handling, conversations, cancellation, approval handling and tool execution plumbing.

**Next design:** which screen/app context to collect, capture timing, privacy and retention, application-specific instructions, tool definitions and actual macOS actions. Microphone/Gemini correctness remains the separate pending task in [notes.md](../notes.md).

## 2. Terms in plain language

| Term | Meaning in Companion |
|---|---|
| Codex executable | The installed or bundled program we launch. |
| App Server | That program running in a mode which accepts client messages. It is a local process; model inference still uses the selected backend. |
| Swift client | Our code that sends requests, receives events and translates them into application behavior. |
| JSON-RPC | Messages with a method, parameters and an ID that matches the response. The server can also ask our client to do something. |
| Thread | A durable conversation. Following up uses the same thread. |
| Workspace | The working directory for a conversation. It is a permission boundary only when the chosen sandbox policy makes it one. No project-management interface is required. |
| Turn | One submitted request and the work Codex performs for it. |
| Item | A message, command, file change or tool call within a turn. |
| Connection generation | Our local identifier for one live connection, used to reject callbacks from an older process. |

These identities solve different problems. A recording ID identifies captured speech; a thread ID identifies conversation history. Neither replaces the other.

## 3. Starting point: the previous M2 prototype

The implemented baseline is [CodexAppServer.swift](../Sources/Agent/CodexAppServer.swift), [CodexProtocol.swift](../Sources/Agent/CodexProtocol.swift) and [AppCoordinator.swift](../Sources/AppCoordinator.swift). [M2_CODEX_INTEGRATION.md](M2_CODEX_INTEGRATION.md) describes that milestone. The broader [ARCHITECTURE.md](ARCHITECTURE.md) includes future capabilities and is not proof they exist.

| Current behavior | Proposed foundation |
|---|---|
| A new server process per submitted turn, terminated afterwards | One lazily launched process retained across ordinary turns |
| Inherited Codex configuration/home | Explicit Companion-owned home and configuration |
| Temporary empty working directory | Explicit, stable workspace associated with the conversation |
| Hardcoded model and read-only prototype instructions | Validated runtime settings; application instruction content designed later |
| Text-only handoff | Structured input boundary, initially populated with text |
| Recognized tool activity causes cancellation; server requests are rejected | Typed activity plus supported approval/tool responses |
| New submission and hotkey-down interrupt the old turn | Explicit submission policy; recording and agent cancellation have separate owners |
| One persisted thread pointer in UserDefaults | Minimal conversation metadata associated with a runtime home and workspace |
| Turn lifetime managed by a fixed cutoff | Runs until completion, failure or explicit Stop |

Existing fragmented-Unicode framing, oversized-line checks, early-completion handling, stale-callback tests and batched text rendering are valuable behavior to preserve.

## 4. Confirmed product choices and gradual expansion

The table records the initial foundation choices; section 15 documents the current presentation/history contract. Aryaveer confirmed D1 and D2 and subsequently authorized implementation. The latest permission choice supersedes the initial workspace-write recommendation: full access now, approval controls as an enhancement.

| Decision | Confirmed initial behavior | Deferred work |
|---|---|---|
| D1: conversation organization | One ongoing conversation with the existing New conversation action | Project/workspace organization, conversation selection and multiple agents |
| D2: submission while working | Queue as the next turn; add a separate Stop button | Steering and more elaborate scheduling; queue/Stop implementation is recorded in notes.md |
| D3: permissions | Full access and `approval_policy = "never"` for this development phase | Approval interface and selectable permissions; project selection |

A microphone press stops local spoken playback while agent work continues. Releasing the shortcut ends capture and transcription submission; it does not mean Stop Codex. Queued turns and separate Stop/Force stop are implemented and covered by automated tests.

**Extension point for projects:** keep conversation identity, Codex thread ID and workspace association together in a conversation record. Initially there is one selected record. The session accepts that record rather than looking up a single global thread pointer inside transport code. Later a project picker selects another record; the same client, event routing and per-conversation turn logic continue to operate. This prepares the ownership boundary without implementing project discovery, a sidebar database or multi-agent scheduling now.

**Chat first:** one ordinary chat with follow-ups and New conversation; no project picker yet. Its working directory and default artifact location is `~/Library/Application Support/MacVoiceCompanion/Scratch`. In the user's selected full-access mode this is not a filesystem sandbox: Codex can act elsewhere. General questions require no file operations.

**Window screenshots (subsequent stage 1):** source now saves a request-bound window image in scratch and attaches structured `localImage` input. Capture timing, retention, unavailable states and pending native acceptance are documented in [SCENE_CAPTURE.md](SCENE_CAPTURE.md). This extends the foundation; accessibility snapshots and native actions remain future work.

Later, deliberately choosing a project binds its folder to a conversation record. The same submit, stream, queue and Stop paths continue to work; project selection supplies a different working directory and permission scope. Changing the foreground app never changes that binding. Workspace-write constrains writes; it does not by itself promise that every read is confined to the same folder. Any stronger read isolation needs its own explicit policy.

**Current interface direction:** the right panel calls session actions such as submit, Stop and New conversation; it does not own the Codex process or parse JSON-RPC. It is a subsequent increment beyond the original foundation and does not add a project manager or multiple-agent interface.

## 5. Runtime and ownership

```mermaid
flowchart LR
    U[Typed input or final transcript] --> S[Conversation session]
    S --> C[Swift RPC client]
    C --> T[Stdio transport]
    T <--> R[Companion-owned Codex process]
    R --> M[Model backend]
    C --> A[Approval or native tool handler]
    A --> C
    S --> V[UI snapshot and optional speech playback]
```

Three implementation responsibilities are enough. These are ownership boundaries, not a requirement to create a framework or dependency container.

| Owner | Owns | Does not own |
|---|---|---|
| `CodexTransport` actor | Child process, pipes, ordered writes, framing, bounded stderr capture and process shutdown | Conversations, permissions UI or microphone state |
| `CodexClient` actor | Connection initialization, pending RPCs, typed decoding/routing and outstanding server-request tasks | Which conversation the user selected or how a panel looks |
| Conversation session, evolving `CodexAgentCoordinator` | Selected thread/workspace, turn and item state, pending submissions, local metadata and UI projection | Blocking pipe/network/file I/O or the microphone |

The session can remain on the main actor for lightweight application state. Transport, decoding and expensive tool work stay outside it. UI code receives snapshots rather than parsing raw protocol packets. Launch settings are an explicit value passed to the transport, not another lifecycle owner.

**Process lifecycle proposal:** start on first Codex use, keep it through completed turns, and close on application quit or an explicit runtime restart. No background launch daemon is needed. A changed runtime home requires a new connection. Settings changes affect subsequent work, not an already-executing turn without an explicit transition.

A crash or stuck connection can require process termination. Normal Stop first targets the turn, preserving the healthy server and conversation. Shutdown closes pipes, resolves pending work and reaps the child; repeated shutdown is harmless. Sleep suspends new submissions; wake reconciles connection/turn state before more work proceeds.

## 6. Configuration, login and storage

Proposed storage layout:

```text
~/Library/Application Support/MacVoiceCompanion/
    Codex/
        config.toml             # Companion's Codex defaults
        ...                     # Runtime-owned state
    conversations.json          # Small Companion-owned metadata index
    Diagnostics/                # Existing application diagnostics
```

The child receives an explicit `CODEX_HOME` pointing to `Codex/`. Its process environment is deliberately assembled so inherited settings cannot unexpectedly redirect that home, databases or provider selection. The real user's `HOME` remains their home; we do not repurpose it as an isolation mechanism.

**Verified in this investigation:** the installed `codex-cli 0.157.0` loaded a temporary home through `config/read`; the normal user configuration remained unchanged. This was a configuration probe, not a model or authentication test. Codex documents this home override. [Configuration/state locations](https://learn.chatgpt.com/docs/config-file/config-advanced#config-and-state-locations)

Configuration belongs to three places: application-wide defaults in our `config.toml`, workspace-specific settings discovered by Codex, and explicit thread/turn settings. Managed requirements can constrain all of them. A separate home does not isolate the agent from every system policy, project instruction or externally discovered skill. We inspect effective settings rather than assuming the file alone determines behavior. [Configuration precedence](https://learn.chatgpt.com/docs/config-file/config-basic#configuration-precedence)

Login belongs to Codex's account flow. Companion displays signed-out/signing-in/signed-in states and opens the supported login URL following the user's action. A separate home needs separate authentication; we do not copy the Desktop application's token file. Credentials remain in the selected runtime credential store, outside our conversation metadata. Login persistence and expiry need actual acceptance testing. [Authentication](https://learn.chatgpt.com/docs/auth#credential-storage)

If Codex rejects an account read and explicitly requires a fresh sign-in, Account Settings shows **Sign-in required** and **Reconnect to ChatGPT**. Reconnect opens the existing browser flow and waits for an account read to confirm success. Transient account errors retain the normal refresh path.

Codex owns full persisted thread history. Companion now stores a versioned Codable metadata index in UserDefaults (`companionCodexConversations.v2`): selected record, local/Codex identities, runtime home, workspace and preview/timestamp. Old extra relationship fields are ignored; all indexed chats remain ordinary history. It does not duplicate full transcripts or credentials. The single-record `companionCodexConversation.v1` data migrates without changing its thread/home. Pending submissions and per-chat drafts remain memory-only and are not automatically executed after relaunch.

The existing `companionCodexThread` pointer belongs to the previous home. Switching homes starts a visibly new conversation rather than claiming the old thread migrated. Import/export of old history is separate work. New conversation changes selection; it does not delete history.

Model choice comes from settings and runtime availability checks. A catalog listing alone does not prove entitlement; the first real turn may still fail. No silent fallback to another model is part of this design.

## 7. Protocol and event handling

The pinned runtime's generated schema is the wire authority. Documentation can describe a newer version. We initially target the previously tested `0.157.0`; an executable update triggers an explicit compatibility decision. Generated models preserve unknown fields/variants, while unknown server requests receive a supported error instead of hanging.

The client performs the initialization handshake once per connection. It distinguishes responses, notifications and server-originated requests, preserving numeric/string IDs. A response resolves exactly one pending request; late responses cannot resolve a replacement request. [Version-specific protocol reference](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/app-server/README.md)

Our proposed event-processing contract:

- Preserve wire order and apply state before waking a request waiter.
- Associate events with connection, thread, turn and item identities.
- Retain early events around turn-start acknowledgement; do not assume the response arrives first.
- Track each message item separately. Commentary and the final answer remain distinct; a completed item reconciles its deltas instead of appending the text twice.
- Treat authoritative terminal turn state as completion. A final text item alone is not proof the agent finished all work.
- Keep reading while the user considers an approval or a native tool runs. Those handlers have separate tracked tasks.
- Bound frame sizes, pending requests, output retention and UI update frequency. Overflow produces an observable failure or history reconciliation, not silent loss of terminal events.

These rules are Companion's design proposals, with the existing M2 race tests as a starting point. The eventual implementation must demonstrate them through actual code paths.

## 8. Walkthroughs: what the user experiences

### Normal request

1. The user submits typed text or a completed transcript. Capture is already independent of agent work.
2. The session validates nonempty input and binds it to the selected conversation/workspace.
3. The client prepares a healthy initialized connection and checks account readiness.
4. The session starts or resumes the selected thread, recording its identity as soon as creation succeeds.
5. It submits the turn and receives message/tool activity.
6. The UI shows progress in compact or expanded content. Voice-origin replies use streaming speech; composer-origin replies require explicit Speak. Immutable submission identity/origin controls playback independently of presentation.
7. Terminal success/failure/interruption updates the turn. The process stays ready for a follow-up.

### Another request while working

Under confirmed D2, additional submissions wait for the next turn instead of replacing the active turn. The proposed UI shows queued input with an explicit remove action. Its conversation/workspace, voice/composer origin and all input leases are fixed at submission. Proposed queue details: ordinary successful completion allows the next turn to start; failure, manual Stop or an uncertain disconnect pauses the queue for review. Switching conversations does not redirect queued input. Queue limits and behavior after Stop remain engineering/product details to review before implementation.

An explicit future Steer action can append input to the current turn. The selected initial behavior is a queued new turn; steering is deferred.

### Approval

The passive pill indicates Needs approval. A deliberate user action opens an interactive surface containing the actual requested operation, scope and available decisions. The passive overlay does not suddenly steal focus. Approval is tied to the connection/request/thread/turn; once resolved, cancelled or disconnected, an old button cannot authorize new work. Denial is a user decision, not a microphone error.

The client stays responsive throughout the wait. Human decision time is separate from a short RPC response deadline. We do not automatically approve because a timer expired.

### Stop and a new conversation

Stop speech ends local playback. Stop Codex requests interruption and shows Stopping until the terminal state is confirmed. Before accepting replacement execution, the session reconciles the old turn. Force-stopping a stuck runtime is an explicit recovery boundary and cannot undo an external action already performed.

New conversation creates a new conversation identity. If work is still active, the initial design stops/reconciles that work before switching; preserving multiple background conversations is later product work. This makes the first implementation understandable without preventing future independent sessions.

## 9. Failure handling and recovery

| Situation | Proposed response |
|---|---|
| Executable missing or incompatible | Setup message; no attempted agent turn |
| Invalid configuration | Explain the configuration problem; preserve the existing file |
| Signed out or expired login | Account action; preserve conversation and unsent input |
| Server exit/EOF | Fail pending RPCs, invalidate old handlers and mark executing work uncertain |
| Start request sent but acknowledgement lost | Resume/read history before offering Retry; do not blindly submit the same action again |
| Transcript/model/network failure | Report the actual boundary; leave capture reusable |
| Denied approval or cancelled native tool | Record that result; distinguish it from transport failure |
| Unknown notification | Retain a bounded diagnostic and continue where safe |
| Invalid frame or unsupported required request | Explicit protocol failure; leave no unresolved continuation |

Restart creates a new connection generation. Old packets, tool completions and approval replies are rejected. Thread history is reconciled before continuing; unknown side effects are displayed as unknown, not successful or automatically retried. We initially avoid automatic replay of failed turns or tools.

**No whole-turn time limit:** agent work runs until completion, failure or explicit Stop. Connection/metadata requests and stalled pipe writes retain failure deadlines so a broken transport can be recovered. These are transport safeguards, not execution budgets or limits on how long Codex may work.

## 10. Custom tools: dynamic tools and MCP

Dynamic tools are proposed for native operations tied to Companion. MCP is appropriate for services intended to work across clients. We implement the chosen route when an actual tool is designed, rather than maintaining two transports for every tool from the start.

For dynamic tools, thread creation registers schema definitions. A server request invokes a separately tracked Swift handler, which returns structured success/failure. Registration and execution remain distinct. Resume must make saved definitions compatible with the currently available handlers. Experimental capability negotiation, cancellation and disconnect handling need version-specific tests. [Dynamic tools](https://learn.chatgpt.com/docs/app-server#dynamic-tool-calls-experimental)

Companion owns argument validation, native permission checks and confirmation for these handlers. Codex's command sandbox is not a wrapper around Swift code executing inside our application. An interrupted operation may already have a side effect; an operation is never presented as safely rolled back merely because its result was discarded.

MCP can be configured in our home and launched by Codex as a local child process. We do not need a manually managed daemon merely to use it. [MCP configuration](https://learn.chatgpt.com/docs/extend/mcp?surface=cli#stdio-servers)

This foundation will test tool plumbing with a deterministic harmless fixture. It does not implement screen capture, UI control, messaging or application tools. Those need the next context/tool design.

## 11. State and observability

Connection state, account state and turn state are separate because they can differ: a connected server may be signed out; a running turn may be waiting for a decision.

| State owner | Proposed states |
|---|---|
| Connection | stopped, starting, initializing, ready, unavailable, closing |
| Account | unknown, signed out, signing in, signed in |
| Turn | preparing, running, waiting for user, stopping, completed, failed, interrupted, uncertain |

The authoritative turn record can include several pending requests. Closing one approval does not clear Waiting for user if another still needs a decision. UI state is derived from these records instead of parallel flags.

Diagnostics correlate interaction, connection, request, thread, turn and item IDs with method names, state transitions, durations and bounded error codes. Default diagnostics omit credentials, raw prompts, screenshots, environment values and complete tool output. UI explains errors at the correct boundary. Retained stderr requires redaction and a byte limit; hiding all stderr would make runtime failures harder to diagnose.

## 12. Implementation and acceptance sequence

| Step | Deliverable | Evidence before proceeding |
|---|---|---|
| A | Continue design review; D1–D3 are confirmed | Review process retention, the chat scratch-folder default, queue edge cases and the implementation sequence |
| B | Owned runtime/home, settings and login flow | Effective-config isolation, compatible version, clean launch/quit, distinct account state |
| C | Typed RPC client and deterministic fake server | Fragmentation, ID types, cancellation, EOF, malformed/unknown packets and early-event ordering |
| D | Conversation lifecycle, queued submissions and explicit Stop | Follow-up, restart/resume, queue ordering, no duplicate execution, stale-callback rejection |
| E | Approval and harmless tool round trip | Responsive reception while waiting; denial, cancellation, resume and disconnect cleanups |
| F | Signed-app acceptance using typed input | Actual account, useful streamed task, deliberate approvals, Stop and quit/relaunch recovery |
| G | Design application context and instructions | Separate review of capture, disclosure, retention and tool behavior |

Focused logic tests and automated integration tests prove different parts from signed-app/live-service checks. Live login, network turns and native permission tests remain explicit acceptance work. No microphone dependency is needed to test this foundation.

## 13. Reference strategy and remaining limits

- [CodexCore, inspected commit](https://github.com/slopwareinc/codexcore/tree/0b0193e92368eb704f448993d74c786f4980b34e): useful ownership, ordering, process cleanup and home-isolation reference. Its macOS 26 deployment requirement prevents direct adoption while Companion targets macOS 14.
- [OpenClicky process client](https://github.com/jasonkneen/openclicky/blob/main/cursor-buddy/CodexProcessManager.swift) and [agent session](https://github.com/jasonkneen/openclicky/blob/main/cursor-buddy/CodexAgentSession.swift): product-level reference for a native client, owned home and persistent agent process. Viewed public source is not proof of the installed binary's exact version or commercial HeyClicky's implementation. Pin a revision before reusing implementation patterns.
- [ainame/swift-codex, inspected commit](https://github.com/ainame/swift-codex/tree/02f71b5c2aca7eae0ad85c26f0799fefd1c2bb2a): useful generation/unknown-field patterns. Its handler dispatch on the input path and single-consumer scope need consideration for our use case.

Recommended approach: own a small client for the supported surface, generate wire models for the tested runtime, and reuse inspected patterns where they fit. No third-party SDK dependency is selected yet. We retain macOS 14 support and do not transplant another product's entire architecture.

Distribution remains a separate decision: current official guidance treats App Server authentication differently for local/open-source applications and commercial/hosted services, recommends Sign in with ChatGPT for the latter, and marks the App Server command experimental. A working development login does not resolve commercial distribution eligibility. [Current official guidance](https://learn.chatgpt.com/docs/app-server#auth-endpoints)

## 14. Foundation implementation record

This section records the 12 October foundation and its original verification/deployment. Section 15 supersedes its single-record storage and UI limitations for current source.

Implemented owners: `CodexRuntimeSettings` prepares the app-owned home/scratch/config; `CodexTransport` supervises the subprocess and ordered pipe I/O; `CodexClient` owns RPCs and asynchronous server requests; `CodexAgentCoordinator` owns conversation selection and the submission queue. Ordinary turns and confirmed interruption keep a healthy process. Force stop, uncertain failure, Reset, New conversation and Quit retire it safely. The old process completes cleanup before replacement work starts.

The runtime requests full access with no ordinary built-in approval prompts. It does not automatically accept unknown server requests. Dynamic native handlers are replaceable and run independently from message reception; the initial app exposes no real native tools. Approval/user-question UI is **not implemented** and belongs in enhancements.

Stable and experimental wire schemas were exported from installed `0.157.0` during implementation. Small Codable packet/ID/JSON models cover the consumed surface rather than importing a complete SDK. Initialization verifies version/home. Conversation metadata is a Codable JSON record in UserDefaults (`companionCodexConversation.v1`), not a separate index file yet; this is enough for one selected conversation. The legacy M2 thread pointer is not silently imported into the new home.

Additional input queues behind running work. Success advances the queue once; Stop or failure holds it for explicit Resume or Clear. Recording alone does not stop Codex. The menu includes typed chat, Stop/Force stop, queue controls and a sign-in entry point. The separate home needs its own login; browser sign-in is not copied from Desktop. Commentary and final message items are tracked separately, and completed items reconcile their deltas.

Validation on the installed source: 33 focused tests and 31 automated integration tests passed with zero failures. Release and signed Debug builds passed. A configuration-only probe against installed Codex `0.157.0` verified the isolated runtime's model and access settings without a model request. Tests cover queue ordering, interruption, obsolete callbacks, process reuse/EOF, cancellation before startup and independent native-handler execution.

The signed Debug build was installed and relaunched with explicit user approval. Its designated signing requirement matches the original app, and the running process was verified at the existing app path. The previous build is retained at `/private/tmp/companion-before-codex-foundation-20261012.app`. Signed-app login, actual model/tool work, visual acceptance and microphone/hardware regression testing remain pending; the automated checks do not establish those results.

**Foundation follow-ups:** signed-app acceptance, application instructions, approval UI and richer sanitized diagnostics remain pending. Later source increments delivered window context and the right panel; their own evidence is separate from this foundation record.

**Instruction increment (26 October 2026):** shared Companion rules and per-input voice/conversation style are now implemented. Recording captures the response mode and speech provider; ordinary requests and steering retain their own snapshots. See [instruction ownership, extension points and verification limits](COMPANION_INSTRUCTIONS.md). This supersedes the foundation's pending application-instructions item, without extending its live-acceptance evidence.

**Subsequent context stage:** [SCENE_CAPTURE.md](SCENE_CAPTURE.md) records the implemented window screenshot/recording-ID binding and pending native acceptance. The validation and deployment above describe the earlier Codex foundation build, not proof of screenshot capture or model vision.


## 15. Shared conversation presentation — current source contract, 15 October 2026

One presentation owner selects hidden/compact/expanded content, with an independently timed pill and stable mutually exclusive windows. Control–Shift–P toggles the remembered explicit location, default compact. Voice opens compact content when hidden without taking external focus; an open right panel stays open. Explicit expansion focuses its composer. Close preserves draft/work/speech. Compact stays fixed during pointer approach/hover, dismisses on exit, and expires with the pill after eight idle seconds; the expanded panel adds full history/composition/detail.

The header displays the actual folder and disabled Coming soon selection. New conversation uses Scratch; ordinary history preserves old chat folders and relative links without starting/replaying turns. Work/held queues block changes. Missing folders remain errors. The metadata index migrates old records and ignores extra relationship fields while preserving every chat. Human-message editing and client fork/version behavior are removed; Codex remains the transcript owner. Per-chat drafts are memory-only. Full-access development policy is unchanged; Scratch is not a sandbox.

Opening the composer captures nothing. Explicit context actions produce exact displayed draft leases. Each voice press captures the external window before presentation changes and binds an already open composer draft to its recording. Finalization combines typed/final voice text, displayed attachments/skills and all distinct explicit/voice scenes into one voice-origin submission. Imports already begun may settle before submission; failures preserve recoverable inputs. Empty/cancelled/failed transcription sends nothing and retains the original draft. Capture failure remains explicit unavailable evidence. The coordinator freezes identity, origin, workspace and all assets; queued execution does not recapture or redirect them.

The adapter retains item lifecycle, arguments/results, structured files and turn timing. Per-turn Working groups keep chronology and identical executions distinct. Commentary/supplied summaries stay separate from final answers; bookkeeping empties are suppressed. Error Markdown supports bare usage-limit URLs; row-relative links stay bound to the original workspace. History pairs each captured-window metadata block with its following image. Publication coalesces at 75 ms with immediate terminal flushes.

Skills use native `skills/list`, including `~/.agents/skills`; selected native `skill` inputs apply to the next accepted message only. Same-name paths remain distinct and invalid selections are errors. No `$CODEX_HOME/AGENTS.md` rewrite occurs; explicit `~/.agents/AGENTS.md` bridging remains deferred. Embedded images/manual videos use native previews. Video attachments remain file references rather than native model ingestion.

**Computer-control extension (15 October):** production workers register the bundled `companion-computer-use` root using 0.157.0's `skills/extraRoots/set`. Its skill input and current-run metadata accompany production turns without dynamic/MCP tools. Native sessions begin only on execution, preserve accepted foreground policy, and revoke on Stop/retirement/terminal turns. Test workers opt into this boundary explicitly. See [COMPUTER_CONTROL.md](COMPUTER_CONTROL.md).

Voice-origin narration uses the existing streaming speech path; composer origin requires explicit Speak. Presentation changes do not change policy. New voice holds cancel/supersede narration and recording prevents automatic playback. Manual playback replaces the target. Stop/new chat/history navigation cancel playback; hiding preserves it.

Current compact/expanded/voice automated verification passes; signed acceptance remains pending in [SIDE_PANEL.md](SIDE_PANEL.md). Baseline hosted slash testing did not reproduce the freeze; its cause and signed resolution remain unproven. The foundation's earlier build/deployment evidence does not establish this increment's behavior.

## October 15 latency implementation

Metadata preparation now begins on shortcut press or panel open. The client shares
preparation with submissions and caches authentication/model/thread readiness for
the connection, with cancellation and invalidation at the existing owner boundaries.
Turns explicitly use Luna Low at Standard speed. First answer text publishes
immediately; subsequent output remains coalesced. The opt-in benchmark and timing
contracts are in [CODEX_LATENCY.md](CODEX_LATENCY.md). The one-second target and
signed-app/live-provider results remain unverified. This current contract supersedes
earlier descriptions of entirely lazy startup and inherited model effort.


### Implemented history paging — 16 October 2026

Native heavy-tool trials produced a 2,690,782-byte full-history response, exceeding the bounded 2 MiB JSON-line transport. The installed 0.157.0 schema/live handshake supports metadata-only `thread/read`, `thread/turns/list` (`itemsView=notLoaded`) and `thread/items/list`. The client now hydrates 20 turn metadata records per page and four full items per page within each turn, preserving order/workspace/turn timing. Resume uses `excludeTurns=true`. Every await rechecks cancellation/connection generation; cyclic cursors, duplicate IDs and foreign-turn items fail rather than publishing incomplete ownership. History reads do not resume or execute tools. A single oversized item can still exceed the bounded transport; this change addresses aggregate history hydration, not arbitrary per-item sizes. Native restoration/resume and remaining validation are in `COMPUTER_CONTROL_NATIVE_ACCEPTANCE.md`.

### Implemented local model selection (2026-10-16)

The fixed Luna policy now applies to the cloud option only. The menu can select installed local Ollama models through the same Codex app-server boundary, with an Ollama-derived Codex catalog and isolated conversation identity per model. See [model selection](CODEX_MODELS.md) for routing, cancellation, capability checks, menu behavior and evidence limits.

The menu also supports the validated Gemini Flash / Minimal selection through a separately managed local CLIProxyAPI Responses gateway. Minimal is the model's lowest supported setting, not a full thinking-off mode. It shares the existing client/turn boundary, with its own provider catalog, pre-dispatch availability checks, environment-only API key, and provider/model conversation identity. Configuration and measured limits are documented in [model selection](CODEX_MODELS.md).
