#!/usr/bin/env python3
"""Print an explicit local MCP configuration without editing client settings or reading tokens."""
import argparse
import json
import shutil
from pathlib import Path

p = argparse.ArgumentParser()
p.add_argument('--node', default=shutil.which('node'))
p.add_argument('--home', default=str(Path.home() / 'Library/Application Support/CompanionComputerUse'))
p.add_argument('--app', default=str(Path.home() / 'Applications/Companion Computer Use.app'))
p.add_argument('--browser-mode', choices=['existing', 'isolated'])
p.add_argument('--browser-executable')
p.add_argument('--extension-token-file', default=str(Path.home() / '.config/playwright-extension/chrome.env'))
p.add_argument('--chrome-profile')
a = p.parse_args()
root = Path(__file__).resolve().parent.parent
node = Path(a.node).resolve() if a.node else None
if not node or not node.is_file():
    p.error('Supply an existing --node executable')
if bool(a.browser_mode) != bool(a.browser_executable):
    p.error('Supply both --browser-mode and --browser-executable to enable browser control explicitly')
if a.chrome_profile and a.browser_mode != 'existing':
    p.error('--chrome-profile requires --browser-mode existing')
home = Path(a.home).expanduser().resolve()
app = Path(a.app).expanduser().resolve()
env = {
    'COMPANION_CUA_APP': str(app),
    'COMPANION_CUA_BINARY': str(app / 'Contents/MacOS/opensky-driver'),
    'COMPANION_CUA_HOME': str(home),
    'COMPANION_CUA_SOCKET': str(home / 'driver.sock'),
}
if a.browser_mode:
    executable = Path(a.browser_executable).expanduser().resolve()
    if not executable.is_file():
        p.error('Browser executable must exist')
    env.update(COMPANION_CUA_BROWSER_MODE=a.browser_mode, COMPANION_CUA_BROWSER_EXECUTABLE=str(executable))
    if a.browser_mode == 'existing':
        # A path reference, never token contents. The connection process validates the file.
        env['COMPANION_CUA_EXTENSION_TOKEN_FILE'] = str(Path(a.extension_token_file).expanduser().resolve())
        if a.chrome_profile:
            env['COMPANION_CUA_CHROME_PROFILE'] = a.chrome_profile
print(json.dumps({'mcpServers': {'companion-computer-use': {
    'command': str(node), 'args': [str(root / 'dist/server.js')], 'cwd': str(root), 'env': env,
}}}, indent=2))
