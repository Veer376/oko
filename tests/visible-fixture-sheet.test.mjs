import test from 'node:test';
import assert from 'node:assert/strict';
import { isVisibleFixture, isVisibleFixtureSheet } from '../scripts/lib/visible-fixture.mjs';
function state() {
  const oracle = {
    pid: 10,
    active: true,
    windows: [
      {},
      {
        windowId: 20,
        key: false,
        visible: true,
        minimized: false,
        frame: { width: 480, height: 292 },
      },
    ],
    identitySheet: { windowId: 21, parentWindowId: 20, visible: true, key: true },
  };
  const catalogue = {
    focused_window_id: 21,
    focused_sheet_parent_window_id: 20,
    windows: [
      {
        pid: 10,
        window_id: 20,
        is_on_screen: true,
        on_current_space: true,
        layer: 0,
        bounds: { width: 480, height: 292 },
      },
      {
        pid: 10,
        window_id: 21,
        is_on_screen: true,
        on_current_space: true,
        layer: 0,
        bounds: { width: 320, height: 120 },
      },
    ],
  };
  return { oracle, catalogue };
}
test('real key sheet validates blocked full-size parent without claiming parent key', () => {
  const { oracle, catalogue } = state();
  assert.equal(isVisibleFixtureSheet(oracle, catalogue), true);
  assert.equal(isVisibleFixture(oracle, catalogue, 1), false);
});
test('sheet visibility rejects thumbnails, missing sheet, foreign focus and wrong parent', () => {
  for (const change of [
    (s) => {
      s.catalogue.windows[0].bounds.width = 190;
    },
    (s) => {
      s.catalogue.windows.pop();
    },
    (s) => {
      s.catalogue.focused_window_id = 20;
    },
    (s) => {
      s.catalogue.focused_sheet_parent_window_id = 99;
    },
    (s) => {
      s.oracle.identitySheet.parentWindowId = 99;
    },
  ]) {
    const s = state();
    change(s);
    assert.equal(isVisibleFixtureSheet(s.oracle, s.catalogue), false);
  }
});
