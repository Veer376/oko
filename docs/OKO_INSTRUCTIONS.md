# Oko instructions

The bundled [agent and voice prompts](../Resources/prompts/README.md) define identity and style, using the app bundle's display name. `PromptDocuments` parses and composes them; `AgentInstructions` adds the presentation handoff and builds the input packet. Tool behavior and permissions are defined outside the prompts.

## Routing and lifetime

When recording starts, `AppCoordinator` captures a value containing response mode and selected speech provider. Shortcut recording with the conversation panel closed selects the voice-assistant style. Recording while the panel is visible (including Settings), manual menu recording, and typed input use conversation style. The notch/pill is not the conversation panel.

The recording-ID binding transfers that value once with the final transcript. Opening/closing the panel afterward cannot change it. Empty, cancelled, duplicate and obsolete transcripts do not submit instructions or start a model turn. A shortcut press begins recording and captures the instruction context for either tap-to-toggle or hold-to-talk; final submission transfers it once. Silencing speech does not cancel agent work. Control–Option cancels the interaction without submitting its recording.

`CodexAgentCoordinator.Submission` retains the context through preparation, accepted steering and any retained queue entry. Each accepted steering input has its own context. Existing cancellation, target validation and uncertain-dispatch handling apply unchanged.

## Wire ownership

The pinned Codex 0.157.0 schema supports `developerInstructions` on `thread/start` and `thread/resume`. Both receive the shared rules. Eager preparation therefore remains metadata-only: no model turn, user message, screenshot or speech text is dispatched.

`turn/start` and `turn/steer` carry a versioned `Oko response instructions` text item alongside the unmodified user input. The shared developer rule scopes the packet to the current input. Conversation input explicitly resets earlier voice style, including during a running turn. The packet does not grant permissions.

Recognized packets, including those saved under the former name, are omitted from visible echoes and history. Codex still stores them as input. Malformed or unknown-version packets remain visible as user text.

## Verification boundary

Deterministic tests cover routing, immutable recording-ID handoff, cancellation/silence, independent steering contexts, shared rules on start/resume, explicit style resets on a reused connection and history filtering. Native panel state is exercised in the unsigned XCTest host with a simulated voice owner and worker.

Automated checks establish data flow and lifecycle behavior. They do not establish model compliance, expressive speech quality, or signed-app/hardware acceptance. Those require a separately authorized live trial. The running installed app is not changed by the test build.
