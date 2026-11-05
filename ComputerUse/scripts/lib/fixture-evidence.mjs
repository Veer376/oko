// Independent AppKit oracle observations only. No tool receipts or captured text.
// Keep the denominator fixed even when an acceptance run stops halfway through.
export const SCENARIOS = Object.freeze([
  'native.exact_window_clicks',
  'native.background_window_target',
  'native.unicode_set_value',
  'native.select_text',
  'native.keyboard_and_caret',
  'native.unsupported_action_refused',
  'native.stop_after_dispatch',
  'native.fresh_run_recovery',
  'native.reconnect_does_not_replay',
]);

const label = /^[a-z][a-z0-9_.-]{1,63}$/;
const finiteNumber = (v) => typeof v === 'number' && Number.isFinite(v) && Math.abs(v) <= 1e12;
const safeValue = (v) => typeof v === 'boolean' || finiteNumber(v);

// Positive detection of sampled foreign foreground activity, never a claim
// that sub-sample desktop transitions could not have happened. No other-app
// identifiers or content are used by the evaluator.
export function sampledForegroundPrecondition(before, after) {
  const nonnegative = (n) => Number.isSafeInteger(n) && n >= 0;
  const sampled =
    before &&
    after &&
    nonnegative(before.pid) &&
    before.pid > 0 &&
    before.pid === after.pid &&
    typeof before.foregroundOwned === 'boolean' &&
    typeof after.foregroundOwned === 'boolean' &&
    nonnegative(before.externalForegroundSampleCount) &&
    nonnegative(after.externalForegroundSampleCount) &&
    nonnegative(before.foregroundTransitionCount) &&
    nonnegative(after.foregroundTransitionCount);
  const stable = sampled
    ? before.foregroundOwned &&
      after.foregroundOwned &&
      before.externalForegroundSampleCount === after.externalForegroundSampleCount &&
      before.foregroundTransitionCount === after.foregroundTransitionCount
    : null;
  return [['fixture.foreground_stable', true, stable]];
}

export function createFixtureEvidence(buildID) {
  if (typeof buildID !== 'string' || !/^[A-Za-z0-9._-]{4,64}$/.test(buildID))
    throw Error('Invalid fixture build ID');
  const records = new Map();
  function record(
    scenarioID,
    checks,
    delivery = 'completed',
    expectedDelivery = 'completed',
    preconditions = [],
  ) {
    if (!SCENARIOS.includes(scenarioID) || records.has(scenarioID))
      throw Error('Unknown or duplicate fixture scenario');
    if (!Array.isArray(checks) || !checks.length || checks.length > 32)
      throw Error('Missing or excessive independent checks');
    if (
      !['completed', 'refused', 'not_dispatched', 'unknown'].includes(delivery) ||
      !['completed', 'refused', 'not_dispatched'].includes(expectedDelivery)
    )
      throw Error('Invalid native delivery classification');
    const safeChecks = checks.map(([name, expected, observed]) => {
      if (
        typeof name !== 'string' ||
        !label.test(name) ||
        !safeValue(expected) ||
        !safeValue(observed) ||
        typeof expected !== typeof observed
      )
        throw Error('Invalid or potentially sensitive oracle observation');
      return { name, source: 'fixture_oracle', expected, observed };
    });
    if (!Array.isArray(preconditions) || preconditions.length > 8)
      throw Error('Invalid fixture preconditions');
    const safePreconditions = preconditions.map((condition) => {
      if (!Array.isArray(condition) || condition.length !== 3)
        throw Error('Malformed precondition');
      const [name, expected, observed] = condition;
      if (
        typeof name !== 'string' ||
        !label.test(name) ||
        typeof expected !== 'boolean' ||
        (typeof observed !== 'boolean' && observed !== null)
      )
        throw Error('Invalid independent precondition');
      return { name, source: 'fixture_oracle', expected, observed };
    });
    records.set(scenarioID, {
      schemaVersion: 1,
      scenarioID,
      buildID,
      environment: 'deterministic_fixture',
      startStateCaptured: true,
      endStateCaptured: true,
      delivery,
      expectedDelivery,
      checks: safeChecks,
      ...(safePreconditions.length ? { preconditions: safePreconditions } : {}),
    });
  }
  function rows() {
    return SCENARIOS.map(
      (scenarioID) =>
        records.get(scenarioID) ?? {
          schemaVersion: 1,
          scenarioID,
          buildID,
          environment: 'deterministic_fixture',
          startStateCaptured: false,
          endStateCaptured: false,
          delivery: 'unknown',
          expectedDelivery: 'completed',
          checks: [],
        },
    );
  }
  return { record, rows };
}
