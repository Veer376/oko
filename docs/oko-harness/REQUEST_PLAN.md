# Oko harness: smaller, cacheable requests

**Status:** implemented and merged into main on 20 November 2026. The implementation branch and worktree were removed. Shortcut preparation is connection-only; screenshot prewarming and `previous_response_id` stay out. See the verification record and remaining quality issues below.

## Why

The screenshot is what makes harness turns slow and costly. From the app's own diagnostics (19–20 November):

- **Every request resends every earlier screenshot.** A real screenshot averages 649 KB. By the 20th turn a request is 11.4 MB and about 90k input tokens.
- **Size drives speed.** Requests carrying 19 screenshots took a median 12.8 s to the first word. Those carrying one took 2.7 s. Most of the difference comes before the model starts, while the request uploads.
- **The cache misses often.** 68% of input tokens were cached overall, but 19 of 122 large requests found the cache cold and read up to 90k tokens again.

Live tests on the Oko sign-in socket (20 November, gpt-6.2-sol at low effort, the benchmark's made-up screens):

| Test | Result |
|---|---|
| Screenshot size, 12 reads per format | A 2560 × 1600 PNG costs about 4,900 tokens. A 1280 × 800 JPEG costs about 1,300 and is about half the upload. Every format down to 1024 read every check (INV-1042, 4,850, AL 418). |
| 20-turn conversation, every screenshot kept (today) | 1,195k input tokens, 906k cached. First word: median 2.6 s, 3.1 s at turn 20. |
| Same conversation, latest screenshot only, 1280 JPEG | 212k input tokens. First word: median 1.9 s, 1.4 s at turn 20. All 20 answers right, including recalling a flight number from turn 1. |
| Where the 9k instructions sit, 16 turns of latest screenshot only | In the `instructions` field, nothing was cached on any turn. As a developer message at the start, 7.5k of 10.3k tokens were cached per turn. |

The last row matches OpenAI's [prompt caching guide](https://developers.openai.com/api/docs/guides/prompt-caching):

- From GPT-6.2 (Astra and Sol), top-level `instructions` are appended after `input`, outside the cache, and billed in full on every request.
- Reusable instructions belong in a `developer` message at the start of `input`.

Today Oko puts all 9k there, so they are never reused.

**Cost over the 20-turn conversation**, counting fresh tokens at 1× and cached reads at 0.05× (gpt-6.2-sol's rate):

| Setup | Cost |
|---|---|
| Today | 334k (1,195k with a cold cache) |
| Screenshots as 1280 JPEG | 261k |
| Also, latest screenshot only | 212k |
| Also, instructions first | about 63k |

On 6.2 the newly cached part may be charged as a cache write at 1.25×. That raises every row but keeps the end-to-end saving at about 5×.

**Where the gains come from:**
- **Cost:** mostly moving the instructions, and on a cold cache mostly the smaller screenshot.
- **Speed:** keeping only the latest screenshot, plus the smaller upload. The cache itself didn't change the time to the first word.

## How caching works

OpenAI reuses only an exact match from the start of a request; the first difference ends it. The prompt cache lives on OpenAI's machines, not on the socket. On 6.2:
- an entry lives 30 minutes, and each reuse extends it;
- a reuse costs 0.05×;
- a reuse is never guaranteed;
- a new entry needs a few seconds before it can be reused. An identical request missed 2 s later and hit about 5 s later.

Oko still sends the whole request every time, and an answer never depends on a hit.

So each request is laid out with the parts that don't change first:

```
tools (fixed) → developer message: global rules → conversation, old screenshots removed
  → newest turn: words, selected skill instructions and captured context (existing order)
  → `instructions` field: per-turn rules
```

## Slice 1: measure the cache

1. **Record cache writes.** `ModelStreamParser` reads `usage.input_tokens_details.cache_write_tokens`. `harnessModelCall`, the turn summary and the benchmark results carry it next to input and cached tokens.
2. **Check usage on the sign-in route.** Record whether `cache_write_tokens` is actually reported. Missing counts stay unknown, including a turn total if any call omitted the field; they are never inferred as zero. No new request fields are needed.

**Done when:** parser tests cover present, zero and absent writes; diagnostics and offline benchmark output preserve them; a small live route check records availability. Run focused tests, integration, then install/relaunch Debug.

## Slice 2: global rules first, per-turn rules last

1. **Split the harness instructions.** The first developer message contains the existing `prompts.md`, skills prompt and skill catalog, including the unchanged `insert_here` rule. The top-level `instructions` contains runtime facts: workspace, host actions and granted resources. Advertise `insert_here` only when the current turn includes a non-protected focused field; the stable insertion rule remains unchanged. Grants made mid-turn appear on the next turn. Codex mode keeps `AgentPrompts.instructions` unchanged.
2. **Prepend the developer message on every request.** Never store it in the transcript. Tools remain `HarnessTools.definitions`, in the same order. Keep the current newest-message ordering; connection preparation does not need a screenshot-first prefix.

**Done when:** tests pin developer → history → newest message, stable tools, fresh runtime facts and no developer duplication across tool loops or follow-ups. Small live checks cover cached usage and every existing host-action form: focused `insert_here`, `replace=all`, four-backtick bodies, no insertion without focus, `open` and text/file `copy_to_clipboard`. These inspect emitted blocks without applying them to other apps. Run integration, then install/relaunch Debug. Cache hits are observed, never required for correctness.

## Slice 3: smaller screenshots, latest one only

1. **Encode captured screenshots as JPEG** at quality 80, with the long side at most 1280 pixels, keeping the aspect ratio and never enlarging. This happens once per image in `HarnessTurnInput`, so every request carries the same bytes. Images the user attached keep today's handling.
2. **Send only the latest turn's captured screenshots.** When a request is built, earlier captured screenshots are replaced with the text `[Earlier screenshot removed]`. The stored transcript keeps them. Attached images stay in history.
3. **Clicks are unaffected.** This screenshot is context only. Clicking uses the driver's own capture ([docs/cua/OPEN_ISSUES.md](../cua/OPEN_ISSUES.md)).

**Done when:**
- unit tests cover sizing, the replacement and the cases that are kept;
- offline conversation/tool-loop tests preserve text, attachments, ordering and raw model outputs; live comparative benchmarks await explicit request;
- two new dense made-up screens, a code editor and a busy spreadsheet, read correctly at 1280.

## Slice 4: connection-only preparation at the shortcut press

Retain the existing key-down path: `AppCoordinator` → agent preparation → `OkoAgentRuntime.prepare` → `ModelClient.prepareConnection` → `ModelSocket.prepare`. Open a new socket or ping/reconnect an existing one while the person speaks. Send no model request, screenshot, prewarm option or continuation ID during preparation.

**Done when:** tests show repeated preparation opens one connection and sends no model frames; a ready connection is reused; a failed health check recovers; failed opening falls back to HTTP; cancellation/close fences opening and active turns are not disturbed. A small live handshake/ping check followed by a normal request confirms the sign-in route stays usable. No speed claim without a separately authorized comparison. Run integration, then install/relaunch Debug.

## Checking the whole change

- **Each slice:** focused unit tests, `scripts/test-integration.sh automated`, then a Debug build installed and relaunched with `open --env OKO_HARNESS=1 /Applications/Oko.app`.
- Small live correctness/route checks are acceptance checks, not baseline-versus-changed benchmarks. They use synthetic inputs, Oko's authorization owner and isolated temporary workspaces.
- Follow-up benchmark: run only `harness-socket`, with the November 19 model, tasks, hold and repeat counts. Keep the saved Codex/HTTP/socket baseline unchanged and add the new harness as a separate, dated comparison column. The cross-day comparison cannot isolate the cause of a difference.

## Keeping an earlier screenshot, and a smaller one (28 November 2026)

Two questions from Aryaveer, answered from Oko's own records.

**Should an earlier screenshot stay when the turn after it was long?** Replacing it changes the request at that point, so everything after it in the previous turn is read fresh once. Keeping it avoids that, but its bytes ride on every later request of the chat.

`scripts/replay-screenshot-retention.py` replays the recorded requests under "keep the screenshot when its turn added more than N tokens after it". Two periods, read separately:

| Records | Rule | Screenshots kept | Fresh tokens avoided | Each later request | Saved, once per kept |
|---|---|---|---|---|---|
| 23 to 26 Nov, 257 turns | more than 1,300 | 29 | 107k (4% of fresh) | 284 ms slower | 90 ms |
| 23 to 26 Nov | more than 5,000 | 5 | 29k (1%) | 162 ms slower | 143 ms |
| 26 to 28 Nov, 236 turns | more than 1,300 | 41 | 354k (5%) | 583 ms slower | 96 ms |
| 26 to 28 Nov | more than 10,000 | 10 | 219k (3%) | 311 ms slower | 244 ms |

- A turn with no tool call adds 136 to 269 tokens after its screenshot (about 78% of turns). A turn with tool calls adds 2,200 to 5,000.
- The wait before the model starts grew by 374 to 559 ms per megabyte sent, and by 3 to 10 ms per 1,000 fresh tokens. A screenshot is 260 to 315 KB as sent.
- So keeping is slower in every row, and saves 1 to 5% of fresh tokens. **Decided 28 Nov 2026 (Aryaveer): the rule stays. An earlier screenshot is always replaced.** These are fits over ordinary use on one Mac and one network, not a controlled test.
- Added the same day so nothing is lost by replacing: the note that takes the screenshot's place names its file, and the agent has a `view_image` tool to open it again when a later question needs it.

```
turn 1   [words, window context, screenshot A]                         A sent as pixels
turn 2   [words, context, "[Earlier screenshot removed. To see it again: view_image /…/A.png]"]
         [words, context, screenshot B]                                B sent as pixels
           └─ model calls view_image(/…/A.png) ─► A sent as pixels for this turn only
turn 3   A and B are notes again; screenshot C is sent
```
- What would change the answer: a way to stop resending the chat at all (continuation with `previous_response_id`, out of scope above).

**Can the screenshot be smaller?** Measured on 24 real captures (2560 × 1664) with `sips`:

| Long side, quality | Sent | Against today |
|---|---|---|
| 1280, 80 (today) | 315 KB | 100% |
| 1280, 60 | 232 KB | 74% |
| 1024, 80 | 211 KB | 67% |
| 1024, 60 | 151 KB | 48% |

- At the rates above, the smallest of these saves about 60 to 90 ms of upload per request, plus about 470 tokens at 1024.
- 1280 is exactly half the capture, so each pixel sent is one point on the Mac's screen and text keeps its shape. 1024 is an uneven 2.5 times reduction, which blurs small text.
- Not measured on real screens: whether the model still reads small text and places marks correctly at a smaller setting. [evals/screenshot-quality](../../evals/screenshot-quality/README.md) asks that for quality 60 at 1280 on made-up screens, with reading and pointing. Run of 28 Nov: no loss at 60 (reading 32 of 32 against 30 of 32 at 80, pointing 16 of 16 at both), no speed difference that stands out. The app still sends 80.

## Out of scope

- **Screenshot/prompt-cache prewarming**, including `prompt_cache_options.prewarm` and `generate: false`.
- **`allowed_tools`** and tool availability switching.
- **Continuation with `previous_response_id`** ([SPEED.md, point 2](SPEED.md#2-continuation-with-previous_response_id)), until it has been tested rigorously.
- **Follow-up messages while a turn runs.** The socket allows up to 16 responses in flight on named lanes, which is a separate design.
- **Compaction of long conversations.**
- **The 12-hour cache lifetime.**
- **Taking the turn's screenshot through the computer-use driver.**
- **Codex mode.**

## Still unknown

- Whether the sign-in route reports cache writes, and how much of the new prefix is reused on actual turns.
- Whether questions about an earlier screen not described in text suffer once its image is removed. The marker states that a screenshot was removed; a comparative benchmark remains deferred.
- Actual speed/cost changes on real conversations; implementation and fixture correctness do not establish a performance result.

## Verification record

- **Slice 1:** 37 focused Swift tests (2 opt-in skips), automated integration 887 Swift tests (16 skips) and 122 Python tests, all passing. The live sign-in socket returned input 9,214, cached 4,096 and cache-write 0 tokens: the write field is available on this route. Signed Debug installed and relaunched with `OKO_HARNESS=1`. No prewarm/options probe or benchmark comparison was run. Logs: `/private/tmp/oko-request-layout-20261120/slice1-*`.

- **Slice 2:** focused 77 Swift tests (4 skips), focused skill tests and the focused availability regression pass. Automated integration: 890 Swift tests (17 skips), 122 Python tests, zero failures. Live checks confirmed current-field insertion, replace-all, nested fences, no insertion without focus (also after historical focus), clipboard text/files, links, folders, documents and chosen-app syntax. Repeated requests reported 7,936+ cached tokens, covering more than the earlier tools-only 4,096-token hit. This is cache availability evidence, not a speed result. One combined three-item open omitted TextEdit; its isolated repeat emitted all three but narrated a contradictory refusal. That model behavior remains unresolved; no `open` prompt/handler change was made. The live check is therefore not a clean all-forms acceptance pass. Signed Debug installed/relaunched with `OKO_HARNESS=1`. Logs and synthetic outputs: `/private/tmp/oko-request-layout-20261120/slice2-*`.

- **Slice 3:** 63 focused Swift tests (1 opt-in skip), automated integration 894 Swift tests (18 skips) and 122 Python tests, zero failures. The live editor read returned queueEmailDraft, retry 17, timeout 4750 and READY_FOR_REVIEW; the spreadsheet read returned INV-2047, 4850.75, AL418 and Q4-2026. Both went through the app's 1280 JPEG path in one conversation; diagnostics show one image per call at 1280×800. The stored transcript/attachment checks passed offline. No comparative benchmark was run. Signed Debug installed/relaunched with `OKO_HARNESS=1`. Evidence: `/private/tmp/oko-request-layout-20261120/slice3-*`.

- **Slice 4:** the late-authentication regression failed before the fix and passes after it. 51 focused Swift tests (4 opt-in skips), automated integration 899 Swift tests (19 skips) and 122 Python tests, zero failures. Live connection-only preparation opened one socket, completed one health ping, sent zero model requests before the real turn, and reused the same socket for its one normal request. No prewarm or continuation fields were sent. Signed Debug installed/relaunched with `OKO_HARNESS=1`. Evidence: `/private/tmp/oko-request-layout-20261120/slice4-*`.

The live checks live in `Tests/Agent/Harness/HarnessRequestLiveTests.swift`. They require Oko stopped so the test host can exclusively acquire its normal sign-in owner. Inject `OKO_REQUEST_ACCEPTANCE=1` and an empty absolute `OKO_REQUEST_ACCEPTANCE_OUTPUT` directory into the generated `.xctestrun` target's `EnvironmentVariables` and `TestingEnvironmentVariables`; run `xcodebuild test-without-building` for the individual method. The methods cover usage, host contracts, dense screens and connection preparation separately. Routine automated integration leaves these service checks skipped.

- **Connection recovery follow-up:** implemented bounded pre-response transport retries, with per-retry diagnostics and cancellation. Focused 70 Swift tests and automated integration pass; simulated outages recover without repeating a completed command. Post-response resume remains out of scope.

- **Merged benchmark follow-up:** [100-turn harness-only run](benchmark/results/2026-11-20-harness-updated/REPORT.md), [dated comparison columns](benchmark/results/2026-11-20-harness-updated/comparison/REPORT.md). 96/100 existing checks passed against the saved Codex baseline's 100/100. Questions/conversations were faster in this run; tool time was tied. Record the four failures and a grader-accepted contradiction before claiming a quality improvement. See [quality notes](benchmark/results/2026-11-20-harness-updated/QUALITY.md).
