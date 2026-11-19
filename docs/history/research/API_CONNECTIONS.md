# Developer API Connections

> Historical implementation. The API Connections UI, credential manager and routing have been removed. See [current Codex setup](../../agent/CODEX_MODELS.md).

Settings → Developer → API Connections configures named OpenAI-compatible Responses endpoints. Companion does not install gateways or manage their upstream accounts. Streaming Responses and function tools are required; Chat Completions-only endpoints are unsupported.

The provider dropdown offers OpenAI, Groq and Custom. OpenAI fills https://api.openai.com/v1; Groq fills https://api.groq.com/openai/v1. Select Custom to edit the URL. Existing registry entries without a provider remain Custom. Provider changes clear the unsaved key, headers and model list; Cancel preserves the saved entry. Keys remain in the same per-connection Keychain store. Model source tags use the provider and connection name, such as Groq · Work. Gemini is deferred.

Add a name, API base URL, None/Bearer authentication and optional secret headers. HTTPS and loopback HTTP are accepted. Other HTTP requires Allow insecure HTTP. URLs cannot contain credentials, queries or fragments. The relative discovery path defaults to models; inference always uses POST <base URL>/responses. Redirects in discovery are rejected rather than forwarding credentials.

Test connection performs GET discovery only, without inference or billing verification. Refresh models imports exact data[].id values, deduplicating within the connection. New models start disabled for review. Manual IDs work without discovery. Enable the models wanted in the picker, and configure optional display name, image input and context. The editable 65,536-token default is an assumption, not discovered capacity. Provider default reasoning sends no explicit reasoning override; declared levels can supply a default.

Nonsecret registry version 1 is at ~/Library/Application Support/MacVoiceCompanion/APIConnections/connections.json. Stable connection UUIDs identify Keychain entries containing API keys and header values. Settings include header names only. Credentials are not copied into catalogs, launch arguments or ordinary diagnostics. Failed Keychain/file operations are reported rather than publishing unsaved settings. Deleting a connection removes its registry entry and Keychain entry, preserving chats and external services.

Accepted executions retain immutable snapshots. Saving during a turn shows Changes apply next request. Previous workers retire through permission cleanup before another configuration is dispatched. Disabled/deleted selections block new submissions; no endpoint is automatically selected and no input is automatically retried. Model changes and opening chats retain the same current model-independent history and drafts; legacy gateway selections require manual reconfiguration.

## Existing local gateway: manual entry

The external gateway is a standalone service. At the user's explicit request on 31 October 2026, its install moved out of Companion storage to `~/Library/Application Support/CLIProxyAPI/`, and its LaunchAgent became `local.cliproxyapi`. It is not installed or started by Companion. Enter these values manually as a new Custom connection:

| Field | Value |
| --- | --- |
| Name | Local Gateway |
| Base URL | http://127.0.0.1:18878/v1 |
| Authentication | None |
| Discovery path | models |
| Previously used model ID | gemini-3.8-flash-high |
| Image input | Enabled |
| Supported/default reasoning | minimal |

The loopback gateway accepts API requests without a client key; upstream OAuth is managed separately by the gateway. Refresh, review the models and enable desired entries. A discovered ID does not establish inference or tool compatibility. Live model acceptance remains the user's test.

Standalone LaunchAgent: `~/Library/LaunchAgents/local.cliproxyapi.plist`. The executable, `config.yaml`, `connection.json` and upstream `auth/` reside in the standalone directory. It remains loopback-only at port 18878, with RunAtLoad/KeepAlive. Relocation preserved credentials and verified authenticated discovery returned HTTP 200 with eight advertised models. The old Companion install directory and old LaunchAgent were removed after verification; no compatibility symlink or app-owned loader was added. Historical rollout sections below retain their original paths as evidence of earlier states.

## Verification boundary

The signed Release candidate uses the existing app signing requirement; installation verifies the source-input hashes and installed binary hashes. Automated tests use isolated registries, fake secret storage and localhost HTTP/SSE fixtures; they never alter the user's registry, Keychain credentials or gateway. The Responses fixture drives the installed Codex runtime without ChatGPT authentication to capture model/header/reasoning values, tools, continuity and rejection. Signed app rollout and live gateway acceptance are separate checks.

## Rollout verification — 30 October 2026

648 automated integration tests and 14 worker/setup Python tests passed; 37 diagnostic CLI tests passed separately. Focused tests also exercised Keychain failures through fake storage and secret redaction across stderr chunks. Narrow/wide light/dark Developer renders were inspected. The signed Release app was installed and relaunched from /Applications/Companion.app (PID 21117); its source-input hashes, binary hashes and existing designated signing requirement were verified. The previous bundle remains recoverable at /private/tmp/companion-api-previous-bce7c69e1a/0-Companion.previous-bundle. Manual gateway entry, real Keychain interaction and live provider inference remain user acceptance checks.

## Composer model and thinking controls

Use /model anywhere at the caret to filter model names and connection source tags. /thinking offers only the selected model’s supported choices. API choices persist per connection UUID/exact model ID in Codex.apiThinking preferences and override the connection’s configured default for subsequent turns; Provider default omits the reasoning effort even when the connection has a configured default. Neither action creates a chat or consumes surrounding draft text/attachments. Active work blocks model/thinking changes.

The composer plus menu is removed. /context, /screenshot, /image, /file and /refresh-skills retain its actions; /refresh-models refreshes native Codex/Ollama. Custom API discovery stays explicit in Developer settings. [Groq/Gemini provider design](PROVIDER_CONNECTIONS_DESIGN.md) is a proposal, not implemented provider support.

## Groq runtime compatibility

Groq uses the same Responses agent/tool pipeline through a worker-owned loopback transport. The transport omits Codex routing/telemetry (`client_metadata`), optional storage/cache/include fields and null state references. Provider `metadata` remains separate and is preserved. Remaining top-level fields must belong to the [documented Groq Responses request contract](https://console.groq.com/docs/api-reference#responses); unknown inference controls fail locally rather than being silently dropped or forwarded. Input, images, exact model IDs, tools/results and reasoning are preserved. Requests requiring previous_response_id, a reusable prompt or automatic truncation are rejected before upstream dispatch. HTTP errors and SSE output stream through without fallback or automatic retry. See [Groq's Responses guide](https://console.groq.com/docs/responses-api).

The endpoint binds only to loopback on an ephemeral port and accepts a per-worker token. Groq credentials and custom headers stay in the app's accepted snapshot; Codex receives only the local token. Redirects are rejected, buffers/request sizes are bounded, downstream disconnects cancel upstream work, and worker retirement closes the listener. The adapter starts no external gateway service, writes no proxy configuration and leaves the existing gateway untouched.

Tool namespaces are normalized at this boundary using the accepted worker's registered current/legacy aliases. Each alias resolves to its existing canonical function handler, exposed once. Historical namespaced function calls are renamed consistently while retaining their call IDs, arguments and results, so resuming an existing chat does not require a fork. Unknown namespaces/tool types and more than 128 functions fail before upstream dispatch. Handler execution and permission ownership remain unchanged. Ordinary diagnostics record request preparation/local rejection and upstream HTTP status, correlated to the worker connection, without request/response bodies or credentials.

Groq's supported model templates differ in role support. The adapter maps developer-role message items to system-role messages in their original positions, retaining their complete content and identities. User/assistant messages, tool calls/results and nested argument text are unchanged; native Codex and Custom/OpenAI connections retain their original roles. This avoids Qwen's live `Unexpected message role` template failure without changing the stored chat.

## Provider preset rollout — 30 October 2026

658 automated integration tests and 14 worker/setup tests passed. Strict localhost fixtures exercised the real installed Codex runtime through GroqResponsesBridge, including image input, function schemas/results, per-model reasoning, conversation resumption, failures, cancellation, redirects and local listener retirement/authentication. Narrow/wide light/dark editor fixtures were rendered and inspected. The signed current-source build was installed and relaunched at /Applications/Companion.app. Live Groq inference with a user key remains untested; Gemini is deferred.

## Groq namespace correction — 30 October 2026

The earlier fixture omitted Companion's production namespace schemas. A strict localhost reproduction using those schemas reproduced `invalid JSON body`; normalization now exposes their canonical function handlers once and preserves namespaced historical call/result identity. The regression covers the installed Codex runtime, actual computer-use schemas, current/legacy alias registration, resumed requests, and payload-free local-rejection diagnostics. 84 focused tests passed, followed by 659 automated integration tests and 14 Python worker/setup tests. The first integration attempt ended with a test-runner exit code 0 during `testFencedControlStillPermitsTextOnlyTurnRetirement`; that test passed in isolation and the complete rerun passed without a restart. The first runner exit's cause remains unconfirmed.

The signed Release fix was installed and relaunched at `/Applications/Companion.app` (PID 49548). All 153 build-input hashes, the existing designated signing requirement and the installed executable hash were verified; the executable SHA-256 is `d38e377ffce5a1d6cf4a02ce8d2ba8e7068c81b3e122fb5c70e342b5db522619`. The previous bundle remains recoverable at `/private/tmp/companion-groq-namespace-previous-f1b41ad3be/0-Companion.previous-bundle`. Live Groq Qwen inference still requires user acceptance; no request was replayed automatically.

## Groq metadata correction — 31 October 2026

The subsequent live rejection identified `client_metadata`, which the earlier fixture allowed through. Updated-build diagnostics confirm upstream HTTP 400 on connection `202FC035-5BF3-4DAC-B61E-029D36EA48DC`, without capture losses. The independent localhost fixture now rejects unknown top-level fields using Groq's documented Responses request contract. With a real Codex submission ID, it reproduced the exact `unknown field client_metadata in request body` error before correction. The adapter now removes this routing/telemetry field, preserves provider `metadata` and rejects unrecognized inference controls before dispatch. No RPC submission identity or ingestion matching was changed.

17 focused tests and the complete 661-test automated suite passed, with 14 Python worker/setup tests. Coverage includes null/empty/populated client metadata, unchanged input/instructions/reasoning/provider metadata, unknown-control rejection, streaming tools and resumed chats. The signed app was installed and relaunched at `/Applications/Companion.app` (PID 53281); all 153 source-input hashes, the existing signing requirement and executable SHA-256 `87818f26801ebc13a3fd99be3765bb055fe63b6b59e45c1969459051de11c83f` were verified. Recovery bundle: `/private/tmp/companion-groq-metadata-previous-fe6e5d1dee/0-Companion.previous-bundle`. No authenticated live inference or automatic replay was performed for this correction.

## Live role diagnosis — 31 October 2026

The user authorized live testing after the next provider rejection. A signed app-host test used the selected `qwen/qwen3.8-27b` connection through its existing Keychain access, with synthetic input only. Before correction, user/system roles returned HTTP 200 and developer returned the exact `Unexpected message role` template error. After correction, five live cases completed with HTTP 200: user, system, developer, top-level instructions and developer instructions later in history. The independent fixture now rejects developer roles, and tests verify that native Codex keeps them while Groq preserves their content and ordering under system roles.

The production Codex tool/resumption live check did **not** pass: Groq returned HTTP 429. Native HTTP inspection of the synthetic production request confirmed a 7,000 input-token/minute account limit; one request used approximately 4,455 input tokens. This quota makes that model/account combination a poor default for the agent loop. The user declined model-specific quota workarounds. No special retry, automatic model switch or existing-chat replay was introduced. Temporary request-relay diagnostics were removed; the reusable opt-in tests remain available with `scripts/test-integration.sh live-groq`. Credentials are read without prompting or ACL changes and stay in memory. Live checks never operate external apps or capture/play audio.

The user chose to retain the already integrated optional Groq connection. Final automated validation passed 662 XCTest checks and 14 Python checks; the focused run passed eight checks with two live checks skipped as expected. The role-fix Release bundle was installed and relaunched from `/Applications/Companion.app` (PID 62809), with all 153 build-input hashes, existing designated signing requirement and executable SHA-256 `542e2718dd6d709c271497ebc78c7152f4601530d19f9e1c3b6d060105843d7f` verified. Recovery bundle: `/private/tmp/companion-groq-roles-previous-30fbf91582/0-Companion.previous-bundle`. Model selection and credentials were unchanged. Live role compatibility is verified; live production tool-loop/resumption compatibility remains limited by the observed HTTP 429. Validation logs: `/private/tmp/companion-groq-roles-focused.log`, `/private/tmp/companion-groq-roles-integration.log`, `/private/tmp/companion-groq-roles-signed.log`.
