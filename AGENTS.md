# Oko — Engineering Contract

Keep changes scoped and proportional to this native Swift/macOS app. Prefer existing boundaries over new layers or dependencies.

- **Structure deliberately.** Give each responsibility one owner, keep external details at the edge, and generalize only where variation is real. Follow the `structure` skill for any change that adds or moves code.
- **Recommend cleanup.** When growth, duplication or anti-patterns weaken ownership, boundaries or maintainability, propose a focused cleanup or reorganization with its concrete benefit.
- **Trace before editing.** Read the implementation, callers, resource owners and tests. Define the expected behavior, failure/cancellation paths and verification. `Sources/` is authoritative; architecture docs may include proposals. Update `project.yml` for build configuration changes.
- **Own resources and ordering.** Give each recording, turn, window, timer, observer and child process one owner. Respect actor isolation and `Sendable`. Recheck cancellation and session/generation after suspension. Walk normal, cancelled and out-of-order flows through the actual code.
- **Keep behavior truthful.** Distinguish silence, cancellation, warnings and terminal errors. Make failures observable without secrets; cleanup and interruption must leave the app usable.
- **Preserve native UX.** Use familiar icon controls with tooltips and accessibility labels; retain text for status, unfamiliar and destructive actions. Verify affected audio, shortcuts, focus, displays and permissions in their native context.
- **Validate proportionally.** Run focused tests; cross-component changes require `scripts/test-integration.sh automated`. Follow [manual acceptance](docs/INTEGRATION_TESTING.md) where relevant. Fixtures and signed hardware prove different things. Report skips and unknowns; measure before making performance claims.
- **Work safely.** Preserve others' changes and active sessions. Update affected behavior docs. Changing TCC, signing or credentials, elevating Codex permissions, and real-hardware testing require specific authorization.
- **Keep Codex replaceable.** Raw Codex payloads (`CodexJSON`), method names and config keys stay inside `Sources/Agent`; features keep their logic in Oko types and translate at that boundary. Name any new dependence on a Codex-only capability before building on it. This applies to new work; fix an existing leak only when that file is already being changed. See [decisions 08 and 10](docs/DECISIONS.md).
- **Respect driver ownership.** Computer-use changes must follow [ComputerUse/AGENTS.md](ComputerUse/AGENTS.md), including its authoritative fork, pinning, signing and session-preservation rules.

## Skills

Load the matching skill from `.agents/skills/` before starting that kind of work.

- [`structure`](.agents/skills/structure/SKILL.md): shaping any change that adds, moves or generalizes code.
- [`audit`](.agents/skills/audit/SKILL.md): read-only review of existing code and boundaries.
- [`diagnose`](.agents/skills/diagnose/SKILL.md): explaining a reported failure or an evidence gap.
- [`interaction-forensics`](.agents/skills/interaction-forensics/SKILL.md): reviewing one completed, failed or interrupted interaction end to end.
