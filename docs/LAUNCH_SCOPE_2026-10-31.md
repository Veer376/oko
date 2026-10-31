# First release: ranked scope for discussion

31 October 2026. This proposal supersedes the ordering in the October 20 launch backlog for the first release. It records scope and open decisions; it does not authorize implementation, provider authentication, deployment or security changes. Current source and verification records remain the authority for implemented behavior.

## Scope carried forward from the discussion

- A user-invoked Mac assistant that understands the current screen and performs authorized tasks. Scheduling, unattended long-running work and multiple agents are deferred.
- Native Chrome context/control is in scope for qualification; extension-based browser automation, OpenClaw browser distribution and its pairing/Gateway setup are omitted from the initial release path.
- Simple persistent personal memory is in scope. Per-tab/window/project memory and automatic desktop history are deferred.
- Onboarding, speech setup, a distributable native runtime and signed updates are in scope.
- Brand name, website, icon and five or six eye animations remain in scope. No full character engine is required for a small eye identity.
- No mandatory Companion account or subscription in the first release. Provider authentication remains separate and necessary. Future identity/feedback services should not require redesigning local conversations or memory.

The ordering below reflects risk and dependencies. It is not a requirement to finish all engineering before trying a name or drawing eyes. First evaluate local TTS, then local STT/combined resources, then choose provider credentials. Packaging feasibility is checked during speech validation; end-to-end checks run throughout.

## 1. Validate local TTS before choosing the launch provider strategy

**Why first:** whether the existing local voice meets the release bar determines whether we need a cloud speech credential and related onboarding. Evaluate the actual implementation before introducing another provider.

- Listen to the current local source build using short conversational answers, a long answer, names/numbers, punctuation and interrupted playback. Distinguish model pronunciation/prosody from text segmentation or player gaps.
- Measure cold/warm first audible response, complete-answer playback, process-tree memory, pressure, cancellation, output-device changes and actual idle retirement. Generated PCM alone does not prove audible quality or smooth playback.
- Evaluate one candidate at a time. Choose one launch voice/runtime; do not turn this into integration of every experimental provider. Text stays usable when narration fails.
- Assess the runtime/model distribution cost alongside quality: required Python/native dependencies, asset size, model/voice licenses and clean-install feasibility. Keep model/worker ownership in the existing speech runtime.
- Decide from the result: accept local TTS; make a bounded correction to a demonstrated defect and retest; or explicitly select a system/cloud alternative. Only the last case introduces a new speech-provider decision. No automatic cloud fallback or user API-key requirement is assumed.
- Retain the user listening decision together with build, provider, voice and route. Run real speaker/device tests only with the required authorization.

**Done when:** the user has heard the actual candidate and we have a recorded quality/resource/distribution decision. A passing source or file-only test is insufficient.

**Discussion decision:** can we ship this local TTS, what correction is necessary, or does speech need another route?

## 2. Validate local STT and decide speech asset delivery

**Why second:** with TTS evaluated, establish whether the whole speech path can remain local before deciding which provider credentials to ask users for.

- Keep one default local STT model and state language/hardware limits. Current Moonshine support is English; cloud language settings do not add local Hindi support. Verify real short/long speech, names, pauses, silence, cancellation and first/last-word preservation.
- Measure microphone release, finalization latency, repeated sessions, process-tree memory, pressure and actual post-idle behavior. Moonshine's documented native retention remains unresolved; releasing a Swift object is not proof of reclaimed RAM.
- Check combined STT/TTS use on the supported device configuration. Model loading, queued inference, interruption, sleep/quit and device changes must not create overlapping owners or unacceptable pressure.
- Choose bundled STT weights versus onboarding download after measuring size/licensing and clean-install feasibility. A smaller app plus explicit first-run download is the initial candidate, not a settled choice. Apply a consistent asset-management contract to the selected TTS where appropriate.
- Provision assets atomically with version/integrity checks, progress, cancel/retry, enough-disk checks, offline cached reuse and remove/re-download controls. Developer setup scripts are not the consumer setup experience.
- If local STT fails the release bar, diagnose the demonstrated issue before selecting a cloud alternative. Hide unrelated experimental speech choices from the ordinary release path.

**Done when:** local STT's accuracy/resource decision and the combined speech configuration are established, with a defined model installation/removal path and minimum supported hardware.

**Discussion decision:** if both local TTS and STT pass, remove speech API credentials from the launch setup. If either fails, decide only that speech component's alternative. LLM authentication remains a separate requirement.

## 3. Choose one supported agent connection and initial customer

**Why third:** use the TTS/STT results to choose the complete credential experience. If both remain local, the user needs only a reasoning connection; do not add a speech API or choose the audience around an unneeded speech credential. An impressive login prototype does not establish a distributable supported integration.

- If cloud speech is needed, compare a shared-provider setup against separate services using the exact supported endpoints, authentication, billing and quality. One Google key must not be assumed to enable every reasoning/STT/TTS route.
- Choose one default route: supported user-account connection or user-provided API credentials. Confirm technical compatibility and the provider's distribution/authentication conditions for that exact route.
- Define the initial audience in terms of behavior: Mac users already using AI who want voice, screen context and computer actions. Requiring API keys narrows the audience to technically comfortable users; it does not make all possible customers developers.
- Acknowledge the trade-off: account connection can lower setup friction; API keys can add billing/account friction but avoid building our own inference billing service. Neither is equivalent to Companion signup.
- Evaluate CLIProxyAPI as a separate candidate, not an automatic launch dependency. It provides protocol/account adapters; it does not itself establish permission to reuse every provider's subscription. If adopted, define binary/version, local-only authenticated listener, startup/exit ownership, credential location, refresh/logout, crash recovery, updates and removal. Do not inherit a globally installed personal proxy or its credentials.
- Qualify the selected path with text, screen images, tool calls/results, conversation resumption, refusal, Stop and fresh-request recovery. Handle expired login, quota exhaustion and unavailable models truthfully.
- Keep other configured providers in a developer area or out of the release UI. Do not require every provider to pass before shipping one.

**Done when:** a fresh tester can connect the chosen provider and complete a real task without our account, hidden proxy configuration or developer assistance.

**Discussion decision:** lowest-friction account route versus API-key-based technical alpha. CLIProxyAPI is optional until its total integration cost is justified.

## 4. Make screen context and native actions a reliable product contract

**Why fourth:** this is the central utility claim. Packaging an assistant that misunderstands its referent will not validate the product.

- Preserve the current invocation snapshot: original app/window identity, focused field, selected text, bounded surrounding text and explicit capture times. Keep unavailable/protected/truncated evidence visible rather than inventing completeness.
- Qualify Chrome through native Accessibility and screenshots without the browser extension. Existing evidence covers a native text fixture and Chrome New Tab; qualify representative real pages, selected text, text fields and navigation separately.
- Distinguish evidence from action authority. Historical context helps the agent understand the request; a CUA operation must acquire fresh exact targets before input. Switching apps after invocation must not redirect the request.
- Define what is promised: exposed page text/controls and visual evidence where available. Native AX is not a complete DOM, frame tree, browser-history database or hidden-tab reader. Large/custom pages may expose partial content. Refuse or explain unsupported operations; do not silently enable an extension or arbitrary scripting fallback.
- Resolve screenshot delivery: a saved image path is not the same as image pixels supplied to the model. Decide the default visual-input behavior, show it to the user and verify the actual model request.
- Validate user-visible effects on disposable real-page/native tasks, sibling-target isolation, stale targets, foreground changes, Stop and recovery. Do not claim background behavior unless measured for that operation.
- Close the enforcing permission boundaries for the capability we ship. Command/filesystem permissions, macOS TCC and managed native app scope are separate. Application restrictions must not be bypassable through another enabled automation route while we advertise them as enforced.

**Done when:** explain-current-screen, selected-text assistance and at least one representative native/Chrome action repeatedly work with correct targeting and understandable permission/refusal behavior.

**Discussion decision:** the exact three launch tasks and which Chrome page types we promise. Full browser automation remains outside the promise.

## 5. Add small, explicit personal memory

**Why fifth:** preserve useful personal continuity without building an ambient desktop database.

- Define one inspectable local memory store, distinct from chat history, credentials, permissions and invocation snapshots. A bounded structured file/store is sufficient initially; retrieval technology follows actual need.
- Support remember, recall, correct and forget, plus Settings inspection/edit/delete and an off switch. Memory must survive app restart and be available in a fresh conversation when relevant.
- Start with user-approved facts and preferences. If the agent proposes a memory from conversation, disclose the proposal and obtain the chosen user approval; do not treat arbitrary page/file text as a user instruction to store it.
- Give the model bounded access through the existing agent interface. Avoid injecting the whole history or growing the prompt without a limit. Save at a defined owner, deduplicate/update facts and reject stale writes after cancellation or conversation change.
- Track simple provenance/update time and scope. Keep credentials out. Explain that local storage can still be sent to the reasoning provider when used in a prompt.
- Ensure correction/deletion affects future retrieval; already transmitted prompts and provider history are separate retention domains. Updates preserve the store; uninstall explains what remains.

**Done when:** remember a preference, restart, recall it in another chat, correct it and forget it, with predictable model behavior and no unsolicited screen-history collection.

**Discussion decision:** explicit user-requested memories only, or opt-in agent suggestions. Automatic learning should not be advertised before it exists.

## 6. Package Companion, the Codex runtime, CuaDriver and dependencies

**Why sixth:** one installable product must replace our collection of development paths. Build a thin packaging proof early, not only at the end.

- Inventory the exact required components: main app, the pinned Codex app-server executable/runtime (including when its model endpoint is another provider), persistent computer-use evaluator/bridge, CuaDriver, required Node/Python/native libraries, speech assets and licenses. Exclude browser extension/Gateway dependencies from the first release.
- Keep source repositories separate if useful while delivering one coordinated installation. Packaging the backend with Companion does not require merging all source into the app target or collapsing process ownership.
- Choose a supported CuaDriver distribution method and preserve each executable's identity, notices and native permission attribution. Do not assume that nesting a helper under the app transfers macOS grants to it.
- Remove dependencies on source checkouts, Homebrew/npm setup, developer Python, temporary files and personal caches. Pin compatible versions and verify complete artifacts before activation.
- Sign/notarize the complete distribution, including executable dependencies. Define a compatibility manifest for app, runtime, driver and model revisions. Preserve unresolved cleanup during install/update; never replace an active input owner underneath pending work.
- Make install, launch, quit, crash recovery, upgrade, rollback and uninstall reproducible. Preserve user history/memory/grants across updates; separate optional model cleanup from executable removal.

**Done when:** a clean supported Mac installs from the release artifact and completes the promised tasks without developer tooling or modified OS security settings.

**Discussion decision:** exact shipped dependency set and which parts are bundled versus first-run provisioned.

## 7. Build resumable onboarding around actual readiness and permissions

**Why seventh:** onboarding presents the preceding services; it should not own their processes or invent readiness.

- Flow: short introduction → device compatibility → connect agent → speech setup/test → optional screen/native access → first useful task. Permit typed setup and skipped optional capabilities.
- Explain microphone, Companion Accessibility/screenshot context, CuaDriver's grants, project/files/commands and selected native apps separately. Request each when needed; show the exact app name the user should expect in System Settings.
- Reuse the existing resource permission owner and request cards. Show This chat/Always/Not now where implemented and manage/revoke saved grants. Do not present an app restriction as enforced until package 4 proves it.
- Show meaningful states for not installed, downloading, permission denied, provider signed out, quota exhausted, ready and recovery blocked. Deep-link to the relevant setting and recheck after return/relaunch.
- Resume interrupted setup. No duplicate helper/model installations, repeated mandatory prompts after a durable grant or user trapped in a failed optional step.
- End with a real current-screen task and a visible result. A short skippable demo can explain the gesture and eyes; it does not replace the task.

**Done when:** a tester reaches first value, including after one denied permission or interrupted download, without needing us to explain the development architecture.

## 8. Add signed updates; defer a mandatory Companion account

**Why eighth:** we need a safe path to improve the initial install, not a full account service first.

- Add a standard signed updater, with a small HTTPS update feed, version/build identity, release notes and Check for Updates. Sparkle is the candidate to evaluate rather than designing our own updater.
- Offer update checks/installation under clear user settings. Publishing a build does not mean silently forcing it onto a running task. Quiesce/retire tool owners before updating; recover or refuse when cleanup is unresolved.
- Treat app/runtime/driver compatibility together. A successful main-app update that leaves an incompatible executor is a failed update.
- Test old-to-new migration of memory, history, speech assets and permissions, signature failure, interrupted download and failed installation. Retain an operational rollback path and documented limits for data-format downgrades.
- No Companion login is required for the initial public feed. Record feedback via a website form and optional contact email. Download counts measure interest, not unique successful users. If product telemetry is added, disclose it and avoid collecting screens/prompts/audio by default.
- Later signup must be a deliberate user action; do not automatically upload existing local memory/history when an account appears in a future update.

**Done when:** a signed first release can discover and safely install a signed second release without losing local state or interrupting uncertain native ownership.

## 9. Name the product and deliver the eye identity

**Priority within this package:** choose a temporary candidate name early; finish the final identity before website/release publication.

- Pick a short candidate list against pronunciation, memorability, appropriate meaning, domain/handle availability and relevant naming conflicts. Keep marketing name changes separate from unnecessary bundle-ID/TCC identity changes.
- Design one original eye mark that works as an app icon, small menu/notch presence and website identity, in light/dark appearances and at small sizes.
- Keep five or six small eye motions in scope: idle blink, listening, thinking/working, speaking, attention/approval and completion/error treatment. Tie them to actual state; no fake listening/speaking animation while the corresponding service is inactive.
- Inspect reusable assets/code in `mvc-island`. The reviewed character documents include design and proposed implementation; confirm actual reusable material before estimating it as finished work.
- Timebox initial animation artwork/prototype to the requested hour. Integration, interruption transitions, reduced motion, hidden/idle rendering cost and final export are separate checks. Do not build the larger character/WebView/physics architecture merely for a few eyes.
- Reuse a compact visual language across app and site. Keep legible status/Stop/accessibility labels independent of expression recognition.

**Done when:** approved mark, icon exports and five or six state-driven motions work in the real surfaces, including reduced motion and hidden/idle behavior.

## 10. Website, positioning, privacy and terms

**Why tenth:** publish the actual product contract after the earlier choices, rather than marketing a security or capability promise we cannot establish.

- Position around voice, the current screen and authorized actions. Explore the proposed taglines after checking which one communicates that benefit to testers. "Everywhere" should not imply background/scheduled automation or universal app compatibility.
- Build a small distinctive site: eye identity/motion, clear hero, one real workflow demo, supported requirements, setup/download, known limitations, feedback/contact and legal/privacy pages. Reuse the app's visual tokens and original assets.
- Explain what stays local and what reaches a provider: speech when local, screenshot/selected text/model prompts when submitted, memory snippets used for reasoning, diagnostics and feedback. Local execution is not equivalent to all data staying on-device.
- Document file/command/native permissions, storage/retention/deletion, model download sources, third-party components, account responsibility and how to stop/revoke/uninstall. Describe actual runtime limitations.
- Do not claim "the agent cannot access anything" or "completely secure." The current permissions record explicitly leaves application-control bypass qualification and other boundaries unresolved. Publish only verified claims and distinguish technical restrictions from instructions given to the model.
- Prepare terms appropriate to the chosen release/distribution and provider arrangement; obtain necessary review rather than treating generated wording as legal assurance. Add billing/refund terms only if charging is introduced.
- Reviews remain private until the user approves the displayed quote/name and publication. No automatic publication of private contact information.

**Done when:** every public promise matches the packaged build and a tester understands requirements, data flow and limitations before installing.

## 11. Freeze the candidate and run a small launch with a feedback owner

**Why final:** this confirms all earlier packages together; it is not a substitute for their ongoing checks.

- Review/checkpoint accumulated changes across the relevant repositories, exclude secrets/generated/private reference material, freeze exact builds and retain release artifacts/symbols. Existing broad test counts are historical unless they identify this candidate.
- Exercise clean installation, onboarding, speech, current Chrome/native context, personal recall, an authorized action, denial, Stop/Force Stop/recovery, sleep/relaunch and the first update. Use independent effect observations where actions mutate targets.
- Start with a small named cohort, first assisted then independent. Record installation success, first useful task, repeat use and why people stop. Maintain one prioritized failure ledger tied to builds and reproduction evidence.
- Block release for wrong-target effects, silent input replay, unusable cleanup/recovery, data loss, misleading permission boundaries or unacceptable resource pressure. Disable/defer unsupported capabilities rather than claiming broad support.
- Keep support instructions, known issues, a distribution pause/rollback procedure and a way to receive safe diagnostics. Add broader hardware/browser compatibility only after evidence.

**Done when:** independent users repeatedly complete the promised workflows, failures are diagnosable/recoverable and we can safely distribute a correction.

## Explicitly later

Scheduling; unattended long-running execution; isolated second-user desktops; automatic tab/window/project memory; continuous capture; extension/OpenClaw browser distribution; multiple agent integrations; mandatory Companion accounts; paid plans and hosted inference. These can be promoted only by an explicit scope decision, not by incidental implementation opportunity.

## First decisions to discuss

1. Test the existing local TTS and decide whether it is acceptable for release.
2. Validate local STT and combined resource behavior; settle speech asset delivery.
3. Choose the reasoning connection and any speech-provider alternative justified by those results, including whether CLIProxyAPI earns a place.
4. Set the three exact screen/native tasks and minimum personal-memory behavior.

After those decisions, package/onboard/update the frozen scope. Name/eye artwork can proceed as a bounded independent design task without broadening the technical product.

## References and evidence owners

- Current native context: [WINDOW_CONTEXT.md](WINDOW_CONTEXT.md).
- Implemented permission boundaries and gaps: [PERMISSIONS_IMPLEMENTATION.md](PERMISSIONS_IMPLEMENTATION.md).
- Speech state and evidence: [LOCAL_STT.md](LOCAL_STT.md), [LOCAL_TTS.md](LOCAL_TTS.md).
- Current API connection ownership: [API_CONNECTIONS.md](API_CONNECTIONS.md).
- Existing memory investigation: [MEMORY_ARCHITECTURE_RESEARCH.md](MEMORY_ARCHITECTURE_RESEARCH.md).
- Optional proxy's upstream claims/license: [CLIProxyAPI repository](https://github.com/router-for-me/CLIProxyAPI). Provider authorization is a separate qualification.
- Candidate updater and signature/feed requirements: [Sparkle documentation](https://sparkle-project.org/documentation/).
