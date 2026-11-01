import test from 'node:test';
import assert from 'node:assert/strict';
import { isVisibleFixture } from '../scripts/lib/visible-fixture.mjs';
const oracle = {
  pid: 123,
  active: true,
  windows: [
    { windowId: 8, key: true, visible: true, minimized: false, frame: { width: 480, height: 292 } },
  ],
};
const catalogue = {
  focused_window_id: 8,
  windows: [
    {
      pid: 123,
      window_id: 8,
      is_on_screen: true,
      on_current_space: true,
      layer: 0,
      bounds: { width: 480, height: 292 },
    },
  ],
};
test('fixture visibility requires exact desktop bounds, independently of AppKit key state', () => {
  assert.equal(isVisibleFixture(oracle, catalogue), true);
  assert.equal(
    isVisibleFixture(oracle, {
      ...catalogue,
      windows: [{ ...catalogue.windows[0], bounds: { width: 100, height: 103 } }],
    }),
    false,
  );
  for (const patch of [
    { pid: 124 },
    { window_id: 9 },
    { is_on_screen: false },
    { on_current_space: false },
    { layer: 3 },
  ])
    assert.equal(
      isVisibleFixture(oracle, { ...catalogue, windows: [{ ...catalogue.windows[0], ...patch }] }),
      false,
    );
  assert.equal(isVisibleFixture(oracle, { ...catalogue, focused_window_id: 9 }), false);
  assert.equal(isVisibleFixture({ ...oracle, active: false }, catalogue), false);
  assert.equal(
    isVisibleFixture(oracle, {
      ...catalogue,
      windows: [...catalogue.windows, ...catalogue.windows],
    }),
    false,
  );
});
