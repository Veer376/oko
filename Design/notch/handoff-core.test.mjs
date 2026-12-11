// Run: node --test Design/notch/handoff-core.test.mjs
// The first cases are IslandSetupTests ported from .background to .waiting, with the
// same meaning. The rest are the cases the port adds to IslandSetupTests,
// IslandReducerTests and a table test for NotchOnboarding.wait(awaitingLogin:).
import test from 'node:test';
import assert from 'node:assert/strict';
import {
  initialState, reduce, liveActivity, activity, waiting, setupWait, setupMode,
  VOICE_SETUP, SIGN_IN, PERMISSIONS, PUT_AWAY, SETUP_NONE, SETUP_REQUIRED, BEFORE,
} from './handoff-core.js';

const voice = waiting(VOICE_SETUP);
const screenRecording = waiting(PERMISSIONS.see);

/// Applies inputs in order; returns the final state and every effect.
function run(state, inputs, rules) {
  const effects = [];
  for (const input of inputs) {
    const next = reduce(state, input, rules ? { rules } : undefined);
    state = next.state; effects.push(...next.effects);
  }
  return { state, effects };
}
const tokenOf = (effects, type) => effects.findLast((e) => e.type === type)?.token;
/// The controller re-checks the pointer after a change; a resting pointer reports “inside” again.
const recheck = { type: 'pointerEntered' };

// --- ported from IslandSetupTests ---------------------------------------------------

for (const display of ['physicalNotch', 'notchless']) {
  test(`${display}: a wait cannot tuck under the pointer, and an update does not restart it`, () => {
    let { state } = run(initialState(display), [{ type: 'setupChanged', mode: voice }]);
    const deadline = state.setupToken;
    assert.ok(deadline);
    assert.equal(state.presentation, 'details');
    const update = reduce(state, { type: 'setupChanged', mode: voice });
    assert.equal(update.state.setupToken, deadline);
    assert.deepEqual(update.effects, []);
    ({ state } = run(state, [{ type: 'pointerEntered' }, { type: 'setupTuckDeadlineReached', token: deadline }]));
    assert.equal(state.presentation, 'details', 'a scheduled tuck must not close under the pointer');
    ({ state } = run(state, [{ type: 'pointerExited' }]));
    ({ state } = run(state, [{ type: 'hoverGraceDeadlineReached', token: state.exitToken }]));
    assert.equal(state.presentation, 'compact');
    assert.equal(liveActivity(state).kind, 'voiceSetup');
    const selected = reduce(state, { type: 'compactSelected' });
    assert.equal(selected.state.presentation, 'details');
    assert.ok(!selected.effects.some((e) => e.type === 'hostAction'), 'setup cannot open the conversation');
    ({ state } = run(state, [{ type: 'pointerEntered' }]));
    ({ state } = run(state, [{ type: 'hoverDwellDeadlineReached', token: state.dwellToken }]));
    assert.equal(state.presentation, 'details');
  });
}

test('leaving early does not skip the explanation, and the end of a wait opens the card', () => {
  let { state } = run(initialState('notchless'), [{ type: 'setupChanged', mode: voice }]);
  const obsolete = state.setupToken;
  ({ state } = run(state, [{ type: 'pointerEntered' }, { type: 'pointerExited' }]));
  ({ state } = run(state, [{ type: 'hoverGraceDeadlineReached', token: state.exitToken }]));
  assert.equal(state.presentation, 'details', 'leaving early must not skip the initial explanation');
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: obsolete }]));
  assert.equal(state.presentation, 'compact');
  ({ state } = run(state, [{ type: 'setupChanged', mode: SETUP_REQUIRED }]));
  assert.equal(state.presentation, 'details');
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: obsolete }]));
  assert.equal(state.presentation, 'details');
  ({ state } = run(state, [{ type: 'pointerEntered' }, { type: 'pointerExited' }]));
  ({ state } = run(state, [{ type: 'hoverGraceDeadlineReached', token: state.exitToken }]));
  assert.equal(state.presentation, 'details', 'a required setup action remains visible');
  ({ state } = run(state, [{ type: 'setupChanged', mode: SETUP_NONE }]));
  assert.equal(state.presentation, 'hidden');
  assert.equal(state.setupToken, null);
});

test('leaving just before the tuck honours the exit grace', () => {
  let { state } = run(initialState(), [{ type: 'setupChanged', mode: voice }]);
  const tuck = state.setupToken;
  ({ state } = run(state, [{ type: 'pointerEntered' }, { type: 'pointerExited' }]));
  const grace = state.exitToken;
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: tuck }]));
  assert.equal(state.presentation, 'details');
  ({ state } = run(state, [{ type: 'hoverGraceDeadlineReached', token: grace }]));
  assert.equal(state.presentation, 'compact');
});

// --- added by the port ---------------------------------------------------------------

test('a hand-off is a wait: the card explains itself, then folds into the waiting face', () => {
  let { state, effects } = run(initialState(), [
    { type: 'setupChanged', mode: SETUP_REQUIRED },
    { type: 'pointerEntered' },                       // the pointer is on “Open System Settings”
    { type: 'setupChanged', mode: screenRecording },
  ]);
  assert.equal(state.presentation, 'details');
  const tuck = tokenOf(effects, 'setupTuck');
  ({ state } = run(state, [{ type: 'pointerExited' }]));
  ({ state } = run(state, [{ type: 'hoverGraceDeadlineReached', token: state.exitToken }]));
  assert.equal(state.presentation, 'details', 'the explanation outlasts the pointer');
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: tuck }]));
  assert.equal(state.presentation, 'compact');
  assert.deepEqual(liveActivity(state), PERMISSIONS.see);
  ({ state } = run(state, [{ type: 'setupChanged', mode: SETUP_REQUIRED }]));
  assert.equal(state.presentation, 'details', 'the end of a wait opens the card without hover');
  assert.equal(state.hovered, false);
});

test('a hand-off with the pointer still on the card folds only after the pointer leaves', () => {
  let { state, effects } = run(initialState(), [
    { type: 'setupChanged', mode: SETUP_REQUIRED }, { type: 'pointerEntered' }, { type: 'setupChanged', mode: screenRecording },
  ]);
  ({ state, effects } = run(state, [{ type: 'setupTuckDeadlineReached', token: tokenOf(effects, 'setupTuck') }, recheck]));
  assert.equal(state.presentation, 'details');
  assert.deepEqual(effects, [], 'a resting pointer does not arrive again');
  ({ state } = run(state, [{ type: 'pointerExited' }]));
  ({ state } = run(state, [{ type: 'hoverGraceDeadlineReached', token: state.exitToken }]));
  assert.equal(state.presentation, 'compact');
});

test('a new payload for the same wait changes nothing visible', () => {
  let { state } = run(initialState(), [{ type: 'setupChanged', mode: waiting(SIGN_IN) }]);
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: state.setupToken }]));
  const swap = reduce(state, { type: 'setupChanged', mode: screenRecording });
  assert.deepEqual(swap.effects, []);
  assert.equal(swap.state.presentation, 'compact');
  assert.equal(swap.state.setupToken, null);
  assert.deepEqual(liveActivity(swap.state), PERMISSIONS.see);
});

test('a question stays through collapse and toggle: only putting it away folds it', () => {
  // The host collapses the island on every setup change, so collapse cannot mean “put away”.
  const { state } = run(initialState(), [
    { type: 'setupChanged', mode: SETUP_REQUIRED }, { type: 'collapseDetails' }, { type: 'toggleDetails' },
  ]);
  assert.equal(state.presentation, 'details');
  assert.equal(state.setupPutAway, false);
});

for (const close of ['toggleDetails', 'collapseDetails']) {
  test(`.${close} under the pointer keeps the notch closed until the pointer comes back`, () => {
    let { state } = run(initialState(), [{ type: 'pointerEntered' }]);
    ({ state } = run(state, [{ type: 'hoverDwellDeadlineReached', token: state.dwellToken }]));
    assert.equal(state.presentation, 'details');
    const closed = run(state, [{ type: close }, recheck]);
    assert.equal(closed.state.presentation, 'compact');
    assert.equal(closed.state.hovered, true);
    assert.equal(closed.state.dwellToken, null);
    assert.deepEqual(closed.effects, []);
    const back = run(closed.state, [{ type: 'pointerExited' }, { type: 'pointerEntered' }]);
    assert.ok(tokenOf(back.effects, 'hoverExpansion'), 'a real arrival opens it again');
  });
}

test('before: closing under the pointer reopens 150 ms later', () => {
  let { state } = run(initialState(), [{ type: 'pointerEntered' }], BEFORE);
  ({ state } = run(state, [{ type: 'hoverDwellDeadlineReached', token: state.dwellToken }], BEFORE));
  let effects;
  ({ state, effects } = run(state, [{ type: 'toggleDetails' }, recheck], BEFORE));
  ({ state } = run(state, [{ type: 'hoverDwellDeadlineReached', token: tokenOf(effects, 'hoverExpansion') }], BEFORE));
  assert.equal(state.presentation, 'details');
});

test('chat: a guided step shows the same waiting face and never opens by itself', () => {
  const step = activity('turn:wait', 'Open Control Centre', 'wait.cursor', 'waitingForUser');
  let { state } = run(initialState('notchless'), [{ type: 'snapshotChanged', activity: step }]);
  assert.equal(state.presentation, 'compact');
  assert.equal(liveActivity(state).kind, 'waitingForUser');
  ({ state } = run(state, [{ type: 'snapshotChanged', activity: null }]));
  assert.equal(state.presentation, 'hidden');
});

test('chat: a click on the compact notch asks the host to open the conversation', () => {
  const { effects } = run(initialState(), [{ type: 'compactSelected' }]);
  assert.deepEqual(effects, [{ type: 'hostAction', action: 'openConversation' }]);
});

test('finishing setup returns the notch to the conversation rules', () => {
  for (const [display, rest] of [['physicalNotch', 'compact'], ['notchless', 'hidden']]) {
    const { state } = run(initialState(display), [{ type: 'setupChanged', mode: screenRecording }, { type: 'setupChanged', mode: SETUP_NONE }]);
    assert.equal(state.presentation, rest);
    assert.equal(state.setupToken, null);
    assert.equal(liveActivity(state), null);
  }
});

test('stale timer tokens change nothing', () => {
  let { state } = run(initialState(), [{ type: 'pointerEntered' }]);
  const stale = state.dwellToken;
  ({ state } = run(state, [{ type: 'pointerExited' }, { type: 'pointerEntered' }, { type: 'hoverDwellDeadlineReached', token: stale }]));
  assert.equal(state.presentation, 'compact');
});

// --- NotchOnboarding.wait(awaitingLogin:) ------------------------------------------------

test('setup waits only for what it sent you to, and asks in the card otherwise', () => {
  const none = new Set(), all = new Set(['hear', 'see', 'touch']);
  const base = { voiceActive: false, awaitingLogin: false, sentToSettings: false, missing: all };
  const rows = [
    [{ step: 'think' }, null],
    [{ step: 'think', awaitingLogin: true }, SIGN_IN],
    [{ step: 'speak', voiceActive: true }, VOICE_SETUP],
    [{ step: 'speak' }, null],                                     // paused, failed or ready: the card answers
    [{ step: 'hear' }, null],                                      // macOS asks in its own alert; the card explains it
    [{ step: 'hear', sentToSettings: true }, PERMISSIONS.hear],
    [{ step: 'see', sentToSettings: true }, PERMISSIONS.see],
    [{ step: 'see', sentToSettings: true, missing: none }, null],  // granted: the wait is over
    [{ step: 'touch', sentToSettings: true }, PERMISSIONS.touch],
  ];
  for (const [given, expected] of rows) {
    assert.deepEqual(setupWait({ ...base, ...given }), expected, JSON.stringify(given));
  }
  assert.equal(setupMode({ ...base, step: 'complete' }), SETUP_NONE);
  assert.equal(setupMode({ ...base, step: 'see' }), SETUP_REQUIRED);
  assert.deepEqual(setupMode({ ...base, step: 'see', sentToSettings: true }), screenRecording);
});

test('before: only the download waits, so System Settings and the browser sit under the card', () => {
  const setup = { voiceActive: false, awaitingLogin: true, sentToSettings: true, missing: new Set(['see']) };
  assert.equal(setupWait({ ...setup, step: 'think' }, BEFORE), null);
  assert.equal(setupWait({ ...setup, step: 'see' }, BEFORE), null);
  assert.deepEqual(setupWait({ ...setup, step: 'speak', voiceActive: true }, BEFORE), VOICE_SETUP);
});

test('closing to hidden releases hover, since nothing is left under the pointer', () => {
  let s = run(initialState('notchless'), [{ type: 'expandDetails' }, { type: 'pointerEntered' }]).state;
  assert.equal(s.hovered, true);
  s = run(s, [{ type: 'collapseDetails' }]).state;
  assert.equal(s.presentation, 'hidden');
  assert.equal(s.hovered, false);
});

test('a waiting card opened without the pointer stays open until it is put away', () => {
  let { state, effects } = run(initialState(), [{ type: 'setupChanged', mode: waiting(SIGN_IN) }]);
  const tuck = tokenOf(effects, 'setupTuck');
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: tuck }]));
  assert.equal(state.presentation, 'compact');
  ({ state, effects } = run(state, [{ type: 'compactSelected' }]));
  assert.equal(state.presentation, 'details');
  assert.equal(state.pinnedByShortcut, true);
  assert.equal(tokenOf(effects, 'hoverCollapse'), undefined, 'nothing folds it behind a VoiceOver user');
  const arrived = run(state, [{ type: 'pointerEntered' }, { type: 'pointerExited' }]);
  assert.equal(arrived.state.pinnedByShortcut, false, 'once the pointer arrives, leaving folds it');
  assert.notEqual(tokenOf(arrived.effects, 'hoverCollapse'), undefined);
  ({ state } = run(state, [{ type: 'collapseDetails' }]));
  assert.equal(state.presentation, 'compact');
});

// --- putting a question away ----------------------------------------------------------------

const asking = (display) => run(initialState(display), [{ type: 'setupChanged', mode: SETUP_REQUIRED }]).state;
const leave = (state) => {
  ({ state } = run(state, [{ type: 'pointerExited' }]));
  return run(state, [{ type: 'hoverGraceDeadlineReached', token: state.exitToken }]).state;
};
const peek = (state) => {
  ({ state } = run(state, [{ type: 'pointerEntered' }]));
  return run(state, [{ type: 'hoverDwellDeadlineReached', token: state.dwellToken }]).state;
};

for (const display of ['physicalNotch', 'notchless']) {
  test(`${display}: the cross folds a question at once; hover peeks, and a click brings it back`, () => {
    let { state, effects } = run(asking(display), [{ type: 'setupPutAway' }]);
    assert.equal(state.presentation, 'compact', 'a notchless Mac keeps the capsule too: nothing else opens setup');
    assert.equal(state.setupPutAway, true);
    assert.deepEqual(liveActivity(state), PUT_AWAY);
    assert.deepEqual(effects, [], 'no timer: it folds now');
    state = peek(state);
    assert.equal(state.presentation, 'details');
    state = leave(state);
    assert.equal(state.presentation, 'compact', 'a peek folds again when the pointer leaves');
    ({ state, effects } = run(peek(state), [{ type: 'compactSelected' }]));
    assert.equal(state.setupPutAway, false, 'a click in the card makes the question the person’s again');
    assert.ok(!effects.some((e) => e.type === 'hostAction'), 'setup cannot open the conversation');
    state = leave(state);
    assert.equal(state.presentation, 'details', 'brought back, the question stays');
  });
}

test('the cross under a resting pointer does not reopen until the pointer comes back', () => {
  let { state } = run(asking(), [{ type: 'pointerEntered' }, { type: 'setupPutAway' }]);
  assert.equal(state.presentation, 'compact');
  assert.equal(state.hovered, true, 'the pointer has not left');
  const again = reduce(state, recheck);
  assert.deepEqual(again.effects, [], 'a resting pointer is not a new arrival');
  state = peek(leave(state));
  assert.equal(state.presentation, 'details');
});

test('a press without the pointer brings a put-away question back for good', () => {
  let { state } = run(asking(), [{ type: 'setupPutAway' }, { type: 'compactSelected' }]);
  assert.equal(state.presentation, 'details');
  assert.equal(state.setupPutAway, false);
  ({ state } = run(state, [{ type: 'pointerEntered' }]));
  assert.equal(leave(state).presentation, 'details');
});

test('the cross on a wait folds it now, and the end of the wait opens the next question', () => {
  let { state } = run(asking(), [{ type: 'setupChanged', mode: screenRecording }]);
  const tuck = state.setupToken;
  ({ state } = run(state, [{ type: 'setupPutAway' }]));
  assert.equal(state.presentation, 'compact', 'the explanation does not hold it open');
  assert.equal(state.setupToken, null);
  assert.equal(state.setupPutAway, false, 'a wait is not a question: the flag belongs to .required');
  assert.deepEqual(liveActivity(state), PERMISSIONS.see);
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: tuck }]));
  assert.equal(state.presentation, 'compact');
  ({ state } = run(state, [{ type: 'setupChanged', mode: SETUP_REQUIRED }]));
  assert.equal(state.presentation, 'details');
});

test('setup moving on starts its new question open', () => {
  let { state } = run(asking(), [{ type: 'setupPutAway' }, { type: 'setupChanged', mode: waiting(SIGN_IN) }]);
  assert.equal(state.setupPutAway, false);
  ({ state } = run(state, [{ type: 'setupTuckDeadlineReached', token: state.setupToken }]));
  ({ state } = run(state, [{ type: 'setupChanged', mode: SETUP_REQUIRED }]));
  assert.equal(state.presentation, 'details', 'sign-in ended: the card asks again');
  ({ state } = run(state, [{ type: 'setupPutAway' }, { type: 'setupChanged', mode: SETUP_NONE }]));
  assert.equal(state.setupPutAway, false);
  assert.equal(liveActivity(state), null);
});

test('a live turn reads through a put-away question', () => {
  const listening = activity('turn:listening', 'Listening', 'waveform', 'listening');
  let { state } = run(asking(), [{ type: 'setupPutAway' }, { type: 'snapshotChanged', activity: listening }]);
  assert.deepEqual(liveActivity(state), listening);
  ({ state } = run(state, [{ type: 'snapshotChanged', activity: null }]));
  assert.deepEqual(liveActivity(state), PUT_AWAY);
});

test('putting away changes nothing outside setup or on a closed card', () => {
  const chat = run(initialState(), [{ type: 'expandDetails' }, { type: 'setupPutAway' }]).state;
  assert.equal(chat.presentation, 'details');
  assert.equal(chat.setupPutAway, false);
  const folded = run(asking(), [{ type: 'setupPutAway' }]).state;
  assert.deepEqual(reduce(folded, { type: 'setupPutAway' }).state, folded);
});
