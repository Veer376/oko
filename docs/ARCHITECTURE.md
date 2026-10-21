# System architecture — working baseline

## One native app, logical boundaries

Native Swift app (one process):

- Interaction-scoped floating pill: recording/playback status and pointer tracking, independent of expanded content visibility. An eight-second idle deadline pauses during work or compact hover/previews.
- One conversation presentation owner: hidden, compact or expanded state with mutually exclusive native windows. Compact content is fixed beside the pill while approached/hovered and dismisses on intentional pointer exit; explicit expansion adds history/composition and focuses its composer. Control–Shift–P toggles the remembered location. See [SIDE_PANEL.md](SIDE_PANEL.md).
- Interaction coordinator: allocates interaction ID, manages request lifecycle, rejects stale callbacks.
- Hotkey / audio input: one recording session at a time; explicit PTT begin/end.
- Window context (implemented stage 1): invocation selects an external window; its capture lease passes through recording-ID binding into the submission queue. AX context and URL extraction remain proposals. See [SCENE_CAPTURE.md](SCENE_CAPTURE.md).
- STT/TTS providers: independent input/output transports, with playback stopped separately from agent cancellation.
- Conversation coordinator: one selected chat/workspace, indexed ordinary Companion-created chats, accepted-input ownership, queue and ordered item/turn timeline; history is read from Codex persistence using metadata-only reads and paged turn/item hydration. Thread resume excludes stored turns; historical tools are never replayed.
- Agent client: stream request/response events from replaceable runtime implementation.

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

Every voice press fixes the external source before UI changes. Invocation context supplies bounded AX focused-field/selection evidence and a saved screenshot path; independent acquisition outcomes and timestamps remain explicit. `/screenshot` retains actual `localImage` inputs. Capture is asynchronous, so binding does not establish exact content at shortcut-down. See [invocation context](WINDOW_CONTEXT.md).

Opening the composer captures nothing. Explicit context actions produce draft-owned evidence attachments; explicit screenshots retain their image leases. Send freezes the displayed inputs. Voice begun with the expanded composer open binds its draft and combines typed text with final transcription. Draft screenshots remain distinct from the recording-bound semantic context; all leases transfer once to accepted-input ownership. Imports already in progress may finish in that draft, with automatic submission waiting for preparation. Empty/cancelled/failed transcription preserves the original draft. Presentation changes cannot redirect the recording's result.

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

The computer-control skill now calls a forwarding CLI and an authenticated Unix socket into the signed application. `ComputerControlService` owns run leases, serialized mutation and recovery records; `NativeComputerControl` owns native observations/actions. Accepted submissions retain foreground policy; Stop/reset/terminal turns revoke the run. Coordinate grounding and private routing have separate gates. Source implementation does not establish native coverage. See [COMPUTER_CONTROL.md](COMPUTER_CONTROL.md).

The 14 October compact/expanded and voice/composer increment needs focused/integration/build verification and signed acceptance. The reported slash freeze needs isolated reproduction, main-thread stacks and bounded callback/layout timings before a causal claim. Earlier build results do not establish its resolution. See [SIDE_PANEL.md](SIDE_PANEL.md) and [INTEGRATION_TESTING.md](INTEGRATION_TESTING.md).
