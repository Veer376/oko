import test from 'node:test';
import assert from 'node:assert/strict';
import { settledObservation } from '../scripts/lib/settled-observation.mjs';
test('settlement ignores a partial effect and resets its quiet interval after a transient match', async () => {
  const values = [64, 192, 256, 192, 256];
  let count = 0;
  const result = await settledObservation(
    async () => ({ value: values[Math.min(count++, values.length - 1)] }),
    (s) => s.value,
    256,
    { quietMs: 15, pollMs: 3, timeoutMs: 500 },
  );
  assert.deepEqual(
    result.samples.map((s) => s.value),
    values,
  );
  assert.ok(count >= 6);
  assert.equal(result.state.value, 256);
  assert.ok(result.settledMs >= 15);
});
test('a stable wrong distance fails instead of being accepted as settled', async () => {
  await assert.rejects(
    settledObservation(
      async () => ({ value: 192 }),
      (s) => s.value,
      256,
      { quietMs: 5, pollMs: 2, timeoutMs: 25 },
    ),
    (error) => error.observations[0].value === 192,
  );
});
