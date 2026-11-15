# Progressive diagnostic inspection

The skill owns `scripts/diagnostics.py`; the repository's `scripts/diagnostics.py` is an equivalent thin wrapper. Commands inspect local files, without contacting providers, controlling the app or replaying tools. Use `--help` for current flags.

## Select evidence

1. Run `python3 scripts/diagnostics.py summary`. Check freshness and collection health before interpreting recent issues.
2. Run `python3 scripts/diagnostics.py turns` to see what each agent turn cost and how it ended: tokens, input sizes, tool counts, times, outcome and failure category, newest first. Narrow it with `--interaction ID`, `--since` or `--outcome failed`.
3. Use `inspect --interaction ID` or `inspect --rpc ID` to find linked IDs, event outcomes and artifact references.
4. Follow only relevant links with `timeline --interaction ID`, `--connection ID`, `--recording ID` or `--playback ID`; combine with `--subsystem`, `--outcome`, `--since` and `--until` when useful.
5. Continue using the returned `--cursor`. Keep selectors unchanged. An expired cursor means the source changed or rotated; narrow the scope and restart that query. `hasMore=true` means the page is not the whole result.

Defaults are metadata-only JSON, at most 20 records and 8 KiB. Use `--limit` and `--max-bytes` only when the next page cannot answer the question; maximum output is 64 KiB. `--format text` uses readable indentation when it fits the budget. `--root` selects another authorized evidence directory, including deterministic fixtures.

`moreLinks` and `moreArtifactRefs` mark bounded reference lists; continue through timeline/session pages for deeper evidence. `artifactIndexIncomplete` means the metadata index cannot establish that a missing content reference is absent. `omittedWarningCount` reports warnings beyond the bounded list. These flags qualify completeness even when the current result has no next page.

`status` reports components separately. A stale snapshot is last-known state, not proof the app is stopped or stuck. Main-actor and writer heartbeats distinguish observation paths; neither establishes a root cause by itself. Missing, unsupported or partial records and dropped/write-failure counters mean the evidence may be incomplete.

## Content and audio

`sessions` lists capture sessions and artifact references; use `--session ID` to narrow it. `artifact --session ID --artifact ID` returns metadata. Text excerpts require `--include-content`; use `--offset` and `--length` for bounded fragments. Audio inspection returns availability, sample counts, duration and gap information without printing bytes, playing sound or transcribing it.

Content is captured only during a visibly enabled manual session. The capture start action enables text, selected error fields, stderr during agent work and converted microphone audio. It does not open a microphone, and disabling it does not cancel application work. Respect the current request's authorization for reading/exporting content or starting a live reproduction. Diagnostic capability alone is not authorization to collect or disclose user content.

## Export and replay

- `bundle --output NEW_DIRECTORY` exports metadata and a completeness manifest.
- `bundle --session ID --include-content --output NEW_DIRECTORY` explicitly includes that session's artifacts. No preview is required. Text redaction is best effort; spoken audio is not automatically redacted.
- `--include-system-reports` additionally includes available app-named macOS crash reports. It is a separate explicit selection because these reports may contain sensitive paths or process data.
- `replay --bundle DIRECTORY` reconstructs metadata events offline. It never re-executes commands, tools, recordings or network requests.

Keep exports outside the evidence root when possible. Check the manifest and warnings: active sessions, unavailable artifacts, collection loss and partial files must remain labeled. CLI errors return an incomplete JSON result and a nonzero exit code; they are not successful evidence collection.
