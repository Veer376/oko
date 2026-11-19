# Agent

This module connects Oko's conversation UI to two agent runtimes. Both implement `CodexRunning` and publish `CodexClientEvent`; several shared types retain a `Codex` prefix.

| Current location | Responsibility |
| --- | --- |
| [CodexAppServer.swift](CodexAppServer.swift) | Runtime protocol, native Codex adapter, and shared `CodexAgentCoordinator`: accepted inputs, queues, steering, chat selection, Stop, and block gating. |
| [CodexClient.swift](CodexClient.swift), [CodexTransport.swift](CodexTransport.swift), [CodexPacket.swift](CodexPacket.swift) | Codex App Server requests, streaming, subprocess ownership, and JSON-RPC. The shared event enum currently lives in `CodexClient.swift`. |
| `CodexConversation*`, `CodexTimelineReducer.swift`, `CodexNarrationAccumulator.swift` | Conversation models, Codex chat persistence, and the app's shared timeline and narration projections. |
| [Harness/](Harness/) | `OkoAgentRuntime`: direct Responses loop with in-memory history; `ModelClient`/`ModelSocket`: HTTP and WebSocket delivery; `ChatGPT*`: independent authorization. |
| [Harness/Tools/](Harness/Tools/), [Harness/Execution/](Harness/Execution/) | Tool definitions and dispatch, resource consent, sandboxed commands, and child-process cleanup. The declared tools are `exec_command` and hosted `web_search`. |
| [AgentPrompts.swift](AgentPrompts.swift), [prompts.md](prompts.md), [Skills/](Skills/) | Shared behavior text, prompt assembly, skill discovery, catalog, and selected skill contents. |
| `CodexAccount.swift`, `CodexRuntime.swift`, `CodexProtocol.swift`, `CodexTurnDiagnostics.swift` | Account, settings, model, display, error, and diagnostic types; these files currently mix shared values with Codex-specific translation. |

`CodexAgentCoordinator` owns the selected conversation and forwards runtime events to the timeline and execution observer. `AppCoordinator` routes those execution events to presentation, speech, and host actions. Codex is the default runtime; Debug launches with `OKO_HARNESS=1` select the direct harness through [HarnessLaunch.swift](Harness/HarnessLaunch.swift).

`AgentPrompts` loads `prompts.md` and `Skills/prompts.md`, then appends the workspace and host-action list. Both runtimes list `insert_here`. The harness additionally appends the skill catalog; selected skill bodies, user text, and captured context/images travel as input. Tool descriptions and schemas belong to their tool definitions. This README is developer documentation, not model prompt content.

`oko` fences stay out of answer text and speech. Runtime adapters publish block events; the coordinator gates their source, turn, completion, and Stop state. [AgentBlocks](../AgentBlocks/) parses/routes them, and [ComposerInsert](../ComposerInsert/) owns insertion into the captured field.

Fixture coverage lives in [OkoAgentRuntimeTests](../../Tests/OkoAgentRuntimeTests.swift), [HarnessBlockTests](../../Tests/HarnessBlockTests.swift), [CodexClientTests](../../Tests/CodexClientTests.swift), and [CodexAgentCoordinatorTests](../../Tests/CodexAgentCoordinatorTests.swift). Test modes and signed Mac acceptance are described in [INTEGRATION_TESTING.md](../../docs/INTEGRATION_TESTING.md).
