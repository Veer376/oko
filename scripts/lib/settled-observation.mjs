/** Test-oracle settlement; a first effect or a returned request is insufficient. */
export async function settledObservation(
  read,
  project,
  expected,
  { timeoutMs = 8000, quietMs = 150, pollMs = 25 } = {},
) {
  if (
    ![timeoutMs, quietMs, pollMs].every((n) => Number.isFinite(n) && n > 0) ||
    quietMs >= timeoutMs
  )
    throw new Error('Invalid settlement bounds');
  const started = performance.now(),
    samples = [];
  let quietSince, firstEffectMs;
  while (performance.now() - started < timeoutMs) {
    const state = await read(),
      atMs = performance.now() - started,
      value = project(state);
    if (!samples.length || value !== samples.at(-1).value)
      samples.push({ atMs, value, publishedAt: state.publishedAt });
    if (value === expected) {
      firstEffectMs ??= atMs;
      quietSince ??= performance.now();
    } else quietSince = undefined;
    if (quietSince !== undefined && performance.now() - quietSince >= quietMs)
      return {
        state,
        firstExpectedMs: firstEffectMs,
        settledMs: performance.now() - started,
        quietMs,
        samples,
      };
    await new Promise((resolve) => setTimeout(resolve, pollMs));
  }
  const error = new Error(
    'Independent target did not reach and retain the exact expected settled value',
  );
  error.observations = samples;
  throw error;
}
