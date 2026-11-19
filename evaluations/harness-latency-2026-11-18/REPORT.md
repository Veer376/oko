# Route latency for a trivial prompt, 2026-11-18

**Question.** Is the Oko sign-in route the reason Oko voice turns take 14–34 s? That route is Oko's own Sign in with ChatGPT token sent to `api.openai.com/v1/responses`.

**Method.** `route_benchmark.py` sends a plain request containing only `Hi!`:
- No instructions, tools, images or history.
- `gpt-6-sol` at `medium` effort, `store: false`, streamed.
- One warmed HTTP/2 connection, trials run one after another, from India (Cloudflare DEL).
- No Oko or Codex in the path. Tokens are read but never refreshed.

| Route | Runs | OpenAI starts replying | First text | Reasoning / cached tokens |
|---|---|---|---|---|
| Oko sign-in token, `api.openai.com` | 10 | median 1.97 s (1.75–2.85) | median 2.70 s (2.37–3.67) | 0 / 0 of 8 |
| API key, `api.openai.com` | 2 | 1.62 s, 5.23 s | 2.03 s, 5.92 s | 0 / 0 of 8 |
| Codex login token, `chatgpt.com/backend-api/codex` (2026-11-14, different short prompts) | 3 | 0.76–1.27 s | 1.10–1.88 s (mean 1.46) | 0 / 0 |

## Findings

1. **The 2026-11-14 "direct subscription" result never measured the Oko sign-in route.** It measured the Codex login token on the Codex backend.
2. **The Oko sign-in route is not the 14–34 s.** It answers a trivial prompt in about 2.7 s, consistently across 10 runs.
   - That is about 1.2 s slower than the 2026-11-14 Codex-token figure, which still needs a same-day check.
3. **The wait happens before OpenAI starts replying.** For a trivial prompt, most of the time passes before the headers and `response.created` arrive together. After that, the model reaches first text in 0.5–1.0 s.
4. **Only the Oko sign-in replies carry safety-buffering headers.** They include `x-codex-safety-buffering-enabled: true` and `x-codex-safety-buffering-faster-model: gpt-6-luna`; API key replies carry neither.
   - On the Oko route, the answer and the completion event arrived together (median 0.06 s apart). On the API key route, text kept streaming for another 0.4–0.5 s.
   - Six-token answers cannot prove the Oko route holds output back. Long hidden reasoning would produce the same pattern.
   - **The long-answer follow-up rules buffering out as the cause.** It ran on the Oko sign-in route only: 3 runs of about 300 words, asking `Explain in about 250 words how a bicycle's gears work…`.
     - The text was not held back until finished. It arrived over 5.4–7.3 s in about 40 bursts of 30–50 characters, with pauses of 140–180 ms between bursts (at most 0.5 s).
     - The first burst was 21–49 characters, so any hold-back costs a few tenths of a second before the first word.
     - Reasoning used 43–61 tokens. First word arrived at 4.2–4.8 s; the last word at 9.7–11.8 s.
5. **Caching shows up in the token counts but cannot be tested here.** Every response reports `cached_tokens`, and all are 0. That is expected: an 8-token prompt is below OpenAI's caching threshold.
6. **Oko's sign-in access token lasts about an hour** (refreshed at 12:09:41, expiring around 13:06). So at most one turn per hour pays an extra sign-in round trip.

## Where the wait before OpenAI replies goes

`latency_probe.py` ran 5 rounds at 14:19 IST, interleaving the three routes. Each used a warmed HTTP/2 connection through Cloudflare DEL. Figures are medians.

| Request | Oko sign-in | API key | Codex token |
|---|---|---|---|
| Bad request rejected (credential and request checks, no model) | **1.75 s** | 0.16 s | 0.57 s |
| `Hi!` until `response.created` | 2.25 s | 0.82 s | 0.93 s |
| `Hi!` until first text | 2.83 s | 1.04 s | 1.73 s |

- **The network is not the cause.** The API key's rejected request returned in 0.1–0.2 s, and the TLS handshake took 30–125 ms.
- **The Oko sign-in pays 1.4–2.3 s inside OpenAI on every request.** This happens before the request body is even checked, cold or warm. The cause is not visible from outside. Plausible causes:
  - checking the delegated token and Oko's grant on the user's plan (usage errors are named `subscription_sharing_*`);
  - routing into the Codex serving stack, since replies carry `x-codex-*` headers.
- **The API key is only slow on the first request after idling.** In round 1 it took 2.9 s to reject a bad request; later rounds took 0.1–0.2 s.
- **WebSocket mode works on the API key, but did not speed up its turns** (`ws_probe.py`).
  - Opening the socket took 8.9 s, once.
  - On the open socket, a `generate: false` warm-up came back in 0.14 s.
  - `Hi!` reached first text in a median 1.39 s over the socket, against 1.14 s over HTTP (3 interleaved turns each).
## Persistent connection on the Oko sign-in: the fix

`ws_probe.py oko-signin` ran at 14:27 IST, alternating turns between one open `wss://api.openai.com/v1/responses` socket and warmed HTTP. There were 8 turns each, including 3 that requested `service_tier: priority`.

| `Hi!`, gpt-6-sol, medium | WebSocket | HTTP |
|---|---|---|
| OpenAI starts replying (median) | **0.53 s** | 2.25 s |
| First word (median) | **1.42 s** (1.00–2.28) | 3.02 s (2.65–4.44) |

- **Every WebSocket turn beat every HTTP turn.** The sign-in check is paid once when the socket opens, not on every request.
- **Over IPv4 the socket opens in 1.5–2.3 s.** That is about one sign-in check.
- **On the open socket, OpenAI returns its own timing** (`responsesapi.websocket_timing`).
  - Before the model starts, it waits 0.27–0.83 s (`pre_inference_ms`).
  - The whole server side of a `Hi!` turn takes 1.3–1.6 s (`server_timing_total_ms`).
  - Request validation takes about 1 ms (`xapi_validation_time_s`).
  - The engine sees about 150 prompt tokens for an 8-token `Hi!`. About 142 are added on the server side.
- **The priority tier is ignored on the Oko sign-in route.** Every response reported `service_tier: default`.

## Can a trivial turn reach its first word in under 1 s?

`speed_probe.py` ran at 17:15 IST on one open Oko sign-in socket over IPv4. It sent 4 interleaved `Hi!` turns for each setting.

| Setting | First word, median (range) |
|---|---|
| `gpt-6-sol`, `medium` | 1,378 ms (1,216–1,737) |
| `gpt-6-sol`, `none` | 1,301 ms (1,132–1,456) |
| `gpt-6-luna`, `none` | **1,151 ms (948–2,028)** |
| `gpt-6.1-sol`, `low` | 1,982 ms (1,812–2,538) |
| `gpt-6.1-sol`, `low`, `service_tier: ultrafast` | 1,754 ms (1,648–1,966); tier returned as `default` |

Where the milliseconds go:
- **Network, about 250 ms.** A `generate: false` request on the open socket came back in 227–502 ms, and OpenAI reported spending 45–113 ms of that.
- **OpenAI before the model starts, about 280 ms.** This is `pre_inference_ms`, 240–730 ms across all settings.
- **The model, the rest.** That is 450–580 ms for Luna (one outlier at 1.5 s) and 620–950 ms for Sol. In that time the model reads the 150 prompt tokens and produces its first phrase.
  - The short answer left OpenAI as one burst, with deltas 0–17 ms apart.
  - That matches the phrase-sized hold-back seen in the long-answer test.

Service tiers on this route:
- `fast` is rejected with `Unsupported service_tier: fast`, and OpenAI then closes the socket. Oko sends no tier, so this cannot happen in the app.
- `ultrafast` is accepted but ignored, like `priority` earlier. Every response reported `default`.

About 530 ms of every turn is outside Oko's control. To finish under 1 s, the model has to produce its first phrase in under about 470 ms. Only Luna with reasoning off did that, in 1 of 4 runs.

## Local network: broken IPv6 adds about 0.7 s to every new connection

The Mac is on a phone hotspot that hands out the carrier's IPv6 prefix and route, but IPv6 traffic never gets through.
- IPv6 connections to both `api.openai.com` and Cloudflare's `one.one.one.one` fail with `ENETUNREACH` after about 4.2 s, while IPv4 connects in 17 ms.
- URLSession, the networking that Oko uses, started its IPv4 connect only 0.64–0.72 s after DNS on each fresh connection.
- One URLSession attempt failed outright with `ENETUNREACH` (-1004).
- The Python test clients without Happy Eyeballs took 8.7–9.8 s to open a socket because of this. That is a test-client artifact, not OpenAI.
- This is specific to this network. A persistent connection hides it for any user.

## Next, smallest first

0. Built on November 18: a persistent WebSocket behind `ModelClient`, with HTTP as the fallback. See [HARNESS_PLAN.md](../../docs/HARNESS_PLAN.md#1-model-client).
   - It opens when the talk key goes down or the panel opens, and closes after 10 quiet minutes.
   - Expected saving is about 1.6–1.8 s on every turn.
   - The first in-app build lost idle sockets after about 2 minutes. URLSession processes no pongs unless a `receive()` is pending, so each socket now has a reader that always keeps one pending.
   - In-app check of the fixed build: 13 typed turns, 11:11–11:21Z, including a 7-minute pause.
     - All 15 requests used the socket, with no fallbacks. The socket opened once (the first turn waited 1.86 s for it) and was reused after the pause.
     - From submission to first word: median 2.85 s, 1.71–5.11 s without tools, and 8.8 s and 14.9 s on the two turns that took longer or used tools.
     - This morning's HTTP harness turns had a median model wait of 9.7 s. The questions differ, so this is not a strict A/B.
   - Next slice: continue turns with `previous_response_id` on the same socket, so history and earlier screenshots are not re-uploaded. On this hotspot, uploads cost about 0.2 s per MB.
1. Done: the long-answer streaming test on the Oko sign-in route (finding 4). Buffering is not the cause.
2. Run a token test with one realistic Oko-shaped request (instructions, one screenshot, a question). Send it twice, and read the input, cached and reasoning tokens.
3. Send 3 × `Hi!` with the Codex token on the same day, to confirm the 1.2 s route gap.
4. Measure a warm-up for real turns.
   - While the user is still speaking, send the instructions, tools and screenshot with `generate: false`.
   - Then send only the transcript with `previous_response_id`.
   - Compare this against sending everything at once, with the same Oko-shaped request as item 2.

Raw data: `results/oko-signin-20261118T064319Z.json` (Hi!), `results/api-key-20261118T053044Z.json` (Hi!), `results/oko-signin-20261118T081339Z.json` (long answer), `results/speed-oko-signin-20261118T114530Z.json` (fast settings), `results/speed-oko-signin-20261118T114451Z.json` (the `fast` rejection).
