# Reading Companion's Codex implementation

Current source walkthrough, 27 October 2026. This explains existing behavior; the separate [memory research](MEMORY_ARCHITECTURE_RESEARCH.md) is a proposal. The source comments added with this guide change no runtime instructions or behavior.

## Start here

| Read | Responsibility | Important distinction |
| --- | --- | --- |
| `Sources/AppCoordinator.swift` | User gestures, immutable voice instruction context, selected model/effort, drafts and presentation | App interaction state is separate from remote execution. |
| `Sources/Agent/CompanionInstructions.swift` | Shared behavior and deterministic per-input response-style sections | Stable developer instructions and per-input text packets use different wire fields. |
| `Sources/Agent/CodexAppServer.swift` | `CodexRunning` boundary, concrete worker, `CodexAgentCoordinator` | The worker connects the app to the client; the coordinator owns accepted submissions and selected-chat presentation. |
| `Sources/Agent/CodexClient.swift` | Connection readiness, requests, events, preparation, turns, steering and server tool requests | Actor isolation does not remove ordering checks across `await`. |
| `Sources/Agent/CodexTransport.swift` | Child process, pipes, framing and cleanup | Blocking process I/O stays off the main actor and cooperative executor. |
| `Sources/Agent/CodexProtocol.swift` | Wire decoding, JSON values, frame limits and app errors | Pipe reads can contain partial UTF-8 or several JSON lines. |
| `Sources/Agent/CodexRuntime.swift` | Executable/configuration, provider routing, catalogs and conversation identity | Codex remains the harness when a proxy or Ollama supplies the model. |
| `Sources/Agent/CodexConversationContent.swift` | Attachments and native skill input values | Skill selection sends identity/path, not a client-generated replacement workflow. |
| `Sources/Agent/CodexConversationIndex.swift` | App chat metadata | Codex owns full history; Companion's index is not another transcript database. |
| `Sources/Agent/CodexTimelineReducer.swift` | Structured live/history projection | Activity, reasoning, tool calls and answer text are different item types. |

## From a shortcut to an answer

```mermaid
sequenceDiagram
    participant App as AppCoordinator
    participant Coordinator as CodexAgentCoordinator
    participant Client as CodexClient actor
    participant Server as Codex app-server
    App->>Coordinator: prepare while recording/context capture starts
    Coordinator->>Client: join connection/account/thread preparation
    Client->>Server: initialize, account/read, model/list, thread/start or resume
    Note over Client,Server: No model turn or screenshot in eager preparation
    App->>Coordinator: accept final input and its frozen assets/style
    Coordinator->>Client: run or steer the acknowledged active turn
    Client->>Server: turn/start or turn/steer
    Server-->>Client: replies and interleaved item/turn events
    Client-->>Coordinator: correlated answer/activity/tool events
    Coordinator-->>App: timeline + compact answer + narration events
```

A conversation is persistent remote history. A turn is one model execution within that history. A submission is a local accepted input; steering can add another submission to the same running turn. Connection initialization is neither a user message nor a model request.

## What `role="developer"` means here

Companion talks to the App Server protocol, not directly to a model's raw chat-message API. `performPreparation` sends `CompanionInstructions.general` in the `developerInstructions` field of both `thread/start` and `thread/resume`. Codex builds the developer-role model message internally. Companion does not prepend a dictionary with `role: "developer"` to `turn/start.input`.

Developer instructions are app-authored behavior. They do not grant filesystem or tool permissions: those come from runtime policy and tool implementations. We retain Codex's base instructions by leaving `baseInstructions` unset. [OpenAI's agent-loop explanation](https://openai.com/index/unrolling-the-codex-agent-loop/) describes the model-message construction; the actual client wire fields are verified against the pinned 0.157.0 protocol.

The versioned `Companion response instructions` item is different. `responseInput(for:)` returns an ordinary `{type: "text", text: ...}` user-input item. The shared developer rules tell the model to use its sections for the accompanying request. This is presentation guidance, not another developer-role message or a security boundary. It accompanies both ordinary turns and steering, and conversation mode explicitly resets earlier voice style. The packet is captured with the recording/submission, so opening the panel during transcription does not change it.

`isResponseInput` hides only recognized packets from Companion's visible echoes/history. The packet remains stored on the server. Hiding a row does not remove model context. [Instruction contract](COMPANION_INSTRUCTIONS.md).

## The asynchronous IDs are not interchangeable

- **Connection epoch** identifies one child process/connection. Late packets from an old process are rejected.
- **Coordinator generation** fences presentation after Stop, runtime retirement or conversation replacement.
- **Submission ID** binds accepted input, assets, diagnostics, visible user row and narration origin.
- **Run ID** identifies the client's local active execution before a remote turn exists.
- **Thread/turn/item IDs** come from Codex and correlate remote history, execution and streaming fragments.

Swift actors serialize access to state, but another call can run while an actor awaits I/O. Every continuation must still prove its identity before it publishes or acts. Preparation/catalog tasks coalesce concurrent callers; connection loss invalidates their readiness. A healthy connection is reused rather than restarted for every interaction.

## Dispatch, steering and Stop

`inputSent` is conservative: once input could have reached Codex, a missing acknowledgement is not proof that it was rejected. Automatic replay could execute a command twice. The UI retains uncertain input rather than silently sending it again.

A `turn/steer` is aimed at an exact acknowledged turn ID. A successful RPC acknowledgement and the later echoed user item are separate milestones. Narration waits for the exact steering echo to avoid speaking output from the preceding input. A rejected/uncertain steer is not silently redirected into a new turn.

Stop requests cancellation; it is not a resumable pause or a rollback of effects already produced by a tool. Before dispatch, local preparation can be retired. After dispatch, the worker asks Codex to interrupt the turn. Force Stop retires the connection. Speech cancellation has a separate owner and can silence output while the agent continues.

## Why tools and streaming need separate handling

JSON-RPC runs in both directions. A packet with an ID and no method replies to a client request. A packet with both ID and method requests work from Companion, such as `item/tool/call`. A method without an ID is a notification. Tool requests run independently of waiting for the turn's final answer; otherwise a turn could wait forever for its own blocked tool result.

Notifications can arrive before the `turn/start` reply supplies its turn ID. The client buffers and drains matching events in order after acknowledgement. Stale IDs are discarded. Final item messages reconcile streamed fragments, so a partial delta is not treated as the authoritative saved answer.

First nonempty answer text publishes immediately. Later fragments coalesce for 75 ms. UI-state publication and actual on-screen drawing are distinct measurements. Reasoning/activity indicators do not count as first answer text. Structured output feeds the written conversation; spoken output additionally passes through the speech formatter/provider pipeline.

## Models, skills and memory

Native model discovery is `model/list`, not inference. Catalog visibility does not prove entitlement. Supported efforts and image modalities are checked before dispatch. Exact model/effort values go into each new turn; model switches select model-bound history, while an effort change preserves the same chat. [Model contract](CODEX_MODELS.md).

Skills already use native discovery and native skill input items. Extra roots register the computer-use skill without preloading every skill body. A future memory feature should extend these boundaries rather than injecting an entire memory directory into every prompt.

There is currently no Companion-owned durable memory store, extractor or compaction scheduler. The timeline recognizes native context-compaction activity; the Codex runtime remains the owner of remote history. The memory research distinguishes native feature availability from features actually enabled and verified in Companion.

## Verification

The comment-only source edits passed 85 focused instruction/client/conversation/protocol tests. The preceding combined development tree passed 512 XCTest cases across fresh test hosts and 14 Python cases; that broader result predates these comments. No model prompt text, permissions, signing identity or installed running app was changed by this walkthrough. Live provider and hardware behavior are separate acceptance evidence.

## Image responses and transport bounds

App Server image-generation completion items include an inline encoded `result` as well as an optional `savedPath`. Companion frames individual JSON messages up to 64 MiB, including image-bearing history pages. It scans only newly received bytes for delimiters, retains the finite limit and reports a distinct oversized-response error. Framing diagnostics record buffered byte count without recording image content. The timeline projects `savedPath` into the existing image attachment/preview card instead of copying inline base64 into visible text.

The old 2 MiB bound could disconnect a successful image generation and its later history reload. Losing the native resource-owning session then made terminal cleanup unverifiable and blocked further execution. Accepting supported image responses preserves that session so subsequent requests and explicit worker retirement can complete normally. This does not weaken the fail-closed rule for genuinely lost sessions or failed terminal cleanup.

## Computer-use exposure and subagents

Companion sets `agents.enabled=false` and disables both native multi-agent feature versions at App Server launch. The agent-level override is required because model metadata can enable v2 despite both feature flags being false. This removes collaboration/subagent tools without relying on agent instructions. Apps remain disabled separately.

New threads register the existing flat `cua_repl_js` / `cua_repl_js_reset` tools plus the `cua_repl` namespace containing `js` / `js_reset`. The namespace is configured as direct-only; the flat tools remain callable through `functions.exec` when the selected model uses Code Mode Only. Both routes match to the same `CodexDynamicTool` handler and `ComputerUseBridge`, sharing run identity, authorization, process, JavaScript state, cancellation and cleanup. The previous `companion_cua.js` / `companion_cua.js_reset` aliases remain dispatch-only for persisted chats; they are not advertised in new chats. Other namespace mismatches cannot fall back to flat-tool dispatch. Models/providers without namespace exposure still retain the flat route.

App Server stores dynamic tool definitions when creating a thread. Existing threads retain their original tool schema and continue to dispatch those names (and persisted legacy names); start a new chat after updating to obtain the direct aliases. No existing conversation is reset or replayed. On models using direct tool mode, both registrations may appear directly. This change does not remove the native async question tool, which has a separate model-metadata registration path.
