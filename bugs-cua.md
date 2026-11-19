# CUA bugs

## Entry rules

- Use `ID | Problem | Fix | Evidence | Status`; keep problem and fix to one sentence each.
- Record one confirmed defect per row; link evidence instead of adding incident narratives.
- Keep feature proposals and unresolved design questions in the [decision log](docs/history/computer-use/reviews/CUA_FIX_DECISIONS_2026-11-15.md).

| ID | Problem | Fix | Evidence | Status |
|---|---|---|---|---|
| CUA-001 | `query()` silently clips labels/values at 512 characters and identifiers at 256. | Preserve complete fields and fail explicitly when an observation exceeds output limits. | [Regression tests](ComputerUse/tests/native-contract-cleanup.test.mjs), [original probe](evaluations/cua-reliability-2026-11-15/api-sweep-results.json) | Implemented; automated regression passed |
| CUA-002 | AX observations discard native structured elements, leaving exact verification dependent on text extraction. | Return native structured elements so verification can retain target identity and value together. | [Facade](ComputerUse/src/runtime/facade.ts), [regression tests](ComputerUse/tests/native-contract-cleanup.test.mjs), [validation](docs/history/computer-use/reviews/CUA_CLEANUP_VALIDATION_2026-11-16.md) | Implemented; automated regression passed |
| CUA-003 | The foreground-allowed setting is unused by the provider, which always requests background input. | Reconcile the setting with effective native delivery support; defer foreground behavior and UI decisions. | [Host setting](Sources/ComputerControl/ComputerUseBridge.swift), [server](ComputerUse/src/server.ts), [provider](ComputerUse/src/native/provider.ts) | Deferred; requests explicitly refuse |
| CUA-004 | The wrapper reports unknown delivery for a background click the driver explicitly refused before input (`select_menu_would_raise_window`). | Report this specific refusal as `not_dispatched`, preserve the native explanation, and leave generic click errors uncertain. | [Incident and offline reproduction](evaluations/interaction-reviews/CC2E880A-D103-4BB4-A963-08C577D5363C/report.md), [native refusal](ComputerUse/vendor/veer376-cua/libs/cua-driver/rust/crates/platform-macos/src/tools/set_value.rs) | Open; reproduced in cleanup checkout |
