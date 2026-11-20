# Oko harness: answering sooner

**Status:** plan, November 18, 2026. Only the persistent socket it builds on exists so far ([HARNESS_PLAN.md, step 1](../HARNESS_PLAN.md#1-model-client)). Measurements are in [the latency report](../../evaluations/harness-latency-2026-11-18/REPORT.md). The [benchmark](benchmark/README.md) will measure both levers before and after they are built.

**Update, November 20:** screenshot prewarming and continuation are deferred. [REQUEST_PLAN.md](REQUEST_PLAN.md) implements cacheable instructions, smaller captures and only the latest turn's screenshots in outgoing requests. The [harness-only comparison](benchmark/results/2026-11-20-harness-updated/comparison/REPORT.md) records measured sizes, timings and remaining quality gaps. Revisit these levers if measurements justify them; conversation text and ordinary attachments still accumulate.

## Where the time goes

- The persistent socket already removed OpenAI's sign-in check from every request, which took about 1.5 s.
- On the open socket, every request still pays about 250 ms of network from India and about 280 ms of OpenAI setup before the model starts. Oko cannot change either.
- The rest is the model reading what Oko sends, then answering. Today Oko sends everything on every model call:
  - the instructions and tools;
  - every earlier turn, with its screenshots and encrypted reasoning;
  - the new screenshot and question.
- That happens on each step of a tool loop too, and the reading starts only after the key is released.
- On November 18, voice turns took a median 7.6 s from request to first word.

There are two levers, and both run on the existing socket. The warm-up moves the reading into the time the person is speaking. Continuation stops Oko re-sending what OpenAI has already read.

## 1. Warm-up at the shortcut press

When the talk key goes down, Oko captures the screen (about 240 ms after the press). As soon as that screenshot exists, Oko sends the instructions, tools, history and the new screenshot with `generate: false`.
- OpenAI reads it while the person speaks and returns a response ID without answering.
- When the key comes up, Oko sends only the transcript, continuing from that ID (lever 2).

**Why it pays.** People held the key for a median 2.1 s (0.66–16 s) in today's voice turns. The reading that today starts after release can finish inside that time.

**Short utterances.** If the warm-up is still running when the transcript is ready, the transcript waits for it. This is not extra work: it is the same reading today's request does after release, just started earlier. So the worst case is about today's time.

**What changes:**
- **The user turn becomes two messages.** The context (window context and screenshot) comes first and the words (transcript and skill instructions) second. Today they are one message with the words first. Check that answers do not get worse with the context first.
- **The socket waits instead of falling back.** Today `ModelSocket` sends a request that arrives while another is in flight over HTTP (`busy`). The transcript must instead wait for the warm-up on the same socket, because over HTTP it would lose the warm-up.
- **The existing key-down hook stays.** `prepare(conversation:)` still opens or checks the socket at key down. The warm-up follows once the screenshot exists.
- **A cancelled press leaves the warm-up unused.** The next turn's history does not match it, so that turn sends the full history (lever 2's fallback).

## 2. Continuation with `previous_response_id`

OpenAI keeps the latest response of each socket in that connection's memory, even with `store: false`. A request that names it with `previous_response_id` sends only what is new since then.

**Where it applies:**
- **After a warm-up:** only the transcript.
- **Inside one turn:** each step of the tool loop sends only the new tool results, not the whole conversation again.
- **Across turns:** the next question continues from the last answer while the socket stays open.

**Oko still owns the conversation.**
- The harness keeps its full history exactly as now. OpenAI's memory is only a shortcut.
- **Compaction or any edit** (dropping old screenshots, summarising): send the edited history in full, without `previous_response_id`. That starts a new chain from exactly what Oko sent.
- **Fallback:** if the socket's memory is gone, send the full history, as every request does today. Each case is in the table below.
- **No continuation over HTTP.** With `store: false`, OpenAI stores nothing it could continue from.

**Rules:**
- Continue only on the socket that produced the response, and only from its latest response.
- Send `instructions` and `tools` on every request. A continuation carries the conversation over, not the request settings.
- A model change starts a new chain.

**Reconnection and other edge cases.** OpenAI's memory belongs to one connection, so it can't move to a new socket. It doesn't need to: Oko still has the whole conversation. The worst case is one full send, never lost context.

| Case | What Oko does | What the person notices |
|---|---|---|
| The socket closed between turns (sleep, a network change, 10 quiet minutes) | The key-down hook opens a new socket while the person speaks. The next request goes in full and starts a new chain. | Little; the socket opens during speech |
| The socket fails before OpenAI starts answering | Sends that request in full over HTTP, as today | About 1.5 s slower |
| The socket drops in the middle of an answer | The turn fails, as today. The memory went with the socket. | An error, as today |
| Stop during an answer | Today Stop also closes the socket, so the memory goes with it. The next request goes in full. | Little; the key-down hook reopens it |
| The socket drops during a warm-up | The warm-up is lost, and the transcript goes in full | That turn runs at today's speed |
| The socket reaches 50 minutes | Oko replaces it before OpenAI's 60-minute limit, as today. The next request goes in full. | A little slower |
| `previous_response_not_found` | Oko resends that request in full, once | A little slower |
| Any other error on a continuation | Handled like the same error today. OpenAI also forgets the chain, so the next request goes in full. | As today |
| New chat, compaction, another model, or a new sign-in | Full send, which starts a new chain | Nothing |

## Who owns what

- **`OkoAgentRuntime`** keeps the full history and asks for a response with it, as now. It knows nothing about chains.
- **`ModelSocket`** owns the chain, because a response ID is only valid on the connection that made it.
  - It records which response its connection remembers and which history that response covered.
  - If a new request's history starts with exactly that, it sends only the rest, with `previous_response_id`. Otherwise it sends the full request.
  - The chain ends with the connection.
- **The warm-up** is an ordinary request with `generate: false`. A runtime entry point, called once the key-down screenshot is ready, builds the same request a turn would, minus the words.

## Still unknown

- **Does `generate: false` do the reading?** The docs say only that it "prepares request state so the next generated turn can start faster". They don't say whether it reads the prompt or how much it saves.
- **Can a continuation be sent while its warm-up is still running?** If not, it must wait for the warm-up to finish.
- **How much ChatGPT plan usage does a warm-up cost?** That matters most for an unused one.
- **Does the sign-in route accept these fields?** Its docs mention neither `generate` nor `previous_response_id`. An unsupported field makes OpenAI close the socket, as `service_tier: "fast"` did, so check each before relying on it.

## Ruled out on the sign-in route

- **Faster service tiers.** `fast` is rejected and closes the socket. `priority` and `ultrafast` are accepted but ignored: every response reports `default`. Oko sends no tier.
- **Prompt caching** is automatic for prompts of 1,024 tokens or more. Oko's instructions and tools are already cached after the first turn; the new screenshot never is. `prompt_cache_options.prewarm` would be the HTTP-path cousin of the warm-up, with the same field check needed first.
