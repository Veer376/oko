# Agent

This module connects Oko's conversation UI to two agent runtimes. Both implement `CodexRunning` and publish `CodexClientEvent`; several shared types retain a `Codex` prefix.

| Current location | Responsibility |
| --- | --- |
| [CodexAppServer.swift](CodexAppServer.swift) | Runtime protocol, native Codex adapter, and shared `CodexAgentCoordinator`: accepted inputs, queues, steering, chat selection, Stop, and block gating. |
| [CodexClient.swift](CodexClient.swift), [CodexTransport.swift](CodexTransport.swift), [CodexPacket.swift](CodexPacket.swift) | Codex App Server requests, streaming, subprocess ownership, and JSON-RPC. The shared event enum currently lives in `CodexClient.swift`. |
| `CodexConversation*`, `CodexTimelineReducer.swift`, `CodexNarrationAccumulator.swift` | Conversation models, Codex chat persistence, and the app's shared timeline and narration projections. |
| [Harness/](Harness/), [Harness/Auth/](Harness/Auth/), [Harness/Transport/](Harness/Transport/) | `OkoAgentRuntime` owns the direct Responses loop and in-memory history. `Auth/` owns independent ChatGPT authorization; `Transport/` owns HTTP, WebSocket, request encoding, and stream parsing. |
| [Harness/Tools/](Harness/Tools/), [Harness/Execution/](Harness/Execution/), [ComputerUseTools.swift](ComputerUseTools.swift) | Tool definitions and dispatch, resource consent, sandboxed commands, and child-process cleanup. The harness declares `exec_command`, hosted `web_search`, and the shared native `cua_repl_js` / `cua_repl_js_reset` tools when computer use is enabled. |
| [AgentPrompts.swift](AgentPrompts.swift), [prompts.md](prompts.md), [Skills/](Skills/) | Shared behavior text, prompt assembly, skill discovery, catalog, and selected skill contents. |
| `CodexAccount.swift`, `CodexRuntime.swift`, `CodexProtocol.swift`, `CodexTurnDiagnostics.swift` | Account, settings, model, display, error, and diagnostic types; these files currently mix shared values with Codex-specific translation. |

`CodexAgentCoordinator` owns the selected conversation and forwards runtime events to the timeline and execution observer. `AppCoordinator` routes those execution events to presentation, speech, and host actions. Codex is the default runtime; Debug launches with `OKO_HARNESS=1` select the direct harness through [HarnessLaunch.swift](Harness/HarnessLaunch.swift).

`AgentPrompts` loads `prompts.md` and `Skills/prompts.md`. Codex appends workspace and host-action facts as before. The harness prepends those unchanged rules and the skill catalog as one developer message on each request; current workspace, host actions and resource grants go in per-turn `instructions`. Both runtimes list `HostActionKind`: `insert_here`, `open` and `copy_to_clipboard`. Selected skill bodies, user text and captured context/images remain user input. Tool descriptions and schemas belong to their definitions. This README is developer documentation, not model prompt content.

For illustrated examples beside the implementation, start at [AgentPrompts.swift](AgentPrompts.swift) (instruction text), [OkoAgentRuntime.swift](Harness/OkoAgentRuntime.swift) (request and tool-loop assembly), [HarnessTurnInput.swift](Harness/HarnessTurnInput.swift) (current-message order), [HarnessHistory.swift](Harness/HarnessHistory.swift) (stored versus outgoing images), and [ModelRequest.swift](Harness/Transport/ModelRequest.swift) (final payload fields).

In the harness, `HarnessTurnInput` freezes captured screens as JPEG quality 80 at a maximum 1280-pixel long side; ordinary image attachments keep their original PNG bytes. `HarnessHistory` stores full messages plus capture provenance and replaces only earlier turns' captured images with `[Earlier screenshot removed]` in outgoing requests. All captures from the newest turn remain through tool calls. Diagnostics report the dimensions actually sent.

At shortcut press, `OkoAgentRuntime.prepare` asks `ModelClient` to prepare the connection. `ModelSocket` owns authorization, opening and health checks; close cancels/fences pending preparation. It opens or pings only, without a model request or screenshot upload. The real turn retains the existing HTTP fallback.

Both runtimes allow reading the user skill directory, `~/.agents/skills`, by default. Reading a skill needs no resource approval; writes and access to other locations still follow the normal resource policy. Skill instructions do not grant additional access.

`oko` fences stay out of answer text and speech. Runtime adapters publish block events, and the coordinator gates their source, turn, completion, and Stop state. [AgentBlocks](../AgentBlocks/) parses and routes them. [HostActions](../HostActions/) inserts text into the captured field and opens items with the default or chosen app.

Fixture coverage lives in [OkoAgentRuntimeTests](../../Tests/Agent/Harness/OkoAgentRuntimeTests.swift), [HarnessBlockTests](../../Tests/Agent/Harness/HarnessBlockTests.swift), [CodexClientTests](../../Tests/Agent/Codex/CodexClientTests.swift), and [CodexAgentCoordinatorTests](../../Tests/Agent/CodexAgentCoordinatorTests.swift). Test modes and signed Mac acceptance are described in [INTEGRATION_TESTING.md](../../docs/INTEGRATION_TESTING.md).

## Deferred ownership decisions

Codex retention is undecided. Keep the current adapter and shared types together until that decision is made. If Codex stays, the proposed split is a shared runtime protocol, coordinator, events, and models, with Codex-specific client, transport, RPC, and adapter code under `Agent/Codex/`. If Codex is removed, retire its adapter first and retain the shared conversation and lifecycle behavior the harness still uses. Neither migration is implemented by this folder reorganization.

The proposed extraction of model selection, onboarding, and composer-debug ownership from `AppCoordinator`, and message rows/tool details from `SidePanelView`, is also deferred while the side-panel product direction is undecided.

Four compatibility symlinks preserve links in the independently managed harness/composer guides: `Harness/ModelSocket.swift` and three test entry paths. `project.yml` excludes the aliases so only their feature-owned targets compile.

`ModelClient` retries transient network errors only before a response event is delivered, using `ModelRetryPolicy`'s bounded, cancellable backoff. It resends the same request bytes, including saved tool results; response delivery closes the retry window. Per-call and turn diagnostics count retries.
