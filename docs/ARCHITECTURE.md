# System architecture — working baseline

## One native app, logical boundaries

Native Swift app (one process):

- Versioned `MVCIslandCore/UI` owns only notch/notchless presentation, pointer observation, native surfaces and cancellable event/hover timers. Immutable activity snapshots derive from the existing voice/agent/speech owners; host callbacks open conversation or Stop.
- `SidePanelController` owns the sole resizable conversation window, its remembered frame and persistent hosted editor. Settings is a sheet on that same panel. There is no compact conversation or pill window. Control–Space toggles the panel; voice leaves it untouched. See [NOTCH_PANEL.md](NOTCH_PANEL.md).
- Interaction coordinator: allocates interaction ID, manages request lifecycle, rejects stale callbacks.
- Hotkey / audio input: one recording session at a time; explicit PTT begin/end.
- Window context: invocation freezes an external source; bounded AX focused-field/selection evidence and artifact paths pass through recording-ID binding into the submission queue. Explicit screenshots are separate image inputs. See [SCENE_CAPTURE.md](SCENE_CAPTURE.md).
- STT/TTS providers: independent input/output transports, with playback stopped separately from agent cancellation.
- Conversation coordinator: one selected chat/workspace, indexed ordinary Companion-created chats, accepted-input ownership, queue and ordered item/turn timeline; history is read from Codex persistence using metadata-only reads and paged turn/item hydration. Thread resume excludes stored turns; historical tools are never replayed.
- Agent client: stream request/response events from replaceable runtime implementation.
- Resource permissions: one Companion registry owns file/folder/network grants and pending consent. The native command worker receives an effective conversation profile; retirement checks managed terminal cleanup before replacing its authority. See [implementation and limits](PERMISSIONS_IMPLEMENTATION.md).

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

Every voice press fixes the external source before UI changes. Invocation context supplies bounded AX focused-field/selection evidence and a saved screenshot path; independent acquisition outcomes and timestamps remain explicit. `/screenshot` retains actual `localImage` inputs. Capture is asynchronous, so binding does not establish exact content at shortcut-down. See [invocation context](WINDOW_CONTEXT.md).

Opening the composer captures nothing. Explicit context actions produce draft-owned evidence attachments; explicit screenshots retain their image leases. Send freezes the displayed inputs. Voice begun with the conversation composer visible binds its draft (Settings preserves the hidden draft and submits separately) and combines typed text with final transcription. Draft screenshots remain distinct from the recording-bound semantic context; all leases transfer once to accepted-input ownership. Imports already in progress may finish in that draft, with automatic submission waiting for preparation. Empty/cancelled/failed transcription preserves the original draft. Presentation changes cannot redirect the recording's result.

Staged immutable images are native inputs; generic files/video are local tool references. Skills apply only to the next accepted message. Submission identity, origin, chat, workspace and assets stay fixed through queueing. The coordinator owns timeline/queue; views own presentation. Tool payloads retain arguments/results, file changes and turn timing without deduplicating executions.

New conversation uses Scratch; workspace selection is disabled as Coming soon. Ordinary history reopens indexed chats without replaying work and retains their original folders. Drafts remain per-chat in memory; Codex owns full transcripts. The metadata index ignores old relationship fields and preserves every indexed chat. Human-message editing and fork/version APIs are removed. Work and held queues block navigation; unavailable folders remain explicit errors.

The native media boundary handles image previews and explicitly played video. Video attachments are file references, not model video ingestion. Skills use native workspace/global discovery; `~/.agents/AGENTS.md` bridging remains deferred because native global instructions belong to Codex's own home.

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

Computer use runs through the separately installed MCP backend and signed helper, with accepted-input foreground policy and existing synchronous Stop/cleanup boundaries. Selected apps do not define command/filesystem permissions. See [COMPUTER_USE_MCP.md](COMPUTER_USE_MCP.md).

Native command execution now defaults to resource permissions. Its filesystem/network profile does not wrap Swift dynamic tools or MCP operations. App/website enforcement, hostile detached-process revocation and signed native bypass acceptance remain pending; this source milestone is not a claim of complete Mac isolation.

Current notch/panel source, fixture and signed-app evidence are separated in [NOTCH_PANEL.md](NOTCH_PANEL.md). Reducer/native-host passes do not establish real notch hover, menu collisions, Spaces/full-screen, global shortcut focus or hardware voice interruption. Historical slash-freeze fixtures do not establish the reported installed-app failure's cause or resolution.

## API connections and chat identity

Named Responses endpoints are configured in Developer settings. APIConnectionStore owns versioned nonsecret settings, Keychain credentials and explicit discovery; each execution receives an immutable snapshot. Codex remains the replaceable runtime adapter, using environment-backed provider credentials. Chat UUIDs, Codex thread IDs and workspace boundaries are independent of model selection. Changing providers retires preparation/workers through existing permission cleanup and resumes the same thread; missing endpoints and rejected context remain visible without fallback or replay. See [API Connections](API_CONNECTIONS.md) and [model selection](CODEX_MODELS.md).

The composer projects model and thinking choices from AppCoordinator into SidePanelPresentation. Slash actions call the same selection owner as Settings. Per-connection/model thinking preferences override immutable execution settings without modifying saved provider capabilities. The provider registry offers OpenAI, Groq and Custom Responses connections. CodexTransport owns a generation-fenced GroqResponsesBridge that normalizes unsupported optional fields and forwards bounded streams without moving tool/permission ownership. Gemini remains deferred in the [provider design](PROVIDER_CONNECTIONS_DESIGN.md).
