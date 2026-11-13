# Native Oko setup

Setup is required before normal interaction. It uses the existing notch or floating capsule. There is no close-to-chat, Skip or text-only branch. **Quit** cancels owned setup work and leaves progress available for the next launch. The menu shows **Continue setup…** until readiness is verified.

Only one progress cursor is persisted. Older checkpoints with skipped requirements resume at the first uncompleted requirement. On launch and normal entry points, the app checks the account owner's verified identity, installed model receipts, Microphone, Screen Recording and Accessibility. A saved completion cursor never grants access by itself. Lost prerequisites return to the affected step while retaining chats and drafts; restoring them reuses already completed tutorial progress.

1. Wake animates the signature eyes and name. Reduce Motion suppresses the reveal animation.
2. Think reads Oko's existing ChatGPT identity before offering browser sign-in. Concurrent callers share a bounded identity read (20-second deadline); unknown, signed out, connected and failure are distinct. Quota/activity details are outside setup's critical path. Continue checks the selected native model and effort through the existing catalog owner, then advances without another confirmation click. Catalog availability does not guarantee that inference or account quota will succeed; the explicit request in Keys exercises that path.
3. Speak downloads or verifies both local model packs and checks the bundled workers before writing readiness receipts. It shows actual progress. Cancel stays on Speak; retry reuses verified files. See [local voice packaging](LOCAL_VOICE_PACKAGING.md).
4. Hear requests microphone access only on the user's explicit action, records a short local test and shows the transcription without submitting an agent turn. Denial stays on this step with System Settings and retry instructions.
5. See requests Screen Recording. With permission, it reads and briefly outlines the front external window. It does not capture an image for setup.
6. Touch requests Accessibility. The user's selection is read on explicit action, excluding protected fields.
7. Keys uses the production shortcut and agent response path. This sends a real request with the current context settings. Its accepted voice invocation identifies which answer can complete the test; unrelated and late callbacks cannot advance setup.
8. Awake confirms completion and releases the pinned surface.

Normal panel, settings, attachment, recording, history, model-selection and submission paths share the gate. Menu entries change with readiness; shortcuts and direct action callbacks still enforce the gate underneath. Stop and Quit remain available. Native account changes and authentication rejections cause the existing account owner to recheck; readers suppress self-generated account notifications to avoid refresh loops.

The primary action uses the shared solid signature style so label and fill remain legible in the nonactivating panel. Native regression tests measure active/inactive contrast, exercise entry-point bypasses, migration, restoration, timeout, late account callbacks and download cancel/retry. Diagnostics record finite setup step event names, generation and outcome without account identifiers or test phrases.

The [implementation record](ONBOARDING_GATE_PLAN.md) retains the original diagnosis. Signed hardware acceptance still requires an Apple silicon Mac: first-run setup, denied-and-retried permissions, real account/voice workers, interrupted downloads, relaunch during Settings and a notchless display. Fixture passes do not establish those results.
