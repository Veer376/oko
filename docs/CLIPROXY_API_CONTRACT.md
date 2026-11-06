# Historical CLIProxyAPI / Antigravity integration

> Historical snapshot before API Connections. The hardcoded adapter and app installer have been removed. Current manual setup is in [API Connections](API_CONNECTIONS.md). The external service remains in place; do not use the historical installer references as current instructions.

Inspected 30 October 2026. This documents implemented behavior, not the proposed generic provider settings. No inference was started for this inspection. Authenticated model discovery returned HTTP 200; existing service logs also show successful POST /v1/responses traffic. No credentials are included here.

## Ownership and locations

Companion → Codex app-server → local CLIProxyAPI → Antigravity upstream.

The gateway is an external per-user launchd service, not an embedded Companion library. Companion does not manage Google OAuth or launch a competing proxy. The gateway integration is nevertheless active in the app: model selection, model validation, private connection lookup, reasoning policy, generated model metadata and conversation identity depend on it.

| Component | Current location/value |
|---|---|
| Install root | `~/Library/Application Support/MacVoiceCompanion/CLIProxyAPI/` |
| Executable | `CLIProxyAPI/cli-proxy-api` under the install root |
| Server configuration | `CLIProxyAPI/config.yaml` under the install root |
| Connection settings | `CLIProxyAPI/connection.json` under the install root |
| Upstream credentials | `CLIProxyAPI/auth/` under the install root; private |
| LaunchAgent | `~/Library/LaunchAgents/dev.macvoicecompanion.cliproxyapi.plist` |
| Service label | `dev.macvoicecompanion.cliproxyapi` |
| Service command | `<install root>/cli-proxy-api -config <install root>/config.yaml` |
| Lifecycle | RunAtLoad, KeepAlive, 15-second restart throttle |
| Installer | `scripts/install-proxy-service.py` in this repository |
| Generated Codex catalog | `~/Library/Application Support/MacVoiceCompanion/Codex/proxy-models.json` |

Moving this install to an experimentation directory now would break absolute references in the service, server auth-directory config, connection lookup and installer. No files were relocated. Its existing installation is already outside the source repository.

## HTTP contract used by Companion

Base URL: `http://127.0.0.1:18878/v1`

Every model request uses `Authorization: Bearer <local proxy API key>`. This local key is distinct from the upstream Google/Antigravity OAuth credentials. The private connection file has this shape:

```json
{"baseURL":"http://127.0.0.1:18878/v1","apiKey":"<redacted>"}
```

### Model discovery

```http
GET /v1/models
Authorization: Bearer <local proxy API key>
```

Observed response shape:

```json
{
  "object": "list",
  "data": [
    {"id":"gemini-3.8-flash-high","object":"model","owned_by":"antigravity"}
  ]
}
```

The actual response contained eight IDs:

- `claude-sonnet-4-6`
- `gemini-3.8-flash-high`
- `gemini-3-flash`
- `gemini-3.1-flash-image`
- `gpt-oss-120b-medium`
- `gemini-3.1-flash-lite`
- `gemini-3.5-flash-lite`
- `claude-opus-4-6-thinking`

Listing means advertised by the gateway, not that each model's inference, tools, image generation or reasoning compatibility has been tested. This inventory comes from authenticated upstream gateway discovery, not Swift source. Account state can change the inventory.

### Inference

```http
POST /v1/responses
Authorization: Bearer <local proxy API key>
Content-Type: application/json
```

Minimal illustrative Responses request (not a captured production request):

```json
{
  "model": "gemini-3.8-flash-high",
  "input": [{"role":"user","content":[{"type":"input_text","text":"Hello"}]}],
  "stream": true,
  "reasoning": {"effort":"minimal"}
}
```

Codex constructs the full Responses payload, including instructions, history, function tools, function results and supported image inputs. Companion itself speaks JSON-RPC to Codex (`thread/start` or `thread/resume`, followed by `turn/start` / `turn/steer`). Codex consumes the streamed Responses events and translates them into App Server events for the UI. A generic gateway must support this agent-oriented Responses contract; a chat-completions-only endpoint is not a drop-in replacement. `/v1/chat/completions` was not tested in this inspection.

## How Codex is configured

The provider is `companion-proxy` with these effective launch overrides:

```toml
model_provider = "companion-proxy"
model = "gemini-3.8-flash-high"
model_reasoning_effort = "minimal"
model_catalog_json = "<Companion Codex home>/proxy-models.json"
web_search = "disabled"

[model_providers.companion-proxy]
name = "CLIProxyAPI"
base_url = "http://127.0.0.1:18878/v1"
env_key = "COMPANION_PROXY_API_KEY"
wire_api = "responses"
```

The API key enters the subprocess through `COMPANION_PROXY_API_KEY`, not command-line arguments. Source owner: `CodexRuntimeSettings` / `CodexProxyConfiguration` in `Sources/Agent/CodexRuntime.swift`. `CodexClient` verifies the advertised model before opening the runtime and before dispatching input.

Current restrictions:

- Only the exact proxy model `gemini-3.8-flash-high` is selectable; the other seven gateway models are not imported into the picker.
- Verification additionally requires `owned_by == "antigravity"`.
- Only loopback HTTP base URLs with the exact `/v1` path and a nonempty API key are accepted.
- Reasoning is fixed to `minimal`; the synthetic catalog declares tools and vision with a 65,536-token context window. These are configured assumptions, not discovered per-model capabilities.
- Conversation identity is `cliproxyapi:gemini-3.8-flash-high`; endpoint changes are not currently represented in that identity.
- Native tool availability still depends on Codex runtime/provider capability checks. Changing the model does not guarantee all native OpenAI tools remain available.

## Proposed developer configuration, not implemented

A developer provider entry can accept a display name, API base URL, API key and Responses wire protocol. A Test/Refresh action reads `<base URL>/models`, then a model selector uses exact returned IDs. Model selection requires compatible tool-calling and streaming support; reasoning, vision and context limits cannot be inferred from the sparse discovery response and need explicit settings or verified metadata.

Replacing the existing special case requires removing the fixed model/Antigravity-owner checks, generating the catalog for selected compatible models and keying conversations/prepared workers by provider identity as well as model. The existing local gateway could then be moved into an experiments-owned install and used through its URL. That relocation would separately migrate the LaunchAgent, config/auth paths and installer, without exposing or silently replacing credentials. The developer entry would configure a connection; it would not install a gateway or manage upstream OAuth.
