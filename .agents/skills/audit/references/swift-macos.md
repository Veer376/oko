# Swift / macOS / agent engineering — selective review prompts

Use only the sections applicable to the audited paths. Verify uncertain system behavior in current Apple/Swift documentation instead of relying on stale assumptions.

## Swift concurrency and state

- Locate the **single owner** of each mutable value or resource. Distinguish `@MainActor` UI controllers from actors or synchronized audio workers; main-actor isolation is not a reason to do blocking I/O on the main thread.
- Inspect every material `await` in lifecycle code. Between suspension and resumption the active interaction, transport, app focus, or recording may have changed. Confirm guards against stale identities and cancellation *after* the await and *before* UI/resource side effects.
- Confirm `Task` lifetimes and cancellation paths for normal completion, error, user cancellation, new session, sleep, and object deallocation. Check whether cancellation alone is insufficient because an OS callback or non-cooperative continuation may arrive late.
- Inspect `@Sendable` closures and bridging to CoreAudio/AppKit callbacks. Any `nonisolated(unsafe)` or `MainActor.assumeIsolated` should have a verified thread/actor precondition, not a hope based on typical scheduling.
- Avoid recommending blanket `Task.detached`, locks, actors, or reducers; require an actual ownership or synchronization need. Find duplicate state models only when both can affect real behavior.

## Audio / hardware

- Trace `AVAudioEngine` creation, input format and sample-rate conversion, tap install/remove, frame buffering, stop/halt/abort, and config-change notifications. An input-device change can invalidate the existing engine/format; avoid restarting from within a notification callback without understanding execution context.
- Permission authorization and capture health are distinct: report TCC denial, missing input, interruption, mute/silence, provider timeout, and malformed audio separately. A TCC-approved app can still lose input mid-capture.
- Verify one active recorder at a time and that key-up releases hardware **before** slower network/finalization awaits. An interrupted recorder must not resurrect after cancellation, and a failed capture must not submit stale audio.
- Account for simultaneous audio events, bounded retry and backoff, repeated taps, timestamps, no-signal vs no-frames, audio privacy and memory-retention limits. Don't propose automatic recovery unless the lifecycle owner can gate it safely.

## AppKit / SwiftUI / macOS session

- Check window styles (`.nonactivatingPanel`, `ignoresMouseEvents`, key/main restrictions), focus restoration, long-content scrolling, card collapse, screen-edge placement, negative display coordinates, and multi-display transitions.
- Verify observers/hotkeys/timers are removed and rearmed correctly during hide, deactivate, sleep and wake; do not simulate real OS sleep by publishing notifications to the global workspace center.
- Different build signing identities/test hosts can have different microphone/TCC grants. Don't equate a successful unsigned test with working real permissions. Avoid TCC resets or replacing the live app as part of an audit.
- When claiming a 120 Hz cursor timer or streaming text is slow, request Time Profiler / Core Animation / allocation evidence before prescribing throttling or caching. Keep low-latency interaction as a product invariant.

## Services, security, and agentic coding

- The Codex App Server adapter and voice providers are transport boundaries. Look for process/pipe lifecycle leaks, partial-line JSON-RPC framing, EOF, timeouts, stream ordering, completion vs interruption, reconnect strategy and bounded buffering. Check actual code and tests before asserting defects.
- Preserve the current read-only Codex sandbox and no-approval policy. User-provided model content is untrusted; never let streamed text silently enable tool execution, file mutation or permission escalation.
- Keep provider credentials and transcripts out of logs, test fixtures and error UIs. Development environment keys are not a production distribution/auth model.
- Optimize for **agent legibility**: a newcomer should locate the owning controller and tests quickly, change one clearly owned contract, run deterministic checks, and learn from explicit failures. Prefer thin seams for unstable dependencies over speculative layers or massive interfaces.

## Verification levels

1. **Static reasoning:** establishes what the checked source permits; event ordering and environment remain assumptions.
2. **Unit tests:** validate isolated decisions, parsing, geometry and fake-driven lifecycles.
3. **Integration tests:** validate combined production components, potentially with simulated providers or actual native panels.
4. **Signed running-app / hardware tests:** establish behavior under real input, permissions, global shortcuts, device changes, focus and sleep/wake.
5. **Profiling / CI:** performance claims require measurements; automation gates are meaningful only when actually configured and run.

For each finding, state which level supports the claim and what stronger level is still needed.
