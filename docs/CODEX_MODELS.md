# Codex model selection

The menu-bar model menu offers GPT-6 Luna / Low through OpenAI, Gemini Flash / Minimal through a configured local CLIProxyAPI gateway, and installed local Ollama models with thinking explicitly disabled. The Ollama endpoint is fixed to `http://127.0.0.1:11434`. No cloud Ollama catalog is used, models are never pulled automatically, and provider failures never automatically switch models.

Thinking policy (2026-10-17): Gemini 3 Flash cannot fully disable thinking; the user chose to retain Gemini at its lowest supported `minimal` level. Runtime defaults, generated catalog, every turn and menu labels use Minimal. CLIProxyAPI 8.0.31 metadata lists minimal/low/medium/high for this model. OpenAI's API documentation lists `none` for Luna, but a fresh native Codex 0.157.0 `model/list` with Companion's ChatGPT authentication advertised only low/medium/high/xhigh/max. Companion keeps Luna at the lowest advertised level, Low, and does not override the real catalog or silently choose another model. Ollama still sends explicit `none` (mapped by Ollama to `think: false`).

## CLIProxyAPI / Antigravity

- The initial gateway selection is the tested `gemini-3-flash` model. The menu labels it **Gemini Flash · Antigravity · Minimal**. Other gateway models are not advertised as validated choices.
- The private connection file is `~/Library/Application Support/MacVoiceCompanion/CLIProxyAPI/connection.json`, containing `baseURL` and `apiKey`. The current listener is `http://127.0.0.1:18878/v1`. Only loopback HTTP `/v1` endpoints are accepted. The key is passed to the child through a dedicated environment variable, never launch arguments or ordinary diagnostics.
- `CodexClient` verifies the exact model and Antigravity ownership through authenticated `/models` reads before opening the runtime and before each dispatch. Missing configuration, proxy/auth failure or model removal fails without a model turn or cloud fallback. Connection generations/cancellation are rechecked after these reads.
- A generated `proxy-models.json` supplies the model, Minimal effort, tools/images and a conservative 65K context window to Codex. Thread and turn requests use the `companion-proxy` provider and exact model; cloud service tier is omitted. Existing instructions, context, skills, dynamic tools and screenshots continue through the ordinary Codex client path.
- Conversation identity is `cliproxyapi:gemini-3-flash`. Switching retires preparation/workers and restores only a matching chat. The existing `Codex.localModel` preference retains its historical key but now stores the reserved proxy selection as well as local names.
- The pinned CLIProxyAPI 8.0.31 executable and its separate Antigravity auth store are under the same Application Support folder, with a private config. The gateway runs as an external process, with no login/startup service installed. Companion does not supervise/restart the gateway or manage Google OAuth. Restart the gateway after it exits before using this selection.
- Raw coordinate-control acceptance from another model is not reused for Gemini. The ordinary app permission policy is preserved.

2026-10-17 connection failure: the user observed the gateway-unreachable error. No CLIProxyAPI process/listener remained, and a direct authenticated request to the configured endpoint failed with connection refused. The correlated Companion submission failed before `inputDispatched`. The old log ended without an exit cause, and its terminal execution session was no longer available; crash versus session/process termination remains unresolved. The gateway was restored using a detached process (`start_new_session`, standard input closed), with private `CLIProxyAPI/server.log` output. This removes its dependency on the launch terminal session; it does not add supervision or prove why the old process exited. Failed user input was not replayed.

### Gateway verification (2026-10-16)

Additional Minimal-effort verification (2026-10-17): isolated Codex through the durable gateway passed text, image, dynamic-tool/result, continuity, immediate interrupt and post-interrupt recovery checks. First text: 2.87s; image answer: 5.32s; tool turn: 4.21s. These are single samples and do not establish a speedup or zero internal thinking.

The final Minimal build passed all 268 automated integration tests and 36 diagnostic CLI tests, plus strict signing verification. It was installed and relaunched; the actual child process and generated catalog both use `minimal`. Previous bundle: `/private/tmp/companion-before-minimal-20261017.app`. Existing provider/model chat identity was preserved.

The official ARM64 release archive matched its published SHA-256 checksum. An isolated Codex 0.157.0 app-server using the durable gateway and a copy of Companion's existing Codex authentication passed text, synthetic image, dynamic-tool/result, conversation-continuity, interrupt and post-interrupt recovery checks. First text was 2.89s; image answer 2.56s; the tool turn completed in 5.42s. The interrupt was issued immediately after acknowledgement, so this verifies client interruption/reuse rather than cancellation of established upstream generation. These single samples have small synthetic context and do not establish production latency or end-to-end signed Companion behavior.

Automated verification: all 54 client tests, 9 conversation tests and 36 diagnostic CLI tests passed. Integration executed 268 tests with the previously recorded one-pixel `NativePanelIntegrationTests.testSharedCompactContentStaysPinnedAndUsesStableWindow` failure as its sole failure; that assertion was not changed. Signed Debug build and strict signature verification passed. Signed-app model selection and live user acceptance are tracked separately.

The signed app was subsequently installed and relaunched with explicit user authorization, selecting the Antigravity entry. The installed executable matched the signed artifact. Its real child process used `companion-proxy`, `gemini-3-flash`, Low effort and the durable localhost endpoint; the new launch recorded `preparationCompleted`. The native panel exposed the Scratch workspace and a separate empty conversation. Status-popover clicking/scrolling and the user's actual signed voice/context turn remain unverified. The previous bundle is backed up at `/private/tmp/companion-before-antigravity-20261016.app`.

## Ownership and routing

- `AppCoordinator` owns discovery presentation and persisted selection (`Codex.localModel`). Opening the menu or Refresh queries `/api/tags` and `/api/show`; neither performs inference. Cloud suffixes and remote-host/model aliases are excluded. Models without tool capability appear disabled with a reason.
- `CodexRuntimeSettings` owns the provider/model and a generated `ollama-models.json` under Companion's Codex home. Runtime launch overrides choose the built-in `ollama` provider and this local catalog, without editing existing config/auth. This catalog makes local names visible in Codex's `model/list`; that RPC alone otherwise lists the OpenAI catalog. Vision and context size come from Ollama metadata (64K fallback when context size is absent).
- `CodexClient` checks local availability/capabilities before connection and again before input dispatch, then validates the selected name against Codex's catalog. Local turns send the exact model name, reasoning effort `none` and null service tier. The local runtime and catalog also default to `none`; Ollama maps this effort to `think: false`. Luna retains Low effort. Models without vision reject image-bearing submissions rather than silently dropping images.
- `CodexAgentCoordinator` owns runtime retirement and provider/model-bound conversations. Selection is blocked while work/held queues or recording/draft submission are active. Switching retires preparation and the old worker, then restores a matching Scratch conversation or creates one. Cloud history retains its legacy identity; each local model has its own identity. Chats from other model identities are retained but excluded from the current history menu. Drafts follow conversation identity.
- Computer-control visual grounding acceptance is checked against the actual selected model. Acceptance recorded for Luna does not enable local-model visual control.
- Diagnostics identify local runs with the fixed `ollama-local` label and omit reasoning effort. Arbitrary local model names are not added to ordinary diagnostics.

## Menu layout

The window-style menu uses a screen-height-bounded scroll view. Shortcut diagnostics, context/control settings and diagnostic capture/export actions are collapsed initially. The model selector stays near the top; Show conversation and Quit remain outside the scroll view. Small screens retain scrolling access to all controls.

## Verification (2026-10-16)

An isolated Codex 0.157.0 process, using a temporary unauthenticated home and generated catalog, returned both currently installed models through `model/list`: `qwen3.5:4b` and `qwen3.5:9b`. `account/read` reported `requiresOpenaiAuth: false`. The inventory initially included five models and changed to two during this work; discovery reflects the server inventory rather than a hardcoded list.

A read-only, tools-disabled, ephemeral local arithmetic turn through Codex -> Ollama -> `qwen3.5:4b` returned `4` and completed successfully in 18.6 seconds. This verifies local inference connectivity, not faster responses, vision, real tool execution or the other model's inference quality. Fixture tests cover exact routing, missing/removed models, unsupported images, cloud/remote filtering, conversation isolation and busy-state switching.

The signed Debug build was installed and relaunched with explicit authorization on 2026-10-16. Its installed executable hash matched the tested artifact, the process relaunched from the intended DerivedData bundle, and the conversation panel retained the Scratch workspace. Status-popover sizing/scroll interaction, actual local tool/vision behavior and hardware acceptance remain separate checks.

Final automated validation: 263 integration tests and 36 diagnostic CLI tests passed; the signed Debug build succeeded using the existing signing configuration. These checks do not establish live menu layout or local-model tool/vision correctness.

Provider-only commit verification (2026-10-17): the exact staged snapshot, excluding the separate computer-control/history-paging work, was built and tested in an isolated directory. All 231 integration tests and 36 diagnostic CLI tests passed. The larger counts above describe the combined development tree at their recorded verification points.
