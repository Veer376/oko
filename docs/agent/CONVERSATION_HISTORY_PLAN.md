# Oko Native Conversation History & `/history` Implementation Plan

## 1. Goals & Design Principles

With Codex completely removed from Oko (`remove-codex`), `OkoAgentRuntime` is the sole agent runtime. Today, `OkoAgentRuntime` holds conversation state in memory (`HarnessHistory` + `timeline: [AgentTimelineItem]`), so conversations do not survive app restarts and `/history` only sees the current in-memory session.

This plan specifies a **native, Codex-inspired, append-only JSONL persistence layer** owned by Oko under `~/Library/Application Support/Oko/History/`. It keeps the simplicity, inspectability, and crash resilience of Codex's rollout JSONL format while explicitly designing out the production failure modes documented in `openai/codex` issues ([#24425](https://github.com/openai/codex/issues/24425), [#25215](https://github.com/openai/codex/issues/25215), [#33493](https://github.com/openai/codex/issues/33493), [#33786](https://github.com/openai/codex/issues/33786), [#43142](https://github.com/openai/codex/issues/43142), [#44417](https://github.com/openai/codex/issues/44417), [#22119](https://github.com/openai/codex/issues/22119)).

### Core Invariants
1. **Single source of truth per thread:** One append-only `.jsonl` file per conversation is the durable source of truth.
2. **Fast `/history` without full-file replay:** A compact, atomically updated `index.json` serves `/history`, sidebar listing, and startup selection in O(1) file reads—never scanning or parsing all `.jsonl` files on launch or `/history` keystrokes (avoiding Codex [#22411](https://github.com/openai/codex/issues/25215) & [#33786](https://github.com/openai/codex/issues/33786)).
3. **Zero inline base64 images in JSONL:** Captured screenshots, user attachments, and computer-use tool screenshots are stored as separate immutable files under `History/media/` and referenced by `sha256` + metadata in JSONL (avoiding Codex [#33493](https://github.com/openai/codex/issues/33493) multi-GB rollout blowup).
4. **Resuming never replays side effects:** Hydrating a thread restores `HarnessHistory`, `callIDs`, and `AgentTimelineItem`s as passive data. Host-action blocks (`insert_here`, `open`, `copy_to_clipboard`) and tool calls are never re-executed on load.
5. **Fail-soft per thread, never fail-global:** A corrupted line or damaged thread file degrades only that thread and never breaks app startup or `/history` listing (avoiding Codex [#24425](https://github.com/openai/codex/issues/24425)).
6. **Sandbox-protected storage:** `Application Support/Oko/History/` is `0o700`/`0o600` and explicitly denied in `CommandSandboxPolicy.protectedFolders` and `ResourcePermissionStore.defaultProtectedPaths` so agent shell commands can never read or modify conversation history.

---

## 2. On-Disk Storage Layout

```text
~/Library/Application Support/Oko/History/          (0o700)
├── index.json                                      (0o600, atomic rename on update)
├── sessions/
│   └── YYYY/
│       └── MM/
│           └── DD/
│               └── thread-<YYYY-MM-DDTHH-MM-SS>-<uuid>.jsonl   (0o600, append-only)
└── media/
    └── <sha256-hex>.<jpg|png>                      (0o600, content-addressed immutable blobs)
```

### Why this layout?
- **Date-partitioned `sessions/YYYY/MM/DD/`** matches Codex's rollout directory layout, keeps directory fan-out bounded even after thousands of conversations, and makes manual inspection or backup trivial.
- **UUID embedded in filename (`thread-<timestamp>-<uuid>.jsonl`)** guarantees that even if line 1 (`thread_meta`) is corrupted on disk, the thread ID is still recoverable from the filename (solving Codex [#24425](https://github.com/openai/codex/issues/24425)).
- **Content-addressed `media/<sha256>.<ext>`** deduplicates repeated screenshots/attachments and keeps `.jsonl` files tiny (typically 5–100 KB per conversation instead of hundreds of MB).

---

## 3. JSONL Record Schema (`schema_version = 1`)

Every line in a `.jsonl` file is a single UTF-8 JSON object terminated by `\n` (`0x0A`):

```json
{
  "v": 1,
  "ordinal": 0,
  "ts": "2026-11-21T11:15:00.123Z",
  "type": "<record_type>",
  "payload": { ... }
}
```

### Record Types

| `type` | When written | `payload` fields |
| --- | --- | --- |
| `thread_meta` | Line 0, written lazily on first real turn (`inputSent`), never for empty 0-turn chats | `id` (UUID), `thread_id` (`"oko-<uuid>"`), `created_at`, `workspace`, `model`, `effort`, `account_id` (optional), `app_version` |
| `turn_started` | Immediately when `OkoAgentRuntime` begins a turn (`inputSent`) | `turn_id` (String), `submission_id` (UUID), `origin` (`"composer"` \| `"voice"`), `model`, `effort`, `workspace` |
| `user_message` | Immediately with `turn_started` (and on confirmed steer) | `turn_id`, `item_id`, `submission_id`, `text`, `steered` (Bool), `skills` (`[{name, path}]`), `attachments` (`[PersistedAttachment]`), `scenes` (`[PersistedScene]`), `model_input` (`PersistedUserInput` with `media_ref` placeholders + `captured_part_indices`) |
| `model_item` | Immediately after each model response batch completes (before tool execution) | `turn_id`, `raw_item` (`JSONValue` — Responses API `message`, `reasoning`, `function_call`, `web_search_call`, with any inline image replaced by `media_ref`), `timeline_item` (optional `PersistedTimelineItem`) |
| `tool_output` | Immediately after each tool call finishes (or is refused/interrupted) | `turn_id`, `call_id`, `tool_name`, `raw_output` (`JSONValue` for Responses API `function_call_output`, with output images stored as `media_ref` and text capped at 64 KiB + `truncated` flag), `timeline_item` (`PersistedTimelineItem`) |
| `turn_ended` | On turn completion, interruption, or failure | `turn_id`, `status` (`"completed"` \| `"interrupted"` \| `"failed"`), `final_text` (optional), `error` (optional user-facing message), `duration_ms` |
| `thread_settings` | When user changes `model`, `effort`, or `title` mid-thread | `model` (optional), `effort` (optional), `title` (optional) |
| `compaction` | Future-ready: when context compaction runs | `compacted_up_to_ordinal`, `summary_text`, `replacement_items` (text-only; **never** re-embeds historical `input_image` blobs, preventing Codex [#33493](https://github.com/openai/codex/issues/33493)) |

### `media_ref` Envelope (Never Inline Base64)
Whenever a `model_input` or `tool_output` contains an image (`input_image` with `image_url: "data:image/jpeg;base64,..."`), `ConversationStore` extracts the raw bytes, writes `History/media/<sha256>.<ext>` (skipping if it already exists), and stores:

```json
{
  "type": "oko_media_ref",
  "sha256": "e3b0c442...",
  "ext": "jpg",
  "mime_type": "image/jpeg",
  "role": "captured_screenshot",
  "width": 1280,
  "height": 800,
  "bytes": 48210,
  "label": "Window · Safari · GitHub"
}
```

On hydration into `HarnessHistory`:
- Earlier turns' `role == "captured_screenshot"` items are **never** read from disk; they project straight to `{"type": "input_text", "text": "[Earlier screenshot removed]"}`, matching `HarnessHistory.requestItems`.
- `role == "user_attachment"` or `"tool_output_image"` items re-encode from `History/media/<sha256>.<ext>` when building the next request; if the blob is missing, they gracefully degrade to `{"type": "input_text", "text": "[Image unavailable: <label>]"}` instead of crashing or returning a 400.

---

## 4. Index Format (`index.json`)

```json
{
  "v": 1,
  "selected_id": "550e8400-e29b-41d4-a716-446655440000",
  "threads": [
    {
      "id": "550e8400-e29b-41d4-a716-446655440000",
      "thread_id": "oko-550e8400-e29b-41d4-a716-446655440000",
      "file": "sessions/2026/11/21/thread-2026-11-21T11-15-00-550e8400-e29b-41d4-a716-446655440000.jsonl",
      "workspace": "/Users/.../Library/Application Support/Oko/Scratch",
      "title": "Refactor eye capsule ratio",
      "preview": "Hey on the fly - the eyes are little wide and shorter...",
      "model": "gpt-6-luna",
      "effort": "low",
      "created_at": "2026-11-21T11:15:00Z",
      "updated_at": "2026-11-21T11:22:14Z",
      "turn_count": 4,
      "last_status": "completed",
      "byte_size": 18420
    }
  ]
}
```

### Atomic Index Persistence & Recovery
- Writes go to `index.json.tmp.<uuid>`, `fsync`, then `rename` over `index.json` (POSIX atomic replacement, `0o600`).
- **Startup reconciliation:** If `index.json` is missing or fails JSON decode, `ConversationStore` rebuilds it by scanning `sessions/**/*.jsonl` once, reading only line 0 (`thread_meta`) + first `user_message` preview + file `mtime`/size (never full-file hydration).
- **Empty chats are never persisted:** Opening Oko or clicking New Chat creates an in-memory `AgentConversation` with `threadID = nil`. The `.jsonl` file and `index.json` entry are only created when the first real turn is submitted (`inputSent`).

---

## 5. Edge Cases & Failure-Mode Defenses

| Edge Case | Defense in Oko's Design |
| --- | --- |
| **Hard crash / power loss mid-line** | Every record is written as a single `Data` buffer ending in `\n`. On open/resume, if the last line is truncated or fails JSON decode, `ConversationStore` logs a diagnostic omission, truncates the incomplete trailing bytes back to the last valid `\n`, and resumes cleanly. |
| **Hard crash / force quit mid-turn or mid-tool** | Because `turn_started`, `user_message`, `model_item`, and `tool_output` are appended incrementally: on load, if the final `turn_started` has no matching `turn_ended`, the loader (1) synthesizes a `turn_ended(status: "interrupted")` notice in the timeline, and (2) checks for any persisted `function_call` whose `call_id` has no matching `tool_output` and appends a synthetic `function_call_output("Interrupted before completion")` to `HarnessHistory` so the OpenAI Responses API never returns HTTP 400 on the next turn. |
| **Ordinal reuse on unknown record types (Codex #43142 / #44417)** | On resume, ordinal discovery scans backward from EOF parsing each line as a generic JSON **object** (`[String: JSONValue]`, rejecting arrays/scalars) and reads the top-level integer `ordinal` even if `type` is unrecognized. The next appended record always uses `maxObservedOrdinal + 1`. |
| **Corrupted line 0 (`thread_meta`) (Codex #24425)** | Recover `id` from the filename suffix (`thread-<ts>-<uuid>.jsonl`), derive `created_at`/`updated_at` from filesystem attributes, build a degraded `AgentChatSummary`, and keep the thread visible and openable in `/history`. |
| **NUL bytes / invalid control characters in tool output (Codex #24369)** | Sanitize persisted strings before writing JSONL (replace `\u{0000}` with `\u{FFFD}` and strip illegal control characters except `\t`, `\n`, `\r`) so resumed `function_call` / `function_call_output` items never trigger Responses API 400 errors. |
| **Giant tool output / runaway thread size (Codex #25215)** | Cap any single persisted `tool_output` text at 64 KiB (`truncated: true`). Stream-read `.jsonl` line-by-line with a 4 MiB per-line safety cap instead of loading the entire file into one `String`. |
| **Prompt cache key preservation** | `OkoAgentRuntime` derives `prompt_cache_key` from `thread = "oko-\(conversationID.uuidString.lowercased())"`. Persisting `conversationID` and restoring it on resume preserves OpenAI prompt-cache affinity across app restarts. |
| **Concurrent writes / rapid chat switching** | `ConversationStore` is a Swift `actor` that serializes all appends, index updates, and deletes. `AgentCoordinator` passes a monotonically increasing `generation` / `historyToken` so a slow disk load for Chat A can never overwrite Chat B after a rapid switch. |
| **Steering follow-ups** | Confirmed steered inputs append a `user_message(steered: true)` under the active `turn_id`. Unconfirmed/dropped steers are persisted only as timeline notices (`status: "notConfirmed"`) and excluded from `HarnessHistory` so they are never silently replayed on resume. |
| **Account switch or sign-out** | Switching ChatGPT accounts calls `prepareAccountChange()`, which starts a new conversation. Existing threads remain safely on disk; `thread_meta.account_id` allows optional future filtering without data loss. |
| **Missing workspace folder on resume** | `AgentCoordinator.selectChat` already validates `workspace` before switching. If a historical chat's workspace was deleted, show a clear inline error without corrupting the current chat or starting a turn. |
| **Media garbage collection** | When a thread is deleted, remove its `.jsonl` and index entry first, then sweep `History/media/` for any `<sha256>` not referenced by any remaining thread (run asynchronously on delete or periodic idle cleanup). |
| **Host actions (`oko` blocks) on replay** | `AgentTimelineItem.blocks` and `actions` are persisted so the UI renders historical action receipts ("Inserted", "Opened", "Copied"), while `AgentCoordinator.loadHistory()` populates `timeline.items` directly without emitting `AgentExecutionEvent.block`. |

---

## 6. Architecture & File-by-File Implementation Blueprint

### New Module: `Sources/Agent/Harness/History/`
1. **`ConversationRecord.swift`**: `Codable` structs for `ConversationEnvelope`, `ThreadMetaPayload`, `TurnStartedPayload`, `UserMessagePayload`, `ModelItemPayload`, `ToolOutputPayload`, `TurnEndedPayload`, `MediaRef`, `PersistedTimelineItem`, and `ConversationIndex` / `ConversationIndexEntry`.
2. **`ConversationMediaStore.swift`**: `actor` managing `History/media/<sha256>.<ext>` — `store(data:mimeType:) -> MediaRef`, `load(_ ref: MediaRef) -> Data?`, `pruneUnreferenced(keeping: Set<String>)`, and `0o700`/`0o600` POSIX permission enforcement.
3. **`ConversationStore.swift`**: `actor` owning:
   - `listSummaries() async -> [AgentChatSummary]` (reads in-memory / `index.json` only).
   - `searchSummaries(query: String) async -> [AgentChatSummary]` (matches `title`, `preview`, `workspace`, sorted by `updatedAt` desc).
   - `ensureThread(meta: ThreadMetaPayload) async throws -> URL` (creates dated `.jsonl` lazily on first turn).
   - `append(_ record: ConversationRecordKind, to conversationID: UUID) async throws` (monotonic ordinal assignment, NUL sanitization, line-buffered append + `fsync` on turn boundaries, atomic `index.json` update).
   - `load(conversationID: UUID) async throws -> LoadedConversation` (stream-reads `.jsonl`, repairs truncated tail, closes dangling crash-interrupted tool calls, returns `(history: HarnessHistory, callIDs: Set<String>, timeline: [AgentTimelineItem], turns: [AgentTurnInfo], meta: ThreadMetaPayload)`).
   - `delete(conversationID: UUID) async throws` & `rebuildIndexIfNeeded() async`.

### Integration Points in Existing Files
1. **`Sources/Agent/Harness/HarnessHistory.swift`**:
   - Add `init(stored: [JSONValue], capturedParts: [Int: Set<Int>], latestUser: Int?)` so `ConversationStore.load` can rehydrate `HarnessHistory` directly without losing captured-screenshot provenance.
2. **`Sources/Agent/Harness/OkoAgentRuntime.swift`**:
   - Inject `store: ConversationStore?` into `OkoAgentRuntime` (defaulting to `.standard` in `makeDefault`).
   - On `prepare(conversation:)`: when `conversation.id != conversationID` and `conversation.threadID != nil`, call `store.load(conversationID: conversation.id)` to hydrate `transcript`, `callIDs`, and `timeline` instead of throwing `unavailableHistory`.
   - On `readHistory(threadID:)`: if `timeline` is empty for a persisted thread, load from `store` and return its `[AgentTimelineItem]`.
   - Inside `run(...)`:
     - On `inputSent`: call `store.ensureThread(...)`, `store.append(.turnStarted(...))`, and `store.append(.userMessage(...))` (extracting any `input_image` base64 via `ConversationMediaStore`).
     - After each model batch: `store.append(.modelItem(...))`.
     - After each tool execution: `store.append(.toolOutput(...))`.
     - On completion / interruption / failure: `store.append(.turnEnded(...))`.
3. **`Sources/Agent/AgentCoordinator.swift`**:
   - Remove the `memoryOnlyChat` guard in `init`, `persist()`, and `newConversation()` so `AgentCoordinator` loads `records` from `ConversationStore.listSummaries()` on startup, updates `timeline.chats` live as new threads are created or updated, and supports `selectChat(_ id: UUID)` seamlessly with `OkoAgentRuntime`!
   - Remove the legacy `UserDefaults` `okoConversations.v2` / `okoConversation.v1` index storage once `ConversationStore`'s `index.json` is the sole index owner.
   - Add `deleteChat(_ id: UUID) async` (refusing while `id == conversation.id && !canNavigate`).
4. **`Sources/Agent/Harness/Execution/CommandSandboxPolicy.swift` & `Sources/Permissions/ResourcePermissions.swift`**:
   - Add `support.appendingPathComponent("History")` to `protectedFolders` so agent shell commands cannot access `History/`.

### End-to-End `/history` Flow (Notch + Side Panel)
1. **Slash command (`SidePanelNativeComposer.swift`):**
   - `SlashCommand.matching("/history ...")` already filters `chats: [AgentChatSummary]` by `preview` and sorts by `updatedAt` descending!
   - Enhance matching to search both `title` and `preview` (and show `title` with `preview` fallback, plus relative timestamp via `SlashCommand.historyTimestamp(chat.updatedAt)`).
   - Ensure `onPrepareCommands` refreshes `timeline.chats` from `ConversationStore` so `/history` is always up to date in both the notch composer and side panel composer.
2. **Selecting a `/history` item (`SidePanelController.swift` / `SidePanelView.swift` / `AppCoordinator.swift`):**
   - Choosing `.conversation(chat)` invokes `actions.onSelectChat(chat.id)` → `AppCoordinator.selectPanelChat(chat.id)` → `AgentCoordinator.selectChat(chat.id)`.
   - `AgentCoordinator.selectChat` retires any idle connection, switches `conversation`, sets `timeline.isLoading = true`, calls `loadHistory()` (which loads from `ConversationStore` in <10 ms for typical threads), hydrates `OkoAgentRuntime`'s `HarnessHistory` + `callIDs`, restores any per-chat draft in `panelDrafts`, and clears the `/history` token from the composer.
   - If invoked from the **notch**, `IslandAction.history` opens the conversation panel with the history picker active (`panelPresentation.historyPresented = true`), and selecting a conversation loads it immediately without sending a turn.
3. **History Popover (`SidePanelView.swift`):**
   - Add a search field at the top of the history popover, show `title` + `updatedAt` + turn count, and add a subtle delete button (with confirmation if active) backed by `AgentCoordinator.deleteChat`.

---

## 7. Verification & Test Plan

1. **Unit tests (`Tests/Agent/Harness/History/ConversationStoreTests.swift`):**
   - Round-trip save & reload of multi-turn text, tool calls (`exec_command`, `web_search`, `cua_repl_js`), host-action blocks, and attachments.
   - Zero inline base64 assertion: verify `.jsonl` bytes never contain `"data:image/"` and `History/media/` contains deduplicated blobs.
   - Crash recovery: truncated final JSONL line, missing `turn_ended`, dangling `function_call` without `tool_output` → synthetic `function_call_output` appended and valid Responses API request produced.
   - Corrupt line 0 (`thread_meta`) → UUID recovered from filename, thread still listed in `index.json` rebuild.
   - Unknown record type at end of file → ordinal strictly advances (`max + 1`, never reused).
   - NUL byte / control character sanitization in tool output.
   - 64 KiB tool output truncation cap.
   - Atomic `index.json` rebuild when deleted or corrupted.
   - POSIX `0o700` / `0o600` permissions & `CommandSandboxPolicy` denial of `History/`.
2. **Integration tests (`Tests/Agent/AgentConversationTests.swift` & `Tests/Presentation/SlashMenuNativeTests.swift`):**
   - Restart `AgentCoordinator` + `OkoAgentRuntime` against the same `History/` root → previous thread appears in `/history`, selecting it restores `timeline.items` and `HarnessHistory`, and sending a follow-up turn includes prior context and preserves `prompt_cache_key`.
   - `/history <query>` filters across persisted threads in both notch and side panel, and selecting a result switches conversations without sending a turn or re-executing historical `oko` blocks.
