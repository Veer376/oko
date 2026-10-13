# Window context — stage 1

Implemented and installed/relaunched with explicit approval on 12 October 2026; signed-app capture and live-model acceptance pending. The installed executable matches tested staging and retains the previous signing requirement. This stage captures one window and binds it to a request. Accessibility snapshots, selected text, pointer targeting, drawing, recording history and native actions remain subsequent capabilities.

## User contract

- **Attach window screenshot to Codex** defaults on. Ordinary capture checks permission without prompting. **Allow Screen Recording…** is the explicit permission-request action.
- Voice invocation selects the frontmost visible standard window of the external foreground application before Companion presents its UI. This is Quartz window-order selection, not an accessibility proof of keyboard focus.
- Typed/manual requests select at submission/recording start. While Companion is foreground, the tracker uses the last activated external application and queries its current visible windows. It never selects Companion's composer and does not depend on SwiftUI menu appearance callbacks. Without a live external target, context is unavailable.
- The same scene stays attached through transcription and queueing. Switching applications does not substitute another window or create a conversation.
- The screenshot is an actual `localImage` input sent to Codex's configured model provider. The menu shows the latest capture status and the active request's attachment status.
- The attachment toggle affects future invocations. Already accepted/queued scenes keep their original evidence; Clear queue discards unsent requests and images.
- Permission denial, changed/closed target, timeout or storage failure produces text-only submission with unavailable-context metadata. No other window or old image is substituted. General text questions still work; screen-dependent answers require the missing evidence.

Selection includes only a standard layer-zero window. Menus, tooltips, separate popovers, other displays and neighboring windows are not automatically included. Exact-window capture excludes Companion's separate overlays.

## Ownership and timing

`SceneTargetTracker` observes external application activation and selects a target using PID, process launch date, bundle identifier, window ID, title and global Quartz bounds. `SceneCaptureLease` owns one invocation's capture task. `RecordingSceneBinding` associates its lease and trace with an explicit recording ID. A stale/duplicate final transcript cannot take another recording's scene. The agent submission queue takes ownership of the lease.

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

Files live in `~/Library/Application Support/MacVoiceCompanion/Scratch/Scenes/<scene UUID>/`: `window.png` and `manifest.json`. Directories are 0700; files are 0600. Encoding/file I/O runs outside the main actor.

Unsubmitted/cancelled captures and cleared queued requests discard their files. Active/queued artifacts are pinned. After running work ends, artifacts remain available for history; unpinned UUID directories older than 24 hours from creation are pruned on subsequent successful captures. This is opportunistic cleanup, not an exact deletion timer or permanent archive. Saved conversation paths can expire; resume does not recreate missing images.

Ordinary diagnostics record scene IDs, outcomes, bounded durations and failure codes, without image bytes, paths, titles or bundle identifiers. Scene IDs correlate recording/submission/RPC traces. These context artifacts are separate from opt-in text/audio diagnostic capture.

Failure codes: 0 disabled; 1 permission denied; 2 no window; 3 target changed; 4 capture failed; 5 timeout; 6 cancelled; 7 storage failed.

## Execution traces and verification

| Event order | Implemented guard / result |
|---|---|
| Invoke A, switch to B during STT, submit A | Final callback carries A's recording ID; its binding transfers A's lease. Native capture addresses A's window, never the current foreground app. |
| Invoke A, press again for B, receive late A result | Old binding discards A. Voice controllers reject stale callbacks. Capture cancellation suppresses publication and cleans a late artifact. |
| A runs; B captures/queues; screen changes before B starts | B's original image remains pinned and is sent with B. Dequeue does not recapture. |
| Stop while awaiting a screenshot, immediately submit B | Preparing capture is discarded; interrupted state and generation guards prevent late A from calling the worker. |
| Clear queue / New conversation / Reset | Queued/preparing leases are discarded; active worker retirement follows the existing lifecycle. |
| Permission denied / no window / target changed | Explicit unavailable metadata, no image or substitute target. |

Fixtures exercise window selection, negative-display/Retina geometry, noncooperative late completion, recording ownership, queue transfer/cleanup, retention pinning, diagnostic privacy and actual JSON-RPC image item serialization. Provider regressions verify final callback recording IDs. They do not grant TCC permissions, capture the screen/microphone or contact a model. Validation results are recorded in notes.md.

## Signed-app acceptance checklist

Deployment/relaunch needs separate approval. Use the same signed identity/install path and non-sensitive recognizable windows. Screen Recording access is a user action.

1. Submit without permission: unavailable status, no automatic prompt or substitute screenshot. Allow Screen Recording from the menu and repeat with a known window.
2. Open Companion over TextEdit, then ask a visual question: verify TextEdit rather than Companion. Repeat after closing/reopening the menu over another app, with multiple windows, and with the external target closed. Verify selection at submission and explicit failure if it changes during capture.
3. Invoke voice over A and switch to B during speaking/STT. Confirm A's attachment. Inspect the manifest and scene diagnostics if the model answer is ambiguous.
4. Queue requests from distinct windows during active work. Verify each gets its own scene; Clear queue removes unused artifacts.
5. Rapid press/release/repress, Reset/New conversation during capture and Stop before completion: no stale scene/status, stuck preparation or unwanted turn.
6. Retina/non-Retina displays, negative origins and spanning/resized windows: inspect full content, dimensions and bounds. Separate image fidelity from model grounding accuracy.
7. Disable attachment: no image acquisition and explicit disabled metadata. Quit during capture/work and verify cleanup.

Native screenshot fidelity, menu-origin selection, actual model vision, permission grant/relaunch and multi-display behavior remain unverified. Mark reliability only for acceptance cases actually exercised.
