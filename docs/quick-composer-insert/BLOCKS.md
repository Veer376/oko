# Agent blocks: architecture for slice 2

**Status:** built on 14 November 2026 and covered by unit tests; not yet run against the real agent in a structured test, and on hold since then while slice 3 is in daily use (see [PLAN.md](PLAN.md)). Slice 3 registered the first handler, `insert_here`, and told the agent about it in the shared prompt. This document describes the code as built; where the build differs from the first design, it says so under "Changed while building". The contract it serves is in [README.md](README.md).

## The problem, stated plainly

The agent writes one stream of text. Some of it is for the user and some of it is for the host, marked by a fence whose language is `oko`. Slice 2 has to guarantee three things:

1. **No surface shows or speaks a block.** Not while it streams, not when the message completes, not from history.
2. **The host gets each block as structured data, once.**
3. **A block can cause an action only from a live answer.** Never from commentary, history, or a turn the user stopped.

## Where assistant text goes today

Raw text enters the host in one place, `CodexClient`, and leaves it in four forms:

| Form | Carries | Read by |
|---|---|---|
| `.itemDelta` | A streamed piece of one message | Timeline row, speech |
| `.text` | The same piece, answer messages only, with no message identity | Compact answer in the notch |
| `.item` | The whole message as the server sent it, at start and at completion | Timeline row, speech (to reconcile) |
| Run result | Every answer message joined | Compact answer, completion, speech fallback |

History is a fifth path: `CodexTimelineProjection.history` builds rows from whole messages with the same `item()` function the live path uses.

So there is one producer and four readers. The plan's first idea, a hook in the speech accumulator and one in the timeline, would put a separate streaming parser in each reader, miss the compact answer, and let two surfaces disagree about what is hidden.

## Design in one paragraph

Split the work by what each part needs to know. A **scanner** knows the fence syntax and nothing else. The **client** owns one scanner per message and filters streamed text at the source, so every reader downstream receives visible text and needs no change. A **gate** in `CodexAgentCoordinator` decides whether a block may act, because that is where the turn's state lives. A **router** hands an allowed block to the handler registered for its kind. Whole-message text is filtered by the same scanner at the one place it becomes a timeline row, which is also the history path, and that path has no way to reach the router.

```
server ──▶ CodexClient ───────────────▶ CodexAgentCoordinator ──▶ AppCoordinator
           one scanner per message       gate: live answer,        router: kind → handler
           emits visible deltas          still running?            (insert_here in slice 3)
           emits .block events           adds blocks to the row

history ─▶ CodexTimelineProjection.item ─▶ rows with visible text and inert blocks
           same scanner, whole text         (no path to the router)
```

## 1. Scanner: syntax only

`Sources/AgentBlocks/AgentBlockScanner.swift`. A value type with no dependencies.

```swift
struct AgentBlock: Equatable, Sendable {
    var kind: String                 // "insert_here"; opaque to the scanner
    var options: [String: String]    // "replace": "all"; a bare word has an empty value
    var body: String                 // raw, never unescaped
    var closed: Bool                 // false when the message ended inside the block
}

struct AgentBlockScanner {
    enum Output: Equatable {
        case text(String)                                    // safe to show and speak
        case opened(kind: String, options: [String: String])
        case block(AgentBlock)
    }
    mutating func feed(_ chunk: String) -> [Output]
    mutating func finish() -> [Output]
    static func scan(_ whole: String) -> (visible: String, blocks: [AgentBlock])
}
```

**Grammar.** It follows CommonMark's fence rules so the scanner and the Markdown renderer agree.

- **Opener:** at the start of a line, up to three spaces, three or more backticks or tildes, then `oko` as the first word, the kind, and options. Words are split on spaces and tabs. The kind is the second word, and is empty when there is none.
- **Options:** `key` or `key=value`. A bare key has an empty value. A repeated key keeps its last value. A word with an empty key (`=x`) is dropped. Values are never unescaped.
- **Body:** every line up to the closer, exactly as written, without the final line break. As in CommonMark, an indented opener's spaces are removed from the start of each body line.
- **Closer:** a line of the same character, at least as long as the opener, and nothing else. A body that contains a code fence therefore needs a longer outer fence; the agent prompt says so.
- **Ordinary code fences** (backticks or tildes, any other language) are tracked and passed through as text. An `oko` example inside one is not a block.
- **Top level only.** Quotes and lists are not parsed: a fence line that starts with `>` or a list marker, or is indented by four spaces or a tab, is text.
- **Any `oko` fence is hidden,** whatever its kind. It is addressed to the host. Whether a kind is known is the router's business.

**Streaming rule.** Text is released as soon as it arrives. The only text held back is an unfinished line that could still turn into a fence: one that so far is up to three spaces followed only by backticks or tildes, or that already starts with three of them. It is released the moment it cannot be a fence. Ordinary prose and inline code are never delayed, so speech keeps its latency. Text once released is never taken back.

**The property that defines correctness:** for any way of cutting a message into chunks, feeding the chunks gives the same output as `scan` on the whole message. The tests check every one-cut and two-cut split of each fixture, and one scalar at a time, which covers a fence split across deltas at any point. The scanner works on Unicode scalars, so a cut inside an emoji or an accented letter changes nothing.

`scan` returns its input untouched when the text does not contain `oko`, so ordinary history costs one substring search per message.

## 2. Client: filter once, at the source

`CodexClient` already keeps one accumulator per message (`CodexMessageAccumulator`: text, phase, async flag). It gains a scanner. No new owner and no new lifetime.

- **`.itemDelta` and `.text` carry visible text.** The run result joins visible text. Each server delta still produces one `.itemDelta`, which may be empty; `.text` is sent only when there is something to show.
- **A held line is released at completion.** If the stream ends on a line that could still have become a fence, the client sends it as a last delta before the completed `.item`, so no reader loses the tail.
- **A new event, `CodexClientEvent.block`,** carries an `AgentBlockEvent`: the block, its stage (`opened` or `finished`), its source, and an identity of turn, item and position in the message.
- **The source is the client's verdict on the message:** `answer`, `commentary`, `asynchronous`, or `unclassified` when the message's metadata never arrived.
- **`opened` is announced at once. `finished` waits until the message is classified,** which is when the server's item for it has been seen, at the latest at completion. A block that closes before then is held, not announced as an answer on a guess.
- **Each block of a live message is announced once.** At completion the server's whole text is authoritative: the client scans it and announces any block the stream did not produce, which covers a message that arrived with no deltas. A block the stream already announced is not announced again. If the two disagree about a block already announced, the streamed one stands and `agentBlockMismatch` is recorded, the same no-rollback rule speech uses.
- **`.item` passes through as the server sent it.** Its two readers call `AgentBlockScanner.scan`: `CodexTimelineProjection.item`, which turns it into a row for live and history alike, and the speech accumulator, which compares the completed text with what it has already delivered.

The client learns the syntax and nothing about kinds or policy. It is the only place that can do this, because `.text` and the run result have no message identity once they leave it.

## 3. Gate: may this block act?

In `CodexAgentCoordinator.receiveBlock` (the class lives in `CodexAppServer.swift`), next to the timeline and speech handling. On a `.block` event:

1. **Record a finished block on the row.** `CodexTimelineItem` gains `blocks: [AgentBlock]`, filled by position. The panel and the notch render the draft from it. A block from another turn is logged and not recorded.
2. **Forward it for action only if none of these refuses it,** checked in this order: it belongs to another turn (`otherTurn`), the submission is no longer running (`stopped`), the message is commentary, asynchronous or unclassified, or the message ended inside the block (`unterminated`). The `opened` stage is forwarded under the same checks.

A forwarded block goes out on the existing execution channel as `CodexExecutionEvent.block`, beside `.message`. No new observer.

A block that fails the gate stays on its row and does nothing. History never reaches the gate: `CodexTimelineProjection.history` returns rows, not events. "Never runs from history" is a property of the structure, not a flag someone has to remember to check.

## 4. Router and handlers: what a kind does

`Sources/AgentBlocks/AgentBlockRouter.swift`, owned by `AppCoordinator`, which already owns what handlers will need (the composer target store, the notch presentation).

```swift
@MainActor protocol AgentBlockHandler: AnyObject {
    var kind: String { get }
    func run(_ block: AgentBlock, context: AgentBlockContext)   // submission identity, turn, item, position
}

@MainActor final class AgentBlockRouter {
    func register(_ handler: any AgentBlockHandler)
    func dispatch(_ event: AgentBlockEvent, identity: CodexSubmissionIdentity)   // finished blocks only
}
```

- **`insert_here` is the only registered kind.** `AppCoordinator` registers `InsertHereHandler` at start. A block of any other kind is hidden, recorded and ignored, which is the whole of "ignores unknown kinds". The router records `agentBlockUnhandled` for a forwarded block with no handler.
- **Each handler validates its own options and owns its own rules.** "Only the first `insert_here` in a turn runs" belongs to that handler, not to the gate.
- **A handler lives with its feature:** `insert_here` in [InsertHereHandler.swift](../../Sources/OkoActions/Desktop/InsertHere/InsertHereHandler.swift), `actions` with the notch buttons (slice 4).
- **A handler that needs the turn is told about it.** `AppCoordinator` passes the turn's start and each input the turn takes in to `InsertHereHandler`, from the same execution events that carry blocks. The router and the gate know nothing about composers.

## What a later change costs

| Change | Touches |
|---|---|
| A new kind | One handler and one `register` line |
| A new option | That kind's handler |
| React when a block opens ("Drafting…") | An optional handler method; the `opened` stage already reaches the router, which drops it today |
| A different agent backend | Its client keeps a scanner per message; scanner, gate and router are unchanged |
| A new surface that shows assistant text | Nothing, if it reads the client's events |

## Observability and privacy

Three events, all in the `codex` subsystem:

| Event | Written by | When |
|---|---|---|
| `agentBlock` | The gate | Once per finished block: kind, position, whether it closed, body length, option keys, and a disposition (`forwarded`, `commentary`, `asynchronous`, `unclassified`, `stopped`, `otherTurn`, `unterminated`) |
| `agentBlockUnhandled` | The router | A forwarded block whose kind has no handler (`unknownKind`) |
| `agentBlockMismatch` | The client | The completed text disagrees with a block the stream already announced |

The `opened` stage is not recorded. The body and option values are never logged. A kind or an option key is logged only if it is a short lowercase identifier; any other kind is logged as `other`, or `none` when empty.

**One exception that already existed:** the opt-in content capture records the agent's raw deltas and final text, so with it switched on a block's body is in that capture. Slice 2 did not change it.

## Decisions and what was rejected

- **A parser in each reader.** Three streaming parsers over one stream can disagree, and the compact answer would have been missed.
- **Filtering in the app server.** `.text` arrives there without a message identity, and the run result arrives already joined, so an unterminated block in one message would swallow the next.
- **Rewriting the server's item JSON in the client.** It would make live rows lose their blocks at completion unless the reducer merged them back. Scanning in `item()` gives live and history one code path.
- **Guessing nested fences** inside a body. A bare fence line is ambiguous between opening an inner fence and closing the block. CommonMark's rule is predictable and matches the renderer.
- **Re-scanning the whole message on every delta.** Simpler, but it cannot stop a half-arrived fence from being shown or spoken first.

## Changed while building

- **The gate is in `CodexAgentCoordinator`,** not in a `CodexAppServer` type. The file name misled the first draft.
- **Tilde fences are accepted** for blocks, so the scanner matches the renderer on every fence, not only backtick ones.
- **A block's source is an explicit value,** and a finished block waits for classification. The first draft only said "once the phase is known".
- **The held tail is flushed at completion.** The first draft did not cover a message whose last line looks like the start of a fence.
- **Diagnostics are three events,** one per owner, not one event with a stage field.
- **The narration test suite joined the automated list.** `CodexNarrationAccumulatorTests` was missing from `scripts/test-integration.sh`.

## Not decided here

- **A stream and final text that disagree.** The forwarded block is the streamed one, while the row is rebuilt from the final text. The draft card shows the row's block, so in that case it would not be the text that was inserted. The `agentBlockMismatch` event records it; it has not been seen.
- **The real server.** The tests run against the fixture server, which is a model of Codex. Nothing here has been observed with the real agent emitting a block; slice 3's signed-app check is the first time that happens.

Settled in slice 3: a row shows the body of its first `insert_here` block as a draft card, and a block written before the turn took in a later input does not stop the block written after it from running. Both are described in [PLAN.md](PLAN.md).

## Done when

All of this passes as of 14 November 2026 (`scripts/test-integration.sh automated`: 695 tests, 8 skipped, 0 failures). Unit tests cover:

- **Scanner:** the split property above; an unterminated block; two blocks in one message; a body containing a code fence under a longer outer fence; an `oko` example inside an ordinary fence; inline backticks released without delay.
- **Client:** for a live turn with a block, the deltas, the compact answer and the run result contain neither the fence nor the body; the block is announced once whether the message streams or arrives whole.
- **Gate:** a block in commentary, in an asynchronous or unclassified message, cut off by the end of the message, or closing after Stop is recorded and not forwarded; a block from another turn is neither.
- **History:** a replayed conversation yields rows with blocks and no event.
- **Speech:** nothing from a block is delivered to the synthesizer.

The tests are in `AgentBlockScannerTests.swift` (scanner and router), `CodexClientTests.swift`, `CodexAgentCoordinatorTests.swift`, `CodexTimelineTests.swift` and `CodexNarrationAccumulatorTests.swift`.
