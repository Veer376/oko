# Claude provider

Oko can answer with Claude through the person's own Anthropic API key. Paste the key in **Settings → Account → Claude**. Oko checks it with Anthropic's free models endpoint before saving it. A key Anthropic refuses is not saved. If Anthropic can't be reached, the key is saved and the note says it wasn't checked. Once a key is saved, **Claude Sonnet 5.5** and **Claude Haiku 5.5** appear in the model menu. Requests are billed to the person's Anthropic account.

The key lives in `~/.oko/providers/claude-api-key`. The file is mode 0600 and its folder 0700, the same protection Oko gives its ChatGPT tokens. Diagnostics and error text redact the `x-api-key` header value.

## How a request travels

The harness builds every request in the OpenAI Responses format and reads every answer as `ModelEvent`s. Claude is adapted at the transport edge ([ModelWire.swift](../../Sources/Agent/Transport/ModelWire.swift)). The turn loop, tools, timeline and history are unchanged.

```text
Responses body ── ClaudeRequest ──► POST /v1/messages (HTTP, streamed) ──► ClaudeStreamParser ──► ModelEvents
```

| Responses | Claude Messages |
| --- | --- |
| developer message, `instructions` | `system`: developer text (cache breakpoint), then the per-turn instructions |
| function tools | `tools`: `name`, `description`, `input_schema` |
| hosted `web_search` | `web_search_20250305`, at most 5 searches a turn |
| `reasoning.effort` | `output_config.effort` with adaptive thinking; `none` and `minimal` become `low` |
| user message, images | user turn: text, and base64 or URL images |
| `function_call_output`, steered words | user turn: `tool_result` blocks first, then text |
| Claude's own earlier answer | its original content blocks, replayed unchanged |
| another provider's answer | text and `tool_use`; its reasoning and hosted searches are dropped |

Claude takes no persistent socket, so each request is an HTTP POST. When a recording starts, `ModelClient.prepareConnection()` sends a bare `HEAD` to the API's origin, without the key, and the request that follows reuses that connection. On 18 December a new connection cost about 0.3 s, and twice 1.8 s and 3.3 s, on the person's network.

Sonnet 5.5 requests ask for server-side refusal fallback (`fallbacks: "default"`, beta `server-side-fallback-2026-07-01`). Haiku 5.5 has none. A whole request is cached through a top-level `cache_control`.

## Claude's answer in the history

The parser emits the items the runtime already understands: assistant `message` items, `function_call` items and `web_search_call` items. It also emits one more item per response, which carries the response's original blocks:

```text
{type: reasoning, id: rs_<message id>, summary: [], provider: "claude", claude_content: [thinking, server_tool_use, web_search_tool_result, text, tool_use, …]}
```

When the history goes back to Claude, the translator replays those blocks in place of the derived items. That keeps three things valid that a rebuilt answer would break: thinking signatures, encrypted search results with their citations, and the prompt cache prefix. `HarnessHistory` never sends a reasoning item to another provider. The `provider` tag keeps that true after a saved chat is reopened.

Claude signs its thinking together with everything sent before it. When that thinking comes back after a change, Claude refuses the request with HTTP 400. Oko's requests do change between turns: the instructions carry the local time, and earlier screenshots become notes. So requests set `thinking.block_binding.prefix_mismatch_behavior: "drop_block"` (beta `thinking-binding-controls-2026-08-01`): Claude then leaves such thinking out and answers. Within one turn nothing before it changes, so its thinking stays. Until 21 December every Claude request in a chat failed from the first follow-up after an answer with thinking in it; reproduced and checked that day against Haiku 5.5 and Sonnet 5.5. Keeping the time out of `system` would keep the thinking, and the history cached, across turns too; that is not done yet.

Claude's citations become `url_citation` annotations at the end of each cited block, so the answer shows source links as it does for OpenAI.

## Truthful failures

| Claude reports | Oko shows |
| --- | --- |
| HTTP 401 | the provider did not accept its credentials |
| any other HTTP error | its status and the first 200 characters of Claude's own reason |
| `stop_reason: refusal` | the model declined this request |
| `max_tokens`, `pause_turn` | an incomplete answer |
| stream `error` event | a failed response, with Claude's error type kept in diagnostics |

`pause_turn` comes from the server's own search loop running out of steps. The five-search limit makes it rare. The turn reports it rather than resuming.

## Measured 18 December 2026

- Basic web search: about 3.3 s to the first word. The dynamic-filtering version took about 6 s, so Oko uses the basic one.
- A live four-turn run through the real translator and parser was accepted end to end. It covered a tool call and its result, a web search with citations, a follow-up, and a turn answered by another provider. Cache reads covered 10.3k of 10.4k input tokens on the follow-ups.
- First-word times in that run (1.6–13 s) are not representative. The network was degraded at the time, with 1–6 s TCP connects to both Anthropic and OpenAI. Re-measure before quoting Claude's speed in the app.
