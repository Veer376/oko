# CuaDriver text selection

The REPL adapter implements `app.selectText(elementIndex, text, options)` by
calling a connected Driver's `select_text` tool. It uses that window's current
snapshot token. There is no legacy helper or keyboard fallback. Drivers without
the tool refuse before selection input; the released Driver 0.38.0 installation
has not been replaced by this work.

The implementation under test is based on upstream
[trycua/cua#5976](https://github.com/trycua/cua/pull/5976), with additional
post-write verification and native fixture coverage in the local Cua fork.
Upstream acceptance and distribution remain separate from local validation.

```javascript
const editor = await cua.getApp({pid, windowId});
// Read the current AX state and choose the text element's current index.
await editor.selectText(elementIndex, 'wanted text', {
  prefix: 'immediately preceding context',
  selectionType: 'text' // or cursor_before / cursor_after
});
```

Selection sets an AX text range; it does not return the selected text or prove
keyboard focus, rendered formatting, or preservation of a selection when a
panel opens. Exact repeated matches require prefix/suffix disambiguation.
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
