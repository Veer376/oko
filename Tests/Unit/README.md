# Unit and contract tests

**Question:** Given controlled inputs, does a function, component or module satisfy its documented behavior?

Current examples: `Tests/DiagnosticStoreTests.swift`, `Tests/ComputerUseBridgeTests.swift` (mostly contract/state-machine checks), `Tests/test_reliability_evaluation.py` (scorer rules) and `ComputerUse/tests/*.test.mjs`. Unit tests use synthetic/mock inputs and do **not** establish signed-app task success.

**Verification:** Run the existing Swift test runner (`scripts/test-integration.sh automated`) and `cd ComputerUse && npm run check`. Keep test totals and intentional skips visible. Do not move old files until runner discovery is updated.
