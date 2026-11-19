# Provider connections — proposed next integration

> Historical design. The connection presets and Groq bridge have been removed. See [current Codex setup](../../agent/CODEX_MODELS.md).

Status: OpenAI/Groq/Custom presets and the Groq Responses compatibility transport are implemented. Gemini remains proposed and is absent from the provider dropdown. Composer model/thinking actions are implemented. No connection is enabled without user configuration.

## Developer experience

Keep one **Settings → Developer → API Connections** list, one editor, one Keychain store and one selected model. The implemented provider chooser offers the first two entries and Custom (editable Responses base URL). Gemini is deferred:

| Kind | Default configuration | Required user input |
| --- | --- | --- |
| OpenAI-compatible | Responses, https://api.openai.com/v1; editable base URL and relative models discovery | Name and API key, or existing None authentication option |
| Groq | Groq Responses, https://api.groq.com/openai/v1 | Name and Groq API key |
| Gemini (deferred) | Gemini native API, https://generativelanguage.googleapis.com/v1beta | Name and Gemini API key |

The first kind remains the generic connection: only endpoints implementing the supported Responses contract work. It is not an arbitrary HTTP API builder. Groq uses its official endpoint; Gemini would use its official endpoint; different endpoints use the generic connection where compatible. Avoid sending a named provider's key to a newly edited host without explicit re-entry/confirmation.

Continue supporting several connections of the same kind (work/personal keys). The connection UUID and exact model ID form identity; the kind and editable name provide separate source labels. Existing v1 records decode as OpenAI-compatible without migration of credentials. Store connection kind in a backward-compatible versioned registry; changing an existing kind requires creating a new connection, preserving old identity/chats.

All keys/custom-header values remain per-connection Keychain secrets. Do not reuse the existing Groq speech-transcription or Gemini live-transcription credentials automatically. Those are different user-visible uses and need explicit user control.

Connect/Test lists models only; no billed test request. Refresh obtains the provider's actual inventory, filters to supported text/tool generation models and enables none automatically. Unsupported modality-specific models stay excluded or show a reason. Show Discovery successful separately from Inference verified; only a user-authorized inference test can establish the latter. Manual IDs remain available, with declared capabilities and explicit runtime errors.

A key removes the requirement for Companion's ChatGPT login. It does not remove the current requirement for an installed Codex runtime. For developer distribution, onboarding must separately check/install or clearly explain that prerequisite. No model key is bundled in the application.

## Why presets alone are insufficient

The current Codex adapter emits Responses requests. Groq documents a Responses endpoint, currently beta, but explicitly does not support previous_response_id, store, truncation, include, safety_identifier, prompt_cache_key or reusable prompt. Codex emits some of those fields. A base-URL preset cannot establish compatibility.

Google's documented OpenAI compatibility uses Chat Completions. Prefer its native model discovery and streaming generateContent APIs so Gemini capabilities, thinking controls and thought signatures have explicit owners. Do not label its endpoint Responses-compatible.

Sources checked 30 October 2026:

- [Groq Responses API and unsupported fields](https://console.groq.com/docs/responses-api)
- [Gemini OpenAI compatibility](https://ai.google.dev/gemini-api/docs/openai/)
- [Gemini function calling](https://ai.google.dev/gemini-api/docs/function-calling)
- [Gemini thinking](https://ai.google.dev/gemini-api/docs/thinking)
- [Gemini pricing and free-tier limits](https://ai.google.dev/gemini-api/docs/pricing)
- [Groq rate limits](https://console.groq.com/docs/rate-limits)

## Provider wire contracts

| Kind | Discovery | Generation | Authentication |
| --- | --- | --- | --- |
| OpenAI-compatible | GET <base>/models, OpenAI data[].id shape | POST <base>/responses with streaming | Bearer API key or explicitly None |
| Groq | GET https://api.groq.com/openai/v1/models | POST https://api.groq.com/openai/v1/responses after adapter normalization | Authorization: Bearer <key> |
| Gemini | GET https://generativelanguage.googleapis.com/v1beta/models, follow nextPageToken | POST https://generativelanguage.googleapis.com/v1beta/{name=models/*}:streamGenerateContent?alt=sse | x-goog-api-key: <key> header |

For Gemini, retain the returned model resource name exactly, avoid duplicating the models/ prefix, and extract context limits/generation support from provider metadata. GenerateContent requests contain systemInstruction, contents, tools/functionDeclarations and generationConfig; response candidates contain text/functionCall parts, finishReason and usageMetadata. Preserve thoughtSignature fields exactly. Do not put keys in query strings. Model reasoning controls use the supported thinkingLevel or thinkingBudget shape, not a universal assumed effort enum. The UI shows model-supported levels while each adapter owns their wire values.

Discovery metadata alone may not establish function-tool/image support. Only advertise capabilities supported by the implemented adapter and known for that model; unknown manual IDs retain explicit assumptions. Unsupported schemas/content remain errors, never silently stripped tool parameters. See [Models](https://ai.google.dev/api/models) and [Generating content](https://ai.google.dev/api/generate-content).

## Runtime boundary

Retain Codex as the agent/tool executor for now. Add provider-specific model transport adapters; do not build independent agent loops, execute provider tool calls outside existing permission owners or introduce a second chat database.

Because Codex accepts Responses on this boundary, Groq normalization now uses GroqResponsesBridge, owned by CodexTransport for one worker generation. Gemini translation would extend that transport boundary later. The Groq path is qualified against captured production Codex requests and a strict local fixture. It is an internal protocol adapter, not an externally installed gateway or a user-maintained proxy service.

The bridge must:

- Bind only an ephemeral loopback listener with an unguessable session credential. Accept one immutable configured provider snapshot; never accept arbitrary target URLs or credentials from a request.
- Stream through URLSession with bounded buffers, backpressure, cancellation and no credential-forwarding redirects. No upstream keys in listener URLs, process arguments, diagnostics or catalogs.
- Own an upstream request per runtime request and expose consistent HTTP/SSE failures. Never invent success/completion after an interrupted or incomplete stream.
- Groq: remove explicitly unsupported optional wire fields, supply the complete canonical conversation, preserve exact IDs, tools, images and function-call/result identities, and reject unsupported content. Never drop a user input or tool result as a compatibility workaround.
- Gemini: translate system/developer context, messages, images, function schemas/calls/results, streaming deltas, finish reasons and usage. Preserve opaque thought signatures by exact provider/model/call identity; prove persistence across worker restart. If history cannot be faithfully represented, stop with a visible error rather than skipping fields, fabricating signatures, truncating context or forking the chat.
- Keep permission cleanup authoritative: retire/check the previous worker before stopping its bridge, then create the new worker/bridge. Late completions cannot mutate the next generation. Saving during work applies next request; switching remains unavailable during active turns.
- Preserve all existing chat UUIDs/thread IDs, draft leases and tool/application permissions. Codex continues owning transcript storage; any provider-specific opaque metadata needs a narrowly scoped private store, not an alternative transcript.

When Companion replaces Codex later, the same provider connection settings/capability data can drive a direct transport. The internal bridge can then be removed.

## Model and thinking menus

`/model` opens a searchable keyboard/mouse list at the caret anywhere in the draft. Rows display model name, a source pill (Codex, Ollama, or the configured connection name), and a selected checkmark. Connection identity remains distinct even when IDs/display names coincide. Selected unavailable models remain visible. Selecting changes only the next turn's executor; command text is removed while surrounding draft text/attachments remain owned by that draft. Active-turn changes are disabled.

`/thinking` opens only the current model's supported choices, with the source pill and selected checkmark. Provider default means omission, not a guessed Low/Off mapping. For custom Responses connections, choices come from declared capabilities and a per-connection/model user override. Native Codex uses its advertised catalog; Ollama retains its explicit Off behavior. Gemini/Groq adapters must map supported model-specific controls and exclude unsupported levels. Model changes restore that model's selection rather than carrying an invalid value across providers.

The composer plus menu is removed. Its actions remain available as `/context`, `/screenshot`, `/image`, `/file` and `/refresh-skills`; `/refresh-models` refreshes native Codex/Ollama only. API discovery stays explicit in Developer settings. Existing paste/drop, voice and Send/Stop controls remain. The empty hint is **All actions are a / away.** Active work uses **Steer the turn. Type / for actions.** Prefer this over a franchise quotation because it describes the interaction directly.

## Capability and free-tier presentation

Free access is model/account/region/rate-limit dependent. Label providers as Bring your own API key and link their current plans; do not promise unlimited or always-free inference. Handle 401/403, 429 with retry-after, quota exhaustion, context rejection and unsupported reasoning distinctly. Never automatically switch providers or retry a possibly consumed tool-producing request.

## Acceptance before enabling providers

1. Registry v1 decoding, multiple connections of each kind, Keychain rollback/redaction and no automatic speech-key reuse.
2. Capture production Codex requests and verify exact provider payloads, headers, function schemas/results, images, reasoning omission/selection, and unsupported-field handling.
3. Streaming fragmented across arbitrary bytes, parallel tool calls, errors before/after output, cancellation, quota limits, malformed JSON, redirects, and bounded buffering.
4. Same chat across Codex, Ollama, two Groq connections and Gemini; preserve history/attachments/signatures on restart and return from another provider. Reject incompatible history without fallback, truncation or fork.
5. Slash menus at arbitrary caret positions, Unicode/IME, keyboard selection/Escape, duplicate names, source tags, unavailable/busy choices and narrow/wide light/dark native fixtures.
6. Focused tests and scripts/test-integration.sh automated, signed-source identity checks, then user-key live acceptance. No free-tier or compatibility badge based only on successful discovery.
