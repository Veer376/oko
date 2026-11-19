# Launch readiness and execution order

> Historical planning checkpoint. See the [launch checklist](../../LAUNCH_CHECKLIST.md) for current scope and status.

Planning checkpoint: 20 October 2026. This is a prioritized backlog, not a claim of release readiness. Source was inspected at Companion `c572bf0` and backend `eb1cbc6`; no new hardware acceptance or performance measurement was performed for this plan.

## Launch in three steps

1. **Daily use by Aryaveer:** make real tasks pleasant and recoverable on the existing Mac. Explicitly accepted development access and manual dependency setup can remain temporarily. Start collecting failures immediately.
2. **Invited alpha:** another person can install, sign in, grant only the access needed, download local speech models and recover from failures without developer intervention.
3. **Public launch:** repeatable distribution, updates, privacy/support information and an accurate product promise. Expand the audience only as the alpha establishes reliability.

Personal use does not require completing the entire backlog. It still needs working Stop, visible capture state and honest access boundaries. A broad personal grant is a choice; it does not implement permission management for other users.

Initial product hypothesis: **a push-to-talk Mac assistant that understands the current task and can act in explicitly authorized apps and projects.** Use Codex sign-in for reasoning, local speech for the distributable experience, and one assistant persona. Validate this positioning through daily use before investing in a large marketing site.

## What exists, and what does not

| Area | Current evidence | Consequence |
| --- | --- | --- |
| STT | Local Parakeet Ultra and Qwen3-ASR (0.6B/1.7B) are available alongside Gemini Live and Groq. | Verify signed app/device paths separately from automated fixtures. |
| TTS | Native Phonon 31M (Default/Zoey) and ElevenLabs use the shared speech coordinator. Separate Core ML worker streams PCM16; cached models are explicitly provisioned on this Mac. | Distribution still needs signed runtime/model packaging, setup recovery and audible device validation. |
| Reported speech/RAM problems | User reports unnatural transcription and more than 1 GB RAM. Existing TTS experiments separately documented substantial model footprint. | Diagnose transcript accuracy, response wording and voice pronunciation separately. Measure app plus child workers; the report does not establish an STT leak. |
| Agent | Persistent Codex client, app-owned login/home, conversations, queue and Stop exist. Runtime defaults to full access and approval policy `never`. | Another login service is not automatically needed. Safe project access and interactive approvals remain work. |
| Computer use | Separate signed helper/MCP integration, saved app scope, expiry renewal, retryable cleanup and structured failures are implemented. | Extend the existing system. Current installed GUI Force Stop/Reconnect and broader native acceptance still need evidence. |
| Chrome through native computer use | The launch runtime retains native macOS Accessibility and screenshot-based window targeting; extension-based browser providers are excluded from `main` and preserved on archive branches. | Qualify authorized, exact-window actions on real Chrome pages before advertising browser control. No DOM/tab-specific agent API is available in this launch. |
| Context | Fresh bounded AX invocation context includes focused-field/selection evidence and a saved screenshot path; `/screenshot` supplies explicit image input. Signed slash captures passed on a native text-view fixture and Chrome New Tab. | Electron, broader editor/shortcut and editing compatibility remain unverified. This is historical evidence, not continuous observation or a live action reference. |
| UI | Shared conversation/composer and compact/expanded surfaces exist. | Redesign presentation without recreating conversation, speech or task ownership. |
| Notch | `/Users/aryaveer/Projects/mvc-island` is a standalone presentation package. Its chat/approval preview is simulated; host integration and native acceptance remain pending. | Integrate its actual presentation boundary, not its fake agent or approval logic. |
| Quick text | A stash contains captured-text/`write_text` work coupled to the removed executor. | Recover intent and tests selectively; applying the whole stash would restore obsolete architecture. |
| Distribution | Development signing, external Codex lookup, separate runtime installation and local Python/model prerequisites remain. | A working developer Mac is not a clean-install release test. |

Some older README/roadmap/notes sections describe superseded implementations. The current source and latest computer-use integration record take precedence; reconcile public-facing documentation in L07.

## Ranked work packages

The rank is the recommended allocation of effort, not a requirement to finish every lower-level feature before using the app. Each package owns an outcome; onboarding and UI display the underlying services rather than reimplementing them.

### L01 — Reliable speech with controlled device cost

**Priority:** first daily-use work; local provisioning is an invited-alpha gate.

**Outcome:** what you say becomes the intended request, speech is intelligible and interruptible, and the app gives the Mac's resources back.

- Reproduce the reported unnatural transcript with a small consented speech corpus: short commands, long sentences, English/Hindi/code-switching as required, names, punctuation, pauses and silence. Compare captured audio with provider output, transcript assembly and the submitted prompt. Do not attribute changed wording to STT if the agent or TTS changed it later.
- Select and integrate one local STT implementation after measuring accuracy, release-to-final latency, peak footprint and supported hardware. Preserve first/last words, cancel stale sessions and prevent duplicate submissions. A temporary, explicit cloud path can remain for your personal comparison; the intended release path must work without developer speech keys.
- Validate the existing local TTS before replacing it: audible quality, first audible response, long answers, streaming starvation, interruption, Bluetooth and device changes. Spoken answers remain optional; text remains usable when speech fails.
- Give STT/TTS resource ownership one coordinated policy: bounded workers and queues, avoid competing heavyweight inference when memory pressure demands it, idle unload, cancellation, sleep/quit/crash cleanup and a lower-resource/text-only option. Preserve the existing TTS retirement boundary instead of adding another model owner.
- Profile idle, recording, reasoning, synthesis and post-idle states across the app and its children. Record RSS/footprint separately, CPU/GPU use, memory pressure, disk/cache size and latency. Set supported-device budgets from those measurements; neither exceeding 1 GB nor dropping RSS alone proves a leak or successful cleanup.
- Build resumable model provisioning with explicit size/storage information, progress, cancellation, integrity/version checks, offline reuse, failed-download recovery and delete/re-download controls. Check model/voice/runtime licenses. No hidden dependency installation or model download during a voice request.

**Acceptance:** an agreed recorded corpus plus repeated real microphone/playback sessions preserve requests and recover after cancellation; installed workers retire as designed. Publish measured cold/warm memory and latency on the minimum supported Mac. Download interruption, insufficient space and offline cached use have clear outcomes.

**Owners:** Companion voice/speech services and a narrow model-provisioning owner. Onboarding consumes that owner's state in L05.

### L02 — A dependable daily assistant and a useful feedback loop

**Priority:** start alongside L01; complete the daily-use slice before adding breadth.

**Outcome:** one request produces useful work, a concise truthful answer and an understandable recovery path.

- Define one assistant behavior contract using actual daily failures: short spoken answers by default, enough detail when asked, act when requested, verify effects, distinguish intent from completion and ask only when missing information changes the outcome. Keep tool policy, user preferences and conversation content separate.
- Keep one persona initially. Expression tags belong to the **TTS** renderer/model contract, not STT. Add only tags the selected voice supports; keep control tags out of tool arguments, stored user text and ordinary visible prose. Playfulness follows useful behavior rather than replacing it.
- Make context understandable: show the captured app/window, time and attached evidence; retain the invocation target across app switches. Define screenshot versus selected text versus focused field versus browser DOM as different evidence with different authority. Opening the panel alone should not silently acquire new context.
- Keep the fresh focused-field/selected-text implementation; leave the paused stash intact. Extend signed acceptance beyond the native fixture/Chrome slash-command cases, including protected fields, unsupported editors, unavailable selection and stale targets. Content from apps/pages/files is evidence, not trusted agent instruction.
- Close the actual installed GUI Force Stop/Reconnect gaps and exercise lock/sleep, helper/runtime crash, expired authority, queue cancellation, late replies and fresh-request recovery. Keep normal text chat available during a computer-use blocker; never silently replay uncertain actions.
- Use existing diagnostics for a small **Report this interaction** flow: build/configuration identity, failure phase, delivery/cleanup state and local correlation ID. Content/audio capture remains explicit. Give the user a useful recovery message; do not make every failure a generic cleanup error.
- Maintain a small real-task corpus and failure ledger: expected result, observed result, reproduction, affected build, severity and regression check. Prioritize wrong-target effects, unconfirmed cleanup, hangs and repeated task failures over isolated cosmetic differences.

**Acceptance:** daily tasks include conversation, current-window questions, an authorized native action, interruption and a follow-up. Add the existing-Chrome task only after L04 verifies it. Every failed trial is either reproducible, has actionable diagnostics, or is marked as an evidence gap. No wrong-target mutation or silent replay is acceptable.

**Owners:** existing agent/coordinator, context and diagnostics boundaries; computer-use changes remain in the backend where execution is owned.

### L03 — One usable notch and conversation interface

**Priority:** early personal-use improvement after the core flow is observable; do not wait for public packaging to improve the panel.

**Outcome:** you can invoke, understand, interrupt and revisit the assistant without fighting the UI.

- Validate the `mvc-island` preview's real hover, focus and shortcut behavior, then integrate it as a presentation dependency. Feed actual listening/working/speaking/approval/error events from Companion. Reuse the real conversation/composer; discard preview-only fake decisions.
- Design the complete interaction together: compact notch status, expanded details, small movable conversation panel, keyboard shortcut and click path. Keep one conversation, draft and running-task owner across all surfaces.
- Prioritize readable transcript/composer, obvious Stop, visible context, working/error state and recovery. Preserve drafts, queue/history, attachments, keyboard navigation, text selection, IME and non-activating voice invocation.
- Validate notched and notchless Macs, screen edges, scaling, full-screen/Spaces, menu-bar collisions and external displays. Support reduced motion/contrast and accessible labels. An unavailable second display remains an explicit coverage gap.
- Decide a single shortcut scheme; do not register competing preview and host shortcuts. Keep a menu fallback when shortcuts conflict.

**Acceptance:** one task can move between notch and panel without losing focus intentionally, draft, context, speech policy or Stop authority. Real hardware behavior is checked independently of reducer tests.

**Owners:** Companion retains application state; `mvc-island` owns presentation and ephemeral window/hover state. No runtime rewrite is justified by a visual redesign.

### L04 — Honest permissions, projects and existing-browser access

**Priority:** prepare while daily use proceeds; enforced boundaries are an invited-alpha gate.

**Outcome:** users know what the assistant can see or change and can grant, inspect and revoke that access.

- Define the actual file/command execution policy before designing its labels. Implement project selection and supported scoped execution/approvals through the Codex runtime; validate folder escapes, symlinks, shell/subprocesses and access to unrelated files. Scratch and a folder picker alone do not enforce scope. Offer broad personal access only as an explicit mode with an accurate explanation.
- Handle supported approval and user-question requests in the client, including denial, cancellation, timeouts and late responses. Do not treat unsupported server requests as successful approvals. Re-check the tested runtime contract when enabling these modes.
- Add **Allow for this conversation / Always allow / Deny** for managed native apps, plus a review/revoke list. Keep durable user approval separate from temporary helper and turn authority; ordinary expiry must not repeatedly ask for the same durable grant.
- Treat microphone, Companion screen context, helper Accessibility/Screen Recording, selected native apps and projects/files as separate grants. Explain why two app identities may appear in System Settings. Request permissions when a feature needs them and keep typed/basic chat available after denial.
- Verify screen context captures the intended foreground window and focused element without collecting credentials. Confirm that an action aimed at Chrome uses the native application's exact window or element identity; require a fresh native observation before action.
- Resolve the unrestricted-shell boundary: arbitrary automation scripts currently bypass the managed CUA app list and Stop accounting. A prompt alone cannot enforce this. Choose an execution restriction or an explicit broad-trust product mode; do not advertise per-app isolation in a mode where other tools bypass it.
- Test revocation mid-task, changed app scope, two clients, permission loss, stale targets and recovery. Do not request Full Disk Access or Automation access without a demonstrated feature need.

**Acceptance:** allowed work succeeds; denied/out-of-scope work refuses at the enforcing boundary; revocation stops new authorized dispatch. UI labels accurately describe residual shell/process access. Native Chrome actions cannot silently fall back to a different window or process.

**Owners:** Companion owns consent UI and Codex policy; the separate helper/runtime owns managed native sessions and exact-window targeting. Permissions do not transfer between these components. Extension tab claims are outside this launch.

### L05 — First run, Codex sign-in and user preferences

**Priority:** invited-alpha gate; keep this short and recoverable.

**Outcome:** a new user reaches one successful request without reading developer setup instructions.

- Provide a resumable setup flow: introduction and supported hardware → Codex sign-in → local speech/model setup → microphone test → optional screen/computer/browser access → one guided real task. Request optional grants at use, not as a wall of mandatory prompts.
- Reuse Companion's app-owned Codex login. Show signed-in state, expired login, logout, unavailable model/runtime, rate limit and useful retry guidance. Verify clean-account behavior and current distribution/authentication terms rather than inheriting the developer's login or assuming every account has access.
- Do not add a separate application account until a server-backed service requires one. Local STT/TTS do not require user authentication; model downloads may still need connectivity. Codex reasoning remains a network service, so local speech does not make the whole assistant offline.
- Start memory with explicit, editable preferences: preferred name, languages, response style and a few user-approved facts. Separate these from conversation history and agent instructions; support inspect/edit/delete and an off switch. Automatic cross-app memory extraction is later work, not a first-run requirement.
- Show readiness and repair paths for models, helper, sign-in and permissions. Allow text-only setup, skipped optional steps and return-to-settings. A failed optional feature must not strand onboarding.
- Add a brief introduction/demo only after the flow stabilizes; it should be skippable and replayable. A polished video is not required for the first invited testers.

**Acceptance:** fresh-user install, partial setup, denied permission, interrupted model download, relaunch, logout/login and user-data deletion all behave truthfully. Setup does not depend on developer keys, caches, dotfiles or pre-existing grants.

**Owners:** one setup/readiness presentation over existing service owners; user preferences remain inspectable application data.

### L06 — A distributable, maintainable application

**Priority:** design dependency and signing choices early; complete before sending an installer to testers.

**Outcome:** installing and updating Companion reproduces the tested application on another Mac.

- Define the supported macOS/hardware/language matrix. The app's macOS 14 deployment setting does not prove local MLX/runtime compatibility, Intel support or acceptable operation on lower-memory Macs. Offer a clear unsupported-device path rather than a crash.
- Package or explicitly provision compatible Codex, local speech runtime/model assets and the separate computer-use runtime/helper. Remove assumptions about Homebrew/npm, developer Python, source checkouts and personal cache paths. Verify first launch and offline cached speech from a clean environment.
- Establish release signing, hardened-runtime compatibility, notarization and installer verification for the app and nested/separate executables. Audit entitlements and dependency/model/voice licenses. Review supported Codex authentication/distribution and extension setup before committing to bundling choices.
- Preserve helper identity and designated requirements where possible; test permission continuity on upgrades. Coordinate app/runtime/helper protocol versions, reject incompatible combinations with actionable repair, and never replace a helper underneath unresolved ownership.
- Add version/build identity, reproducible artifacts and matching symbols, stable/private channels, an update path and tested rollback. Verify rollback of configuration/data formats as well as binaries. Decide login-at-start behavior explicitly.
- Provide uninstall/data/model cleanup and clear choices for retaining history/preferences. Export and deletion must cover screenshots, attachments, models, diagnostics and account data according to their separate retention policies.
- Run clean-install, upgrade, rollback, offline/network-loss, low-disk, sleep/wake and quit/relaunch acceptance on the packaged signed candidate. Re-run appropriate tests after shared targeting/lifecycle changes. Limit launch claims to demonstrated capabilities; full reference parity is a separate target.

**Acceptance:** a second clean macOS account or test machine installs, signs in, completes the promised tasks, updates and uninstalls without manual developer intervention. Using another account for installation testing does not implement an isolated agent desktop.

**Owners:** release tooling across both repositories; one manifest identifies the tested app/runtime/helper/model versions.

### L07 — Product identity, website and a controlled launch

**Priority:** pick a working name early; most polish follows daily-use evidence. A minimal page can support invitations before the full public launch.

**Outcome:** people understand the product, can install a suitable build and can report what happened.

- Choose one initial audience and three demonstrated jobs. Decide name, icon and clear positioning; check name/domain availability and relevant brand conflicts before committing. Do not rename internal bundle identities casually for branding.
- Build a distinctive but small website around actual use: short demo, supported Macs, what is local versus sent to Codex, access required, download/setup, limitations and feedback/support. Add privacy/terms and dependency notices appropriate to the distribution. Avoid parity or unrestricted background-control claims.
- Reconcile stale current-behavior README/setup documentation, legacy executor descriptions and obsolete prerequisites. Keep historical evidence labeled as history.
- Start with a small invited cohort. Record first-success completion, repeat use, task success, recurring failures and resource complaints. Prefer explicit feedback and content-free diagnostics; disclose any telemetry, give users control and avoid collecting raw screens/audio by default.
- Publish known issues, compatibility and a support/recovery guide. Assign a release owner, rollback criteria and a way to pause distribution if targeting, cleanup or data-loss failures appear.

**Acceptance:** the page matches the signed build; a tester can move from download to first result and send a useful, privacy-conscious report. Expand beyond the cohort based on repeat use and resolved high-impact failures, not just demo reactions.

### L08 — Additional computer-use and interaction capabilities

**Priority:** after the usable daily slice; promote individual items only when a promised task needs them.

**Outcome:** extend capabilities without turning every unimplemented reference feature into a launch blocker.

- Retain a narrow supported-app/workflow matrix and deepen reliability from real failures. Finish missing browser frames/DOM/action features or native event/clipboard/layout coverage only for documented needs, with target-side effect and cancellation checks.
- Evaluate `write_text` as a small managed capability: captured destination identity, document/text/selection validation, single-use dispatch, stale/conflict refusal and exact readback. Reimplement it at the current owner if needed; no blanket stash restoration or clipboard/coordinate fallback after a conflict.
- Prototype user highlighting/pointing separately from input authority: exact display/window transforms, hide-on-cancel, non-intercepting overlays and no mistaken claim that an overlay confirms an action.
- Evaluate continuous screen capture only against an actual workflow. Define consent/indicator, sampling, battery/memory cost, capture scope, bounded retention, stop/lock behavior and what reaches the model. Continuous observation does not itself provide reliable background input.
- Keep multi-display, representative-app faults, parity/performance comparisons and capability gaps visible in the backend matrix. Unsupported operations should refuse clearly rather than silently substitute weaker behavior.

**Acceptance:** every added capability has a concrete task, enforcing owner and normal/stale/cancelled/failure evidence. No broad robustness or parity claim follows from one successful demo.

### L09 — An isolated “agent's own Mac”

**Priority:** research after launch; separate product/architecture decision.

**Outcome:** establish whether unattended work can occur without interfering with the user's active desktop.

Creating a second macOS user alone does not establish a simultaneously controllable isolated desktop. Investigate session activation, capture/input routing, application availability, TCC/login/keychain boundaries, authenticated browser data, lock/sleep behavior and resource cost. Compare a separate machine or VM only after defining the required workflow and supported platform constraints. Never silently transfer the user's browser credentials/session into an agent account.

**Acceptance:** a bounded proof demonstrates the promised isolation and independently observed task effects while the user continues working. Until then, describe current control according to its actual foreground/background behavior.

## Permission map for implementation and onboarding

| Access | Authority / owner | Personal testing | Invited alpha requirement |
| --- | --- | --- | --- |
| Codex reasoning/account | Companion-owned Codex home/login | Existing login may be reused | User signs in/out; recover expired login and limits |
| Microphone | macOS grant to Companion | Existing explicit grant | Request on first recording; denial keeps text usable |
| Window screenshot/context | macOS screen-capture grant to Companion plus per-request context setting | Existing explicit grant | Explain capture and cloud submission; visible attachment/disable path |
| Managed native action | Helper's macOS grants plus selected apps and temporary host/session authority | Explicit durable selection can remain | Consent/revoke UI, permission health, expiry renewal and actionable denial |
| Existing Chrome | Extension/profile connection plus authorized tabs | Must still use intended profile | Visible profile/tab authorization and disconnect; no credential export |
| Project files/commands | Codex execution policy plus OS filesystem protections | Explicit broad development mode may remain | Enforced selected mode and supported approvals; honest residual-access description |
| Attachments/history/memory | App storage and explicit user choices | Existing retention with diagnostics | Inspect/delete/export; separate capture and retention controls |
| Local models | User-approved downloads and local runtime owner | Existing caches acceptable temporarily | Size/progress/cancel/delete, verified assets and bounded worker lifecycle |

macOS permission, product consent and temporary execution authority are separate states. Neither an app picker nor an agent instruction substitutes for an enforcing boundary.

## Recommended execution now

**First complete work package: L01's daily speech path plus L02's failure feedback.** Diagnose the transcription complaint and measure process-tree resource use; establish a local-STT candidate, stabilize local TTS and prove cancellation/idle release. Use existing text/native capability daily meanwhile. Do not start by replacing the whole UI or adding continuous capture.

**Next complete work package: L02/L03's daily assistant experience.** One persona, clear current-window context, useful feedback and the notch/panel integration. Stop/recovery gaps that affect these tasks remain part of this package, not deferred decoration.

**Then make it installable for other people: L04–L06.** Consent and enforcement, short onboarding/Codex login, managed local assets and the signed release/update path. These packages have substantial dependencies and should be designed together even when implemented sequentially.

**Launch with L07; keep L08/L09 earned by usage.** A simple website/demo can progress earlier, but advanced reference parity, continuous capture, multiple personas and an isolated Mac need not delay the initial product.

No calendar estimate is justified yet for local-STT selection, resource limits or packaged-runtime compatibility. Estimate the next package after the first measured slice; avoid treating nine packages as nine equal-sized tasks.

## Release gates

| Gate | Required evidence | Explicitly not required |
| --- | --- | --- |
| Daily use | Useful real tasks; trustworthy transcript; interruptible speech/work; recoverable failures; known broad-access mode; basic feedback | Marketing site, video, automatic memory, reference parity, isolated desktop |
| Invited alpha | Daily slice plus supported local speech, resource/provisioning behavior, honest/enforced permissions, clean sign-in/setup and signed repeatable installation; promised Chrome workflow accepted | Continuous capture, playful persona selection, full native/browser API surface |
| Public launch | Invited users repeatedly succeed; severe failures addressed; truthful site/privacy/support; update/rollback and packaged compatibility accepted | Matching every feature of other computer-use apps |

Wrong-target mutation, silent replay after uncertainty, uncontrolled resource accumulation, permission bypass inconsistent with the advertised mode, unusable recovery and destructive data-loss failures block distribution of the affected capability. Cosmetic issues and missing advanced features can be documented or disabled.

## Coverage of the original request

| Requested items | Owning package |
| --- | --- |
| 1: website and panel redesign | L07 and L03 |
| 2, 7: notch and presentation integration | L03 |
| 3: onboarding, memory, introduction/video | L05; optional video after core setup |
| 4, 5, 16: local speech, downloads, resources, transcript/RAM complaint | L01; onboarding consumes it in L05 |
| 6: assistant semantics and voice persona/tags | L02 |
| 8: project/files and app permissions | L04 |
| 9: screenshot, focused-field, selection and window context | L02; access policy in L04 |
| 10, 11, 14: highlighting, advanced CUA, continuous capture, quick text | L08; task-critical defects stay in L02/L04 |
| 12: package/release | L06 |
| 13: second-user/agent-owned Mac | L09 |
| 15: name/positioning | L07; working name can be chosen early |
| 17: authentication and Codex login | L05; release compatibility review in L06 |

Supporting contracts: [local speech](../voice/LOCAL_TTS.md), [current computer-use integration](../computer-use/COMPUTER_USE_MCP.md), [scene capture](../context/SCENE_CAPTURE.md), [diagnostics](../diagnostics/DIAGNOSTICS.md), [pending engineering work](../../notes.md), [computer-use consent follow-ups](../../computer-use-todos.md), [unmanaged-input boundary](../../security-todo.md). The backend's `REMAINING.md` retains detailed compatibility work; this document prioritizes launch outcomes rather than replacing that evidence matrix.
