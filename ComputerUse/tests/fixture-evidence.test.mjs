import test from 'node:test';
import assert from 'node:assert/strict';
import {
  createFixtureEvidence,
  sampledForegroundPrecondition,
  SCENARIOS,
} from '../scripts/lib/fixture-evidence.mjs';

test('partial run preserves every expected scenario in the denominator', () => {
  const evidence = createFixtureEvidence('configured_0123456789abcdef0123');
  evidence.record(SCENARIOS[0], [
    ['count', 3, 3],
    ['sibling_unchanged', true, true],
  ]);
  const rows = evidence.rows();
  assert.equal(rows.length, 9);
  assert.deepEqual(
    rows.map((row) => row.scenarioID),
    SCENARIOS,
  );
  assert.equal(rows[0].checks[0].source, 'fixture_oracle');
  for (const row of rows.slice(1)) {
    assert.equal(row.startStateCaptured, false);
    assert.equal(row.endStateCaptured, false);
    assert.equal(row.delivery, 'unknown');
    assert.deepEqual(row.checks, []);
  }
});

test('stop-after-dispatch does not become a completed operation', () => {
  const evidence = createFixtureEvidence('configured_0123456789abcdef0123');
  evidence.record('native.stop_after_dispatch', [['no_second_click', true, true]], 'unknown');
  const row = evidence.rows().find((value) => value.scenarioID === 'native.stop_after_dispatch');
  assert.equal(row.delivery, 'unknown');
});

test('only numeric or Boolean independent oracle observations are accepted', () => {
  const evidence = createFixtureEvidence('configured_0123456789abcdef0123');
  const id = SCENARIOS[0];
  assert.throws(() => evidence.record(id, [['text', 'alpha', 'alpha']]));
  assert.throws(() => evidence.record(id, [['missing', 4, undefined]]));
  assert.throws(() => evidence.record(id, [['infinite', 1, Infinity]]));
  assert.throws(() => evidence.record(id, [['mismatched', 1, true]]));
  assert.throws(() => evidence.record(id, [['bad label !', 1, 1]]));
  assert.throws(() => evidence.record('native.unreviewed', [['count', 1, 1]]));
  assert.throws(() => evidence.record(id, [], 'completed'));
  assert.throws(() => evidence.record(id, [['count', 1, 1]], 'invented'));
  evidence.record(id, [['count', 1, 1]]);
  assert.throws(() => evidence.record(id, [['count', 1, 1]]));
});

test('independent foreground preconditions mark interference without exposing other apps', () => {
  const before = {
    pid: 123,
    foregroundOwned: true,
    foregroundTransitionCount: 8,
    externalForegroundSampleCount: 11,
  };
  const after = { ...before };
  assert.deepEqual(sampledForegroundPrecondition(before, after), [
    ['fixture.foreground_stable', true, true],
  ]);
  assert.equal(
    sampledForegroundPrecondition(before, { ...after, externalForegroundSampleCount: 12 })[0][2],
    false,
  );
  assert.equal(
    sampledForegroundPrecondition(before, { ...after, foregroundTransitionCount: 9 })[0][2],
    false,
  );
  assert.equal(
    sampledForegroundPrecondition(before, { ...after, foregroundOwned: false })[0][2],
    false,
  );
  assert.equal(sampledForegroundPrecondition(before, { ...after, pid: 124 })[0][2], null);
  assert.equal(
    sampledForegroundPrecondition(before, { ...after, foregroundOwned: undefined })[0][2],
    null,
  );
  assert.equal(
    sampledForegroundPrecondition(before, { ...after, externalForegroundSampleCount: -1 })[0][2],
    null,
  );
  assert.equal(sampledForegroundPrecondition(null, after)[0][2], null);

  const evidence = createFixtureEvidence('configured_0123456789abcdef0123');
  const scenarioID = 'native.background_window_target';
  evidence.record(
    scenarioID,
    [['target_clicks', 1, 1]],
    'completed',
    'completed',
    sampledForegroundPrecondition(before, { ...after, externalForegroundSampleCount: 12 }),
  );
  const row = evidence.rows().find((r) => r.scenarioID === scenarioID);
  assert.deepEqual(row.preconditions, [
    {
      name: 'fixture.foreground_stable',
      source: 'fixture_oracle',
      expected: true,
      observed: false,
    },
  ]);
  assert.ok(!JSON.stringify(row).includes('foreignAppName'));
});

test('precondition collector rejects unbounded and non-boolean data', () => {
  const evidence = createFixtureEvidence('configured_0123456789abcdef0123');
  const valid = [['fixture.foreground_stable', true, null]];
  assert.throws(() =>
    evidence.record(SCENARIOS[0], [['count', 1, 1]], 'completed', 'completed', [
      ['fixture.foreground_stable', true, 'secret foreign app'],
    ]),
  );
  assert.throws(() =>
    evidence.record(
      SCENARIOS[0],
      [['count', 1, 1]],
      'completed',
      'completed',
      valid.concat(valid, valid, valid, valid, valid, valid, valid, valid),
    ),
  );
  assert.throws(() =>
    evidence.record(SCENARIOS[0], [['count', 1, 1]], 'completed', 'completed', [
      ['bad precondition!', true, true],
    ]),
  );
  evidence.record(SCENARIOS[0], [['count', 1, 1]], 'completed', 'completed', valid);
  assert.equal(evidence.rows()[0].preconditions[0].observed, null);
});
