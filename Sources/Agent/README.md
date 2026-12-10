# Agent

This module connects Oko's conversation UI to its native `OkoAgentRuntime` harness.

| Current location | Responsibility |
| --- | --- |
| [AgentCoordinator.swift](AgentCoordinator.swift) | `AgentRunning` protocol and `AgentCoordinator`: accepted inputs, queues, steering, chat selection, Stop, and block gating. |
| [AgentProtocol.swift](AgentProtocol.swift), [AgentRuntime.swift](AgentRuntime.swift), [AccountModels.swift](AccountModels.swift) | Core runtime errors, phases, display state, `AgentClientEvent`, model/effort types, settings, and account snapshots. |
| [AgentConversationContent.swift](AgentConversationContent.swift), [AgentConversationIndex.swift](AgentConversationIndex.swift), [AgentTimelineReducer.swift](AgentTimelineReducer.swift), [AgentNarrationAccumulator.swift](AgentNarrationAccumulator.swift) | Conversation models, chat index, and the app's shared timeline and narration projections. |
| [Harness/](Harness/), [Harness/Auth/](Harness/Auth/), [Harness/Transport/](Harness/Transport/) | `OkoAgentRuntime` owns the direct Responses loop and in-memory history (`HarnessHistory`). `Auth/` owns independent ChatGPT authorization; `Transport/` owns HTTP, WebSocket, request encoding, and stream parsing. |
| [Tools/](Tools/), [Execution/](Execution/), [ComputerUseTools.swift](ComputerUseTools.swift) | Tool definitions and dispatch, commands run as the user, and child-process cleanup. Declares `exec_command`, `command_job`, `view_image`, `clipboard`, `open`, hosted `web_search`, and native `cua_repl_js` / `cua_repl_js_reset` when computer use is enabled. `clipboard` and `open` ([Tools/HarnessHostTools.swift](Tools/HarnessHostTools.swift)) act on the Mac and can ask the user first; see [host actions](../../docs/host-actions/README.md). |
| [AgentPrompts.swift](AgentPrompts.swift), [prompts.md](prompts.md), [Skills/](Skills/) | Shared behavior text, prompt assembly, skill discovery, catalog, and selected skill contents. |
| [Memory/](Memory/) | The agent's memory across chats: the files in `~/.oko/memory/` and the list it sees ([memory](../../docs/agent/MEMORY_SKILL.md)). |
| [AgentTurnDiagnostics.swift](AgentTurnDiagnostics.swift) | Per-turn diagnostic models and failure categories. |

`AgentCoordinator` owns the selected conversation and forwards runtime events to the timeline and execution observer. `AppCoordinator` routes those execution events to presentation, speech, and host actions. `OkoAgentRuntime` is the sole native runtime.

`AgentPrompts` loads `prompts.md` and `Skills/prompts.md`. The harness prepends those unchanged rules, the skill catalog and the memory list (read once per chat) as one developer message on each request; current workspace, local date and time, and host actions (the `oko` actions, with `insert_here` only when the user is typing in a field) go in per-turn `instructions`, each key with a line saying what it means. A turn that can write into the user's field also gets [prompts.dictation.md](prompts.dictation.md) at the top of those instructions: answer requests about the field in it, and type dictated words as said. The shared rules never mention it. [prompts.insert_here.md](prompts.insert_here.md) is the earlier text without dictation, kept for comparison and not loaded. Selected skill bodies, user text, and captured context/images remain user input.

In the harness, `HarnessTurnInput` freezes outgoing screenshots and image attachments as JPEG quality 80 at a maximum 1280-pixel long side while leaving staged PNGs on disk untouched. `HarnessHistory` stores full messages plus image provenance and replaces earlier turns' screenshots and image attachments in outgoing requests with a note that names the file: `[Earlier screenshot removed. To see it again: view_image <path>]` or `[Earlier attached image removed. To see it again: view_image <path>]`. `view_image` ([Tools/ViewImage/](Tools/ViewImage/HarnessImageTool.swift)) shows the agent any image file on the Mac the same way a capture is sent; what it showed is likewise replaced by a note on later turns. Staged capture and attachment files last 24 hours, after which the tool says the file is missing. All images from the newest turn remain through tool calls.

At shortcut press, `OkoAgentRuntime.prepare` asks `ModelClient` to prepare the connection. `ModelSocket` owns authorization, opening, and health checks; close cancels/fences pending preparation. The real turn retains HTTP fallback and bounded retry before first response event (`ModelRetryPolicy`).

`OkoAgentRuntime.steer(...)` accepts mid-turn messages into a turn-scoped inbox. Steers arriving while a model request is streaming cancel that request (recording the call as `.discarded`, marking any partial timeline items `"interrupted"`, and dropping partial output from history) and restart the loop with the queued messages appended in arrival order. Local tools finish before the inbox is drained, and a turn never ends while a message remains in the inbox. On Stop, sign-out, or error, undelivered `steer` calls throw so `AgentCoordinator` preserves them as unsent input.

Background jobs have a runner per job and a persistent ledger in the harness home. Completion wakes the originating chat after four quiet seconds. [Command execution](../../docs/execution/README.md)

Fixture coverage lives in [OkoAgentRuntimeTests](../../Tests/Agent/Harness/OkoAgentRuntimeTests.swift), [HarnessBlockTests](../../Tests/Agent/Harness/HarnessBlockTests.swift), and [AgentCoordinatorTests](../../Tests/Agent/AgentCoordinatorTests.swift).
