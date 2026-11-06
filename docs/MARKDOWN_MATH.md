# Math in conversation Markdown

The conversation panel and the expanded notch response render complete LaTeX equations locally using [SwiftMath 1.7.3](https://github.com/mgriebling/SwiftMath/tree/1.7.3), pinned to `fa8244ed032f4a1ade4cb0571bf87d2f1a9fd2d7`. MarkdownUI 2.4.1 remains the Markdown renderer. Its unextended parser previously displayed equation source even when speech referred the user to the equation in the conversation.

`MathMarkdown` recognizes `\(…\)` and `$…$` for inline math, and `\[…\]` and `$$…$$` for display math. A complete equation becomes a private `companion-math` image URL only in the visual projection. Native image providers intercept that scheme; they do not send formulas to a server or write temporary equation files. SwiftMath's bundled fonts are packaged by SwiftPM.

The existing message cache in `SidePanelPresentation` retains parsed projections for unchanged rows. The notch uses the same projection. The original timeline/history text, message Copy button and speech input retain the original Markdown. Equation glyphs are images rather than selectable characters; Copy message supplies the original LaTeX. Existing link, table, media and code behavior remains in MarkdownUI.

## Syntax and failure boundaries

- Code spans, fenced/indented code blocks, links/images and HTML nodes are protected using CommonMark source positions. Reference-definition lines are protected separately. A `latex` code fence remains a code example, not an equation.
- Escaped delimiters and ordinary prices such as `$5.00` and `$5 and $10` remain literal. Single-dollar math requires a non-whitespace opener and closer; a closer followed by a digit is literal. An invalid closer cannot consume a later equation. Explicit `\(…\)` avoids dollar/currency ambiguity.
- Unclosed explicit delimiters remain source text during streaming. The projection does not interpret nested markup inside an unfinished explicit equation. Completed formulas can appear within prose, lists, blockquotes and tables. Multiline quoted equations have their quote prefixes removed for typesetting.
- Fractions, roots, sums, Greek symbols and matrices use SwiftMath's supported math subset. This is not a full TeX engine: document packages, arbitrary macros and unsupported commands are not evaluated. An invalid/unsupported equation appears as a literal code span; display failures carry an “Equation source:” label.
- Parsing considers at most 4,096 bytes per candidate. Rendering accepts at most 4,096 UTF-8 bytes, 64 nested brace levels and 128 backslash commands. Display rasters are limited to 4,096 × 512 points and 250,000 square points. Larger/unsupported candidates remain visible source; input/history are never truncated.
- Standalone equations scroll horizontally inside the available width. Inline rasters are limited to 280 points; a wider equation inside prose falls back to source rather than clipping text. A wide equation should use a standalone display block.

`MathRendering` owns native font/layout/raster work on the main actor and caches both successes and failures. Its `NSCache` has a 128-entry / 4 MiB eviction budget. Template images inherit the surrounding foreground color, including light/dark appearance and the notch's white text. Equation images expose their LaTeX as accessibility descriptions; display equations also expose it as a tooltip. Inline loading rechecks cancellation before returning an image.

## Verification

`MathMarkdownTests` exercises all four delimiters, currency/escape/code/link/HTML protection, mixed Markdown, Unicode, incomplete streaming prefixes, quoted math, tables, malformed source, local payload limits, unchanged timeline source and cancelled inline loading. Native renderer checks inspect actual glyph pixels for fractions, roots and matrices. Native panel/notch fixtures cover light/dark appearance and bounded layout. A public `ScrollViewReader` test captures different start/end regions of a long equation, verifying actual horizontal scrolling without depending on SwiftUI's private AppKit hierarchy.

Visual artifacts and test logs are local under `/tmp/companion-math-evidence`, `/tmp/companion-math-focused.log` and `/tmp/companion-math-integration.log`. These are unsigned native-host checks; they do not establish signed-app acceptance of the user's actual formula.

26 October 2026: automated integration passed 456 XCTest cases and 11 Python tests with zero failures. Existing tracked visual fixture bytes were restored and verified. The final context-scanning bound was additionally checked by 44 focused math/panel/speech tests, all passing. Light/dark panel, compact-reader and equation start/end artifacts were visually inspected.

The signed math build was subsequently installed and relaunched at the existing application path after the user's rebuild request. The previous bundle is retained in `.companion-math-checkpoint-66a7531b3d` beside the installed app. Strict deep signature verification passed, the designated signing requirement stayed identical, and installed/candidate binary hashes matched. Running image UUID `C58A1F14-E2F5-316E-8E35-B96380631D66` matches fresh launch diagnostics with zero collection failures. Local rollout record: `/tmp/companion-math-rollout.json`. The user's real equation still needs visual acceptance in the running app.
