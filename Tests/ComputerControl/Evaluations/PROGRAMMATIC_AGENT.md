# Headless programmatic Oko agent evaluation

`Tests/Acceptance/ComputerControl/ProgrammaticAgentE2ETests.swift` is an **opt-in real-Codex** XCTest harness.

Unlike `codex exec`, it constructs Oko's **production** `CodexAgentCoordinator` and `CodexAppServer` with the **app-owned** `CodexRuntimeSettings.standard.home` (`~/Library/Application Support/MacVoiceCompanion/Codex`), never `~/.codex`. It injects a private Node backend constrained to bundle `dev.macvoicecompanion.computeruse.fixture`, reusing the installed signed `CuaDriverLocal.app` and the shared desktop ownership lease. It does not expose an unauthenticated local API, open the Oko composer, modify the installed CUA profile, or use the actual app's conversation defaults. This is a separate test-host process, **not** attachment to a running Oko GUI's stdio child process.

## Execute (deliberately explicit)

Prepare an already-running disposable signed Native Fixture from the project and confirm the same fixture's oracle is current. Supply a **fresh empty private** results directory:

```sh
COMPANION_P3_AGENT_E2E=1 \
COMPANION_P3_ORACLE='/absolute/private/fixture/oracle' \
COMPANION_P3_OUTPUT='/absolute/private/new-run' \
scripts/test-p3-programmatic-agent.sh
```

The harness selects a scenario via `COMPANION_P3_SCENARIO`: `click-a` (default), `click-b` (sibling targeting), `set-a` (exact text value), or `stop-fresh-a` (pre-dispatch Stop followed by a new request), or `stop-inflight-fresh-a` (in-flight JS transport Stop, explicit backend proof of zero native dispatch and completed cleanup, then a fresh fixture click). It verifies independent fixture counters/field state and Codex's terminal phase. Each run requires a new output directory and records `result.json`, app/backend diagnostic events and the interaction ID. It also captures a **read-only `timeline.json` join before XCTest exits**, so a later inspection does not falsely classify an already-terminated test host's diagnostic heartbeat as an active process with missing evidence. `diagnosticTraceComplete` and `toolEffectVerified` are independent outcomes. A model/tool success message **never** substitutes for independent fixture state. After a timeout it requests Stop, never retries an uncertain native effect.

**Safety gates:** a real running fixture bundle/process is required; native backend allowlist is fixture-only, desktop lease is shared with production, no browser access is enabled, and live tests are disabled by default. The test consumes app-owned Codex credentials but does not print them. Do not run while another desktop controller is active. A failed attempt remains in the evidence; do not rerun it solely to improve a score. As of the November 3 P3 investigation, the Swift test host **skips before Codex work** and `run-p3-fixed-cohort.py` **refuses before creating a cohort** if the macOS graphical session is locked or its lock state is unverified. Neither bypasses the screen lock. See `docs/history/computer-use/COMPUTER_USE_P3_ACCEPTANCE_2026-11-03.md` for retained locked-session failures.

**Limitations:** This exercises real Codex and native tooling without panel interaction, but does **not** prove signed Oko UI behavior, actual GUI Stop, microphone activation or the running app's process state. Preserve separate signed-GUI smoke tests for those areas. The output is a trial report, not a P3 reliability pass-rate claim.
