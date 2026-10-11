# Dry-running stateful flows through source code

Purpose: cheaply uncover logical races or missing cleanup by **symbolically walking actual implementation paths**. This is source reasoning, not executing code. Never claim a dry-run reproduced an OS failure.

## Trace format

Choose a user-visible invariant and identify the relevant functions/callbacks. For complex paths, record a small table:

| Step | Event / function | Active ID and phase | Owned resources | Guard / side effect |
| --- | --- | --- | --- | --- |
| 0 | Start event | session A; preparing | none | allocate A and mark held |
| 1 | Async startup pending | A; preparing | startup task | OS permission/device work may suspend |
| 2 | Release or cancellation | A; released | abort/stop pending startup | invalidate A for future callbacks |
| 3 | Startup resumes late | still released or newer B | OS recorder may briefly exist | check A's identity and cancel/abort old capture before publishing |

Rows are a **hypothetical event order** until grounded in the current functions. Read code to establish what really happens, and record any hidden assumptions about OS scheduling or callback delivery. For every external or asynchronous boundary, ask:

- What state can change while this call is suspended? What ownership token was captured?
- Does a new recording/turn make the old callback invalid? Which guard rejects it?
- What happens if cancellation races with startup, completion, failure, or a timer firing?
- Are native resources stopped synchronously where required, then fully disposed on all exits?
- Can one event be delivered twice, in a different order, or after the UI has disappeared?
- Does a fallback warning change a terminal state, or vice versa?

## Scenarios worth tracing (only when relevant)

1. **Push-to-talk:** user presses; permission/start is pending; user releases; permission resolves; user immediately presses again. Inspect `VoiceCaptureLifecycle`, recorder ownership and controller callbacks. Expected invariant: only the active session may own capture or publish results.
2. **Streaming answer:** Codex turn A streams tokens; user interrupts and starts turn B; an old A token or completion arrives afterward. Inspect generation checks, rendering queues, process stop, and conversation state. Expected invariant: A cannot replace B's text or thread identity.
3. **Audio device change:** while holding PTT, the engine emits a configuration-change notification; audio and session tasks may still be active. Inspect tap/engine ownership, notification timing, failure/recovery handling and key-up ordering. Expected invariant: no stale recorder, unbounded retry, or unauthorized restart. **Do not assume recovery currently exists.**
4. **Floating panel:** expansion, streamed text height changes, user scroll, pointer crosses a display edge or leaves the content region. Inspect focus, event acceptance, frame placement, collapse and observer/timer lifetimes. Expected invariant: usable reading area without stealing another app's keyboard focus.

## Turn observations into proof

If a trace suggests a defect, identify the exact branch that permits it and choose one:

- deterministic XCTest with a controllable deferred callback / fake clock;
- native panel integration check;
- opt-in signed macOS acceptance test;
- instrumentation for a suspected CPU/memory cost.

Show only the shortest meaningful trace in the audit report. If the actual code prevents the failure, mark the path **protected** rather than reporting an issue. If the ordering cannot be established without a real device, mark **needs validation** and state how to test it.
