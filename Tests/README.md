# Tests

Tests follow the feature they exercise; XCTest suite names stay stable when files move.

| Directory | Coverage |
| --- | --- |
| `Agent/` | Shared conversation behavior, Codex adapter, harness, authorization, transport, commands, and skills |
| `Voice/` | Capture, transcription, synthesis, playback, and model setup |
| `Presentation/`, `App/` | Hosted UI, input, setup, shortcuts, and app lifecycle |
| `Context/`, `ComposerInsert/`, `Permissions/`, `Markdown/`, `Diagnostics/` | Feature contracts and integration behavior |
| `ComputerControl/` | Swift bridge and Python analysis, integration, evaluation, and release contracts |
| `Benchmarks/` | Codex, harness, and speech benchmark code and offline scoring/format tests |
| `Acceptance/` | Explicitly enabled native hardware, signed desktop, and real-agent checks |
| `Support/`, `Fixtures/`, `CommandProbe/` | Shared test doubles/path lookup, deterministic assets, and the command probe target |

`scripts/test-integration.sh automated` runs the configured Swift fixtures and recursive Python tests. `scripts/test-p0-p4-source.sh` runs scoped Python, Computer Use, and diagnostics-viewer checks. Native/service checks retain their existing opt-in flags; source fixtures and signed Mac acceptance prove different boundaries. See [test modes](../docs/INTEGRATION_TESTING.md).

`Support/TestPaths.swift` anchors Swift fixture and repository paths independently of test-file depth. Python test directories have `__init__.py` markers for recursive discovery. XcodeGen compiles feature-owned Swift files and excludes Python modules and three compatibility symlinks used by managed documentation. The legacy TTS format tests load the [preserved benchmark](../evaluations/evidence/tts-mlx-2026-10-20/harness/benchmark-tts-mlx.py), without model inference.
