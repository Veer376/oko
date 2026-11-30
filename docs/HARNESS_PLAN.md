# Oko harness: build plan

November 17, 2026. Step 1 passes on three recorded streams. Step 0 completed 180 measured samples and 36 warm-ups. The short/image native-to-replay median first-answer gap was 3.315 s (3.124 s with similar cache-hit rates), provisionally case 1; unequal request sizes and unobserved native transport limit attribution. See the [report](../evaluations/harness-latency-2026-11-16/REPORT.md) for the measurements and sign-in findings. The step 2 turn loop and step 3 command sandbox are implemented; step 4 connects sandboxed commands and step 5 adds resource consent behind the Debug launch flag. Codex remains the default. Physical voice/Stop acceptance on the signed build is pending. Aryaveer authorized an independent Sign in with ChatGPT flow for local testing. Distribution eligibility remains a separate decision.

## Goal

Replace Codex App Server with a small agent runtime written in Swift inside the app, so the wait before the first spoken word drops. Codex stays in the build and stays the default until step 8 says otherwise.

The reason is one measurement reported by Aryaveer on 2026-11-16: calling the model directly, without Codex, cut the wait by 3.77 s (72%) across three prompts. That test is not in the repository, so step 0 repeats it under fair conditions before more is built on it.

## Scope of the first version

| In | Out, until a real need shows up |
| --- | --- |
| One chat and one work folder | Multiple chats, chat list, per-chat folders |
| Streaming answers, Stop | Steering a running turn (planned as step 9) |
| Screenshots as model input, local skills | Plugin/MCP skill discovery |
| `exec_command`, sandboxed | `apply_patch` and other file tools |
| Hosted `web_search`, source links | Hosted image generation on the ChatGPT sign-in route |
| Permission requests through the existing consent UI | MCP servers |
| Ask-the-user tool | Compaction |
| Existing computer-use tools | Model picker, rate-limit display |
| Transcript saved to disk, reloaded at launch | Carrying over chats stored by Codex |

**One chat needs a reset.** With compaction out, a single chat grows until requests get slow and then fail at the context limit. "New chat" therefore stays: it archives the transcript file and starts empty. This is the only chat management in the first version.

## Where it plugs in

Traced on 2026-11-16. Recheck before each step.

- **Seam.** `CodexRunning` in [CodexAppServer.swift](../Sources/Agent/CodexAppServer.swift) is the Swift-facing protocol. `CodexAgentCoordinator` builds its worker through `makeWorker`. The harness is a second type conforming to `CodexRunning`, chosen there by a flag.
- **Events.** The UI reads `CodexClientEvent`. Its `.item` case carries Codex-shaped JSON that `CodexTimelineProjection` turns into timeline rows. The harness emits the same shapes for messages and commands. This is a known debt against the "Keep Codex replaceable" rule; it is cheaper than changing every reader now.
- **Tools.** Computer-use tools are already `CodexDynamicTool` values with a Swift `invoke` closure, so they become plain function tools without change.
- **Consent.** Both runtimes use Oko's `ResourcePermissionStore` and existing request card. The harness holds `exec_command` for resource consent before launch; Codex's native request and response translation stays inside `Sources/Agent`.
- **Work folder.** `CodexRuntimeSettings.scratch` is already the default working directory and already writable in the permission profile. The harness reuses it. No new folder logic is needed.
- **Environment.** `CodexRuntimeSettings.environment` already strips provider keys and sets `PATH` and `TMPDIR`. The command runner reuses that list.
- **Sandbox.** `/usr/bin/sandbox-exec` is present on this Mac. `CodexRuntimeSettings` already computes which paths are read, write or denied; the same data drives the sandbox profile.

New code goes in `Sources/Agent/Harness/`. Check `project.yml` picks the folder up.

### Hosted tools and skills (November 17 extension)

`Harness/Tools/HarnessTools.swift` owns the request's tool list. `Tools/ExecCommand/` owns local argument validation, consent and result formatting; `Harness/Execution/` owns process lifetime and sandboxing. OpenAI executes hosted `web_search`: the parser emits typed search progress and completed items, which the agent boundary maps to the existing search icon, activity status and detail rows. Hosted searches never enter the shell dispatcher or receive fabricated function results. Completed raw search/message items remain in model history. Citation URLs are clickable in panel/notch answer text and separate from speech.

`Agent/Skills/SkillCatalog.swift` provides the existing slash picker with user `~/.agents/skills` and workspace `.agents/skills` metadata, walking to the nearest repository root. The current app uses Scratch as its workspace; attached resource folders are not automatically treated as project roots. A per-turn snapshot keeps instructions stable across command continuations. Explicit picker selections or unambiguous `$skill-name` mentions include the selected body in the user input. Other matching skills expose metadata only; the model reads their instructions/references using `exec_command` and the existing resource-consent boundary. No `read_skill` tool or implicit filesystem/network grant is added.

The catalog handles scalar frontmatter and block descriptions plus `policy.allow_implicit_invocation` in `agents/openai.yaml`. Explicit-only skills stay in the picker. Same-name skills remain separate by path; ambiguous text mentions require a picker selection. Invalid, oversized, disabled or symlinked descendant entries are unavailable. Discovery is bounded (256 entries, depth 4, 4096 visited paths per root, 128 KB per body, 4 MB total; model catalog 16 KB). Plugin catalogs, global AGENTS.md, skill-supplied tool installation and full YAML compatibility remain outside this extension.

`exec_command` accepts an optional display-only `title`. The panel and notch show that title alone, falling back to the resolved working-folder name and actual status (for example, `Reports · Running`). The existing tool icon and expanded command/output details remain. Titles never affect execution or permissions; `reason` remains the resource-consent explanation.

**Steering:** `OkoAgentRuntime` accepts mid-turn steering at model-call boundaries ([Step 9](#9-steering-a-running-turn)). A steer cancels an in-flight model stream (dropping its partial output) and rides into the next request; local Mac tools finish before the inbox is drained. Stop cancels the active request/command and preserves undelivered steers as unsent input.

Verification and live eligibility: [hosted tools and skills report](../evaluations/harness-tools-2026-11-17/REPORT.md). Oko must release its credential lock before the separate live runner can test the selected account; fixtures do not establish service eligibility.

## Steps

Each step ends in something that runs and is tested. Do not start a step before the one above it is done.

One exception: steps 0 and 1 are built together. The measurement in step 0 needs a direct model client, so the step 1 client is written first and step 0 uses it. The working brief for both is [HARNESS_STEP_0_1_BRIEF.md](history/agent/HARNESS_STEP_0_1_BRIEF.md). Step 2 still waits for the step 0 result.

### 0. Fair measurement and sign-in route

- Rerun the comparison with the same model, reasoning effort, instructions and tool list on both sides, on a warm connection, for at least ten prompts. Record time to first text and time to finished turn.
- Measure three variants: Codex as the app runs it, a direct call replaying Codex's exact request, and a direct call with the smaller request the harness would send. The first gap is the cost of Codex itself; the second is the cost of the larger request.
- Decide how the harness signs in. The route must be one Oko may ship to other people. Reusing the token Codex stored is acceptable for development only. See decision 19 in [DECISIONS.md](DECISIONS.md).
- Pick the model and reasoning effort for the first version.

**Done when** the numbers are saved under `evaluations/` and the sign-in route is written into DECISIONS.md. **Stop here** if the fair saving is under about one second; then the cause is prompt size or effort, and that can be fixed inside Codex.

### 1. Model client

- Streaming Responses API client over `URLSession`, with a parser for the event stream.
- Typed events: text delta, reasoning item, function call, turn finished, error.
- Sign-in sits behind a small protocol, so the route from step 0 can change without touching the loop.
- Cancelling the Swift task cancels the request.

**Done when** the parser passes on recorded streams (no network in tests), including a stream cut off halfway and an error response.

**Persistent connection (November 18).** Over HTTP, OpenAI checks the Oko sign-in on every request. That costs about 1.5 s before it even reads the request, against 0.16 s for an API key ([measurements](../evaluations/harness-latency-2026-11-18/REPORT.md)). A [Responses WebSocket](https://developers.openai.com/api/docs/guides/websocket-mode) pays that check once, when it opens. With it, the first word of a "Hi!" arrived in a median 1.4 s instead of 3.0 s.

- **Ownership.** `ModelSocket` owns the one socket. `URLSessionModelSocket` is the only code that touches Foundation's WebSocket API.
- **When it opens.** `prepare(conversation:)` runs when the talk key goes down, the panel opens or the model changes. It opens the socket in the background, so the check overlaps speech or typing.
- **One reader per socket.** URLSession processes nothing that arrives, pongs included, unless a `receive()` is pending.
  - The first build read only during a request. Its pings went unanswered, and the socket died about 2 minutes into a quiet spell. A Python client that always reads stayed up for 140 s.
  - Each socket now has one reader that always keeps a receive pending. It hands messages to the request in flight and discards anything between requests.
  - A server close is noticed at once, and the next prepare opens a fresh socket.
- **Checking an open socket.** The prepare hook also pings an open socket, and reopens it if it is dead, while the person speaks.
  - A request whose socket has shown no sign of life for 30 s pings it before use.
  - A ping that takes longer than 5 s counts as dead.
- **Requests.** Each request is sent as `response.create` without `stream`, one at a time.
- **When it closes.**
  - after 10 quiet minutes, with pings every 25 s to keep it alive;
  - 50 minutes after opening (OpenAI's limit is 60);
  - on new credentials, failed authorization, a failure, Stop during a stream, or runtime shutdown.
- **HTTP fallback.** HTTP serves a request whenever the socket cannot, as long as nothing has been delivered yet:
  - the socket is busy or cannot open;
  - the socket refuses or drops the request before `response.created`.

  A failed open or a refusal then rests the socket for two minutes. A reused socket that turns out dead does not: the next prepare opens a fresh one. A drop after `response.created` ends the stream early, as over HTTP; it is never replayed. Header observers, such as the latency benchmark, always use HTTP.
- **Foundation quirk.** `sendPing` can call its handler a second time, with an error, after the connection aborts. Only the first call resumes the ping. Resuming twice crashed a live probe.
- **Diagnostics.** While a request is in flight, `harnessModelConnection` updates the component snapshot. When the call ends, `harnessModelCall` records its chosen connection, including:
  - the transport;
  - whether the socket was reused;
  - how long the request waited for the socket;
  - the fallback reason and the network error code behind it.
- **Open.** The Sign in with ChatGPT inference guide documents only HTTP; the socket working on that route was verified live on November 18. The next slices are the key-down warm-up and continuing with `previous_response_id`, so earlier screenshots are not re-uploaded. Both are planned in [the harness speed plan](oko-harness/SPEED.md).

### 2. Turn loop without tools

- `OkoAgentRuntime: CodexRunning`, one actor that owns turn state: idle, streaming, running a tool, waiting on the user, finished.
- Transcript held in memory. Instructions and the tool list stay byte-identical between requests and history only grows, so prompt caching holds.
- Screenshot sent as image input.
- Emits `CodexClientEvent` so the panel, timeline and speech work unchanged.
- `stop()` cancels the stream and leaves the app ready for the next turn.
- Flag in `makeWorker`, off by default.

**Done when** a spoken question gets a spoken answer in the signed app with the flag on, Stop works mid-answer, and the existing suite passes with the flag off.

**Step-2 baseline:** `OkoAgentRuntime` owns one in-memory chat on the main actor. PNGs are embedded once; a follow-up works even if the original file is gone. Assistant messages and reasoning items are replayed as returned. The panel and speech consume the same events as before: user-facing commentary stays separate from the answer and reasoning is never spoken. Step 2 originally sent an empty tool list and excluded failed/stopped turns from model history. Step 4 below replaces those restrictions with command tools and completed-command checkpoints. New chat and quitting still discard harness history; neither changes the saved Codex chat index.

**Host-action reporting (November 19).** `HarnessTurnOutput` now reports `oko` fences through the same `CodexClientEvent.block` path as Codex: opened and finished stages carry the turn, message, position, source and intact body. Completion reports blocks missing from the stream without repeating a streamed position. Completed timeline items retain drafts for Copy; blocks stay out of visible answer text and speech, and a block-only answer is valid. The existing coordinator gates commentary, unterminated blocks and stopped turns before dispatch. This fixes delivery when a model emits a block; the harness also lists `insert_here` in its runtime context now, as Codex mode does; both read `AgentPrompts.hostActions`. Offline coverage lives in `Tests/Agent/Harness/HarnessBlockTests.swift`, in the existing `OkoAgentRuntimeTests` suite. Signed composer insertion remains a separate acceptance check.

Validation: focused runtime, coordinator, Codex-client and web-search suites passed 125 tests with one opt-in skip. `scripts/test-integration.sh automated` passed 826 Swift tests with 13 opt-in skips and all 63 Python tests; no failures.

The Debug flag `OKO_HARNESS=1` selects the Responses turn loop and Oko-owned Sign in with ChatGPT. The browser flow uses PKCE and a loopback callback, verifies the ID token, and stores each registration separately under `~/Library/Application Support/Oko/Harness/accounts.json` with owner-only permissions. Refresh is serialized within the app and an exclusive file lock prevents competing processes. The account catalog selects the preferred available model, or the first visible model, before inference through `https://api.openai.com/v1/responses`. Account changes stop work and start a new in-memory chat. There is no local-model fallback or borrowing of Codex credentials. See the [acceptance boundary](INTEGRATION_TESTING.md#step-2-harness-voice-and-stop).

### 3. Command runner and sandbox, with no model attached

Built and tested alone, so the model never gets an unsandboxed shell.

- The working brief is [HARNESS_STEP_3_BRIEF.md](history/agent/HARNESS_STEP_3_BRIEF.md).
- Runs one command with `posix_spawn` in its own process group: stdin from `/dev/null`, timeout, output capped to head and tail, working directory set to the work folder. Foundation's `Process` cannot set the process group.
- Stop sends SIGTERM to the group, then SIGKILL.
- Generates a sandbox profile per command: writes only to the work folder and granted folders, protected paths denied, network off unless granted.

**Done when** tests show: a write inside the work folder succeeds; a write outside fails; a network call fails without a grant; a command that spawns children is fully killed on Stop; timeout and output cap hold.

**Status (2026-11-17):** Implemented on `codex/custom-harness`, initially verified standalone and now connected by step 4. At step 3, all 30 real sandbox/runner tests passed ten consecutive times outside the enclosing agent sandbox; focused permission regression tests and automated integration passed (759 Swift passed, 11 existing opt-in skips; 63 Python passed). [Report and limits](../evaluations/harness-step-3-2026-11-17/REPORT.md). Escaped process groups remain sandboxed but are outside group Stop's cleanup guarantee.

### 4. `exec_command` in the loop

- Tool name, schema and description come from Codex's one-shot `exec_command` at the pinned version (0.157.0); login, sessions and escalation fields are not exposed. The earlier `execute_command` spelling was corrected after reading the source.
- The loop runs function calls and sends results back. Every call gets a result before the next request, even if the result is "interrupted by user".
- Commands appear in the timeline as they do today.
- Instructions name the work folder and say there is no `apply_patch`.

**Done when** a chosen subset of `evaluations/agent-lab/task-bank` that needs only shell access passes with the flag on.

**Implementation (2026-11-17):** The custom harness advertises one command tool, waits for a complete response before dispatch, executes batches sequentially and sends matching tool results back to OpenAI. Command exchanges survive Stop or a failed continuation in the in-memory transcript; incomplete assistant responses do not. Stop preserves command output, closes unstarted calls and sends no automatic continuation. Defaults are 10 seconds/10,000 approximate output tokens, bounded by 120 seconds/1 MiB capture per stream and 32 calls per turn. This extends step 2's original tool-free behavior. [Step 4 verification and limits](../evaluations/harness-step-4-2026-11-17/REPORT.md).

**Live acceptance:** Shell adaptations of TASK-028, TASK-031 and TASK-035 passed against OpenAI Responses using Oko-owned authorization and independent file/content oracles. These are not passes of the original CUA workflows. macOS command compatibility and sandbox helper denials required model recovery; the report retains those results. No permission grants or installed-app changes were made.

### 5. Permissions

- `exec_command` accepts optional `resources: {read: [absolute paths], write: [absolute paths], network: true}` and `reason`. Oko holds that command for the existing Not now / This chat / Always card, showing only missing access. The timeout starts after consent.
- Every command inherits current chat and Always grants. Files are exact grants, folders include descendants, and network means Internet and local network. Write means read and edit, including deletion. Protected resources stay protected beneath a broader grant.
- Decline returns a matching non-execution tool result and closes remaining calls from that response so the model can replan. No blocklist is created. Expiry, technical failure and interruption remain distinct. Already-started commands are never automatically replayed.
- The store uses Oko types; native Codex translation stays at the agent boundary. New Chat excludes prior chat grants; quitting discards them. Always grants persist. Stop rejects late consent, and revocation fences launch and stops the managed process group before more work is admitted.

**Done when** a task that needs a folder outside the work folder asks once, proceeds after "allow", and continues politely after "not now"; a stale or cancelled request grants nothing.

**Implementation (2026-11-17):** Connected behind `OKO_HARNESS=1`. Production parser/turn-loop tests drive the real grant store and Seatbelt runner, including exact-file isolation, shared consent, Stop/revocation races and recovery. Signed-app consent acceptance is separate; see [Step 5 evidence](../evaluations/harness-step-5-2026-11-17/REPORT.md). No separate permission function is advertised.

### 6. Ask tool and computer-use tools

- Ask tool: a function tool that pauses the loop and resumes with the answer, through the existing `questionRequest` path.
- Register the computer-use tools from slice 5 of the [computer-use plan](cua/PLAN.md), not today's Node-backed tools, which cannot run because the installed driver is gone. Honour `setComputerControlPolicy` and `revokeComputerControl`. The ask tool does not wait for this.

**Done when** the ask flow and one computer-use task work end to end in the signed app.

**Computer-use implementation, 2026-11-18 (`codex/cua-native-runtime`):** the harness registers `cua_repl_js` and reset through the shared native adapter, includes image outputs in model continuation, and obeys turn policy, Stop and cleanup fencing. Automated integration and signed live-model TextEdit/Stop/recovery acceptance pass. Aryaveer also confirmed a successful real spoken request to focus and enter text in the Codex composer. The ask-tool portion of this step is unchanged. See [slice 5 evidence](INTEGRATION_TESTING.md#slice-5-model-tools).

### 7. Saving, New chat and interruption

- One append-only transcript file; reloaded at launch; `readHistory` served from it.
- New chat archives the file and starts empty.
- On load, any tool call without a result is closed as interrupted.
- Walk Stop through each state: mid-answer, mid-command, waiting on consent, waiting on an answer. Each must leave the app usable.

**Done when** quitting and relaunching mid-chat continues the chat, and the four Stop cases have tests.

### 8. Compare and switch

- Run the same task subset and the step 0 prompts on both runtimes. Compare pass rate, time to first text and time to finished turn. The tasks, setups and method are in [the benchmark plan](oko-harness/benchmark/README.md).
- Decide the default. If the harness wins, make it default and keep Codex behind the flag for one release.
- Update [DECISIONS.md](DECISIONS.md) and [ARCHITECTURE.md](ARCHITECTURE.md).

### 9. Steering a running turn

**Status (2026-11-30).** Piece 2 is implemented in `OkoAgentRuntime` and verified offline in `OkoAgentRuntimeTests` (signed-app acceptance pending). Piece 1 (`ModelSocket` request queueing) remains open; after a steered stream cancel, the immediate follow-up request may fall back to HTTP if `ModelSocket` is still unwinding `busy`, or open a fresh socket after `drop()`.

Two pieces, in this order:

1. **The socket queues a second request instead of refusing it.** Today `ModelSocket` sends a request that arrives while another is in flight over HTTP (`busy`). Instead, it holds the second request and sends it on the same socket when the first finishes. Order is kept, and each answer goes back to the request that asked for it. The warm-up in [SPEED.md](oko-harness/SPEED.md) needs this too, so whichever is built first adds it.
2. **The turn takes new messages at its next model call.** `OkoAgentRuntime` implements `steer` by adding the message, with its screenshot, to a queue owned by the running turn.
   - Before each model call, the turn moves queued messages into its history, after any tool results. The model sees them before it chooses its next step.
   - Work on the model's side is cancelled at once (decided 30 Nov). If a request is still streaming, whether the model is thinking, searching the web or writing its answer, the turn cancels that request, drops its partial output and asks again with the queued messages added. Nothing has run on the Mac for that request, because tools run only after a request completes. Without this, Oko would finish and speak an answer to the wrong question.
   - Work on the Mac finishes. A steer never cancels a command or a computer-use step. One that has started finishes, and one the model has already asked for still runs. Only Stop cancels. This settles which pending commands run.
   - A turn does not end with a queued message. A message that arrives after the last request completed makes the turn ask the model once more.
   - Steering uses only "send a request" and "cancel a request", so it works with any provider. OpenAI's own `response.steer` is not used (decided 30 Nov): it exists only on its WebSocket, only for some models, and does nothing extra for tools that run on the Mac.
   - The app shows the message as delivered once the request that carries it is sent. That replaces today's "Direction not confirmed" notice.
   - Stop, sign-out and errors keep queued messages as preserved, unsent input, as the app already does for Codex.

Steering does not depend on the socket. A queued message rides in the next request, over whichever connection that request uses.

Piece 2 can be built before piece 1: a steered turn sends its requests one after another, never two at once.

**Done when** a message sent during a command reaches the model after that command's result, a message sent during an answer or a web search cancels that request and reaches the model in the next one, each exactly once and in order in the signed app, Stop with a queued message leaves it preserved and unsent, and tests cover all of these.

## Rules while building

- Codex behaviour must not change while the flag is off.
- No step gives the model a command tool without the sandbox from step 3.
- Sign-in, credential and permission changes need Aryaveer's specific go-ahead, per [AGENTS.md](../AGENTS.md).
- Cross-component steps (2, 4, 5, 6, 7) run `scripts/test-integration.sh automated`.

## Open questions

1. Sign-in route Oko may ship (step 0).
2. Model and reasoning effort (step 0).
3. Whether timeline events keep Codex's item shapes for good, or get Oko-owned types once the harness is the default.
