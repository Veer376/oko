# Hosted web search and local skills

**Status:** Implemented and validated on `codex/custom-harness`, November 17, 2026. The real OpenAI Responses web-search check passed using Oko's own signed-in authorization. Source and validation evidence are committed together on this branch. On the operator's subsequent request, the signed Debug build was installed at `/Applications/Oko.app` and relaunched with `OKO_HARNESS=1`. Signing identity, executable hashes and healthy launch were verified; interactive acceptance remains separate.

## Architecture and scope

- `Sources/Agent/Harness/Tools/HarnessTools.swift` owns the tool declarations: local `exec_command` and hosted `web_search`.
- `Tools/ExecCommand/` owns command validation, consent and Responses result formatting. The existing process/sandbox owner lives under `Harness/Execution/`; its behavior is unchanged by the move.
- `Tools/WebSearch/` translates provider search events. OpenAI executes the search. Oko does not dispatch it through the shell or fabricate a `function_call_output`. Completed raw search items remain in continuation history.
- The agent boundary provides `AgentToolPresentation` to the existing panel/notch search controls, with searching, page-reading and terminal states. Provider payload parsing stays in `Sources/Agent`.
- URL citation annotations add clickable display metadata. Raw response items and the visible answer used for narration are separate from that metadata. Provider citation markers are filtered even across SSE chunks. The live answer also contained an ordinary Markdown source link; that original model text is retained.
- `Sources/Agent/Skills/` discovers user `~/.agents/skills` and workspace/repository `.agents/skills` entries for the existing slash picker. Explicit selection or an unambiguous `$skill-name` includes that skill's instructions. Implicit selection and reference reads use `exec_command`, with the existing permissions. No `read_skill` tool exists.
- Each turn freezes its catalog and selected instructions across model continuations. Skill selection grants no filesystem/network access and installs no tools.

Steering remains deferred. The subsequent command-title change is recorded below. No image-generation integration, plugin discovery, permission expansion, persistent conversation storage or Codex-default change is included.

## Verification

All Xcode validation used fresh derived data at `/private/tmp/oko-tools-skills-4VQFsy`, outside the enclosing agent sandbox. Signing was disabled for the test host; signing configuration and TCC were not changed.

| Check | Result | Evidence |
| --- | --- | --- |
| Focused web-search, skills, parser, runtime, command, consent, timeline and island suites | 95 passed, 1 opt-in live test skipped; 0 failures | [Archived focused log](app-refresh/focused.log) |
| `scripts/test-integration.sh automated` | 803 Swift passed, 13 skipped; 63 Python passed; 0 failures | [Archived integration log](app-refresh/integration.log) |
| Real hosted search and displayed citation | 1 passed in 12.964 seconds | [Live results](live-acceptance/results.json), `live-acceptance/test.log` |

Deterministic tests exercise the real client/parser and sandboxed runner: search progress/completion, raw continuation history, mixed hosted/local tools, interruption without automatic continuation, recovery, missing/duplicate terminal items, malformed events, Unicode citation offsets, split private markers, invalid citation URLs, catalog scope, explicit-only policy, ambiguous names, disabled/malformed entries, symlink/size limits, selected-skill freezing and implicit reads through the real shell. Existing integration coverage checks command cancellation, permissions and native presentation projections.

Commands:

```sh
xcodebuild test -project Oko.xcodeproj -scheme Oko -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath /private/tmp/oko-tools-skills-4VQFsy \
  -parallel-testing-enabled NO \
  -only-testing:OkoTests/HarnessWebSearchTests \
  -only-testing:OkoTests/SkillCatalogTests \
  -only-testing:OkoTests/ModelStreamParserTests \
  -only-testing:OkoTests/OkoAgentRuntimeTests \
  -only-testing:OkoTests/HarnessCommandTests \
  -only-testing:OkoTests/HarnessPermissionTests \
  -only-testing:OkoTests/IslandIntegrationTests \
  -only-testing:OkoTests/CodexTimelineTests CODE_SIGNING_ALLOWED=NO

COMPANION_TEST_DERIVED_DATA=/private/tmp/oko-tools-skills-4VQFsy \
  scripts/test-integration.sh automated

python3 scripts/test-harness-commands.py --live --suite web-search \
  --derived-data /private/tmp/oko-tools-skills-4VQFsy \
  --output evaluations/harness-tools-2026-11-17/live-acceptance
```

Use a new output directory for another live run; the runner refuses to overwrite evidence.

## Live evidence

The operator quit Oko to release its credential lock. The opt-in test used `ChatGPTAuthorization` and `https://api.openai.com/v1/responses`, with selected model `gpt-6-luna`. It did not borrow Codex credentials or use a local model. Its isolated chat had no user attachments, previous conversation or user skill catalog.

Prompt: “Use web_search to find OpenAI's official Responses API web search documentation. Reply in one sentence with a citation to that documentation.”

Two search items completed. The answer linked the official documentation and its citation annotation produced a clickable display link. The test verified that streamed answer text matched the completed visible answer and contained no private citation markers. Search payloads were not spoken. This establishes hosted-search availability for this account/model at the time of the check, not universal account eligibility. Tokens, cache rate and inference-only latency were not measured.

Two earlier preflights sent no request: one could not inspect processes inside the sandbox; the next correctly refused because Oko was running. Their separate result files remain under `live/` and `live-preflight/`; `live-acceptance/` is the completed live run.

## Limits and remaining acceptance

- Signed panel/notch focus, physical speech and manual clicking of the new citation links have not been accepted on the installed build. Automated projection tests and the live runtime check prove different things.
- Live search validated the configured account/model and an English documentation query. Other account policies, sources, international text offsets and service failures have fixture coverage only where listed above.
- Skill discovery supports scalar frontmatter/block descriptions and `policy.allow_implicit_invocation`, not full YAML or plugin catalogs. Descendant symlinks are unavailable. Bounds: 256 entries, depth 4, 4096 visited paths per root, 128 KB per body, 4 MB total, 16 KB model catalog. Omitted metadata entries remain selectable where discovered.
- The app's workspace is currently Scratch. An attached resource folder is not automatically a project root. Connected folders still require the existing resource consent when read by the shell.
- The live skill-model selection behavior was not exercised; deterministic tests validate catalog/input semantics and real shell reads. Selecting skills does not make their referenced external tools available.
- The [three operator command trials](../harness-command-recovery-2026-11-17/REPORT.md) used the previously installed build. Their results must not be attributed to this extension.

## Sources and implementation choices

The [OpenAI web-search guide](https://developers.openai.com/api/docs/guides/tools-web-search) defines hosted execution, lifecycle items/actions and URL citation annotations. The [Sign in with ChatGPT preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) make tool eligibility conditional on the account/model route. The successful live check provides account-specific evidence.

The [skills documentation](https://learn.chatgpt.com/docs/build-skills) and the local Codex `rust-v0.157.0` reference informed progressive disclosure and explicit-only policy. Oko deliberately uses its existing command/consent path instead of adding a skill-reading tool or reproducing plugin/tool installation. The metadata reader is a bounded local subset; it does not claim complete Codex loader compatibility.


## Installed app refresh and cleanup

The user authorized replacing the installed app and deleting previous Oko builds/app copies. The successful build used the existing project signing settings; initial command-line overrides conflicted with package signing and were removed without changing project configuration. Deep/strict signature verification passed, and the old/new designated requirements match. The installed executable hashes, image UUID, process ID and healthy main-thread heartbeat are recorded in [installation.json](app-refresh/installation.json). The app was launched with `OKO_HARNESS=1`; no model task was submitted during launch verification.

[cleanup.json](app-refresh/cleanup.json) records the verified deletion targets and outcomes. Cleanup matched the main app's bundle identifier and Xcode project metadata; it excluded user data, credentials, downloaded voice models and the separately owned CUA driver. Current focused/integration logs were archived here before deleting the temporary build directory and its result bundles. Historical derived-data paths above describe the completed runs and no longer exist. The installed app is the retained runnable copy.


## Command title follow-up

On November 17 the operator requested a single readable command label: use the optional model-supplied `exec_command.title`; when absent or blank, show the resolved working-folder basename and truthful status, for example `Reports · Running`. The existing command icon and expanded command/cwd/output details remain. The title is display data and never changes shell arguments, resource grants or the permission reason. Control characters and titles longer than 180 characters are rejected before execution.

Focused validation: 68 passed, zero skipped/failures ([log](command-labels/focused-final.log)). Full `scripts/test-integration.sh automated`: 804 Swift passed, 13 opt-in skips; 63 Python passed; zero failures ([log](command-labels/integration.log)). The first focused run found an outdated exact schema-key assertion; it was updated to include the authorized `title` field, then all tests passed. These runs used `/private/tmp/oko-command-labels-20261117`.

The current steering limitation is recorded briefly in `docs/HARNESS_PLAN.md`. No steering, instruction-assembly refactor, persistence, compaction or other API capability was implemented in this follow-up. Live model choice of a title and physical UI acceptance were not tested.

After the operator confirmed there was no chat content to keep, the signed command-title build replaced `/Applications/Oko.app` and was relaunched with `OKO_HARNESS=1`. The copied hashes, unchanged signing requirement, current process image UUID and healthy main/writer heartbeats were verified. The superseded app bundle was deleted after successful launch. See [command-title installation evidence](command-labels/installation.json).
