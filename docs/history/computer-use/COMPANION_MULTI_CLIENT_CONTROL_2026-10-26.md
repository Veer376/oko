# Companion multi-client control — 26 October 2026

Installed backend release **`5b19125a40e8111d47db`**, committed in the backend repository as **`a74acf4e9bfba448fd8b81cf12c9f11ed0d5c512`**, permits ChatGPT and Companion to remain connected simultaneously. One controller owns desktop actions across JavaScript cells. An idle MCP connection alone no longer blocks the other host.

Companion keeps its existing trusted host channel: accepted turns acquire control lazily; completion, Stop, expiry and disconnect retire native/browser work before transfer. Standalone MCP clients call `release_control` when finished. Reset also releases control; standalone control expires after 60 seconds without a pending cell. Every release clears evaluated bindings. Busy requests are refused rather than queued/replayed. Legacy, dead or uncertain owners stay fenced. Duplicate compatibility notifications join their original cleanup without retiring a later session.

Companion's bridge preserves bounded owner metadata and clears only an unadmitted provisional local session after trusted startup refusal. Error guidance distinguishes incompatible registered clients from an active foreign controller; stopping one client cannot release another's controller. These bridge safeguards and their tests, including previously uncommitted ownership corrections, are included in the Companion commit. Updated display wording awaits the next app build; the backend behavior is active for new connections without rebuilding Companion. No Companion or ChatGPT GUI application was restarted during this backend rollout.

## Verification

- Backend: **246 Node tests** and **110 Python tests** passed.
- Companion: **418 automated integration tests** passed before the final display-wording refinement; **27 focused bridge tests** passed on the final source. Auxiliary Python checks in the integration script passed.
- Frozen signed runtime: **10 exploratory + 30 final** handoff/Stop/native-session trials; connecting during active control, renewal with an idle peer, production idle expiry and isolated idle/active crash fencing passed. Disposable helpers retired with explicit native cleanup proof.
- Actual installed runtime: **two rounds** of the original browser-list snippet, between-cell contention, trusted-host Stop transfer and fresh bindings passed while both transports stayed connected. Final native sessions and unresolved cleanup were zero.
- All **28,127** installed inventory hashes match the frozen release. Existing helper binary/signature, macOS permissions, saved native scope and browser configuration references were preserved. The verified legacy ChatGPT MCP server was stopped normally under maintenance admission and removed its own marker. Previous profile/bootstrap and personal skill are recoverably retained.

Signed lab Stop acknowledgement measured median 2.22 ms / p95 3.73 ms over 40 trials. The complete scripted handoff scenario measured median 1,256.69 ms / p95 1,605.31 ms, including native inventory and fresh-session work. These are local measurements, not reference parity or agent reasoning timings.

The first idle-expiry harness expected ordinary output despite its deliberately shortened native policy also expiring. The runtime correctly refused evaluation with `native_context_reset`; the corrected harness verifies renewal and a fresh observation. Failed/interrupted trials are retained separately. The final frozen run completed every declared scenario.

Generated evidence and build outputs are excluded from commits. Local backend evidence: `/Users/aryaveer/Projects/companion-computer-use/research/evidence/multi-client-control-2026-10-26/`. Current contract and rollout details: [backend multi-client control](/Users/aryaveer/Projects/companion-computer-use/docs/MULTI_CLIENT_CONTROL.md).

Actual Companion GUI Force Stop, browser-tab effects and broader reference equivalence are not established by these checks. Native/browser cleanup failures remain fenced; no automatic crash takeover or PID-based lock deletion was added. Existing unrelated app and native/vendor work remains outside these scoped commits.
