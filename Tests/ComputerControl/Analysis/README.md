# Unit and contract tests

**Question:** Given controlled inputs, does a function, component or module satisfy its documented behavior?

Current examples: `Tests/Diagnostics/DiagnosticStoreTests.swift`, `Tests/ComputerControl/ComputerUseBridgeTests.swift` (mostly contract/state-machine checks), `Tests/ComputerControl/Analysis/test_reliability_analysis.py` (classification rules), `Tests/ComputerControl/Evaluations/test_reliability_evaluation.py` (scorer rules) and `ComputerUse/tests/*.test.mjs`. Unit tests use synthetic/mock inputs and do **not** establish signed-app task success.

**Verification:** Run `bash scripts/test-p0-p4-source.sh` for scoped Python/Node checks, and `scripts/test-integration.sh automated` for Swift/app checks. Keep test totals and intentional skips visible. Relocate Swift or Node tests only after updating their respective runners and proving unchanged discovery counts.
