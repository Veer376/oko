# System architecture — working baseline

## One native app, logical boundaries

Native Swift app (one process):

- Versioned `IslandCore/UI` owns only notch/notchless presentation, pointer observation, native surfaces and cancellable event/hover timers. Immutable activity snapshots derive from the existing voice/agent/speech owners; host callbacks open conversation or Stop.
- `SidePanelController` owns the sole resizable conversation window, its remembered frame and persistent hosted editor. Settings is a sheet on that same panel. There is no compact conversation or pill window. Control–Space toggles the panel; voice leaves it untouched. See [NOTCH_PANEL.md](ui/NOTCH_PANEL.md).
- Interaction coordinator: allocates interaction ID, manages request lifecycle, rejects stale callbacks.
- Hotkey / audio input: one recording session at a time; explicit PTT begin/end.
- Window context: invocation freezes an external source; bounded AX focused-field/selection evidence and an available screenshot pass through recording-ID binding into the submission queue. The screenshot is sent as image input. See [SCENE_CAPTURE.md](context/SCENE_CAPTURE.md).
- STT/TTS providers: independent input/output transports, with playback stopped separately from agent cancellation.
- Conversation coordinator: one selected chat/workspace, indexed ordinary Oko-created chats, accepted-input ownership, queue and ordered item/turn timeline; history is read from Codex persistence using metadata-only reads and paged turn/item hydration. Thread resume excludes stored turns; historical tools are never replayed.
- Agent client: stream request/response events from replaceable runtime implementation.
- Resource permissions: one Oko registry owns file/folder/network/application grants and pending consent. Application grants gate native computer use and confer no command access. The native command worker receives an effective conversation profile; retirement checks managed terminal cleanup before replacing its authority. See [implementation and limits](product/PERMISSIONS_IMPLEMENTATION.md).

Initial runtime implementation: local Codex App Server subprocess. LangGraph/Aegra or another engine is an alternative behind this client, NOT a dependency of the Swift UI.

## Event contract
Conceptual agent events: message-delta, tool-started, tool-finished, approval-requested, turn-completed, interrupted, error. Adapt runtime-specific event names only at the agent-client boundary.

## Identifiers
- Interaction ID: correlates UI, scene, transcription and agent result.
- Scene ID: one stable captured referent, independent of current foreground app.
- Recording ID: microphone capture session; old transcription cannot complete a new interaction.
- Thread ID: durable conversation identity, not equal to window ID.
- Turn ID: one execution in one agent thread.
- Submission ID and origin: queued execution/narration stay bound to immutable voice or composer input.
- Playback ID: audio output can stop while other work continues.

## Data path
PTT-down → bind recording, external window and optional open composer draft → capture/transcription → PTT-up → authoritative final text → freeze submission → queue → agent events → shared presentation. Voice-origin answers speak automatically; composer-origin answers require explicit Speak. A new hold cancels playback and supersedes its callbacks. Recording prevents automatic playback; presentation changes do not change narration origin.

Automatic narration and manual Speak share `SpokenResponseFormatter` before provider-specific phrase splitting. The stored/displayed answer is unchanged. Prose arrows receive spoken equivalents (right arrows become “then”; other directions/relations remain explicit). Delimited inline math uses “the equation in the conversation” instead of reading TeX. Math recognition shares `MathMarkdown`'s code/link protection; possible unfinished inline formulas are held during streaming. Ordinary currency and code retain their existing treatment.

Speech adapts standalone filenames and paths in prose, short inline references and filename link labels: retain the basename, expand known file types, and speak a readable parent folder. Absolute paths add a cue to see the full path in the conversation. Descriptive link labels retain their wording. Unknown extensions require path/link or explicit file-context evidence; ambiguous dotted prose, versions, decimals and whole inline commands retain their existing treatment. Bare prose recognition is conservative; paths containing spaces should be marked as inline code or links. No filesystem lookup or model rewrite is involved.

Every voice press fixes the external source before UI changes. When context is enabled, the accepted request sends bounded field/selection metadata and any captured screenshot as `localImage`. `/screenshot` supplies a separate image input. Capture is asynchronous, so binding does not establish exact content at shortcut-down. See [invocation context](context/WINDOW_CONTEXT.md).

Opening the composer captures nothing. Explicit context actions produce draft-owned evidence attachments; explicit screenshots retain their image leases. Send freezes the displayed inputs. Voice begun with the conversation composer visible binds its draft (Settings preserves the hidden draft and submits separately) and combines typed text with final transcription. Draft screenshots remain distinct from the recording-bound semantic context; all leases transfer once to accepted-input ownership. Imports already in progress may finish in that draft, with automatic submission waiting for preparation. Empty/cancelled/failed transcription preserves the original draft. Presentation changes cannot redirect the recording's result.

Staged immutable images are native inputs; generic files/video are local tool references. Skills apply only to the next accepted message. Submission identity, origin, chat, workspace and assets stay fixed through queueing. The coordinator owns timeline/queue; views own presentation. Tool payloads retain arguments/results, file changes and turn timing without deduplicating executions.

New conversation uses Scratch; workspace selection is disabled as Coming soon. Ordinary history reopens indexed chats without replaying work and retains their original folders. Drafts remain per-chat in memory; Codex owns full transcripts. The metadata index ignores old relationship fields and preserves every indexed chat. Human-message editing and fork/version APIs are removed. Work and held queues block navigation; unavailable folders remain explicit errors.

The native media boundary handles image previews and explicitly played video. Video attachments are file references, not model video ingestion. Skills use native workspace/global discovery; `~/.agents/AGENTS.md` bridging remains deferred because native global instructions belong to Codex's own home.

Behind `OKO_HARNESS=1`, tool definitions live in `Agent/Harness/Tools`: local `ExecCommand` delegates to the existing consent owner and `Harness/Execution` runner; hosted `WebSearch` translates Responses lifecycle events without a local executor. `AgentToolPresentation` carries native labels/kinds to UI. Completed answer citations have separate display text; narration consumes the original visible answer. The harness's `Agent/Skills` catalog reuses the slash picker and snapshots user/workspace skill metadata per turn. Explicit selection includes instructions in the input; implicit use and references are read through `exec_command` with normal permissions. See [scope and limits](HARNESS_PLAN.md#hosted-tools-and-skills-november-17-extension).

Model behavior comes from `Sources/Agent/prompts.md` for both typed and spoken input, with skill-use guidance in `Sources/Agent/Skills/prompts.md`. `AgentPrompts` loads those files and appends runtime facts; it contains no alternate behavioral prompt. Native Codex and the direct harness share this text. `JSONValue` is their neutral JSON representation; Codex RPC packet types remain in `CodexPacket.swift`. See [instruction assembly](agent/OKO_INSTRUCTIONS.md).

## Reliability rules
- Only one app-owned microphone recording session active at a time.
- Request/scene/thread ownership must be stable across async callbacks.
- Stale model/tool/transcription events cannot overwrite a newer user interaction.
- Stop speech without assuming an agent turn has been cancelled.
- After a crash, permission denial, network error or interrupted turn, UI returns to usable state.
- Screenshots are ephemeral by default, deleted after a bounded retention window.
- Future UI actions need permissions, session+PID+window+element targeting, freshness checks and verified postconditions.

## Future live voice
Voice transport is not agent logic. LiveKit can later own VAD, turn detection, WebRTC and interruptions, while a LangGraph adapter or custom agent bridge owns reasoning/tools. Adding LiveKit must not require rewriting the scene manager or native UI.

## Current verification boundary

On `codex/cua-native-runtime`, both model runtimes use the native computer-use bridge. `Sources/Agent/ComputerUseTools` owns provider schemas, the shared [API reference](cua/API.md), aliases and model text/image results. `ComputerUseBridge` lazily owns one script session per user turn; `ComputerUseScriptSession` owns JavaScriptCore execution and `ComputerUseOperations` owns handles, observations and access checks. Oko launches the signed `OkoScriptHost` and pinned `cua-driver mcp --direct` children from its bundle. Stop fences input synchronously; replacement waits for confirmed cleanup. The delivery contract is background only. Legacy Node code remains for slice 6 removal, with its old bridge under tests only. See the [plan and qualification limits](cua/PLAN.md) and [signed evidence](INTEGRATION_TESTING.md#slice-5-model-tools).

Native command execution now defaults to resource permissions. Its filesystem/network profile does not wrap Swift dynamic tools or MCP operations. Native computer use has its own application-grant checks. Website enforcement, hostile detached-process revocation and signed native bypass acceptance remain pending; this source milestone is not a claim of complete Mac isolation.

Current notch/panel source, fixture and signed-app evidence are separated in [NOTCH_PANEL.md](ui/NOTCH_PANEL.md). Reducer/native-host passes do not establish real notch hover, menu collisions, Spaces/full-screen, global shortcut focus or hardware voice interruption. Historical slash-freeze fixtures do not establish the reported installed-app failure's cause or resolution.

## Codex and chat identity

Codex uses an app-owned home and ChatGPT sign-in. The app reads its native catalog for model and reasoning choices. Settings and the composer use the same selection owner in AppCoordinator. Chat UUIDs, Codex thread IDs and workspace boundaries are independent of the model. An idle change retires the previous worker through permission cleanup and prepares the same thread with the new selection. Rejected preparation or context is reported without replay. See [model selection](agent/CODEX_MODELS.md).
