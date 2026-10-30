# Codex model selection

The model picker groups native Codex models, local Ollama models and enabled [API Connections](API_CONNECTIONS.md) by connection name. A connection/model selection uses the stable connection UUID plus exact model ID; display labels are editable. Duplicate model IDs at different connections remain separate choices.

Model changes preserve the selected chat UUID, Codex thread ID, timeline, draft and attachment ownership. Opening another chat retains the current model. Legacy modelIdentity metadata is decoded but no longer partitions history; previously separate chats remain separate entries. Workspace boundaries still apply.

Switching is disabled during active turns, held input, capture or submission. Idle switches cancel preparation and retire the previous worker using permission cleanup before preparing the same thread with the new model/provider. Failed preparation or context rejection remains visible; Companion never switches endpoints, forks chats, replays input or truncates context as a recovery action.

Native Codex discovery remains metadata-only model/list. Hidden models are omitted; reasoning choices preserve advertised effort strings. Defaults prefer Low when available. Saved native choices use Codex.openAIModel and Codex.reasoningEfforts. Native inference uses Companion's own ChatGPT authentication. No inference occurs during Refresh.

Companion owns tool exposure independently of model selection. Runtime launch arguments disable goals (`get_goal`, `create_goal`, `update_goal`), current-time reminders, sleep and Code Mode feature defaults. Generated API/Ollama entries explicitly use `tool_mode: direct`. Native model metadata can override feature defaults, so execution workers capture the pinned runtime's full `models_cache.json` catalog, change `tool_mode` to `direct`, and remove clock/unsupported async-question capabilities. All other native fields, including instructions, reasoning, context and patch format, are preserved in `companion-native-models.json`; the original discovery cache is never rewritten. Missing metadata permits discovery/sign-in but blocks execution until sign-in/Refresh. Native refresh bypasses the execution catalog and retires idle workers through permission cleanup; active turns keep their accepted snapshot. New workers capture refreshed metadata.

New chats register only the canonical `cua_repl_js` / `cua_repl_js_reset` functions. Previously persisted namespaced/legacy aliases remain dispatchable on existing chats; their stored schemas are not rewritten. Responses Lite may group direct tools under the `functions` namespace in `additional_tools` input items; that is distinct from exposing the Code Mode `exec` / `wait` tools. Permission profiles still independently determine whether `request_permissions` is available.

Control owners: `CodexRuntimeSettings.arguments` sets native feature flags; `directToolModel` applies model-metadata policy; `OllamaLocalModel.catalogEntry` supplies API/Ollama tool mode; `CodexDynamicTool.definitions` chooses Companion registrations; `ComputerUseBridge.tools` owns computer-use schemas/handlers. Codex constructs its built-in tools from these inputs. Settings currently has no general-purpose tool toggle UI. These app-owned controls do not change the separate Codex desktop chat's tools or the user's personal `~/.codex/config.toml`.

Ollama discovery remains local at http://127.0.0.1:11434 through /api/tags and /api/show. Models are not pulled automatically. Remote/cloud aliases are excluded; tools are required. Image support and context come from metadata, with a 64K fallback. Ollama sends explicit none reasoning. No provider fallback is performed.

Custom connections require Responses streaming and function tools, but no Companion ChatGPT login. Images are rejected before dispatch when not enabled. Default reasoning omits effort and summary; declared defaults send the exact selected effort. Catalog discovery is not an inference-compatibility test.

A disabled, deleted or legacy gateway selection remains unavailable until the user chooses/configures a model. Existing private gateway settings are never imported. Native history RPCs can still read transcripts without an available custom endpoint.

Owners: APIConnectionStore owns versioned configuration, Keychain references and discovery fencing; AppCoordinator owns picker selection and deferred edits; CodexRuntimeSettings owns an immutable accepted API snapshot and generated catalog; CodexAgentCoordinator owns worker retirement and chat metadata; CodexClient owns preparation/RPC dispatch. API credentials enter only the worker environment; command tools inherit the existing restricted environment policy.

[Historical provider integration and verification](history/CODEX_MODELS_2026-10-30.md) is retained separately. Historical live-service evidence does not validate newly entered connections.

Developer connection presets now distinguish OpenAI, Groq and Custom. Groq Responses requests pass through a worker-owned compatibility transport, retaining the same Codex thread and tool/permission owners. Model source tags include the named provider; generic existing connections remain Custom. Gemini integration is deferred. See [API Connections](API_CONNECTIONS.md).
