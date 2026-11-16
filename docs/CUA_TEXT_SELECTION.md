# CuaDriver text selection

The REPL adapter implements `app.selectText(elementIndex, text, options)` by
calling a connected Driver's `select_text` tool. It uses that window's current
snapshot token. There is no legacy helper or keyboard fallback. Drivers without
the tool refuse before selection input; the released Driver 0.38.0 installation
has not been replaced by this work. Companion now uses the separately installed
selection-enabled local Driver; see the local rollout below.

The implementation under test is based on upstream
[trycua/cua#5976](https://github.com/trycua/cua/pull/5976), with additional
post-write verification and native fixture coverage in the local Cua fork.
Upstream acceptance and distribution remain separate from local validation.

```javascript
const editor = await cua.getApp({pid, windowId});
const state = await editor.getAXState({emit:false});
// Use the intended element's index or token from state.elements.
await editor.selectText(elementIndex, 'wanted text', {
  prefix: 'immediately preceding context',
  selection_type: 'text' // or cursor_before / cursor_after
});
```

Selection returns the native verified range and selected text. It does not prove
keyboard focus, rendered formatting, or that a later panel preserves the range. Exact repeated matches require prefix/suffix disambiguation.
The adapter checks the Driver's receipt against the bound PID, window, element,
selection mode, UTF-16 range and selected text. Failed post-write verification
has uncertain effects and is never replayed automatically.

## Verification

- Upstream AppKit row:
  `text_selection::harness_appkit_select_text_matches_native_selection_and_refuses_uncertainty`
  in `harness_appkit_test`. Its fixture reads `NSTextView.selectedRange()` and
  the actual text independently of Driver, including ignored writes,
  concurrent edits and conflicting AX selected-text reports. The canonical
  macOS runner includes the row with background desktop oracles.
- `ComputerUseTextSelectionTests` invokes the production `cua_repl_js` dynamic
  tool through `ComputerUseBridge`, MCP and the real Driver. It checks ten
  exploratory and thirty final trials for each of the three selection modes,
  refusals, session retirement and recovery. This is a Swift test-host trial;
  it does not exercise voice input, the running app's panel, or model reasoning.
- Backend tests check catalog discovery, old-Driver refusal, exact target and
  receipt validation, stale snapshots, retirement during discovery/validation,
  and late completion after Stop.

Run the opt-in host trial with the existing
`scripts/test-upstream-native.sh` prerequisites plus
`COMPANION_UPSTREAM_SELECTION_DIR` pointing to an owned, running upstream
AppKit fixture launched with `CUA_APPKIT_TEXT_SELECTION_DIR`. The caller owns
the fixture and dedicated Driver socket. The script does not install a Driver,
change permissions, or alter Companion's installed profile.

### Final candidate verification — 28 October 2026

Cua candidate `e4a8e11e4c62e85f3387b38cf1a0bac90897a6a9` passed the native
selection row and the Companion production dynamic-tool trial. The latter
executed 120 selection/caret calls plus refusal, Stop, retirement and recovery
checks. Ninety final calls measured 56.15 ms median and 62.61 ms p95, excluding
model reasoning and fixture polling. The JavaScript-only warm-runtime smoke
was not enabled; the actual selection and native-provider smoke passed.

Strict macOS checks, generated documentation and hosted script tests pass.
The authorized CLA signature is accepted. The supporting contribution remains
[a draft PR](https://github.com/gakonst/cua/pull/1), pending the parent feature
decision and remaining cross-platform certification. Hosted macOS results do
not replace the repository's canonical direct-Lume certification. A separate
fork-only Windows CI branch uses a standard hosted runner because the fork
does not have upstream's custom runner; its source difference is CI wiring.

Final evidence is retained outside Git in
`/Users/aryaveer/Projects/cua/.companion-exploration/text-selection-e4a8e11e/`.
Installed applications and permissions remain unchanged. Consequently the
installed 0.38.0 Driver still does not gain `select_text` from these source tests.

### Local rollout preparation — 28 October 2026

Companion's local `main` is at `0347ec9`; Cua's local `main` is at
`dc65afd44fc35b7ae70c390aaedac2df04de5791`, merging the selection candidate
and the tested Windows lint corrections with contributor history retained.
Both repositories have `checkpoint/pre-selection-rollout-20261028` tags for
their previous main branches. These are local merges, not upstream acceptance.

The combined Driver candidate passes 1,103 core and 639 macOS unit tests
(eight existing opt-ins ignored), strict affected-crate macOS lint and generated
registry documentation checks. The source build was installed separately as
`/Applications/CuaDriverLocal.app`, signed with the existing development
identity and verified. The official Driver was not replaced.

Frozen REPL candidate `1c624ab0647e5d70c4c5` passes bootstrap integrity
validation. Its JavaScript changes relative to the active installation are
limited to `contract.js`, `upstream-client.js` and `upstream-provider.js`.
Existing paired-browser configuration is preserved. The candidate and rollback
profile are staged under `/private/tmp/companion-selection-rollout/`.

At this preparation checkpoint, activation awaited the separate local app's
macOS grants and installed live acceptance. The active profile still used the
official Driver. The subsequent activation and checks are recorded below.

### Local rollout activated — 28 October 2026

The user granted the local app's permissions. Its own daemon confirmed
Accessibility and Screen Recording, and the explicit direct-capture probe
passed. The installed local Driver and frozen REPL passed the production Swift
dynamic-tool selection and native observation suites: 120 selection/caret calls,
ambiguous/missing-text refusals, unchanged sibling/content checks, screenshots,
Stop, session retirement and recovery. The 90 final selection calls measured
44.77 ms median and 47.30 ms p95, excluding model reasoning. Both disposable
fixture processes were stopped. The initial copied Xcode run plan had an
incorrect product root and failed before running tests; that invalid attempt
is retained separately from the corrected passing run.

Published runtime `1c624ab0647e5d70c4c5` now selects
`/Applications/CuaDriverLocal.app/Contents/MacOS/cua-driver-local`.
Browser pairing and application scope were preserved. A real MCP client through
the published bootstrap verified persistent bindings, reset and acknowledged
release without native/browser actions. Companion was gracefully reloaded with
its existing signature preserved; fresh launch
`0333CDD6-435D-43DF-A356-599F2CE0FA8F` reports image UUID
`2C2948CB-1145-3E8A-A323-3A5C3FCCFF92`, healthy heartbeats and no diagnostic
collection failures. The official Driver remains installed and running.

Rollout logs, reports and script hashes are retained outside Git in
`/Users/aryaveer/Projects/cua/.companion-exploration/local-selection-rollout-dc65afd44/`.
The installer retained the previous profile/bootstrap under its `checkpoints/`
directory and previous runtime `a444f26409b3709fc2a1` remains available.
This qualifies the installed tool pipeline and signed app launch, not a
model-driven Notes workflow or panel selection preservation. Upstream PR
acceptance remains separate.
