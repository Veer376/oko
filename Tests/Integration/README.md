# Integration tests

**Question:** Do boundaries between Swift coordinators, Codex transport, Computer Use, permissions and lifecycle handling behave correctly?

Current examples: `Tests/CompanionIntegrationTests.swift`, `Tests/VoiceToAgentIntegrationTests.swift`, `Tests/WorkspaceLifecycleIntegrationTests.swift`, `Tests/ComputerUseBridgeTests.swift` and `scripts/test-upstream-native.sh`. Some are simulated/hosted; native signed GUI evidence must be identified separately.

**Rule:** State whether the test was mock-only, source-built, or run through the real signed Companion. An integration test's completion is not sufficient evidence that a requested macOS effect occurred.
