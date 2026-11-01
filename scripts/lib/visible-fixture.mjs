// A fixture's AppKit key/visible state alone does not establish a full desktop
// window: Stage Manager thumbnails retain the same native window ID.
export function isVisibleFixture(oracle, catalogue, index = 0) {
  const expected = oracle.windows[index];
  if (!oracle.active || !expected?.key || !expected.visible || expected.minimized) return false;
  const matches =
    catalogue.windows?.filter((w) => w.pid === oracle.pid && w.window_id === expected.windowId) ??
    [];
  if (matches.length !== 1) return false;
  const actual = matches[0];
  return (
    actual.is_on_screen === true &&
    actual.on_current_space === true &&
    actual.layer === 0 &&
    catalogue.focused_window_id === expected.windowId &&
    Math.abs(actual.bounds?.width - expected.frame.width) <= 2 &&
    Math.abs(actual.bounds?.height - expected.frame.height) <= 2
  );
}

// An attached sheet, rather than its blocked document, is the key window.
export function isVisibleFixtureSheet(oracle, catalogue, index = 1) {
  const parent = oracle.windows[index],
    sheet = oracle.identitySheet;
  if (
    !oracle.active ||
    !parent?.visible ||
    parent.minimized ||
    !sheet?.visible ||
    !sheet.key ||
    sheet.parentWindowId !== parent.windowId
  )
    return false;
  if (
    catalogue.focused_window_id !== sheet.windowId ||
    catalogue.focused_sheet_parent_window_id !== parent.windowId
  )
    return false;
  for (const [id, frame] of [
    [parent.windowId, parent.frame],
    [sheet.windowId, null],
  ]) {
    const matches =
      catalogue.windows?.filter((w) => w.pid === oracle.pid && w.window_id === id) ?? [];
    if (matches.length !== 1) return false;
    const w = matches[0];
    if (
      w.is_on_screen !== true ||
      w.on_current_space !== true ||
      w.layer !== 0 ||
      !(w.bounds?.width > 2 && w.bounds?.height > 2)
    )
      return false;
    if (
      frame &&
      (Math.abs(w.bounds.width - frame.width) > 2 || Math.abs(w.bounds.height - frame.height) > 2)
    )
      return false;
  }
  return true;
}
