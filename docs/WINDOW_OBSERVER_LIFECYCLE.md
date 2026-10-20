# Detached window-observer lifecycle

The native observer now retains the canonical dispatch owner across action return and worker-thread boundaries. Session cleanup releases only its owner's detached focus-protection lease and pending late-window report. Runtime destruction does the same for its scope. Public session labels cannot choose ownership.

The previous implementation kept process-wide observer/report slots without a lifecycle owner. A hermetic test through canonical dispatch and the actual platform cleanup hook reproduced a successful cleanup acknowledgement while the observer remained present. The failing source and result are retained with the correction in `research/window-observer-session.json`.

Publication and cleanup now share one lock order: observer slot, then late-report slot. Publication checks the captured Stop/authorization state while holding the observer lock. A snapshot that resumes after Stop cannot re-arm; a native observation completing after cleanup cannot republish its result. Late reports can be consumed only by their own innermost canonical session. A failed thread launch removes only its own observer identity.

The existing single desktop observer remains shared: a new action or intentional activation supersedes the previous observer. Observation deadlines are unchanged. A native read already admitted before retirement may finish afterward; its stale result is discarded. This correction does not claim the target application has settled or undone previous input.

Verification covers exact-session and runtime cleanup, different runtimes with the same public label, resumption after Stop, owner-only report consumption, and a read deliberately paused across cleanup. Nested ancestry checks exercise the existing canonical-dispatch test boundary. These hermetic tests use synthetic window observations without a real macOS suppression entry; signed fixture regressions cover native input and host Stop behavior separately.

Previous paired comparison results belong to helper `7a6d24ba` and require reproduction after this shared lifecycle correction. Remaining crash/disconnect, expiry, held-input and foreground-contention breadth is tracked under N5. Full native compatibility and signed Companion integration remain unaccepted.

Signed helper SHA256: `377ad9b104e26faa30931d64cacf18a655128623f83bf9993dfe8b65a325b483`. Verification: 724 platform tests (6 ignored), 1,068 core tests (1 ignored), 329 CLI tests, 39 signed native assertions and 34 host-controlled Stop assertions pass. All 1,473 reference inventory entries remain unchanged. Owned helper, fixture and sentinel are stopped. Main Companion, default backend and TCC settings are unchanged.
