# Oko harness latency

## Verdict

This run meets case 1’s one-second threshold: the Codex-to-replay median first-answer gap is 3.315 s, or 3.124 s for similar cache-hit rates. This is provisional because the anonymous replay is smaller than the native request and the native transport was not observed; the whole gap cannot be attributed to Codex alone.

## Numbers

Milliseconds: median / p95 / fastest / slowest. All 180 measured samples completed without failures or tool calls; 36 warm-up samples and four fixture probes are excluded. Five measured rounds ran without a rate-limit reduction.

Including 30 native seed exchanges, the two successful live invocations made 250 model requests. The earlier setup failures made no model requests.

| Variant | Cohort | Completed / samples | Failures | Tool use | First text | Finished |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| codex-app | short | 30 / 30 | 0 | 0 | 5410 / 6648 / 3909 / 6833 | 6246 / 8385 / 4476 / 31593 |
| codex-app | image | 15 / 15 | 0 | 0 | 5219 / 9136 / 4228 / 9136 | 5398 / 10270 / 4395 / 10270 |
| codex-app | follow-up | 15 / 15 | 0 | 0 | 1437 / 2028 / 1303 / 2028 | 1545 / 2030 / 1314 / 2030 |
| direct-same | short | 30 / 30 | 0 | 0 | 1981 / 7542 / 1418 / 62174 | 2476 / 8166 / 1921 / 62440 |
| direct-same | image | 15 / 15 | 0 | 0 | 2182 / 4069 / 1529 / 4069 | 2485 / 4334 / 1679 / 4334 |
| direct-same | follow-up | 15 / 15 | 0 | 0 | 2959 / 5404 / 2307 / 5404 | 3236 / 5640 / 2715 / 5640 |
| direct-lean | short | 30 / 30 | 0 | 0 | 1857 / 4758 / 1081 / 61409 | 2479 / 5261 / 1659 / 61895 |
| direct-lean | image | 15 / 15 | 0 | 0 | 1909 / 4401 / 1375 / 4401 | 2063 / 4680 / 1385 / 4680 |
| direct-lean | follow-up | 15 / 15 | 0 | 0 | 1597 / 3066 / 1134 / 3066 | 1787 / 3081 / 1244 / 3081 |

App minus direct, short and image cohorts, using the same prompt/round pairs:

- **direct-same:** 3315 ms (45 pairs); 3124 ms (26 pairs within 5 percentage points of cached input share).
- **direct-lean:** 3439 ms (45 pairs); 3531 ms (19 pairs within 5 percentage points of cached input share).

The pooled short/image medians are **5,347 ms native, 2,032 ms replay, and 1,908 ms lean**. Replay minus lean is only **125 ms** in this run. The follow-up cohort behaves differently: native is faster than both direct variants, so the short/image result should not be generalized to every turn.

Two direct short-question samples completed after unusually long waits: `direct-lean`, round 3 / short-6, first text **61,409 ms**; `direct-same`, round 4 / short-3, first text **62,174 ms**. Both had response headers within 1.2 s. Native round 4 / short-6 completed at **31,593 ms** after first text at 6,648 ms. These rows remain in every applicable distribution; the cause was not established.

## Request sizes

Lengths are median UTF-8 bytes. Input and reasoning are median tokens. Cache share is cached tokens divided by input tokens across rows that reported both.

| Variant | Instructions | Developer messages | Tools | Tool bytes | Input | Reasoning | Cache share |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| codex-app | 0 | 32360 | 8 | 18162 | 13922 | 0 | 64.0% |
| direct-same | 0 | 32360 | 8 | 18162 | 10935 | 0 | 55.7% |
| direct-lean | 3339 | 0 | 5 | 3030 | 1432 | 0 | 2.3% |

- **codex-app:** fields `client_metadata, include, input, model, parallel_tool_calls, prompt_cache_key, reasoning, store, stream, text, tool_choice`; tools `apply_patch, cua_repl_js, cua_repl_js_reset, exec_command, request_user_input, run, view_image, write_stdin`.
- **direct-same:** fields `client_metadata, include, input, model, parallel_tool_calls, prompt_cache_key, reasoning, store, stream, text, tool_choice`; tools `apply_patch, cua_repl_js, cua_repl_js_reset, exec_command, request_user_input, run, view_image, write_stdin`.
- **direct-lean:** fields `include, input, instructions, model, parallel_tool_calls, prompt_cache_key, reasoning, store, stream, tool_choice, tools`; tools `ask_user, cua_repl_js, cua_repl_js_reset, execute_command, request_permissions`.

**Comparability limit:** the native instruction/tool sizes above are estimates from the anonymous capture. Actual usage differs: median native input is 13,922 tokens versus 10,935 for replay, a 2,987-token difference. Similar cache-hit percentages do not make those requests identical.

The lean request reduces developer/instruction text from 32,360 to 3,339 bytes and tool definitions from 18,162 to 3,030 bytes (8 tools to 5). All 180 measured rows reported zero reasoning tokens. Optional tools and instruction configuration are candidates for a smaller Codex request, but no isolated configuration experiment was run; the 125 ms replay-to-lean gap does not establish the benefit of any particular removal.

## Where Codex's time goes

Median offsets from submission in Swift (ms, all cohorts): dispatch 0, acknowledgement 8, reasoning —, first text 4831.
Direct response headers (median ms): direct-same 1479, direct-lean 1201.

The local dispatch and acknowledgement offsets are small. These events do not separate upstream connection setup, model processing, server queuing or response delivery, so they cannot explain the 3.315 s gap by themselves. Fresh native threads and a reused direct connection are another possible contributor.

## Conditions

- **startedAt:** 2026-11-16T20:07:30+05:30
- **hardware:** Mac17,3
- **os:** Version 27.0.1 (Build 26A434)
- **model:** gpt-6-luna
- **effort:** low
- **codexVersion:** 0.157.0
- **endpoint:** https://chatgpt.com/backend-api/codex/responses
- **nativeTransport:** built-in provider defaults to WebSocket with HTTP fallback; actual live transport not observed
- **directTransport:** HTTPS / SSE
- **roundsPlanned:** 5
- **Replay kinds:** loopback-http-reconstruction.
- Network: workstation's ordinary connection; no separate RTT or path probe.
- Native turns use the app's stdio transport and turn parameters with an isolated read-only profile. Request sizes for native turns are estimates from the credential-free capture, not measurements of the native wire payload.

- The endpoint above is the observed direct route. The native child selected the built-in OpenAI provider, whose pinned [provider source](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/model-provider-info/src/lib.rs) defaults to the Codex backend and WebSocket; the [client source](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/core/src/client.rs) allows HTTP fallback. No authenticated native wire capture was taken, so the actual native upstream transport remains **unobserved**.
- The measuring child used Oko's existing Codex home and sign-in, ephemeral threads, and the verified `harness-benchmark` read-only profile. No login RPC, token handoff or credential-store override was supplied to that child. Benchmark code reread the current access token for each direct request and never refreshed it; the child could manage its own sign-in normally.
- The shared transport prepares files in a temporary home; a temporary launcher sets the child's `CODEX_HOME` to Oko's existing home before execution. Initialization verifies that home. Benchmark configuration is supplied as launch arguments; benchmark code writes nothing into Oko's home. The anonymous capture child keeps its separate temporary home and loopback-only provider.
- The runner rejects a running Oko process. The XCTest-side check rejects any separate Oko process while excluding its own test host, whose normal app startup is disabled.
- Live timing used `low` throughout. A separate three-request fixture capture used `medium` for one arithmetic reasoning response and `low` for text and dummy function responses. It ran after timing and is excluded from the statistics. No function was executed.
- Real streams confirmed `item.phase = "final_answer"` on `response.output_item.added` before the first `response.output_text.delta`, with matching item IDs. First-answer timing uses typed deltas; the raw-frame hook is only for fixture capture.

## Sign-in route

1. **Endpoint and flow.** The [models and inference guide](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) specifies the “public Responses API endpoint”: `POST https://api.openai.com/v1/responses`, with an OAuth bearer authorized for plan usage. Generate and persist a host ID, use browser consent with state, nonce and PKCE, then exchange the callback code and verify identity and granted scopes. The [Cookbook](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt) calls for `chatgpt.tokens.use.direct` alongside `resource.invoke`; the [sign-in guide](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) gives the full authorization and token exchange.
2. **Registration and approval.** “OpenAI registers the client during this flow” ([Cookbook](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt)). For this self-service route, the user's account and workspace authorize dynamic OAuth registration; no client secret, partner key, or separate approval step is documented for eligible projects. Store the issued client ID. The [overview](https://developers.openai.com/siwc/token-sharing-open-source) directs paid and remotely hosted apps to an interest form.
3. **Distributed local beta.** The [Cookbook](https://developers.openai.com/cookbook/articles/sign-in-with-chatgpt#usage-policy-and-terms) says “available for open-source tools and personal projects that run locally.” The Cookbook also describes selected private apps. An open-source local beta fits the stated category; the pages do not establish that a free, closed-source beta distributed to other users qualifies as a personal project. Eligible Plus/Pro users and workspace policy also matter. [Quickstart](https://developers.openai.com/siwc/quickstart)
4. **Preview limits.** The preview requires `store: false`, `stream: true` and an array of input items; over HTTP, send history in `input`. The [preview page](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) says “Text, images, and files are supported when the selected model accepts them.” Discover the account's available model slugs via `GET /v1/models`; the docs don't guarantee Luna or a particular quota. Namespaced function/custom tools or `additional_tools` are supported. Hosted computer use, file search, code interpreter, hosted MCP and top-level programmatic tool calling are unavailable. The [error guide](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery) describes HTTP 429 and in-stream plan usage errors; it does not publish numerical limits or guarantee a reset time.
5. **Client differences.** SIWC's [inference guide](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) directs apps to the “public Responses API endpoint” and excludes ChatGPT `backend-api`. The pinned Codex [bearer provider](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/model-provider/src/bearer_auth_provider.rs) adds a ChatGPT account header; the public flow documents its distinct bearer credential without that header. Keep endpoint and headers behind `ModelAuthorizing`. For public SIWC, also shape tools for the preview, omit unsupported/internal fields and HTTP `previous_response_id`, use model discovery, and handle public route admission and in-stream errors. Do not assume a replay of an internal Codex request is a valid SIWC request. [Preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)

**Recommendation:** Keep Codex as the default while reviewing this provisional result. If Aryaveer chooses to proceed, use the public SIWC route after confirming Oko's distribution eligibility and verifying a real image input, namespaced local function call, and streamed response on the eligible account. The existing Codex sign-in file is a development-only benchmark input.

## What was not done or not verified

- **Step 2 was not started.** The client has no app call sites. No sign-in route was implemented for shipping, no app was registered, no forms or terms were submitted, and `docs/DECISIONS.md` was left to Aryaveer.
- `direct-same` replays the exact bytes produced by an anonymous local HTTP provider, not an authenticated native wire capture. Native transport, inherited configuration, internal metadata, fresh connections, fixture history and cache affinity may differ. Native request sizes are capture estimates; actual token counts prove the requests differ. This limits causal attribution even for the cache-matched subset.
- The benchmark drives the app's transport and native RPCs directly; it does not include all `CodexClient`, UI, timeline or speech processing. No hardware/audio acceptance testing was performed.
- No public SIWC token was minted and no inference used that route. Distribution eligibility for a free closed-source beta, numerical preview limits, and the availability of this particular model on SIWC remain unverified.
- The three real fixtures under `Tests/Fixtures/model-recorded-*.sse` retain the relevant recorded event envelopes, filtered and reserialized. Encrypted reasoning is replaced with `fixture-opaque`; credential/account/email/home-path redaction and a pattern scan were applied. Synthetic error and truncation tests remain separate from this recorded evidence.
- `ModelStream` wraps `AsyncThrowingStream` to guarantee `CancellationError` to the consumer. The temporary preparation-home launcher avoids the shared transport's unconditional writes to its configured home. The runner can reuse an explicitly selected clean derived-data directory and capture fixtures without rerunning the measured rounds. These are the implementation departures from the suggested shape.
- One separate reasoning fixture uses `medium`, because none of the low-effort warm-up streams contained a reasoning item. It is tagged with its effort and excluded from every latency distribution. Raw authenticated requests, native transport logs and temporary anonymous capture bodies are not delivered in the repository.

**Validation**

The reported compile failure was the conditional recorder closure missing explicit `@Sendable`. It is corrected. Subsequent live setup exposed two benchmark defects: the preflight counted the XCTest host as Oko, and quoted permission-map keys in dotted `-c` paths were rejected by Codex. The check now excludes only its own PID, and the profile is one TOML value; anonymous initialization verified the intended profile before live inference.

| Command/check | Result |
| --- | --- |
| `xcodegen generate --spec project.yml` | Passed. |
| Focused client/parser/benchmark tests | 21 passed, 1 opt-in live test skipped, 0 failures; includes three recorded streams whole, in 7-byte chunks and byte by byte. |
| `scripts/test-integration.sh automated` | 705 passed, 11 skipped, 0 failures (716 XCTest cases); 63 Python tests passed. The new client/parser/benchmark suites are included in its explicit suite list. |
| Main live benchmark | 180 measured + 36 warm-up samples completed; dummy function probe captured without execution. |
| Live fixture-only capture | Text, reasoning and function streams captured successfully in three requests. |

The 11 skips are four opt-in UI cases, three real Core ML recognition cases, two real Core ML synthesis cases, one gain comparison requiring its fixture, and the opt-in live harness case. Microphone/speaker acceptance was not requested or run. Python syntax, runner help, shell syntax, `git diff --check`, report/schema counts and fixture/result privacy-pattern checks also passed.

Exact final focused and integration commands, run from the repository root:

```sh
xcodebuild test -project Oko.xcodeproj -scheme Oko -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath /var/folders/j7/hl_gj73159z6tq_lmjwh34zw0000gp/T/oko-harness-focused.Ayosco -parallel-testing-enabled NO -only-testing:OkoTests/ModelClientTests -only-testing:OkoTests/ModelStreamParserTests -only-testing:OkoTests/HarnessLatencyBenchmarkTests CODE_SIGNING_ALLOWED=NO
COMPANION_TEST_DERIVED_DATA=/var/folders/j7/hl_gj73159z6tq_lmjwh34zw0000gp/T/oko-harness-focused.Ayosco scripts/test-integration.sh automated
python3 -B scripts/benchmark-harness-latency.py --live --derived-data /var/folders/j7/hl_gj73159z6tq_lmjwh34zw0000gp/T/oko-harness-focused.Ayosco
python3 -B scripts/benchmark-harness-latency.py --live --fixtures-only --derived-data /var/folders/j7/hl_gj73159z6tq_lmjwh34zw0000gp/T/oko-harness-focused.Ayosco
```

After Aryaveer's instruction to run automation here, these commands used approved execution with normal Xcode cache/network access. The known-broken shared `oko-integration-derived-data` directory was not used. Final logs: `/private/tmp/oko-harness-final-focused.log` and `/private/tmp/oko-harness-final-integration.log`. Live artifacts were generated in the private temporary `oko-harness-latency-qvdbrg4a` and `oko-harness-latency-k8sch80g` directories; this report and `results.json` include the measurement and separate fixture rows.

**Files added or changed**

- `Sources/Agent/Harness/Transport/ModelRequest.swift`, `ModelAuthorization.swift`, `ModelStreamParser.swift`, `ModelClient.swift`.
- `Tests/Benchmarks/Harness/HarnessBenchmarkRequests.swift`, `HarnessBenchmarkCodex.swift`, `HarnessLatencyBenchmarkTests.swift`, `ModelClientTests.swift`, `ModelStreamParserTests.swift`.
- `Tests/Fixtures/model-recorded-text.sse`, `model-recorded-reasoning.sse`, `model-recorded-function.sse`.
- `scripts/benchmark-harness-latency.py`, `scripts/test-integration.sh`, regenerated `Oko.xcodeproj/project.pbxproj`, `docs/HARNESS_PLAN.md`, this report and `results.json`.

The revised brief and unrelated changes were preserved. Nothing was committed or pushed.
