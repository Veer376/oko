# Tests

Tests follow the feature they exercise. The name of a suite stays the same when its file moves.

| Folder | What it tests |
| --- | --- |
| `Agent/` | Chats, requests and answers, sign-in, commands, skills and memory. `Harness/` is about `OkoAgentRuntime` |
| `OkoActions/`, `HostActions/`, `Present/` | Reading the actions in an answer, and carrying them out: write into a field, open something, point, press keys |
| `Voice/` | Recording, speech to text, the end of a hands-free turn, speaking, and the voice models |
| `Stage/` | Marks on the screen, and canvases |
| `Presentation/`, `App/` | The notch, the first start, the text field, shortcuts, and sleep and wake |
| `Context/`, `Permissions/`, `Markdown/`, `Diagnostics/` | What Oko sees, what it may read, how text is drawn, and the log |
| `ComputerControl/` | The Swift side of the driver, and the scripts that use it |
| `Setup/` | `scripts/setup.sh`, with stand-ins for every program it calls, and whether the licence notices name the versions Oko uses |
| `Acceptance/` | Checks with real hardware, permissions or a model. They run only when you switch them on |
| `Evals/`, `Benchmarks/` | Runners for [evals](../evals/README.md), and [benchmarks](Benchmarks/README.md) |
| `Support/`, `Fixtures/`, `CommandProbe/`, `CanvasWorkWindow/` | Shared stand-ins, recorded data, and two small helper programs |

`scripts/test-integration.sh all` runs every Swift test of the app, the Python tests in this folder, and the one about putting the driver into the app. Tests that need hardware, a permission or a model skip themselves. The packages have [tests of their own](../CONTRIBUTING.md#run-the-tests). `scripts/test-integration.sh automated` runs a list of suites kept by hand in the script. [Contributing](../CONTRIBUTING.md) says which tests fail today, and [test modes](../docs/INTEGRATION_TESTING.md) describes the switches. A pass with stand-ins and a pass on a signed Mac prove different things.

`Support/TestPaths.swift` finds fixtures and files of the repository, however deep a test lies. Python test folders have an `__init__.py`, so that they are found. XcodeGen compiles the Swift files and leaves the Python ones out. The old text-to-speech format test loads a [kept benchmark](../evaluations/evidence/tts-mlx-2026-10-20/harness/benchmark-tts-mlx.py), without running a model.
