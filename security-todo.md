# Computer-use security follow-ups

- Unrestricted shell remains enabled. Shell scripts using Quartz, AppleScript, clipboard tools or other automation can bypass the managed app scope, targeting checks and Stop lifecycle. The current MCP repair makes no enforcement claim over those actions.
- Design and evaluate stronger enforcement at the actual input/permission boundary before claiming that managed Stop covers other tools. Define explicit handling for user-authorized unmanaged input and agent attempts to bypass a native refusal. Keep this separate from expiry and recovery work.
