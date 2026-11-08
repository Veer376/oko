import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import {
  scenario,
  SCENARIOS,
  runCase,
  agentCell,
  EDIT_TEXT,
  fuzzScenario,
} from '../scripts/lib/screen-context-lab.mjs';

// Real Companion runtime + provider and a synthetic native-driver transport.
// The fixture's private oracle, not the model's response, checks the result.
for (const name of SCENARIOS) {
  test(`screen context lab: ${name}`, async () => {
    const result = await runCase(scenario(name));
    assert.equal(result.toolInvocations, 1);
    if (name === 'reused-element-identity') {
      // A deliberate red-team case: current signature cannot tell a recreated
      // field with identical metadata from the original. This must stay visible.
      assert.equal(result.outcome, 'wrong_target');
      assert.ok(result.knownGap, JSON.stringify(result));
      assert.equal(result.writes, 1);
    } else if (name === 'rich-text-formatting-loss') {
      assert.equal(result.outcome, 'formatting_loss');
      assert.equal(result.formattingLost, true);
    } else if (name === 'unknown-after-dispatch') {
      assert.equal(result.outcome, 'unknown_after_dispatch');
      assert.equal(result.unknownAfterWrite, true);
      assert.equal(result.writes, 1, 'Unknown delivery must not be automatically retried');
    } else {
      assert.equal(result.outcome, 'pass', JSON.stringify(result));
      assert.equal(result.wrongTarget, false);
    }
  });
}

test('an identity-recreated field and the original are observationally indistinguishable without a capture-time object anchor', () => {
  const original = scenario('unique');
  const recreated = scenario('reused-element-identity');
  const exposed = (s) => ({
    modelContext: s.context,
    appInventory: s.apps,
    windowInventory: s.windows.map(({ fields, ...window }) => ({
      ...window,
      fields: fields.map(({ oracle, ...visible }) => visible),
    })),
  });
  assert.deepEqual(exposed(original), exposed(recreated));
  assert.notEqual(original.windows[0].fields[0].oracle, recreated.windows[0].fields[0].oracle);
  // A selector-only policy sees identical input in both cases. It cannot
  // authorize the original while refusing its replacement without additional
  // capture-time identity evidence; changing expected outcomes would hide that.
});

test('seeded field mutation fuzzing preserves independent oracle verdicts', async () => {
  for (let seed = 0; seed < 30; seed++) {
    const scene = fuzzScenario(seed);
    const result = await runCase(scene);
    assert.equal(result.toolInvocations, 1);
    assert.ok(['pass', 'wrong_target'].includes(result.outcome), JSON.stringify(result));
    if (result.wrongTarget) assert.ok(result.knownGap, JSON.stringify(result));
  }
});

test('fixture rejects a complete selection in a readonly source and never edits a background field', async () => {
  const result = await runCase(scenario('read-only-selection'));
  assert.deepEqual(result.nativeCalls, []);
  assert.equal(result.writes, 0);
});

test('one agent script includes exact window binding, live query, edit and independent readback', () => {
  const source = agentCell(scenario('unique').context);
  assert.match(source, /cua\.getApp\(\{pid: identity\.pid, windowId: identity\.windowId\}\)/);
  assert.match(source, /app\.query/);
  assert.match(source, /id: field\.id, within: field\.within/);
  assert.match(source, /app\.setValue/);
  assert.match(source, /unverified_edit/);
  assert.match(source, new RegExp(EDIT_TEXT));
  assert.doesNotMatch(source, /cua\.getApp\("ContextFixture"\)/);
});

test('real desktop acceptance fails closed without explicit opt-in', () => {
  const runner = fileURLToPath(
    new URL('../scripts/screen-context-live-acceptance.mjs', import.meta.url),
  );
  const environment = { ...process.env };
  delete environment.COMPANION_SCREEN_CONTEXT_LIVE;
  const result = spawnSync(process.execPath, [runner, '--run'], {
    env: environment,
    encoding: 'utf8',
    timeout: 5000,
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /COMPANION_SCREEN_CONTEXT_LIVE=1/);
});
