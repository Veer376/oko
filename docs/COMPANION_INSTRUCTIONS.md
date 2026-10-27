# Companion instructions — current source contract

`Sources/Agent/CompanionInstructions.swift` owns the prompt text and deterministic section assembly. Shared behavior covers intent, context, authorized action, useful follow-ups, background operation and honest verification. Voice style is a separate section. Tool API mechanics remain in the tool contract.

Shared instructions use headings for intent and context, execution and proactivity, tool use and content boundaries, verification and completion, and response presentation. Execution guidance explicitly favors completing authorized actions through supported tools, including navigating to and showing requested content, while respecting requests for explanation or instructions only. Voice instructions use brevity, progress updates and expression headings. These headings organize the existing strings; packet sections and routing are unchanged.

Voice style requests a brief starting heads-up for work that takes time and sparse, timely updates about significant findings, blockers or decisions affecting scope, approach or outcome. Authorized work continues unless user input is needed. This is model guidance; `CodexClient` currently excludes `commentary` messages from the automatic speech stream, so these instructions alone do not ensure audible progress updates.

## Routing and lifetime

When recording starts, `AppCoordinator` captures a value containing response mode and selected speech provider. Shortcut recording with the conversation panel closed selects the voice-assistant style. Recording while the panel is visible (including Settings), manual menu recording, and typed input use conversation style. The notch/pill is not the conversation panel.

The recording-ID binding transfers that value once with the final transcript. Opening/closing the panel afterward cannot change it. Empty, cancelled, duplicate and obsolete transcripts do not submit instructions or start a model turn. A shortcut press begins recording and captures the instruction context for either tap-to-toggle or hold-to-talk; final submission transfers it once. Silencing speech does not cancel agent work. Control–Option cancels the interaction without submitting its recording.

`CodexAgentCoordinator.Submission` retains the context through preparation, accepted steering and any retained queue entry. Each accepted steering input has its own context. Existing cancellation, target validation and uncertain-dispatch handling apply unchanged.

## Wire ownership

The pinned Codex 0.157.0 schema supports `developerInstructions` on `thread/start` and `thread/resume`. Both receive the shared rules. Eager preparation therefore remains metadata-only: no model turn, user message, screenshot or speech text is dispatched.

`turn/start` and `turn/steer` carry a separate versioned `Companion response instructions` text item alongside the unmodified user input. This is presentation guidance in the input channel, not a new developer-instruction API or a security boundary. The shared developer rule scopes it to the accompanying input and replaces earlier response sections. Conversation input explicitly resets earlier voice style, including during a running turn. This avoids resuming a thread on every request or using the experimental collaboration-mode override merely to change style.

Recognized packets are omitted from live user-message echoes and paged history projection. The server still persists them as input. Malformed/unknown-version text is not hidden. User text, skills, evidence/attachments and their ordering remain intact.

## Extending speech rules

Assembly orders response style first, then provider-specific speech sections. The provider is the captured selection, not a setting reread after transcription or dispatch. Add a named section in `speechSections(for:)` when a provider needs output instructions; callers, recording lifecycle and RPC construction do not need provider-specific branches.

All current provider mappings emit no additional instructions. No response tags are enabled by this change. Introducing tags later must also define how supported tags reach speech synthesis and how they appear in the text UI; model instructions alone do not implement that contract.

## Verification boundary

Deterministic tests cover routing, immutable recording-ID handoff, cancellation/silence, independent steering contexts, shared rules on start/resume, explicit style resets on a reused connection and history filtering. Native panel state is exercised in the unsigned XCTest host with a simulated voice owner and worker.

Automated checks establish data flow and lifecycle behavior. They do not establish model compliance, expressive speech quality, or signed-app/hardware acceptance. Those require a separately authorized live trial. The running installed app is not changed by the test build.

Verified on 26 October 2026: `scripts/test-integration.sh automated` passed 411 XCTest cases and 11 Python cases with zero failures. The focused client/steering/input handoff run also passed before the final adapter-refusal regression was added. Existing visual fixture bytes were backed up, restored and verified after the native rendering tests.
