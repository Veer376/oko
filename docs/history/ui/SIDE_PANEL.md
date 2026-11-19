# Historical Paper & Ink conversation presentation

This document records the 15 October 2026 compact/expanded implementation. It is superseded by [the current notch and single-panel contract](../../ui/NOTCH_PANEL.md). The former pill, compact conversation, serif styling and Expand/Collapse behavior are removed. Historical test counts and native acceptance below describe their recorded builds only; retained conversation/input behavior is documented at its current owners and in the new contract.

## User behavior

One presentation owner selects hidden, compact or expanded content. The pill has an independent interaction lifetime: hidden until invoked, visible during recording/transcription/queued work/narration, then dismissed after eight idle seconds. Ordinary pointer movement does not restart or revive it. Control–Shift–P toggles visibility at the last explicitly selected location, defaulting to compact; the preferred location persists across launches. Expand moves content into the right panel, Collapse returns it beside the pill, and Close hides content without stopping work, speech or discarding the draft. Native windows remain stable and mutually exclusive.

Voice invocation opens compact content if hidden. If the right panel is already open it stays open. Automatic voice presentation preserves the external application's focus; explicitly opening the expanded panel focuses the composer. The 168-point compact card stays fixed while the pointer approaches or reads it. A protected approach corridor and 28-point jitter threshold let the pointer reach the card. After entry, leaving its 12-point margin for 150 ms dismisses it; returning cancels dismissal. Selection drags and open previews suspend dismissal. Hover/previews pause idle expiry and leaving restarts an eight-second grace. Idle expiry hides both compact content and pill; the expanded panel stays open. After dismissal the pill resumes pointer tracking, and later streaming updates cannot reopen the card. Opening or closing content during recording does not change that recording's draft or context binding.

The right panel starts at 440 points, resizes between 360 and 640 points, remembers width, and fits inside the selected external window's display. It does not resize that application or follow its window; display changes re-clamp placement. The composer uses Enter to send and Shift–Enter for a newline. Marked IME text must finish composition before submission.

Both presentations share Markdown, links, media, copying and speech controls. The last assistant response per turn shows total Codex duration beside Copy/Speak, including answer-only turns. Worked uses the same total. Server duration takes precedence; the local fallback measures monotonic input-dispatch-to-terminal time, excluding queue wait, capture and transcription. Terminal time freezes, authoritative payloads reconcile it, and missing historical timing is omitted. Subsecond durations display `<1s`. The expanded panel adds history, composition and detailed tool activity. User cards and final assistant Markdown remain outside per-turn Working / Worked sections. Commentary, provider-exposed reasoning summaries and tools remain chronological within them; private reasoning is not synthesized. Working appears only for meaningful tools/commentary/provider-exposed reasoning, starts expanded and collapses on successful completion. Answer-only turns use a neutral busy indicator and do not synthesize Worked. Standalone errors/interrupted status remain visible. Meaningful errors and interrupted/failed status remain visible; empty bookkeeping is suppressed.

Each command appears once and starts collapsed. Expansion shows supplied arguments, working directory, output, exit/duration information and recorded file diffs. Adjacent tools of the same supplied family become a plural collapsed group when a second call arrives; commentary or another family ends it. Identical commands remain distinct executions. Disclosure choices survive streaming. File diffs describe the recorded turn, not a complete current Git diff.

Reading earlier content suspends following and exposes Jump to latest. Native live-scroll notifications distinguish user movement from stream-driven layout growth. Routine actions use icons with tooltips and accessibility labels. Meaningful folder/status/action text remains; repeated message-role labels and the wordmark are absent. Stop, Force stop, Resume and Clear preserve existing queue semantics.

## Design and rendering

`Sources/SidePanel/` owns native presentation and Paper & Ink tokens, not the Codex process or JSON-RPC parsing. Tokens cover colors, system-sans/Iowan-serif/monospace typography, spacing, dimensions, radii, borders, shadows, focus and motion. Dark appearance, Increase Contrast and Reduce Motion use this boundary. Default entrance movement is 220 ms and disabled under Reduce Motion. Compact Expand/Close overlay the card’s top-right corner without reserving a header row or reducing scrollable height. They are floating glass icon controls, with material, tint, boundary, shadow, geometry and interaction/focus tokens. Reduce Transparency uses an opaque surface; Increase Contrast strengthens boundaries. Expand opens the right panel, not native fullscreen.

MarkdownUI is exactly pinned to 2.4.1 with transitive revisions locked in Package.resolved. It is in maintenance mode. Its renderer remains confined to presentation; strict Swift 6 concurrency stays enabled. Completed parsed messages are cached; active publication coalesces at 75 ms and terminal events flush immediately. These policies are not measured performance evidence.

Markdown supports native selection and copying messages/code. Error text also renders clickable bare URLs, including the exact usage-limit error. Relative links resolve against their original chat workspace. Selection spanning independently rendered Markdown blocks is not guaranteed. Unavailable/expired images show an explicit failure state. Links use native URL handling; Markdown is not executable HTML. Embedded local/HTTP(S) image and recognizable movie links can render native previews. Video requires explicit Play, stops when its preview disappears, and exposes failures. Generic files and attached videos remain local tool references, not native model uploads or video analysis.

## Inputs, voice and ownership

Opening a composer captures nothing. `/context` stages focused-field evidence plus an available window screenshot; `/screenshot` stages a separate screenshot before Send. Compact thumbnail/file chips expand to show source, capture time, the exact image and Refresh/Remove/full-preview controls. Typed Send uses those displayed inputs without recapturing. Follow-ups and hide/reopen do not automatically reuse or create screenshots.

Each voice invocation selects its external window at shortcut press before presentation changes. Capture remains asynchronous and independent of microphone startup. If the right-panel composer was open at press, its draft is bound to that recording: existing typed text remains and live transcription appears on the next line with listening/finalizing state. Text mutation is disabled during the invocation.

After release and authoritative final transcription, the voice submission combines typed text, a newline when needed, and final transcription. It includes bound draft attachments/skills and the recording's screenshot. Explicit draft screenshots stay separate; voice capture never silently replaces them. Empty/cancelled/failed transcription sends nothing and preserves the original draft. Capture failure remains explicit unavailable evidence and does not suppress otherwise valid speech.

Already-started imports may finish in the bound draft; automatic submission waits for preparation. Import errors retain combined text, successful attachments/skills and the recording screenshot as removable recovered context. Picker cancellation adds nothing and permits valid speech to continue. Opening, closing or expanding during recording cannot redirect the result to another draft. Submission identity, immutable voice/composer origin, chat, workspace, skills and all input leases freeze when accepted. The coordinator then owns them through queueing.

Image/file selection, drops and pasted images stage app-owned immutable copies. Images become native `localImage` inputs; other files are local path references. Attachment-only messages are valid; empty submissions are rejected. `/image` and `/file` use the same import actions. Slash selection also attaches enabled skills from native `skills/list`, including `~/.agents/skills`, for the next accepted message only. Same-name skills show source/path; unavailable or disabled selections produce errors. No global instruction file is copied or rewritten; `~/.agents/AGENTS.md` bridging remains deferred.

```text
explicit draft screenshots + staged files + selected skills ---+
recording-bound screenshot + final voice transcription --------+-> frozen submission -> queue -> Codex
composer owns unsent inputs; coordinator owns accepted inputs
```

Refresh/remove/clear dispose only owned inputs. Draft/import tokens reject callbacks from older drafts. Submitted inputs use the existing opportunistic 24-hour creation-based retention policy; draft/queued assets stay protected. Missing historical previews show unavailable state and are never recaptured automatically. History associates each captured-window metadata block with its immediately following image, keeping every source/time label distinct. Drafts and unsent queues remain memory-only across relaunch.

## Conversation and speech

The coordinator owns selection, ordered timeline, queue and the latest-answer projection. Client events retain connection/thread/turn/item identity. Authoritative completion reconciles deltas; a final text item alone does not establish terminal success. Commentary remains separate from spoken final answers.

History uses `thread/read` with `includeTurns: true`; opening does not start/resume a turn or replay work. Historical and active items merge by identity. The history menu reopens Companion-created chats; New conversation uses Scratch. On startup, a saved non-Scratch selection is replaced by the most recently updated Scratch chat, or a new Scratch chat if none exists. This changes selection only; historical threads and their workspace bindings remain intact. A saved Scratch selection is retained. The workspace entry displays the actual folder with disabled Coming soon selection. Existing chats retain their folders and relative-link bindings. Missing historical folders produce errors rather than silently switching to Scratch. Work and held queues block chat changes; Resume or Clear resolves held work first.

The `companionCodexConversations.v2` metadata index stores ordinary chat selection, runtime home, workspace, preview and timestamp. The old single record migrates without changing its thread/home; old extra relationship fields are ignored and all indexed chats survive as ordinary history. Human-message editing and client fork/version behavior are removed. Codex still owns full transcripts; no transcript/file deletion follows from this migration.

Voice-origin requests speak automatically through the existing streaming speech path. Composer-origin requests stay silent until Speak is clicked. Narration belongs to immutable submission identity through queueing; changing presentation cannot change its policy. A new voice hold cancels narration and suppresses superseded speech callbacks. Recording blocks automatic playback. Manual Speak replaces the current target; Stop, new chat and chat navigation cancel playback. Hiding preserves it. The speaking pill animation represents actual playback.

## Slash-menu diagnosis

The reported `/` freeze requires an isolated native-editor reproduction with `/`, subsequent letters and a large skill catalog. Record main-thread stacks and bounded layout/callback timings before assigning a cause. Keep the menu height bounded, rows lazy, result identities stable, and editor-height publication conditional on actual height changes. Skill discovery stays outside keystroke filtering. These implementation changes alone are not proof of the failure's cause or signed-app resolution.

Baseline hosted-native testing with 1,000 skills, `/fix` typing and deletion completed without a hang: the editor exercise took 2,179 ms; XCTest took 2.332 s (`/private/tmp/companion-slash-baseline/test.log`). The reported signed-app freeze therefore remains causally unresolved.

If isolated reproduction is inconclusive, use bounded counts/dimensions/timings without typed content for a targeted signed-app capture. Track evidence and unresolved acceptance in `notes.md`.

## Verification and native acceptance

Historical verification for the first panel build (13 October 2026): focused 70 tests, automated integration 112 tests, full suite 271 tests with four opt-in hardware/live skips and zero failures. Debug/Release builds passed. Logs: `/private/tmp/companion-panel-focused.log`, `/private/tmp/companion-panel-integration.log`, `/private/tmp/companion-panel-all.log`, `/private/tmp/companion-panel-debug.log`, `/private/tmp/companion-panel-release.log`.

Historical verification for the minimal-control build (13 October 2026): focused 88 tests, automated integration 143 tests, full suite 302 tests with four opt-in skips and zero failures; standalone unsigned Debug/Release builds passed. Logs: `/private/tmp/companion-panel-next-integration-final.log`, `/private/tmp/companion-panel-next-all-final.log`, `/private/tmp/companion-panel-next-final-Debug.log`, `/private/tmp/companion-panel-next-final-Release.log`. These results do not verify the 14 October presentation/voice changes or the reported slash freeze.

The XCTest host isolates startup from live shortcuts/providers/application defaults. Native geometry/scroll fixtures disable compositor animations after observed stalls; production animation still requires signed acceptance. Earlier hosted preview images in `evaluations/evidence/ui-previews/` use fake content and are historical, not desktop captures or this increment's visual acceptance.

Historical shared-presentation verification (14 October 2026):

- Final automated integration: 172 tests, zero failures (`/private/tmp/companion-unified-integration-final/test.log`). Includes combined voice/typed text, multiple exact image pairs over real fixture stdio, unavailable evidence, recovery, immutable origins, queue/navigation locks and preserved history.
- Full Debug suite: 331 tests, four opt-in microphone/speaker/live-service skips, zero failures (`/private/tmp/companion-unified-all-final/test.log`). Native slash typing/deletion/navigation/selection/Escape/IME and 1,000-skill layout ran under an external watchdog.
- Slash menu now has bounded lazy rows and stable unique identities. Editor height callbacks are deduplicated/revision guarded; marked text remains owned by IME and readonly paste cannot import inputs. Content-free `slashComposerLayoutStarted`/`Ended` diagnostics contain counts, dimensions and timing, at most four observation pairs per second. A watchdog timeout samples only the exact isolated host before terminating it.
- Standalone unsigned Debug build passed (`/private/tmp/companion-unified-Debug.log`). Optimized unsigned Release also passed (`/private/tmp/companion-unified-Release.log`).
- These fixtures do not grant permissions, acquire real screen/microphone input, contact live models, install or relaunch the signed app. The baseline did not reproduce the reported freeze, so no causal fix or signed resolution is claimed.

Current polish verification (15 October 2026): focused 56 tests passed; final automated integration 187 tests passed; full Debug suite 341 tests, four opt-in hardware/live skips, zero failures. Standalone unsigned Debug and optimized Release passed (`/private/tmp/companion-polish-Debug.log`, `/private/tmp/companion-polish-Release.log`). Existing diagnostic Codable/AppIntents metadata warnings remain. Fixture logs: `/private/tmp/companion-polish-focused/test.log`, `/private/tmp/companion-polish-integration-final/test.log`. Full-suite log: `/private/tmp/companion-polish-all/test.log`. The hosted 168-point compact bitmap was inspected at `/private/tmp/companion-polish-compact.png`. Native hosted rendering uses fake content, not screen acquisition; actual glass appearance and pointer/idle behavior still require signed acceptance.

Signed-app acceptance remains separate:

- Toggle repeatedly, Expand/Collapse/Close and relaunch. Verify remembered location, one content surface, stable windows and an independently timed pill. Reach the compact card without chasing it; verify hover, 12-point exit margin/150 ms grace, selection drags, preview protection, and dismissal on movement away. Verify eight-second idle expiry and no revival from pointer motion or late streaming; expanded stays open.
- Invoke voice while hidden or expanded. Automatic presentation preserves external focus; explicit expansion focuses composition. Check IME, typing, external-app interaction and multi-display/Spaces placement.
- Confirm opening captures nothing. Explicitly add/refresh/remove screenshots and inspect exact source/time/image previews. Voice over a different window must retain both explicit and recording-bound screenshots.
- Start voice with typed text, attachments and skills in the expanded composer. Check live transcription, final combined text, delayed imports, capture/import failure, silence/cancellation and presentation changes during recording. No unrelated draft is consumed.
- Queue typed and voice inputs. Check origin-bound automatic/manual speech, recording suppression, Stop/Force stop, held queue Resume/Clear and rejected obsolete speech callbacks. Hiding must preserve work, draft and speech.
- Type `/`, letters, deletion, arrows, selection and Escape; repeat with IME and a large skill catalog under an external timeout. On a hang capture the main-thread stack before killing only the test fixture.
- New chat uses Scratch; workspace selection is disabled. Reopen historical folder-bound chats, verify relative links and truthful missing-folder errors. Confirm no editing/version controls remain and previous chats/files survive migration.
- Exercise streaming Markdown, identical command runs, chronological grouping, expanded output/diffs, Copy, scroll-follow, exact usage-limit links, unavailable images and manual video failures. Answer-only turns have no Worked section; final response controls show total time. Inspect the shorter card and glass controls under dark appearance, Reduce Transparency, Increase Contrast and keyboard/VoiceOver focus.
- Check file/paste/drop staging against edited originals, next-message skill clearing, expired history previews, dark appearance, Increase Contrast and Reduce Motion. Profile before asserting performance.

Video analysis, workspace selection, explicit global-instruction bridging, conversation search, approval UI, multiple agents and richer screen context remain pending in `notes.md`.

Latency update (October 15): first nonempty answer text publishes immediately; later timeline/delta updates retain 75 ms coalescing. Metadata preparation starts on panel open and shortcut press. See [CODEX_LATENCY.md](../../agent/CODEX_LATENCY.md) for measurement and acceptance limits.

Model selection lives in the menu bar. Chats are scoped to the selected provider/model; switching restores that model's Scratch chat and draft without moving another model's history. See [Codex model selection](../../agent/CODEX_MODELS.md).

Computer use now uses the separate MCP helper. Foreground activation is part of enabled requests; the old one-turn foreground and experimental routing switches are removed. See [COMPUTER_USE_MCP.md](../../computer-use/COMPUTER_USE_MCP.md).

## Invocation context (21 October 2026)

`/context` and automatic voice context send the previewed field/selection JSON and window image pixels when available. The image uses the same native input as `/screenshot`; history keeps one chip for the context bundle. Opening the composer captures nothing. See [WINDOW_CONTEXT.md](../../context/WINDOW_CONTEXT.md) for limits, permissions and ownership.
