# Computer Use — Oko module

Oko bundles the pinned native driver and a Swift JavaScriptCore helper. The app owns App grants, exact window binding and Stop. The driver handles macOS observation and input.

```text
Harness → Oko bridge and App grant → JavaScriptCore cell
                         ↑                        |
                         └── native call request ──┘
                                   → pinned CuaDriver → exact app window
```

Build from the repository root using `bash ComputerUse/scripts/bootstrap-build-tools.sh` and `bash ComputerUse/scripts/build-native.sh`. Xcode embeds the driver after verifying its provenance and signs each signed build with Oko’s identity. See [runtime API](../docs/cua/API.md) and [integration testing](../docs/INTEGRATION_TESTING.md).

## Where the driver comes from

The source is our fork, [`Veer376/cua`](https://github.com/Veer376/cua). [sources.lock.json](sources.lock.json) pins one commit of it. `scripts/prepare-sources.py` fetches exactly that commit into `vendor/`, and `scripts/build-native.sh` builds it. Oko never uses a driver somebody else built, and it does not touch a CuaDriver you have installed.

To change the driver, commit to the fork, put the new commit into `sources.lock.json`, and run `scripts/build-native.sh` again. Then check focus, typing, selection, click, scroll and Stop in a signed Oko, because the tests below never touch a real window.

## Tests

From this folder:

```sh
python3 -m unittest discover -s tests -p 'test_*.py'
uvx --from ruff==0.14.1 ruff format --check scripts/*.py tests/*.py
```

They check the pinned source, the build's manifest and how the driver is put into the app. GitHub runs the same two.
