#!/usr/bin/env python3
"""Print an explicit local MCP configuration without editing any client settings."""
import argparse,json,shutil
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--node',default=shutil.which('node'));p.add_argument('--home',default=str(Path.home()/'Library/Application Support/CompanionComputerUse'));p.add_argument('--app',default=str(Path.home()/'Applications/Companion Computer Use.app'));a=p.parse_args()
root=Path(__file__).resolve().parent.parent
node=Path(a.node).resolve() if a.node else None
if not node or not node.is_file():raise SystemExit('Supply an existing --node executable')
home=Path(a.home).expanduser().resolve();app=Path(a.app).expanduser().resolve()
print(json.dumps({'mcpServers':{'companion-computer-use':{'command':str(node),'args':[str(root/'dist/server.js')],'cwd':str(root),'env':{'COMPANION_CUA_APP':str(app),'COMPANION_CUA_BINARY':str(app/'Contents/MacOS/opensky-driver'),'COMPANION_CUA_HOME':str(home),'COMPANION_CUA_SOCKET':str(home/'driver.sock')}}}},indent=2))
