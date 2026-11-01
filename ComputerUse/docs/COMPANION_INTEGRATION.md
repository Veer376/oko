# Installed Companion backend

`python3 scripts/install-runtime.py` builds and snapshots the runtime outside the development checkout. It does not rebuild, replace or resign the native helper. The default signed helper identity and existing TCC grants remain unchanged.

The installed entry point is `~/Library/Application Support/CompanionComputerUse/installed/bootstrap.py --profile .../connection.json`. Desktop Codex registers that executable through MCP. Companion uses the same entry point with its independent inherited host channel. Do not register a second unrestricted MCP connection in Companion's private Codex home.

The private profile contains release/file hashes, selected native bundle identifiers and a Chrome token-file path. The token is never copied into the profile. Fresh installations start with the disposable fixture; the current installed personal scope includes Chrome and the disposable fixture. The helper launches through LaunchServices with a bounded, termination-denied manifest. Personal endpoint/PID/client state is under `personal/`, independent of disposable acceptance homes.

Bootstrap verifies the snapshot inventory, signed helper hash/codesign, socket ownership, process identity, protocol and approved policy receipt. `get_status` reports the configured scope, transport, release, helper permission booleans, browser configuration and shared desktop lease state. Browser configured does not mean connected; tab access is separately extension-authorized.

A private `desktop-control.lock` admits one complete JS cell. Competing calls fail before input. Pending input and retirement must settle before release. A crashed owner remains blocked; do not infer cleanup from PID absence. Confirm exact native-session and browser cleanup before any explicit recovery. Installed connection reservations are removed only after runtime shutdown confirms cleanup. App-scope changes wait for all connections to retire; bootstrap can then stop its exact verified idle helper and relaunch it with the new policy. No uncertain input is replayed.

The native milestone session and native regression campaign now reserve the same desktop gate and refuse the personal endpoint. They can keep a separate helper/socket alongside an idle personal daemon. Failed helper cleanup retains the gate. Direct individual lab scripts must run inside one of these owned campaigns; they do not independently acquire desktop ownership. Offline suites are independent. Signed Companion and combined voice/native/Chrome acceptance remain separate from standalone runtime smoke tests.

Expiry, typed errors, cleanup retry, signed staged evidence and the post-reboot installed acceptance and remaining GUI checks are recorded in [LIFECYCLE_REPAIR.md](LIFECYCLE_REPAIR.md).
