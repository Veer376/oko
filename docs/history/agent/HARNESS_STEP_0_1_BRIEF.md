# Harness steps 0 and 1: brief for the building agent

November 16, 2026. Written for an agent that has not seen the earlier discussion. Read [AGENTS.md](../../../AGENTS.md) and [HARNESS_PLAN.md](../../HARNESS_PLAN.md) first; this brief covers only steps 0 and 1 of that plan.

## Background

Oko is a native Swift macOS voice companion. Today every agent turn goes through Codex App Server (pinned 0.157.0). Aryaveer measured that calling the model without Codex cut the wait by 3.77 s (72%) across three prompts. That test is not in the repository, so nobody can say what it sent or whether the two sides were equal.

Your job has two parts:

1. Build the streaming model client the harness will use (plan step 1).
2. Use that client to measure Codex against a direct call under equal conditions, and research the sign-in route (plan step 0).

The client is built first because the measurement needs a direct client anyway. This way the thing measured is the thing that ships.

## What you deliver

- The model client in `Sources/Agent/Harness/`, with offline tests.
- An opt-in latency benchmark and its runner script.
- `evaluations/harness-latency-2026-11-16/REPORT.md` and `results.json`.
- A final message in the format under "Report back".

## Rules

- **Do not wire anything into the app.** No call sites outside the new folder and the tests. With your change in place the app must behave exactly as before.
- **No new dependencies.** Foundation and `URLSession` only.
- **Credentials.** Live runs need Aryaveer's go-ahead in the chat where he gives you this brief. Without it, build everything, run the offline tests and stop before the live run. With it, you may do exactly this:
  - Read the access token from Oko's own Codex home, `~/Library/Application Support/MacVoiceCompanion/Codex/auth.json`, in memory, inside the benchmark test process, only when the runner is started with its live flag.
  - Read the file's field layout from Codex's source at the pinned tag. Never print the file.
  - Never write the token, account id or email to disk, logs, test output or the report.
  - Never refresh the token from benchmark code. A refresh can rotate it and sign Oko out. On a 401, stop and ask Aryaveer to open Oko once so Codex refreshes it, then rerun.
  - Never hand the token to another process. The Codex child for `codex-app` runs on Oko's own Codex home, where it is already signed in, the way `scripts/benchmark-codex-latency.py --live` does. It manages its own sign-in as it does when the app runs.
  - Never touch `~/.codex`.
- **The token reader lives in the test target,** not in `Sources/`, so the shipped app cannot use this development-only route by accident.
- **Do not register an app, create an account, submit a form or accept terms** anywhere.
- **Do not edit `docs/DECISIONS.md`.** Put findings in the report; Aryaveer records decisions.
- **Do not commit or push** unless Aryaveer tells you to. Other people's uncommitted work may be in the tree; leave it alone.
- **Check, do not assume.** Anything about Codex's behaviour comes from its source at tag 0.157.0 or from a captured request, and the report says which.

## Part A: model client (plan step 1)

### Shape

Suggested files; rename if a better split appears.

| File | Holds |
| --- | --- |
| `ModelRequest.swift` | The request value: model, reasoning effort, instructions, tools, input items. Encodes with sorted keys, so equal values give equal bytes. Prompt caching depends on that. |
| `ModelStreamParser.swift` | Pure parser: bytes in, events out. No networking. |
| `ModelClient.swift` | `URLSession` transport that returns an `AsyncThrowingStream` of events. |
| `ModelAuthorization.swift` | The sign-in protocol. |

Starting shape for the public types:

```swift
enum ModelEvent: Sendable, Equatable {
    case started(responseID: String)
    case textDelta(String)
    case item(ModelOutputItem)   // one finished output item
    case finished(ModelUsage)    // input, cached input, reasoning and output tokens
}

enum ModelOutputItem: Sendable, Equatable {
    case message(text: String, raw: CodexJSON)
    case reasoning(raw: CodexJSON)
    case functionCall(callID: String, name: String, arguments: String, raw: CodexJSON)
    case other(raw: CodexJSON)
}

protocol ModelAuthorizing: Sendable {
    /// Endpoint and headers together, because both depend on the sign-in route.
    func authorization() async throws -> ModelAuthorization
}
```

- Keep each finished item's raw JSON. The turn loop will append it to history unchanged, including reasoning items.
- Emit a function call only when its item is finished and the arguments are complete. Do not parse the arguments.
- New types carry no `Codex` prefix. `CodexJSON` may be used as the JSON value type inside this folder; do not add a second one.
- Which request fields to send (`store`, `include`, reasoning settings, cache key and so on) is copied from what Codex 0.157.0 sends. See "Capturing what Codex sends" below.

### Failures

Each of these is a distinct, typed outcome. No message contains a token.

| Situation | Outcome |
| --- | --- |
| HTTP 401 | Sign-in expired |
| HTTP 429 | Rate limited, with the reset or retry time if the response gives one |
| Other non-2xx | Status plus the server's message |
| In-stream failure event | Failed, with code and message |
| In-stream incomplete event | Incomplete, with the reason |
| Stream closes before a finished event | Stream ended early |
| The consuming task is cancelled | `CancellationError`, and the network request is cancelled |

No automatic retries in this step. A retry policy is added later, from evidence.

### Tests

No network in any test. Use a `URLProtocol` stub for the transport and call the parser directly.

- Plain text answer.
- Answer with a reasoning item before it.
- Function call with arguments arriving in several deltas.
- The same stream fed whole, in 7-byte chunks and one byte at a time. Events must be identical. This covers splits inside a line and inside a multi-byte character.
- CRLF line endings, comment and keep-alive lines, multi-line `data:` fields.
- Unknown event types are skipped without error.
- Stream cut off halfway.
- Each row of the failures table.
- Cancelling mid-stream ends the stream and cancels the stubbed request.
- Two equal `ModelRequest` values encode to identical bytes.

Start with hand-written fixtures from the documented event format. After Part B, add at least three real recorded streams as fixtures (text only, with reasoning, with a function call) and fix whatever they expose. Fixtures must contain no token, account id, email or home-folder path.

To record a function call, send a request with one dummy function tool and ask the model to call it. Nothing executes.

### Validation

1. `xcodegen generate --spec project.yml` (`Sources/` is picked up recursively).
2. Focused tests with `xcodebuild ... -only-testing:OkoTests/<your test class>`, using the options in `scripts/test-integration.sh`.
3. `scripts/test-integration.sh automated` once at the end, because new files enter the app target.

## Part B: measurement (plan step 0)

### What exists

- `scripts/benchmark-codex-latency.py` and `Tests/Benchmarks/Codex/CodexLatencyBenchmarkTests.swift` already time Codex turns from `clientRunStarted` to `firstAnswerReceived` and `turnTerminal`. Follow their pattern: opt-in by environment variable, skipped by default, isolated output folder.
- Their `--live` mode turns off the shell tool and several features. That makes Codex's request smaller than what the app really sends, so it is not the baseline here.
- `CodexTurnDiagnostics.swift` already records input and cached-input tokens per turn.

Add a new test and runner (for example `Tests/Benchmarks/Harness/HarnessLatencyBenchmarkTests.swift` and `scripts/benchmark-harness-latency.py`). Do not change the existing benchmark's behaviour.

### The three variants

| Name | What it sends |
| --- | --- |
| `codex-app` | Codex App Server launched the way the app launches it: `CodexRuntimeSettings.standard` launch arguments, Oko's developer instructions, the app's tool list, model `gpt-6-luna`, effort `low`. Trace how `CodexAppServer` builds its `CodexClient` and mirror it. Tool closures throw if called. Sandbox read-only. |
| `direct-same` | The exact request body Codex sent for the same prompt, replayed through your client to the same endpoint Codex used. |
| `direct-lean` | What the harness would send: `AgentInstructions.general`, the response-style packet, and the planned tools (`execute_command`, `request_permissions`, an ask tool, and the existing computer-use tool definitions). Same model and effort. Take the `execute_command` schema from Codex's shell tool at the pinned tag; draft the other two. |

How to read the result:

- `codex-app` minus `direct-same` is the cost of Codex itself. Only replacing Codex removes it.
- `direct-same` minus `direct-lean` is the cost of the larger request. Part of that may be removable inside Codex by configuration.

Optional fourth variant, if usage allows: `direct-lean` at the lowest effort the model supports, to show the headroom for choosing an effort.

### Capturing what Codex sends

Find the least invasive way at the pinned version to see the request Codex sends to the model: its own request logging, or a loopback recording proxy set through provider configuration passed as launch arguments. Do not edit Oko's `config.toml`.

- If you use a proxy, drop the `Authorization` header and any account header before anything is written.
- Captured bodies stay in the temporary output folder. They are not committed; they may contain local paths.
- Commit only what the report needs: instruction length, tool names and count, the request fields used, token counts.
- If capture is not possible, rebuild the request from source, and say in the report that `direct-same` is a reconstruction.

Report which endpoint and transport Codex used (HTTP event stream or WebSocket). If Codex uses a transport your client does not, say so; it is part of the answer.

### Prompts

Synthetic only. No real screenshots or personal data.

| Cohort | Prompts | Setup |
| --- | --- | --- |
| Short question | 6 | New chat. Spoken-style questions with one- or two-sentence answers. |
| Image question | 3 | New chat, one generated PNG attached the way Oko attaches a scene (`localImage`; trace `CodexConversationContent.swift`). |
| Follow-up | 3 | Asked as turns 6, 7 and 8 of a chat seeded with five fixed short exchanges. |

No prompt should cause a tool call. A sample where the model calls a tool is recorded in its own category and left out of the medians.

### Procedure

- **Round 0** is capture and warm-up. Run every prompt once on `codex-app` and save each request body. Run every prompt once on the direct variants. Round 0 is not counted.
- **Rounds 1 to 5** are measured. In each round, for each prompt, run the three variants back to back, and rotate which goes first. `direct-same` replays the round 0 body for that prompt.
- For the follow-up cohort, `codex-app` seeds a fresh chat each round. `direct-lean` builds its seeded history once in round 0 and reuses it.
- No retries. A failed sample is recorded as failed.
- This is roughly 250 short turns on Aryaveer's plan. If rate limits come close, drop to three rounds and say so.

### Clock

- One process, one clock (`ProcessInfo.processInfo.systemUptime` or `ContinuousClock`).
- Start: the call that submits the turn. First text: the first answer text delta reaching Swift. End: turn finished.
- Warm on both sides. Codex is initialised, signed in and has its thread prepared before the clock starts. The direct client reuses an open connection.
- Also record, per sample: input tokens, cached input tokens, reasoning tokens, output tokens; for Codex, the offsets of `inputDispatched`, `turnAcknowledged` and the first reasoning event; for direct, time to response headers.

Cached tokens matter. If one side gets cache hits and the other does not, the comparison is not equal. Report the cache rate per variant, and if they differ, also give the comparison restricted to samples with similar cache hits.

### What the numbers decide

The plan's stop rule uses the short and image cohorts, time to first text, median `codex-app` minus median `direct-same`:

- One second or more: Codex itself is the slow part. The harness goes ahead.
- Under one second, but `codex-app` minus `direct-lean` is one second or more: the saving comes from a smaller request. Say which parts carry the weight (instructions, tool list, reasoning) and whether Codex configuration could remove them.
- Under one second on both: the 3.77 s result did not reproduce. Say what you think explained it.

You do not decide. Report the numbers and which case applies.

## Part C: sign-in route

Read these two pages in full, and anything they link about limits:

- https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt
- https://developers.openai.com/siwc/token-sharing-open-source

Answer in the report, quoting the page for each:

1. Which endpoint and sign-in flow does a third-party app use?
2. Does the app need registration or approval?
3. Is a free app that runs locally and is distributed to beta users eligible? Quote the eligibility text.
4. What are the preview limits: rate limits, models, image input, function tools, streaming?
5. How does that endpoint differ from the one Codex uses, in ways that would change the client?

End with a recommendation. If a question cannot be answered from the pages, say so.

## Report back

`evaluations/harness-latency-2026-11-16/REPORT.md`, with these headings:

1. **Verdict.** Which of the three cases applies, in two sentences.
2. **Numbers.** Per variant and cohort: sample count, failures, median, p95, fastest and slowest, for first text and for finished turn.
3. **Request sizes.** Instruction length, tool count, input tokens and cache rate per variant.
4. **Where Codex's time goes.** From the Codex-side offsets.
5. **Conditions.** Date and time, hardware, network, model, effort, Codex version, endpoint, transport.
6. **Sign-in route.** The five answers and a recommendation.
7. **What was not done or not verified.**

`results.json` holds one row per sample.

Your final message lists: files added or changed, the test commands you ran and their results, anything you skipped, and every place you departed from this brief and why.
