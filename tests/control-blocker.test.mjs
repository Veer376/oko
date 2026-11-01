import test from 'node:test';
import assert from 'node:assert/strict';
import { controlFailure, issueFromWire, errorResult } from '../dist/shared/control-error.js';
test('bounded owner information survives typed errors without forwarding arbitrary record fields', () => {
  const original = controlFailure(
    'competing_client',
    'readiness',
    'busy',
    'wait_for_owner',
    'not_dispatched',
    'not_required',
    { kind: 'registered_connection', pid: 123 },
  );
  const value = issueFromWire({
    ...original.issue,
    blocker: { ...original.issue.blocker, token: 'SECRET', path: 'PRIVATE' },
  });
  assert.deepEqual(value.blocker, { kind: 'registered_connection', pid: 123 });
  assert.equal(JSON.stringify(value).includes('SECRET'), false);
  assert.deepEqual(errorResult(original).structuredContent.error, value);
  for (const blocker of [
    { kind: 'unknown', pid: 123 },
    { kind: 'desktop_owner', pid: 0 },
    { kind: 'desktop_owner', pid: '123' },
    null,
  ])
    assert.equal(issueFromWire({ ...original.issue, blocker }), undefined);
  const legacy = { ...original.issue };
  delete legacy.blocker;
  assert.deepEqual(issueFromWire(legacy), legacy);
});
