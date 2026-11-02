# Computer Use inside Mac Voice Companion

**Driver provenance:** only [`Veer376/cua`](https://github.com/Veer376/cua) is the source of native driver changes. Frozen Node runtime and macOS-signed CuaDriver are distinct components. The live configured driver must be `/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local`, not the official Cua product. See `ComputerUse/sources.lock.json` and `ComputerUse/AGENTS.md` for source/build/install gates.

## Source and execution boundary

The **authoritative native-only Computer Use source** lives in [`ComputerUse/`](../ComputerUse/README.md) in this repository. Its original commits were imported with Git subtree rather than copied without history. The original standalone checkout and experimental research remain available for recovery; it is no longer the development location for production Computer Use changes.

```text
Mac Voice Companion (Swift app)
  ComputerUseBridge / ComputerUseTransport
     |  accepted-turn admission + Stop / Force Stop
     |  MCP stdio + trusted host-control FD 3
     v
Installed frozen Computer Use runtime (separate Node.js process)
     |  isolated JavaScript evaluator + lifetime/ownership fence
     v
Signed CuaDriver (separate native process)
     |  macOS Accessibility / Screen Recording authorization
     v
Explicitly authorized native applications
```

A single repository **does not** put arbitrary evaluated JavaScript or the native driver inside the Swift app process. Each process owns its own lifetime and cleanup; no source-file relocation grants additional permissions or enables coordinate input. The signed driver remains independently provisioned and subject to macOS permissions.

## Contracts

Companion exposes only `cua_repl_js` and `cua_repl_js_reset` to its agent and maps them to the backend's `js` and `js_reset` tools. The backend also contains the standalone `get_status`, `release_control`, and `js_add_node_module_dir` tools, with access limited by its operating mode. The installed backend must perform the existing MCP handshake and reject stale host capabilities. The server identity stays `companion-computer-use` to preserve protocol compatibility.

The Swift host owns accepted-turn authority and Stop/retirement. The backend owns persistent JavaScript execution, native driver admission and desktop leasing. Neither side automatically replays native effects whose outcome is unknown. Runtime packages are immutable and selected through private installed profiles, not loaded from the development checkout.

## Development and testing

From the repository root:

```sh
cd ComputerUse
npm ci --ignore-scripts
npm run check
uvx --from ruff==0.14.1 ruff format --check scripts/*.py tests/*.py
```

For native source verification, run `python3 ComputerUse/scripts/prepare-sources.py` from the repository root. It uses `ComputerUse/sources.lock.json` and the reviewed patch, not a nested Git submodule. The root GitHub workflow `.github/workflows/computer-use-quality.yml` runs the module's checks when its sources change. Swift bridge tests remain in [`Tests/ComputerUseBridgeTests.swift`](../Tests/ComputerUseBridgeTests.swift) and related runtime smoke tests.

**Scope of this migration:** source code and source-side contracts are co-located. The build/sign/package/deploy pipeline is **not yet unified**. Importing Computer Use does not replace the installed runtime, change its active profile, restart Companion, or broaden CuaDriver permissions. A later packaging change must preserve frozen source identity, independent process boundaries, user settings and rollback behavior.

Earlier standalone-runtime and browser investigation records in `docs/` are historical; they may refer to source paths that existed before this import, and are not the current production integration contract.
