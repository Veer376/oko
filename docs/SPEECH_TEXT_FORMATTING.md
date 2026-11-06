# Spoken response formatting

`SpokenResponseFormatter` projects Markdown into speech text before phrase segmentation. `SpeechTextSegmenter` retains the raw answer for final reconciliation and the existing 6,000-character input budget. Automatic narration and manual Speak both enter this path through `SpeechCoordinator`; panel text and history remain unchanged. No additional model call, Python process or TTS provider is introduced.

The engineering reference is LiveKit Agents' [streaming text transforms](https://docs.livekit.io/agents/multimodality/text/) and [Markdown/emoji filters](https://github.com/livekit/agents/blob/main/livekit-agents/livekit/agents/voice/transcription/filters.py): preprocess before synthesis, retain incomplete constructs between chunks, and keep transforms separate from the displayed answer. This is an original Swift implementation, not a port of its regular expressions. Parsing uses the existing `swift-cmark` 0.9.0 dependency, now declared directly in `project.yml`, with the table, task-list, autolink and strikethrough extensions.

| Source | Spoken projection |
| --- | --- |
| Headings, emphasis, blockquotes | Keep words, remove structural markers. Preserve block separation. |
| Ordered lists | Keep numeric sequence as “1.”, “2.”, and so on, including a non-default starting number; do not invent “Step”. |
| Checklists and recognizable status emoji | Keep completed, not-completed, failure and warning states as words. |
| Backtick/tilde fences and indented code | One “See the code in the conversation.” cue per block; omit language markers and contents. |
| Inline code | Retain short identifiers and values. Long/multiline snippets or expressions containing assignment/braces/semicolons get the code cue. |
| Descriptive links | Keep the label. Bare URLs become “the link in the conversation.” |
| Images | Keep existing alt text with an image cue; do not infer image contents. |
| Tables with rows × columns ≤ 6 | Speak each data row with header/value associations. Count the header as a row; omit the Markdown separator and pipes. |
| Tables with more than six cells | “See the table in the conversation.” No invented summary. |
| Decorative emoji | Remove whole grapheme clusters, including modifiers/ZWJ sequences. Preserve ordinary digits; keycap digits retain their numeric value. |
| Strikethrough | Omit deleted text, keeping the surrounding correction. |
| Recognized HTML and entities | Keep visible text, decode entities, suppress comments/scripts/styles and raw tags. |
| Display math using `$$` or `\[` delimiters | “See the equation in the conversation.” Simple expressions remain text. |

Numbers, currencies, negative signs, dates, units, versions, identifiers and ordinary operators are preserved. This is not a general number/date/acronym pronunciation engine; selected-provider normalization still determines pronunciation. Reference-link syntax is unwrapped to its label. Arbitrary footnote/citation formats and semantic table summaries are not promised.

The separate [visual math projection](MARKDOWN_MATH.md) renders supported equations in conversation Markdown and the notch reader. Speech still receives the original message; its equation cue does not consume rendered images or private image URLs. Unsupported equations retain visible source rather than becoming blank images.

Provider control tags are a separate capability. Each provider declares an explicit `supportedTextTags` set, captured at speech-turn creation. Nano's existing event tags from its [official token inventory](https://huggingface.co/ResembleAI/chatterbox-nano/blob/main/added_tokens.json) survive formatting; other providers currently opt into none. The formatter neither generates tags nor changes model instructions. Unsupported bracketed words receive ordinary text cleanup. Future providers can declare their supported spellings without modifying Markdown parsing or app routing.

## Streaming and ownership

The formatter is a value owned by one speech turn. It reparses only the bounded accepted source with cmark and emits a stable, append-only spoken prefix. The final unfinished token waits for whitespace or completion: otherwise `1234.` could later become `1234.56`, or `example.` could become `example.org`. Ordinary prose continues to stream; incomplete links, inline code, entities and possible table headers wait for enough syntax to classify them. The adaptive timer flushes already-stable speech without imposing a second token delay. Existing local sentence/clause limits and the earlier first-phrase lookahead remain in the phrase planner.

A prospective table with leading pipes is held until its separator row is known. Quote prefixes are removed when classifying table separators and blank lines, so tables nested in blockquotes follow the same size rule. A recognized table remains held until the table block closes or the message completes, so an initially small table cannot release cells before growing beyond the six-cell limit. Surrounding prose can still stream. If words from a line have already been spoken before a pipe arrives, that line remains prose: speech cannot retract those words and reinterpret them as a table header. Unbordered tables arriving in one complete chunk can be recognized; arbitrary chunking of a late pipe can therefore produce a different spoken projection. For example, character-streaming `A | B` may release `A` before the first pipe and commit the line to prose; a later oversized table then cannot be replaced by a cue. Strict support for every such table would require withholding candidate prose lines until their structure is known, delaying speech. This is an explicit ambiguity boundary, not a guarantee of full incremental CommonMark editing semantics.

After withholding unfinished inline formatting, the stability gate rechecks the retained line for a bare list marker. This prevents an unfinished bold first item from releasing “1.” as prose before cmark recognizes the list.

If an unforeseen parse revision contradicts already-published speech, the formatter emits “See the rest of the response in the conversation.” once and leaves the remaining answer in the panel. `speechFormattingFallback` records that transition without user text. Supported regression fixtures assert that they do not take this path. The list regression matches CommonMark’s rule that an empty item cannot interrupt a paragraph; table regressions cover GFM examples 200–204 (escaped pipes, short/long rows, pipe-free body rows and block boundaries). See the [CommonMark list rules](https://spec.commonmark.org/0.31.2/#list-items) and [GFM table rules](https://github.github.com/gfm/#tables-extension-). Unsupported or malformed syntax must not replay old speech or silently suppress the whole remaining answer.

Completion flushes held state once. Revised final text cannot replay text already sent to synthesis. Cancellation discards the formatter with the speech turn; provider/player callbacks remain protected by the existing turn identity. New turns begin with a new formatter. Formatting alone never allocates a native audio player.

## Verification

Focused tests cover complete-only versus streamed input, every split point in representative Markdown, one-character deltas, raw-source retention, decimal/domain boundaries, table headers, code cues, status/emoji handling, reference links, final suffixes, input limits and duplicate completion. Coordinator tests cover both segmentation policies, manual-final/streamed equivalence, empty/emoji-only silence, cancellation with held markup, and stale audio after replacement. Existing speech latency and shortcut/steering tests remain part of regression validation.

The streaming regression matrix runs in the existing `SpokenResponseFormatterTests` and `SpeechTextSegmenterTests` suites, both selected by `scripts/test-integration.sh automated`. It checks explicit expected speech across scalar, line, fixed-width, uneven and empty-delta streams, as well as every two-chunk split. The late header pipe has a strict expected failure: once fixed, the test requires removing that marker. The segmenter test also invokes the idle flush directly during a partial table and verifies that speech resumes after the table, without relying on a timer or provider.

To run just these suites on macOS:

```sh
xcodebuild test -project MacVoiceCompanion.xcodeproj -scheme MacVoiceCompanion \
  -destination 'platform=macOS' -parallel-testing-enabled NO \
  -only-testing:MacVoiceCompanionTests/SpokenResponseFormatterTests \
  -only-testing:MacVoiceCompanionTests/SpeechTextSegmenterTests CODE_SIGNING_ALLOWED=NO
```

This establishes text projection and lifecycle behavior in an unsigned test host. Actual pronunciation, pause quality, physical interruption, Bluetooth routes and signed-app acceptance need a separately authorized listening trial. The installed app is not replaced by these checks.

Verified on 26 October 2026: 64 focused XCTest cases and the automated integration suite (446 XCTest cases, 11 Python tests) passed with zero failures. Existing native visual fixture bytes were restored and verified after rendering checks. Local logs: `/tmp/companion-spoken-text-focused.log` and `/tmp/companion-spoken-text-integration.log`. Provider inference and signed-app listening were not run.
