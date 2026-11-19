# CUA wrapper cleanup — implementation and validation

16 November 2026. Implemented in the current checkout, against pinned native fork `15f6e4a68cf2e18359d2070d40ee6acd32e39536`. The fork checkout, pin, native client lifecycle and installed release remain unchanged. No installation, signing change, TCC change or live desktop input was performed.

## Review groups

| Group | Changes | Main files |
|---|---|---|
| Input mapping | Native target/options/result mapping; explicit `doubleClick` and `hotkey`; removed chord parsing, action-name whitelist, old click/selection option translations, paste/drag and raw compatibility methods. Exact-window, capture, authorization and delivery checks remain. | [Contract](../../../../ComputerUse/src/native/contract.ts), [facade](../../../../ComputerUse/src/runtime/facade.ts), [provider](../../../../ComputerUse/src/native/provider.ts) |
| Observation and results | Metadata-only binding; explicit getter modalities; full structured state and query fields; explicit size failures; snapshot invalidation; native action/error receipts through RPC. Diagnostics exclude UI content. | [Provider](../../../../ComputerUse/src/native/provider.ts), [runtime](../../../../ComputerUse/src/runtime/runtime.ts), [journal](../../../../ComputerUse/src/diagnostics/journal.ts) |
| Documentation and consumers | Neutral modality guidance, accepted-turn lifetime, revised signatures; migrated Node/Swift tests, fixture scripts and diagnostics API Explorer. Historical incident artifacts are unchanged. | [Bundled reference](../../../../ComputerUse/src/native/documentation.ts), [skill](../../../../ComputerUse/skills/computer-use/SKILL.md), [API Explorer](../../../../DeveloperTools/DiagnosticsViewer/src/api-catalog.ts), [acceptance runner](../../../../scripts/run-p3-signed-workflows.py) |

## Behavior established by source and regression tests

- Binding resolves/launches the authorized exact window without AX/image capture. Every later operation validates that binding; stale handles cannot silently resolve as fresh app selectors.
- Explicit numeric/token/coordinate targets survive dispatch. Malformed targets, including values JSON would omit, cannot become focus-only typing or keys. Extra positional arguments fail instead of hiding unsupported delivery requests.
- Native options and action names reach driver validation. Window/session/capture fields remain Oko-owned. Foreground requests and the native `dispatch` alias cannot silently become background input. Coordinates default to denied.
- AX double-click uses `double_click`; coordinate double-click uses `click(count:2)` with the current capture ID. Scroll forwards native amount/by; page callers use explicit units.
- AX getters return native structured state; screenshots are emitted separately. Query values sharing their first 512 characters remain distinguishable. Display-only/degraded state remains readable without granting actionable rows. Full-output requests remain bounded by the existing node/output limits.
- Screenshot-only reads retain rows only with native same-snapshot proof. Failed refreshes, sibling observations and retirement clear stale authority.
- Native effect, route, delivery, evidence, counts, escalation, summaries and error payloads remain available in returns/receipts. Typed no-op results are not relabeled as success. `select_text` retains exact identity and UTF-16 verification.
- Native `target_focus_unconfirmed` with `dispatched:false` is a no-input refusal. Positive `type_text_incomplete.delivered_chars` is partial delivery. Unproven outcomes and lost acknowledgements remain uncertain. None are replayed automatically.
- Receipts are size-bounded; a final output-limit failure retains delivery classification. Ordinary logs contain only sanitized metadata. The acceptance runner uses `imageReturned` plus its PNG assertion, replacing the obsolete assumption that binding captured a first frame.

Primary regression coverage: [wrapper cleanup](../../../../ComputerUse/tests/native-contract-cleanup.test.mjs), [provider](../../../../ComputerUse/tests/upstream-provider.test.mjs), [resource limits](../../../../ComputerUse/tests/p5-resource-limits.test.mjs), [runtime diagnostics](../../../../ComputerUse/tests/runtime-diagnostics.test.mjs). Existing Stop/reset/timeout/late-reply and accepted-turn tests ran in the full suite.

## Validation results

| Check | Result |
|---|---|
| `cd ComputerUse && npm run check` | Typecheck, ESLint, formatting and build passed. Node suite: **340/342 passed**; two sandbox failures below. The command stops before Python on those failures. |
| Focused provider/facade/runtime/diagnostics/resource/reference tests | **88/88 passed**. |
| `python3 -B -m unittest discover -s ComputerUse/tests -p 'test_*.py'` | **25/26 passed**; installed-driver signature check failed below. |
| Frozen package smoke | Passed using the real installer freeze function in a temporary directory, with a synthetic provider. Checked package dependencies, worker startup, reference emission, metadata-only binding, structured state, action receipt and reset. [Test](../../../../ComputerUse/tests/test_runtime_package.py) |
| `cd DeveloperTools/DiagnosticsViewer && npm run check` | Typecheck/build passed; **31/33 tests passed**. API/reference consistency passed. Two HTTP tests failed under the sandbox. |
| Acceptance runner contracts | **15/15 passed** under `Tests/Reliability/test_p3_*.py`; all generated workflow scripts parsed. |
| Reliability integration fixtures / P3 scoring fixtures | **15/15** and **8/8 passed**, respectively. These are Python fixtures, not Xcode or desktop acceptance. |
| Changed Swift consumer syntax | All four files passed `swiftc -frontend -parse`; full compilation was blocked below. |
| Changed JavaScript consumers | No undefined identifiers found in 16 migrated scripts/tests. |
| `scripts/test-integration.sh automated` | Design checks and project generation passed. Xcode stopped during dependency resolution; no XCTest result. |
| Diff / pin checks | `git diff --check` passed; native fork and pin unchanged; unrelated work preserved. |

### Environment failures, kept separate

1. `host-channel.test.mjs`: both process-retirement checks fail at `/bin/ps` with `spawn EPERM`, before their process census assertions. They were not skipped or weakened.
2. `test_installed_signed_local_driver_supports_select_text`: existing installed bundle verification fails. A separate read-only `codesign --verify --deep --strict /Applications/CuaDriverLocal.app` reports `CSSMERR_TP_NOT_TRUSTED`. This does not validate or invalidate the wrapper source; installed-driver qualification remains outstanding.
3. Diagnostics viewer HTTP tests cannot start their local server. An isolated loopback listener also reports `EPERM: listen`. API catalog and non-HTTP tests passed.
4. Xcode cannot write SwiftPM manifest diagnostics under `~/Library/Caches/org.swift.swiftpm`. The first run also hit the Clang module cache. A retry using temporary Clang/Swift module caches removed that failure but remained blocked on SwiftPM. Permissions were not elevated and the runner was not modified to bypass checks.

Local command logs: `/tmp/cua-check.log`, `/tmp/cua-focused-final.log`, `/tmp/cua-python-final.log`, `/tmp/cua-package-check.log`, `/tmp/cua-viewer-final.log`, `/tmp/cua-oko-integration.log`, `/tmp/cua-integration-cache-retry.log`.

## Remaining qualification

CUA-001 and CUA-002 are implemented and regression-tested. CUA-003 foreground wiring remains deferred; the API truthfully exposes background-only delivery. Native targeted typing retains its focus-fallback limitation. This work establishes wrapper behavior with automated fixtures; it does **not** establish field-safe native typing, a verified WhatsApp fix, signed GUI acceptance or a deployed release. Installation and live acceptance require their separate authorized step.
