# Native CUA integration with main

## Latest main sync — 2026-11-20, main f9bba11

Merged both new local main commits through `f9bba11` (clipboard host actions and UI notes). The integration script retains both native CUA and clipboard suites, and the generated Xcode project was regenerated. Main itself is unchanged. Prior evaluation work was restored from `refs/oko-checkpoints/cua-before-main-f9bba11` (`916304e724d726a712be548b8c5d8e4cda2927c9`) and remains separate uncommitted work.

Automated integration passed: 949 Swift tests executed (934 passed, 15 opt-in/environment skips), zero failures; all 122 Python contracts and four embedding tests passed. Log: `/private/tmp/oko-cua-clipboard-foreground-tests.log`.

Signed foreground qualification remains failed. Corrected fixture identity proved keyboard replacement/save, activation, focus restoration and Stop with the original driver pin, but the Stage Manager pixel click refused before dispatch with `capture_frame_mismatch`. Earlier repeated-title fixture readings were not reliable evidence of selection effects. Experimental driver changes were kept separate and the original pin retained. Installed Oko was preserved. Final evidence: `/private/tmp/oko-cua-clipboard-foreground-20261120/final-baseline/result.json`; see [foreground qualification](../INTEGRATION_TESTING.md#foreground-demo-qualification-2026-11-20) for the diagnosis and pending driver work.

## Previous main sync — 2026-11-19, main 1ff0376

Merged all six new local main commits through `1ff0376dd63b9d3ceaf259463ec7d68ca10fd386`: command descriptions/consent, command access context, removal of model-selected shells, Git access in granted folders and app storage consolidation under Oko. Source merged cleanly; the generated Xcode project was regenerated. Native driver pin and CUA lifecycle remain unchanged. Existing evaluation work was restored exactly from checkpoint `refs/oko-checkpoints/cua-before-main-1ff0376` (`0aa39017fc3085301018f17be5697c85304e1039`) and remains uncommitted.

Validation: full automated integration rerun passed 943 Swift tests executed (928 passed, 15 opt-in/environment skips), zero failures; all 122 Python contracts and four embedding tests passed. The first full run had one unexpected timeout in `NativeDriverClientTests.testTimeoutRetiresBlockedChildBeforeReconnection` with its 250ms fixture deadline. Its source/driver was unchanged and the full rerun passed without changing assertions, limits or source. This is retained as an intermittent validation issue, not an established root cause. Logs: `/private/tmp/oko-cua-sync-1ff0376-tests.log` and `/private/tmp/oko-cua-sync-1ff0376-tests2.log`.

Signed Debug build passed, with strict app/helper signatures, unchanged driver pin/hash and exact bundled API verified. Installed candidate `6e1090a` and relaunched with `OKO_HARNESS=1` (PID 48905); installed executable, Debug dylib and CUA helpers match the validated build. Logs: `/private/tmp/oko-cua-sync-1ff0376-signed.log` and `/private/tmp/oko-cua-sync-1ff0376-install.json`. Previous installed app retained at `/private/tmp/oko-before-cua-sync-1ff0376/Oko-installed-original.app`. Main checkout's uncommitted command-tool edit is excluded and untouched. No new live-agent task acceptance is claimed.

## Previous main sync — 2026-11-19

Integrated local main `99e60a2f88506b7918e42b1abc027d46f4814cf3`, including all 14 commits since `253a06b` (host actions and default user-skill reads). This merges main into the CUA branch; main itself is unchanged. Native CUA remains registered for both adapters, with the same pinned driver, background delivery, grants and diagnostics. Host-action owners and skill discovery match main. The Xcode project was regenerated and automated selectors retain both native and host-action suites.

Automated integration passed: 938 Swift tests executed, 924 passed, 14 opt-in/environment skips; all 122 Python contracts and four driver embedding tests passed. Log: `/private/tmp/oko-cua-sync-99e60a2-tests.log`. Signed Debug build passed. Strict signatures verified the app and both CUA helpers under the existing development team; driver hash matches its signed provenance and the bundled API reference matches source. The installed app was replaced with this candidate and relaunched with `OKO_HARNESS=1` (PID 96086). Executable, Debug dylib and both helpers match the validated build. Log: `/private/tmp/oko-cua-sync-99e60a2-signed.log`; install record: `/private/tmp/oko-cua-sync-99e60a2-install.json`. Previous app retained at `/private/tmp/oko-before-cua-sync-99e60a2/Oko-installed-original.app`. No new agent action or TCC change was performed.

Evaluation source, task contracts and run evidence were restored from checkpoint `refs/oko-checkpoints/cua-before-main-99e60a2` (`c90b4a641ee9c0efa908d9ae53b6703249a6e432`) and remain separate uncommitted work. Earlier pilot limitations and unresolved recovery acceptance still apply; this sync does not establish a new signed agent-task pass.

## Initial main integration

Updated 2026-11-19. Branch: `codex/cua-native-runtime`. Main base: `253a06bc83d7687dc937e1869432994a7927185c`.

The branch includes current local `main` plus the native CUA implementation through slice 5. Main has not been merged with this branch. The installed Oko was not replaced during this integration.

## Preserved behavior

- Keep main's shared `AgentPrompts`, `JSONValue`, model selection, persistent Responses WebSocket, host-action handling and turn diagnostics.
- Register native CUA through the shared model adapter. Application grants, background delivery, lazy per-turn sessions, Stop and cleanup fencing retain their slice 5 contracts.
- Place native fixtures under `Tests/ComputerControl`, signed checks under `Tests/Acceptance/ComputerControl`, and shared support under `Tests/Support`. Use `TestPaths` for fixture lookup.
- Count native model calls as supported dynamic tools and include screenshots returned by those tools in subsequent request image counts. The model fixture verifies four CUA calls across five model requests and preserved screenshot history.
- Keep the pinned driver unchanged. Legacy Node files and test-only bridge remain for slice 6 qualification/removal.

## Verification

`scripts/test-integration.sh automated` passed on 2026-11-19: 912 Swift tests executed, 898 passed, 14 opt-in/environment skips, zero failures. All 122 recursive Python contracts and four native-driver embedding tests passed. This uses deterministic model/driver fixtures and an unsigned Debug host; it does not establish signed desktop effects.

Log: `/private/tmp/oko-cua-main-integration-20261119-tests3.log`.

Result bundle: `/private/tmp/oko-cua-main-integration-20261119-derived/Logs/Test/Test-Oko-2026.11.19_14-36-10-+0530.xcresult`.

The unsigned Release build also passed with `CODE_SIGNING_ALLOWED=NO`. Packaging checks verified both embedded executables, an exact copy of the API reference, and the driver's SHA-256 against its bundled manifest. The manifest retains fork commit `15f6e4a68cf2e18359d2070d40ee6acd32e39536` and records `signed:false`. Log: `/private/tmp/oko-cua-main-integration-20261119-release.log`.

The earlier signed and user-confirmed acceptance in [INTEGRATION_TESTING.md](../INTEGRATION_TESTING.md#slice-5-model-tools) belongs to the candidate before this main integration. Signed/live-model acceptance of this integrated candidate remains pending.

## Next acceptance

Evaluate the integrated candidate before a main merge: a disposable TextEdit edit with independent AX read-back, mid-cell Stop without late input, and a recovery turn that reads the expected content. Record the exact source commit, model CUA tool calls, internal native calls, screenshots versus AX use, elapsed time and observed result separately. A completed tool receipt alone is insufficient to pass a task.

Background click/key/scroll effects remain subject to the pinned driver's [recorded limitations](../INTEGRATION_TESTING.md#slice-4-native-api). Drag and unsupported pixel-input routes explicitly refuse. Broad task qualification and slice 6 removal remain unfinished.

## Recovery checkpoint

The original tracked and untracked native work is retained in stash commit `ea67932af0bc2c0bff867878d843cbc91a669513`, also pinned by `refs/oko-checkpoints/cua-native-pre-main-20261119`. Its source base is `cf4d8480df677460f513af09f6333a7e1eaef3fb`. The checkpoint is retained after the integration commit.
