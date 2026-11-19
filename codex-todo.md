# Codex diagnostics follow-ups

## D01 — Interaction → tool call → internal operation traces

Requested 26 October 2026 after slow Chrome acquisition and duplicate-tab behavior. Status: **core source instrumentation and bounded inspectors verified; not deployed or live-measured**. [Implementation/validation checkpoint](docs/BROWSER_TARGETING_IMPLEMENTATION_2026-10-26.md). Browser requirements are in [computer-use-todos.md](computer-use-todos.md). Extend the existing diagnostic stores and inspectors rather than add another logging system.

### Correlation

- [x] Carry trusted local IDs through interaction/submission/host run → toolCallID → backend journal/execution → operationID/phase spans; retain original ownership on cancellation/late work and cleanup. Denied unauthenticated calls remain uncorrelated.
- [x] Extend `CodexToolContext`, dynamic-tool dispatch and `ComputerUseBridge` with an out-of-band diagnostic envelope. Correlation is not authorization; it does not belong in model-authored JS or page content.
- [ ] Record build/runtime/protocol identity, scenario ID, configuration fingerprints excluding credentials, process-local monotonic durations, bounded counts, omissions and capture health. Do not subtract unrelated process clocks.

### Phase coverage and timing

- [ ] Distinguish tool receipt/admission, bootstrap/MCP initialize, worker spawn/provider construction, extension connection, CDP readiness, target resolution, permission decision, document validation, snapshot/locator work, response serialization, host receipt and UI publication.
- [x] Mark observed cold/warm/reused worker/browser state, operation/action category, local target/document aliases, counts, outcomes, failure correlation, delivery and cleanup. Worker readiness and returned CDP readiness are separate.
- [ ] Separate model/tool-request wait from tool execution and target effect. Browser RPC completion does not independently prove delivery or visible effect; acceptance uses a target-side fixture oracle.
- [ ] Trace Stop request, revocation, last dispatched input/operation, pending cleanup and acknowledgement. Preserve uncertain outcomes rather than automatically retry them.
- [x] Update main/backend reader schemas, allowlists, export/redaction and tests alongside writers. Browser operation/action and failure correlation survive fixture inspection/export.

### Inspection and reproduction

- [x] Add one bounded joined interaction inspection with per-tool source coverage and existing tool/operation selectors. Rotated/omitted/dropped/unpaired evidence stays explicit. Larger histories still require source pagination/narrower selectors; this is not a complete atomic audit export.
- [ ] Retain failed trials before normal retention prunes them. Fixture reproduction bundles contain frozen build/configuration identity, scenario/seed, preconditions, scripted operations, independent target observations and timing distributions.
- [ ] Keep metadata inspection/reconstruction distinct from executing a reproduction. Ordinary metadata excludes raw JS, URLs/titles, DOM/page text, selectors, typed values, tokens and clipboard content. Content capture uses the existing explicit bounded opt-in model.
- [ ] State reproduction limits: arbitrary authenticated pages, network responses, user edits and credentials cannot be recreated from metadata alone. No promise to replay every real interaction or automatically re-execute uncertain input.
- [ ] Validate cold connection, warm read, stale/wrong target, permission denial, cancellation, late result, worker crash and collection loss; prove the inspector can distinguish their causes.

Source anchors: `Sources/Diagnostics/`, `Sources/Agent/CodexClient.swift`, `Sources/ComputerControl/ComputerUseBridge.swift`, `docs/agent/CODEX_LATENCY.md`; backend `src/diagnostics.ts`, `src/runtime.ts`, `src/extension-worker.ts`, `src/extension-provider.ts`, `scripts/diagnostics.py`.
