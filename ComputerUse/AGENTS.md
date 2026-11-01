# Engineering guardrails

## Change control

- Inspect the working tree, worktrees, and ownership of relevant processes before editing. Never discard, overwrite, or absorb another agent's work without authorization.
- Keep production changes within the requested scope. Preserve experimental work separately; do not silently introduce inactive backends or old compatibility implementations into production.
- Make focused changes with clear module ownership. Keep refactors, formatting, and behavior changes in separate, reviewable commits where practical.
- Preserve external tool contracts and lifecycle semantics; coordinate and regression-test changes that affect consumers.
- Do not modify third-party source without recording a reviewed patch, pinned upstream identity, and regression tests.

## Runtime safety

- Never broaden permissions, allowed applications, foreground activation, coordinate input, browser access, or credential scope implicitly. Require explicit authorization and verify the resulting policy.
- Preserve the distinction between **not dispatched**, **completed**, and **unknown after dispatch**. Never automatically retry an operation with an uncertain effect.
- Fence new input immediately on Stop, reset, authorization loss, or connection retirement. Release ownership only after confirmed cleanup; failures must remain recoverable without transferring stale authority.
- Never log secrets, capability tokens, evaluated code, clipboard content, raw accessibility text, or screenshots in standard diagnostic events. Bound and sanitize diagnostic metadata.

## Verification and delivery

- Run formatting, linting, type checks, and applicable tests before committing. Fix failures rather than bypassing hooks or narrowing tests to obtain a green result.
- Add regression tests for changed behavior, particularly authorization, native targeting, failure classification, Stop, cleanup, and installation boundaries.
- Keep automated fixture results distinct from real signed-app, macOS-permission, packaging, and GUI acceptance; do not claim those outcomes without running them.
- Verify installer contents and installed-runtime compatibility whenever build paths, dependencies, tool schemas, or module locations change.
- Report exact results, skipped checks, remaining risks, and commit references. Do not claim a deployment or successful integration from a source build alone.
