# Claude provider

Oko can answer with Claude through the person's own Anthropic API key. Paste the key at the first start, or later in **Settings → Account → Claude**. Oko checks it with Anthropic's free models endpoint before saving it. A key Anthropic refuses is not saved. If Anthropic can't be reached, the key is saved and the note says it wasn't checked. Once a key is saved, Claude's models appear in the model menu. Requests are billed to the person's Anthropic account.

| In the menu | Price per million tokens, in / out | First word* |
| --- | --- | --- |
| Claude Haiku 5.5 | $0.10 / $0.50 | 0.8 s |
| Claude Sonnet 5.5 | $2 / $10 | 1.1 s |
| Claude Sonnet 5.6 | $2 / $10 | 0.7 s |
| Claude Opus 5.6 | $4 / $20 | 1.3 s |
| Claude Fable 5.2 | $8 / $40 | 0.8 s |

\* The middle of 5 plain questions with a prompt of two lines, at effort `low`, 22 December. Oko's own prompt and the screen are much longer, so in the app it takes longer; compare the models there before choosing one for speed. The first start calls the Claude key **Fastest** because of a second run that day, with 20 questions for each model about a 1024-pixel picture of a screen, at effort `low`: Haiku 5.5 0.77 s, Sonnet 5.6 0.80 s, GPT-6.2 Sol 0.94 s, GPT-6.1 Terra 1.19 s, GPT-6 Luna 1.33 s, GPT-6.3 Astra 1.53 s. Measure again before keeping that word when either company changes its models. Haiku costs five times as much for prompts over 100,000 tokens.

The list is written by hand (`ClaudeProvider.catalog`): new models change what they accept, so each one is first tried with Oko's kind of request. On 22 December all five handled a picture, a tool call with its result, a follow-up after the clock had changed, and a web search.

The key lives in `~/.oko/providers/claude-api-key`. The file is mode 0600 and its folder 0700, the same protection Oko gives its ChatGPT tokens. Diagnostics and error text redact the `x-api-key` header value.

## What Claude supports, next to OpenAI

Checked on 22 December 2026 for a live mode that sends a screenshot with every turn. The Claude column is read in the docs and tried with live calls on Sonnet 5.5 and Haiku 5.5. The OpenAI column is read in its docs, not tried here.

| What Oko needs | OpenAI | Claude | How, on Claude |
| --- | --- | --- | --- |
| Send only the new message | yes, `previous_response_id` | **yes** (beta) | message threads: `thread: {type: "continue", previous_message_id}` |
| One open connection | yes, WebSocket | **another way** | a WebSocket is refused (HTTP 405); the HTTP connection stays open and is used again |
| Send the picture while the person talks | yes, `generate: false` | **another way** | a request with `max_tokens: 0` puts it in the cache; the real request then names it again |
| Send a picture once, name it later | yes, `file_id` | **yes** | `file_id` from the Files API; inside a thread an old picture is not sent again at all |
| Add words to a running answer | yes, `response.steer`, GPT-6 models over WebSocket | **no** | stop the answer and ask again |
| Stop an answer and go on | its docs do not say | **yes** | the connection survives; go on from the last finished answer, not from the stopped one |
| Shorten a long chat (compaction) | yes | **yes** (beta) | on request; pictures go, a summary stays; a shortened chat cannot be a thread |
| Read the same start again for less (caching) | yes, by itself | **yes** | Oko marks what to keep; it lasts 5 minutes from the last use, and costs a twentieth of the full price on Sonnet, a tenth on Haiku |

### Measured, and built or not

| What | Measured on 22 December 2026 | Built |
| --- | --- | --- |
| **Clock** out of `system` | Sonnet: the chat stays cached when the minute changes, input costs 21% less with one picture and 44% less with none, the first word comes no sooner. Haiku: it starts thinking before plain answers, first word 0.3 s later | **yes for Sonnet**, no for Haiku, see [The clock and the cache](#the-clock-and-the-cache) |
| **Threads** | Sonnet: about 0.3 s sooner with one picture (somewhere between 0 and 0.7), 0.7 s with ten. Haiku: no gain with one picture. All 144 thread requests were accepted | no: `ModelClient` has to remember the last answer's id, and send the whole chat when Claude has lost it |
| **Picture ahead of the words** | with one picture, Sonnet 0.6 s sooner inside a thread and about 0.4 s without one; Haiku about 0.4 s without a thread | no: the runtime has to send something before the turn starts |
| **Going on** after a stopped answer | the connection is used again; the stopped answer is not found (404); the last finished one goes on at once | works as today; with threads, keep the last finished id |
| **Compaction** | ten pictures became about 2,000 letters that still named all ten order numbers; 5 s on Haiku, 9 s on Sonnet, so between turns and never in front of an answer | no: no chat is that long yet |

Seconds to the first word, middle of 12 shuffled runs. Oko's real request at effort low, a chat of nine earlier turns, made-up screens of 1280 × 832 (about 255 KB). The clock moved on before every run.

| Model | Pictures in the chat | Facts in `system` | Facts after the question | Thread | Picture ahead | Thread, picture ahead |
| --- | --- | --- | --- | --- | --- | --- |
| Sonnet 5.5 | 0 | 1.3 | **1.3** | 1.2 | | |
| | 1 | 1.9 | **2.0** | 1.7 | 1.6 | 1.4 |
| | 5 | 2.7 | **2.6** | 2.0 | | |
| | 10 | 3.7 | **3.3** | 2.4 | 2.3 | 2.3 |
| Haiku 5.5 | 0 | **0.7** | 1.1 | 1.0 | | |
| | 1 | **1.3** | 1.3 | 1.3 | 0.8 | 1.2 |
| | 5 | **1.5** | 1.3 | 1.4 | | |
| | 10 | **2.1** | 2.1 | 1.3 | 0.8 | 1.1 |

Bold is what Oko sends now. The three columns on the right have the facts after the question on both models, because `system` cannot change inside a thread. "Picture ahead" means uploaded early, put in the cache with `max_tokens: 0`, and then named by its `file_id`.

What the numbers say:

- **An old picture may stay in a Claude chat, but on Sonnet it should not.** Claude accepts it and reads it back from the cache for next to nothing. Even the first picture in a chat that had none left the cache whole. But with ten pictures instead of one, Sonnet's first word came 0.9 s later inside a thread and 1.2 s later when the whole chat was sent, everything cached. Haiku lost 0.4 s when the pictures were sent again and nothing when they were not. The notes Oko puts in place of old screenshots are right.
- **A thread cannot swap a picture for a note.** A thread with many pictures should be started afresh from the notes, after about five.
- **The picture has to go ahead in full.** With one picture, only uploading it early or only filling the cache saved nothing certain on either model. Doing both did, because then the request is small *and* the picture is already read. The upload took about 0.7 s, filling the cache 1.5 to 1.9 s more on Sonnet and 1 s on Haiku. So the person has to talk for 2 to 3 s before it pays off in full.
- **A thread lives about five minutes.** Going on worked after 4.5 minutes and not after 6.5.
- **Claude's answers really stream.** Five stories of about 1,400 letters per model through Oko's own client came in 65 to 171 pieces over 1.4 to 5.5 s. The longest gap was 0.1 s on Haiku and 0.6 s on Sonnet.

Not answered here: threads and early pictures inside the app itself. All times come from a test program that uses Oko's own request code over one kept connection, on one network, on one morning.

## How a request travels

The harness builds every request in the OpenAI Responses format and reads every answer as `ModelEvent`s. Claude is adapted at the transport edge ([ModelWire.swift](../../Sources/Agent/Transport/ModelWire.swift)). The turn loop, tools, timeline and history are unchanged.

```text
Responses body ── ClaudeRequest ──► POST /v1/messages (HTTP, streamed) ──► ClaudeStreamParser ──► ModelEvents
```

| Responses | Claude Messages |
| --- | --- |
| developer message | `system`, with a cache breakpoint |
| `instructions`: this turn's folder, allowed actions and clock | Sonnet: a system message after each user message of this turn. Haiku: the end of `system` ([why](#the-clock-and-the-cache)) |
| function tools | `tools`: `name`, `description`, `input_schema` |
| hosted `web_search` | `web_search_20250305`, at most 5 searches a turn |
| `reasoning.effort` | `output_config.effort` with adaptive thinking; `none` and `minimal` become `low` |
| user message, images | user turn: text, and base64 or URL images |
| `function_call_output`, steered words | user turn: `tool_result` blocks first, then text |
| Claude's own earlier answer | its original content blocks, replayed unchanged |
| another provider's answer | text and `tool_use`; its reasoning and hosted searches are dropped |

Claude takes no persistent socket, so each request is an HTTP POST. When a recording starts, `ModelClient.prepareConnection()` sends a bare `HEAD` to the API's origin, without the key, and the request that follows reuses that connection. On 18 December a new connection cost about 0.3 s, and twice 1.8 s and 3.3 s, on the person's network.

Every model but Haiku asks for server-side refusal fallback (`fallbacks: "default"`, beta `server-side-fallback-2026-07-01`). Haiku 5.5 has none ([which model takes over](https://platform.claude.com/docs/en/build-with-claude/refusals-and-fallback/reference/fallback-models)). A whole request is cached through a top-level `cache_control`.

## Claude's answer in the history

The parser emits the items the runtime already understands: assistant `message` items, `function_call` items and `web_search_call` items. It also emits one more item per response, which carries the response's original blocks:

```text
{type: reasoning, id: rs_<message id>, summary: [], provider: "claude", claude_content: [thinking, server_tool_use, web_search_tool_result, text, tool_use, …]}
```

When the history goes back to Claude, the translator replays those blocks in place of the derived items. That keeps three things valid that a rebuilt answer would break: thinking signatures, encrypted search results with their citations, and the prompt cache prefix. `HarnessHistory` never sends a reasoning item to another provider. The `provider` tag keeps that true after a saved chat is reopened.

Claude signs its thinking together with everything sent before it. When that thinking comes back after a change, Claude refuses the request with HTTP 400. Oko's requests do change between turns: the facts are those of the newest turn only, and earlier screenshots become notes. So requests set `thinking.block_binding.prefix_mismatch_behavior: "drop_block"` (beta `thinking-binding-controls-2026-08-01`): Claude then leaves such thinking out and answers. Within one turn nothing before it changes, so its thinking stays. Until 21 December every Claude request in a chat failed from the first follow-up after an answer with thinking in it; reproduced and checked that day against Haiku 5.5 and Sonnet 5.5.

Claude's citations become `url_citation` annotations at the end of each cited block, so the answer shows source links as it does for OpenAI.

## The clock and the cache

Claude caches a request from its start up to the newest message, and reads that part back as long as not one byte before it changed. `system` comes first. With the local time in it, each new minute makes Claude read the whole chat again. For Sonnet, the facts of a turn therefore follow its user messages:

```text
system    [shared rules, skills, memory]            cached for every chat
messages  [user A, assistant,                       an earlier turn: no facts
           user B, FACTS, assistant {tool_use},
           user [tool_result], FACTS]               this turn: the same facts after each user message
```

The facts are turn-scoped system messages: `{role: "system", clear_at: "next_user_message"}` (beta `mid-conversation-system-clear-at-2026-08-21`). Claude forgets one as soon as a newer user message follows, and never makes it part of a cache key. Three rules come from that:

- Every user message of the running turn needs its own copy, because a tool result counts as a user message too.
- An earlier turn can go without its facts, so the history does not have to remember them.
- Inside a turn the forgotten copies stay where they are. Taking one out would cost the turn its thinking.

A request without a developer message has its whole prompt in `instructions`. It stays in `system`.

**Haiku keeps the facts in `system`.** With the facts anywhere near the question, Haiku stops to think before it answers. Six plain questions, six times each, on 22 December 2026:

| Where Haiku found the facts | Thought first | First word |
| --- | --- | --- |
| in `system` | 1 of 36 | 0.7 s |
| system message after the question | 31 of 36 | 1.1 s |
| the same, with a line saying they are only facts | 36 of 36 | 1.1 s |
| text in front of the question | 21 of 36 | 1.0 s |
| text behind the question | 25 of 36 | 1.3 s |

With the one picture Oko keeps in a chat, reading it all again costs Haiku no time that could be measured, and about 7 cents in 1,000 questions. Sonnet thought first in 0 of 12 plain questions with either place, and in 1 of 6 after a command. A model joins `factsInMessagesModels` only after the same check.

A real chat of six turns with Sonnet, the clock one minute later each time. Tokens read back from the cache:

| Turn | Facts in `system` | Facts after the question |
| --- | --- | --- |
| 2, asks the time | 14,843 | 14,843 |
| 3, asks for two commands | 14,843 | 14,998 |
| 4, new screenshot | 14,843 | 15,246 |
| 5, asks for a command | 14,843 | 15,246 |
| 6, last words | 14,843 | 15,527 |

With the facts in `system`, only the shared rules survived a new minute. Now the chat is read back too, all but the newest one or two turns: the turn whose screenshot has just become a note is read once more. The clock itself was right in every answer that asked for it, also in words added while a command ran.

Claude's docs warn that Sonnet 5.5 may ignore a system message that follows a tool result. Tried live: the time after a command, a command's result written into the focused field, and plain dictation, four times each. All 12 answers followed the facts.

**Not tested: a real decline on Sonnet 5.5.** Its only backup model is Sonnet 5, for declines about security or frontier AI. The docs say Sonnet 5 does not take system messages inside a chat. Live it took them, asked directly and named as the backup. Whether `fallbacks: "default"` still picks it after a real decline is unknown. If not, the person sees that the model declined, as with every other kind of decline.

Only Claude's requests depend on this. OpenAI gets the facts in `instructions`, in the same bytes as before.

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
