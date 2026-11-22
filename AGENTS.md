# Oko — Engineering Contract

Keep changes scoped and proportional to this native Swift/macOS app. Prefer existing boundaries over new layers or dependencies.

- **Structure deliberately.** Give each responsibility one owner, keep external details at the edge, and generalize only where variation is real. Follow the `structure` skill for any change that adds or moves code.
- **Trace before editing.** Read the implementation, callers, resource owners and tests. Define the expected behavior, failure/cancellation paths and verification.
- **Illustrate non-obvious flows.** Keep a compact plain-text map or input/output example beside code that assembles or transforms data; show actual ordering and update it with behavior changes.
- **Keep comments timeless.** Explain permanent domain behavior and invariants; never reference roadmap milestones, slice numbers, or conversation-local labels (such as "Moment B" or "Slice 1") in source comments.
- **Write idiomatic Swift.** Follow Swift naming and API conventions, use narrow access control, and prefer structured concurrency. Make resource ownership and lifetimes explicit. Respect actor isolation and `Sendable`; handle cancellation and recheck relevant state after suspension.
- **Organize feature docs.** Within `docs/`, extend existing feature folders when documenting new logic. Keep prose concise and readable. Reorganize as needed without further approval; preserve content, update links and the documentation index, and report what moved.
- **Design UI first.** Develop and verify UI changes in the appropriate [Design/](Design/README.md) feature folder, following the current design state, shared tokens and [signature](Design/SIGNATURE.md). Keep artifacts organized and reusable; then port the verified result to Swift and validate native behavior.
- **Keep behavior truthful.** Distinguish silence, cancellation, warnings and terminal errors. Make failures observable without secrets; cleanup and interruption must leave the app usable.
- **Validate proportionally.** Run focused tests; cross-component changes require `scripts/test-integration.sh automated`. Follow [manual acceptance](docs/INTEGRATION_TESTING.md) where relevant. Fixtures and signed hardware prove different things. Report skips and unknowns; measure before making performance claims.
