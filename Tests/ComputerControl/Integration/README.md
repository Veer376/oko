# Integration tests

**Question:** Do boundaries between Swift coordinators, Codex transport, Computer Use, permissions and lifecycle handling behave correctly?

Current examples: `Tests/CompanionIntegrationTests.swift`, `Tests/Voice/Transcription/VoiceToAgentIntegrationTests.swift`, `Tests/App/WorkspaceLifecycleIntegrationTests.swift`, `Tests/ComputerControl/ComputerUseBridgeTests.swift` and `scripts/test-upstream-native.sh`. Some are simulated/hosted; native signed GUI evidence must be identified separately.

The Python diagnostic join and closed-journal contract tests live here: `test_reliability_integration.py` and `test_reliability_closed_journal.py`. They do not operate the user's desktop.

**Rule:** State whether the test was mock-only, source-built, or run through the real signed Companion. An integration test's completion is not sufficient evidence that a requested macOS effect occurred.
