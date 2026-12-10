# Native Oko setup

Setup is required before normal interaction. It uses the existing notch or floating capsule. There is no close-to-chat, Skip or text-only branch. **Quit** cancels owned setup work and leaves progress available for the next launch. The menu shows **Continue setup…** until readiness is verified.

One required-step cursor is persisted, together with the voice transfer's running/paused intent. Older checkpoints with skipped requirements resume at the first uncompleted requirement. On launch and normal entry points, the app checks the account owner's verified identity, installed model receipts, Microphone, Screen Recording and Accessibility. A saved completion cursor never grants access by itself. Lost prerequisites return to the affected step while retaining chats and drafts; restoring them reuses already completed tutorial progress.

1. Wake starts with the signature eyes asleep, plays their wake (a failed try, wide open, a look to each side; about 2.6 seconds), then shows the name. Reduce Motion skips the sleep and the wake and shows open eyes, then the name.
2. Think reads Oko's existing ChatGPT identity before offering browser sign-in. Concurrent callers share a bounded identity read (20-second deadline); unknown, signed out, connected and failure are distinct. Quota/activity details are outside setup's critical path. Continue checks the selected native model and effort through the existing catalog owner, then advances without another confirmation click. Catalog availability does not guarantee that inference or account quota will succeed; the explicit request in Keys exercises that path.
3. Speak verifies or downloads both local model packs, then checks the bundled workers before writing readiness receipts. The straight, 3-point progress line stays flush to the bottom edge in both sizes. It spans the available width, with the shell's corners as its only clipping. The compact shell extends 5 points below the camera band: 3 for the line and 2 for clearance. The fill starts at a visible 10% and pulses until measured progress catches up. One byte total covers both packs (0–90%); worker readiness checks supply the final checkpoints (90%, 95%, ready at 100%). Accessibility reports measured progress. Reduce Motion applies updates directly.
4. Hear requests microphone access only on the user's explicit action, records a short local test and shows the transcription without submitting an agent turn. Denial stays on this step with System Settings and retry instructions.
5. See requests Screen Recording. With permission, it reads and briefly outlines the front external window. It does not capture an image for setup.
6. Touch requests Accessibility. The user's selection is read on explicit action, excluding protected fields.
7. Keys uses the production shortcut and agent response path. This sends a real request with the current context settings. Its accepted voice invocation identifies which answer can complete the test; unrelated and late callbacks cannot advance setup.
8. Awake confirms completion and releases the setup surface.

The quit cross sits in the open shell's top-right corner. Its 28-point button starts 6 points from the top and 16 points in from the straight right edge, clear of the camera. It has a tooltip and accessibility label. It quits the app; it does not bypass setup. Download size is available from “What will it ask for?” on Wake. Speak uses calm duration guidance rather than per-file sizes.

Pause, error and readiness open the voice card. Pause retains partial bytes and stays on Speak. Quitting during a transfer preserves running intent and resumes after account readiness on relaunch. An explicit pause stays paused across relaunch. The ready card acknowledges permissions already granted and keeps the required capability tests. See [local voice packaging](../voice/LOCAL_VOICE_PACKAGING.md).

## Waiting outside the card

Setup asks in its card, and the card stays open while it needs an answer there. When setup sends the person somewhere else, it waits instead, and the card gets out of the way. There are three waits:

| Step | Waits while | Compact face |
| --- | --- | --- |
| Speak | the voice downloads | the eyes and the speech icon, with the progress line |
| Think | the browser sign-in is open | amber eyes and the pointer icon (“Finish signing in”) |
| Hear, See, Touch | Oko opened System Settings for that access and macOS does not allow it yet | amber eyes and the pointer icon (“Turn on …”) |

Every wait follows one rule. The card explains itself for 2.6 seconds, then folds into the notch, unless the pointer is on it; then it folds 220 ms after the pointer leaves. Leaving early does not cut the explanation short. Click or hover to see the card again; the existing 150 ms entry dwell and 220 ms exit grace apply. Progress reports and a change of what setup waits for do not reset these timers. When the wait ends, the card opens with its next question. Requests and finished work never open it in normal use; only setup does.

`NotchOnboarding.wait(awaitingLogin:)` decides what setup waits for, and `AppCoordinator.syncSetupSurface()` is the only place that tells the island (`IslandSetupMode.waiting`). After Oko opens System Settings, setup checks the permission once a second until it is allowed. The check belongs to setup, not to the card's view, so it keeps running while the card is folded. A grant clears the instruction to turn it on; the step still asks for its proof. Sign-in ends when the account owner reports it: its four-second check confirms the sign-in, or gives up after about five minutes and the card opens with “Sign-in not confirmed”. Closing the browser window tells Oko nothing, so setup keeps waiting until then; the card still offers Cancel sign-in. A press on the folded notch without the pointer (VoiceOver, Switch Control) opens the card and keeps it open until it is put away or the pointer arrives. Quitting ends a sign-in or System Settings wait, and a new launch asks in the card; a running voice download resumes its wait. The behaviour was designed in the [Who holds the notch study](../../Design/notch/handoff.html), whose rules run as `node --test Design/notch/handoff-core.test.mjs`.

## Gate and verification

Normal panel, settings, attachment, recording, history, model-selection and submission paths share the gate. Menu entries change with readiness; shortcuts and direct action callbacks still enforce the gate underneath. Stop and Quit remain available. Native account changes and authentication rejections cause the existing account owner to recheck; readers suppress self-generated account notifications to avoid refresh loops.

The primary action uses the shared solid signature style so label and fill remain legible in the nonactivating panel. Native regression tests cover contrast, setup gating, account changes, hover timing, retained bytes, and relaunch. The compositor fixture captures the [initial fill](../../evaluations/evidence/notch-setup-straight-progress-2026-11-13/initial.png), [full line while tucked](../../evaluations/evidence/notch-setup-straight-progress-2026-11-13/tucked.png), and [ready card](../../evaluations/evidence/notch-setup-straight-progress-2026-11-13/ready.png). It checks the full stroke below the camera band, uninterrupted color to both masked corners, and that the pointer holds the card open through the tuck deadline. It uses synthetic transfers and captures only its own window. Diagnostics record finite setup step event names, generation and outcome without account identifiers or test phrases.

The [implementation record](../history/ui/ONBOARDING_GATE_PLAN.md) retains the original diagnosis. Signed hardware acceptance still requires an Apple silicon Mac: first-run setup, denied-and-retried permissions, real account/voice workers, interrupted downloads, relaunch during Settings and a notchless display. Fixture passes do not establish those results.
