# Window screenshots — explicit image attachments

Implemented and installed/relaunched with explicit approval on 12 October 2026; signed-app capture and live-model acceptance pending. The installed executable matches tested staging and retains the previous signing requirement. That stage captured one window per invocation. The current 14 October source contract also keeps explicit composer screenshots separate from a recording-bound screenshot in one submission; its fixture verification passes; signed acceptance remains pending. Accessibility snapshots, selected text, pointer targeting, drawing, recording history and native actions remain subsequent capabilities.

Current source: automatic voice context and `/context` use [invocation context](WINDOW_CONTEXT.md), which sends semantic text and any captured screenshot as image input. A voice request's picture shows the whole display, and the attachment setting named below is gone. `/screenshot` retains its separate image-input behavior. The older installation and acceptance evidence below applies to the original explicit capture path.

## User contract

- **Attach window screenshot to Codex** defaults on. Ordinary capture checks permission without prompting. **Allow Screen Recording…** is the explicit permission-request action.
- Voice invocation selects the frontmost visible standard window of the external foreground application before Companion presents its UI. This is Quartz window-order selection, not an accessibility proof of keyboard focus.
- Opening the right-panel composer captures nothing. Add screenshot or `/screenshot` explicitly selects and previews the external window; Send uses that exact draft lease. Follow-ups do not capture or reuse screenshots automatically. The menu typed-input path retains its invocation capture behavior. While Companion is foreground, selection uses the last activated external application and its current visible windows, never Companion's composer. Without a live external target, context is unavailable.
- Voice begun with the expanded composer open binds its existing draft before presentation changes. Final submission combines typed/final voice text, draft attachments/skills, explicit screenshot context and the recording-bound screenshot. Each scene retains its own source/time; presentation changes cannot redirect the recording or replace a draft image. See [SIDE_PANEL.md](../history/ui/SIDE_PANEL.md).
- The same scene stays attached through transcription and queueing. Switching applications does not substitute another window or create a conversation.
- The screenshot is an actual `localImage` input sent to Codex's configured model provider. The menu shows the latest capture status and the active request's attachment status.
- The attachment toggle affects future automatic invocations. The panel's Add current window is an explicit capture action. Already accepted/queued scenes keep their original evidence; Clear queue discards unsent requests and images.
- Permission denial, changed/closed target, timeout or storage failure produces text-only submission with unavailable-context metadata. No other window or old image is substituted. General text questions still work; screen-dependent answers require the missing evidence.

Selection includes only a standard layer-zero window. Menus, tooltips, separate popovers, other displays and neighboring windows are not automatically included. Exact-window capture excludes Companion's separate overlays.

## Ownership and timing

`SceneTargetTracker` observes external application activation and selects a target using PID, process birth time, bundle identifier, window ID, title and global Quartz bounds. `NativeProcessIdentity` shares the birth-time lookup with computer-use handles, using kernel process information when LaunchServices omits a launch date (for example, login-launched Finder). `SceneCaptureLease` owns one invocation's capture task. `RecordingSceneBinding` associates its lease and trace with an explicit recording ID. A stale/duplicate final transcript cannot take another recording's scene. The agent submission queue takes ownership of all accepted leases. Primary and additional scenes serialize independently as adjacent metadata/localImage pairs; history labels each pair rather than assigning the last scene label to an unrelated image. Unavailable evidence remains explicit for each capture.

```mermaid
flowchart LR
    I[Invocation and target selection] --> L[Capture lease]
    I --> V[Recording and transcription]
    L --> S[PNG and manifest in scratch]
    V --> B[Recording ID matches scene binding]
    B --> Q[Submission queue owns lease]
    Q --> R[Resolve original capture]
    S --> R
    R --> C[Codex text plus metadata and localImage]
```

Capture is asynchronous: microphone startup does not wait for ScreenCaptureKit. Before/after acquisition, the target's process identity, window identity, title and geometry are checked. A changed target is rejected without retry/reselection.

Metadata contains invocation time and screenshot callback completion time (`capturedAt`), not an atomic acquisition timestamp. Content may change inside the same window without changing its title/bounds. Stage 1 establishes target binding, not exact historical content or action freshness. No native action uses these coordinates.

The public ScreenCaptureKit exact-window filter and single-image API work with our existing macOS 14 minimum. The whole window is preserved, with proportional sizing and a 4096-pixel longest-edge cap, no physical cursor and no shadow. Metadata records actual encoded dimensions and original bounds. Mixed display layouts require signed-app acceptance; pure geometry tests do not establish OS behavior.

A six-second deadline bounds enumeration, image acquisition and encoding. Cancellation/timeout resolves once and ignores late OS callbacks. ScreenCaptureKit exposes no cancellation of the underlying single-image operation; late callbacks cannot publish or save a replacement image.

## Artifacts and diagnostics

Files live in `~/Library/Application Support/Oko/Scratch/Scenes/<scene UUID>/`: `window.png` and `manifest.json`. Directories are 0700; files are 0600. Encoding/file I/O runs outside the main actor.

Unsubmitted/cancelled captures and cleared queued requests discard only their owned files. An empty/cancelled/failed voice transcription preserves an existing composer draft and sends nothing; its separate recording capture is discarded. Active/queued artifacts are pinned. After running work ends, artifacts remain available for history; unpinned UUID directories older than 24 hours from creation are pruned on subsequent successful captures. This is opportunistic cleanup, not an exact deletion timer or permanent archive. Saved conversation paths can expire; resume does not recreate missing images.

Ordinary diagnostics record scene IDs, outcomes, bounded durations and failure codes, without image bytes, paths, titles or bundle identifiers. Scene IDs correlate recording/submission/RPC traces. These context artifacts are separate from opt-in text/audio diagnostic capture.

Failure codes: 0 disabled; 1 permission denied; 2 no window; 3 target changed; 4 capture failed; 5 timeout; 6 cancelled; 7 storage failed.

## Execution traces and verification

| Event order | Implemented guard / result |
|---|---|
| Invoke A, switch to B during STT, submit A | Final callback carries A's recording ID; its binding transfers A's lease. Native capture addresses A's window, never the current foreground app. |
| Invoke A, press again for B, receive late A result | Old binding discards A. Voice controllers reject stale callbacks. Capture cancellation suppresses publication and cleans a late artifact. |
| A runs; B captures/queues; screen changes before B starts | B's original image remains pinned and is sent with B. Dequeue does not recapture. |
| Stop while awaiting a screenshot, immediately submit B | Preparing capture is discarded; interrupted state and generation guards prevent late A from calling the worker. |
| Clear queue / Reset | Queued/preparing leases are discarded; active worker retirement follows the existing lifecycle. New conversation is disabled while work or a held queue exists. |
| Voice begins with draft scene A and captures B | The draft stays bound to the recording; Send uses both original scene leases, with separate source/time labels. |
| Hide / Expand / Collapse during capture | Recording/draft binding remains fixed; window presentation cannot substitute a screenshot. |
| Permission denied / no window / target changed | Explicit unavailable metadata, no image or substitute target. |

Fixtures exercise window selection, negative-display/Retina geometry, noncooperative late completion, recording ownership, queue transfer/cleanup, retention pinning, diagnostic privacy and actual JSON-RPC image item serialization. Provider regressions verify final callback recording IDs. They do not grant TCC permissions, capture the screen/microphone or contact a model. Historical validation results are recorded in notes.md; current combined-input fixture verification passes; signed capture remains pending.

## Signed-app acceptance checklist

Deployment/relaunch needs separate approval. Use the same signed identity/install path and non-sensitive recognizable windows. Screen Recording access is a user action.

1. Submit without permission: unavailable status, no automatic prompt or substitute screenshot. Allow Screen Recording from the menu and repeat with a known window.
2. Open the expanded composer over TextEdit: opening must not capture. Explicitly add current window and inspect TextEdit rather than Companion in its preview. Repeat with multiple windows, menu typed input and a closed target. Verify explicit failure when the original target changes during capture.
3. Invoke voice over A and switch to B during speaking/STT. Confirm A's attachment. Inspect the manifest and scene diagnostics if the model answer is ambiguous.
4. Queue requests from distinct windows during active work. Verify each gets its own scene; Clear queue removes unused artifacts.
5. Rapid press/release/repress, Reset/Stop during capture and presentation changes: no stale scene/status, stuck preparation or unwanted turn. New conversation stays disabled during active/held work.
6. Retina/non-Retina displays, negative origins and spanning/resized windows: inspect full content, dimensions and bounds. Separate image fidelity from model grounding accuracy.
7. Disable automatic voice attachment: no voice image acquisition and explicit disabled metadata. Explicit composer capture remains a deliberate action. Quit during capture/work and verify cleanup.
8. Attach explicit screenshot A, type a draft, then invoke voice over B. Verify combined text plus both scene sources/times. Hide/expand during recording and delay an existing import; inputs stay bound. Silence/cancellation/failure must preserve the draft without sending it.

Native screenshot fidelity, menu-origin selection, actual model vision, permission grant/relaunch and multi-display behavior remain unverified. Mark reliability only for acceptance cases actually exercised.
