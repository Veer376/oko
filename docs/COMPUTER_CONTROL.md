# Computer use

Companion's legacy in-process native controller and `companion-control` CLI have been removed. Current behavior is documented in [COMPUTER_USE_MCP.md](COMPUTER_USE_MCP.md).

Screen-context capture remains an independent Companion service. Native application control runs in the separately signed Companion Computer Use helper; existing Chrome uses its authorized Playwright extension connection.
