# Native and service acceptance

`ComputerControl/` contains signed-driver, desktop, and programmatic-agent suites. `Voice/` contains microphone and speaker smoke tests. Their existing environment flags keep them opt-in; the automated fixture gate does not enable them.

[Integration testing](../../docs/INTEGRATION_TESTING.md) documents the commands and acceptance boundaries. Native fixture evidence is separate from real user-task success.
