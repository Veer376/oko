# Architecture and ownership

The production service is a **native CuaDriver MCP adapter**. Browser research is independently preserved and does not enter the current build.

| Module                        | Owner and responsibility                                                      |
| ----------------------------- | ----------------------------------------------------------------------------- |
| `src/server.ts`               | Executable bootstrap and transport wiring                                     |
| `src/mcp-tools.ts`            | Public tool definitions and host-mode schemas                                 |
| `src/mcp-session.ts`          | Status, request admission, and retirement                                     |
| `src/installation.ts`         | Installed profile verification and build identity                             |
| `src/native/client.ts`        | Owns a CuaDriver MCP connection and its session generation                    |
| `src/native/provider.ts`      | Exact-window binding, policy checks, native method/receipt translation        |
| `src/native/contract.ts`      | Native method schemas, explicit unsupported capability behavior               |
| `src/runtime/runtime.ts`      | Supervised evaluator, timeouts, in-flight operation settlement and revocation |
| `src/runtime/worker.ts`       | Isolated JavaScript execution with controlled output and module access        |
| `src/runtime/facade.ts`       | Agent's native JavaScript API                                                 |
| `src/runtime/repl.ts`         | Persistent cell parsing with top-level await                                  |
| `src/runtime/image-output.ts` | Strict image-byte and MIME validation                                         |
| `src/lifecycle/`              | Desktop lease, host authority/channel, structured control failures            |
| `src/diagnostics/journal.ts`  | Bounded structured metadata, IDs, sanitization and retention                  |

The MCP's public tools are `get_status`, `js`, `js_reset`, `js_add_node_module_dir`, `release_control`. The Companion host only exposes the two REPL operations to its model. Host turn admission and Stop/retirement never rely on unauthenticated model-provided labels.

**Important invariant:** An acknowledged native call is not proof that a UI effect occurred. Errors retain dispatch certainty and cleanup status; uncertain native mutations are never automatically repeated.

### Configuration

The upstream runtime installer writes a frozen source/asset inventory and a private native configuration. It excludes browser state and retired OpenSky dependencies. The installed app is not updated by rebuilding the repository. A signed native helper and macOS permissions require separate acceptance.

### Scope of testing

Unit tests exercise the MCP contract, REPL and native adapter with controlled providers; Python tests exercise installation/configuration and provenance. Signed native macOS acceptance remains an explicit manual/integration step. Research-era browser and legacy-helper tests are available from Git history, but are not production release gates.
