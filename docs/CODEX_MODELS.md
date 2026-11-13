# Codex model selection

Settings → General and the composer's `/model` and `/thinking` commands offer choices from Codex's native catalog. Oko uses its own ChatGPT sign-in and Codex home. `model/list` only reads metadata: refresh does not require sign-in, open a thread or run inference. Hidden models are omitted and supported effort strings are preserved. Defaults prefer Low where supported. Existing native preferences remain under `Codex.openAIModel` and `Codex.reasoningEfforts`; obsolete external selections are ignored.

Changing models or effort preserves the chat UUID, Codex thread ID, timeline, draft and attachment ownership. Opening another chat retains the current model. Older model identity metadata can still be decoded. Switching is disabled during active turns, held input, capture or submission. An idle switch cancels preparation, retires the old worker through permission cleanup and prepares the same thread with the new selection. History can still be read while signed out without resuming or running the thread.

Execution uses the pinned native catalog with Oko's tool policy. The worker reads `models_cache.json`, preserves the full model metadata, sets direct tool mode and removes clock and unsupported async question capabilities in `companion-native-models.json`. Discovery bypasses that snapshot and leaves the original cache untouched. Missing metadata permits discovery and sign-in, but blocks execution until refreshed. Idle refresh retires the old worker; active turns keep their accepted snapshot.

New chats register only `cua_repl_js` and `cua_repl_js_reset`. Existing chats retain their saved tool schemas and can still dispatch legacy aliases. App feature flags and model metadata determine native tool exposure; command permission profiles remain separate. These controls do not change the Codex desktop app or the user's `~/.codex/config.toml`.

[Historical provider integration and verification](history/CODEX_MODELS_2026-10-30.md) is retained separately.
