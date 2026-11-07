# Computer Use wrapper reliability — 7 November 2026

Scope: Swift Companion bridge, Codex dynamic tool, persistent JavaScript
evaluator, native CUA driver, and optional official Playwright MCP adapter.

## Confirmed evidence

| Boundary | Observation | Implication |
| --- | --- | --- |
| Deployed runtime | Installed configuration identifies release 8db0b4059bf7617b2409. Controlled signed P5 acceptance used frozen release 29d9faa39fb2961d47a5. | The running app has **not** been upgraded to the signed-tested P5 runtime. Latest source fixes cannot explain every failure in an older deployed runtime. |
| JS wrapper | P5.2 reproduced and fixed five parser/binding bugs; P5.3 reproduced and fixed worker timer, rejected-promise and authorization races. | These were real runtime defects, but are not conclusively linked to the reported WhatsApp incident. |
| WhatsApp (historical Oct 30) | Agent attempted search but typed into the open composer. A click receipt was insufficient to prove a UI change; delivery was uncertain; screenshot showed a Stage Manager thumbnail. | Semantic selection, observation provenance and delivery verification were mixed. This is not proven to be a JS crash. Never blindly retry uncertain input. |
| WhatsApp (Nov 7, 00:58–01:01 IST) | Existing review at docs/reviews/CUA_RECENT_RUN_2026-11-07.md plus app diagnostic events identified four failures: ambiguous window, rejected keyboard modifiers, window_not_key during typing, and an AX string treated as an array. The app later showed an outgoing bubble and empty composer, but a separate provider HTTP 429 ended the interaction unsuccessfully. | Semantic/API mistakes and a focus-related refusal are confirmed; IPC loss is not. An unsuccessful final agent result does not authorize sending a message again. The outgoing bubble is not proof of service-side delivery. |
| API catalog | Full regression initially failed: Diagnostics Viewer omitted five browser operations from the canonical CUA method list. | Confirmed cross-component contract drift. Catalog and tests corrected. |
| Swift JS transport deadline | ComputerUseBridge accepts timeout_ms up to 90 seconds, but the transport default was 40 seconds. | Fixed by per-JS-call deadline = max(base, JS budget + 15 seconds), keeping host cleanup deadlines independent. Added Swift regression. |
| Diagnostic text projection | CodexToolDiagnosticPayload.result accepted only text, while the tool bridge emits inputText. | Fixed: both text kinds now enter only the bounded, opt-in, redacted capture path; images remain excluded. |
| Host socket backpressure | Host-channel treated socket.write() returning false as lost connection, though the bytes are accepted into Node's writable buffer. | Fixed by a bounded 256 KiB queue admission check and no false disconnection on normal backpressure. Added deterministic regression. |
| Historical signed results | As documented in COMPUTER_USE_P2_EVALUATION.md, 17 signed-GUI cases contained 10 passes, five failures, two inconclusive, and zero complete correlated traces. | Historical fixed-fixture cohort, not a production error-rate estimate; independent observation and trace coverage are essential. |

No private WhatsApp messages or personal browser tabs were read for this
report. Original October incident evidence remains historical and partly
incomplete; cause must not be invented from later source changes.

## Existing hardened implementation

P5 already has one active cell, generation/lease fencing, typed outcomes,
bounded output, supervised evaluator worker, Stop/reset retirement, and
seeded fault-injection tests. Preserve these and fix only demonstrated
contract gaps rather than replacing the evaluator speculatively.

Useful independently maintained references:

- Codex exec-server: explicit process IDs, streamed sequenced output, process
  exit/closed notifications, bounded read cursors and termination:
  https://github.com/openai/codex/blob/main/codex-rs/exec-server/README.md
- Codex unified exec: centralized process lifecycle, cancellation, sandbox
  and approval handling:
  https://github.com/openai/codex/blob/main/codex-rs/core/src/unified_exec/mod.rs
- Microsoft Playwright MCP: browser-specific session ownership and explicit
  cleanup without replacing native UI automation:
  https://github.com/microsoft/playwright-mcp

These are reference patterns, not a reason to assume Codex internals are
drop-in-compatible with the Companion native driver.

Additional audited, directly relevant references:
- Codex managed MCP startup/recovery:
  https://github.com/openai/codex/blob/main/codex-rs/codex-mcp/src/rmcp_client.rs
- Microsoft Hybrid Computer Use: one desktop input lock and replay-only
  recoveries bound to a daemon instance and request ID (never automatic
  execution of a dropped mutation):
  https://github.com/microsoft/Hybrid-Computer-Use/blob/main/docs/CODE.md

## Release gates

| Gate | Required proof | Latest evidence |
| --- | --- | --- |
| G0 — Source | Full TypeScript, JS, Python and viewer contract checks; deterministic fault injection. | **PASS:** 282/284 JS (two intentional skips), 25 backend Python, 36/36 viewer, 70 scoped Python including seven new release checks; host backpressure test passed. |
| G1 — Runtime/transport | Worker crash, Stop before/after input, unhandled promise rejection, uncertain delivery, exact cleanup and no replay. | Existing P5 regression suite and previous signed fixture results; no newly claimed production effect. |
| G2 — Signed application | Frozen release hash, separate signed app identity, controlled fixture and independent target/sibling oracle, full trace coverage. | New broad **unsigned Debug** Swift integration reported 635 total, 631 passed, three skipped, zero failed (one not classified by the summary); result Passed. Earlier P5 acceptance passed in an isolated signed test identity. Installed app still has a **different** release. HOLD for production upgrade. |
| G3 — Workflow surrogate | Synthetic messaging UI with distinct Search/Composer, wrong window, Stage Manager interference, Stop and confirmed postconditions. | NOT RUN against current installed release. Never use a private WhatsApp conversation as a first regression fixture. |
| G4 — Deployment | Installed release identity and main runtime digest match the separately qualified candidate, with rollback retained. | HOLD: installed P3 profile does not match the P5 signed-acceptance candidate. |

The new read-only scripts/wrapper_release_gate.py checks profile schema,
release-directory identity, main JS entrypoint digest and exact expected
release. A mismatch returns exit 2, not a false success. Run:

    python3 scripts/wrapper_release_gate.py --expected-release 29d9faa39fb2961d47a5

The expected release must come from the signed acceptance record. This
check alone does not prove UI effects or native driver provenance.

## Next actions, ordered by impact

1. **P1 — Release alignment.** Stage the P5 candidate, verify artifact
   hashes, run G2 and G3 against the exact candidate, then install via
   a reviewed upgrade with rollback. Do not restart or overwrite an active
   user session merely to obtain a green metric.
2. **P1 — Observation identity.** Bind intended PID/window/snapshot to the
   action, validate the screenshot target, reject stale/ambiguous targets,
   and require independent readback where the task has consequential effects.
3. **P1 — Contract single source.** Keep CUA method list, wrapper, skills,
   catalog and accepted parameters covered by a cross-layer test. Today's
   viewer failure is the regression this gate must prevent.
4. **P2 — Failure provenance.** Correlate JavaScript evaluation, worker
   lifecycle, native RPC, actual delivery and independent app effects using
   bounded, content-free IDs and sequence numbers. Preserve unknown-effect
   outcomes rather than auto-retrying.
5. **P2 — Quantified reliability.** Report task oracle success,
   unintended effects, unknown delivery and missing traces separately.
   A small source-test cohort cannot establish zero production crashes.

Open structural follow-ups not disguised as fixed:
- **P1:** an authenticated host begin can succeed while its response is lost;
  Swift then lacks the returned lease and remains fail-closed. Design exact
  turn-ID-bound admission status/retirement on the existing privileged host
  channel, with lost-reply fault injection and no model-visible authority.
- **P2:** map malformed local tool arguments to not_dispatched rather than
  generic unknown transport failure when no call could have been sent.
- **P2:** when the optional Playwright MCP subprocess exits unexpectedly,
  invalidate its cached client and classify in-flight effects without replay.
- **G2/G3:** synthetic cross-window messaging task plus a signed Companion
  candidate with matching backend build and independent oracle remain pending.

The audit made no changes to the running installed Companion, TCC, personal
WhatsApp content, or the pinned authoritative native driver.
