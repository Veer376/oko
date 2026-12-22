// Who holds the notch. Two pure halves, each a port of the Swift it would change:
//
//   setupWait()  NotchOnboarding.wait(awaitingLogin:)  what setup is waiting for, if anything
//   reduce()     IslandCore reduce(state:input:timing:) the open/closed decision, for the
//                                                      inputs this study plays (no notifications)
//
// handoff.js is the host and the controller around them. The rules are three changes to the island:
//
//   1. IslandSetupMode.background becomes .waiting(IslandLiveActivity). Every place setup
//      sends the person (the voice download, sign-in in the browser, a switch in System
//      Settings) is a wait, and every wait keeps the download's tested rules: the card
//      explains itself for 2.6 s, folds into the notch, peeks on hover, and opens again
//      when setup needs an answer (.required).
//   2. Closing never resets `hovered`. A pointer that was on the card when it closed did
//      not arrive, so the card cannot reopen under it until it has left.
//   3. A question can be put away. The cross or ⌃Space folds the open card into the notch at
//      once, showing “Finish setup”. Hover peeks; a click, ⌃Space or a refused shortcut
//      brings it back; setup moving to a wait or out of one starts the new question open.
//
// One new input (.setupPutAway) and one stored property (setupPutAway).
//
// A hand-off, input by input (the pointer is on “Open System Settings”):
//
//   input                                         presentation  hovered  setupToken
//   .setupChanged(.required)                      .details      true     nil
//   .setupChanged(.waiting(Screen Recording))     .details      true     tuck  → 2.6 s
//   .pointerExited                                .details      false    tuck    (to System Settings)
//   .hoverGraceDeadlineReached(exit)              .details      false    tuck    (the explanation outlasts the pointer)
//   .setupTuckDeadlineReached(tuck)               .compact      false    nil     amber eyes and the pointer glyph
//   .pointerEntered, .hoverDwellDeadlineReached   .details      true     nil     a peek
//   .pointerExited, .hoverGraceDeadlineReached    .compact      false    nil
//   .setupChanged(.required)                      .details      false    nil     the switch was turned on

export const TIMING = Object.freeze({ hoverDwell: 150, hoverExitGrace: 220, setupTuck: 2600 });

/// The study compares the rules the app runs (`PORTED`) with the ones it ran before.
///   truthfulHover  false: closing sets `hovered = false`, so the controller's next
///                  pointer check reads a resting pointer as an arrival
///   handoffsWait   false: only the voice download waits; sign-in and System Settings
///                  keep the card open over them
export const PORTED = Object.freeze({ truthfulHover: true, handoffsWait: true });
export const BEFORE = Object.freeze({ truthfulHover: false, handoffsWait: false });

/// IslandLiveActivity(id:title:symbol:kind:). The title is the VoiceOver label and the tooltip.
export const activity = (id, title, symbol, kind) => Object.freeze({ id, title, symbol, kind });
export const VOICE_SETUP = activity('voice-setup', 'Preparing voice', 'speaker.wave.2', 'voiceSetup');
const handOff = (step, title) => activity(`setup:${step}`, title, 'wait.cursor', 'waitingForUser');
export const SIGN_IN = handOff('think', 'Finish signing in');
/// A question the person put away: Oko waits for them to come back to it.
export const PUT_AWAY = activity('setup:later', 'Finish setup', 'wait.cursor', 'waitingForUser');
/// The Touch page is named as on macOS 26. The app names it after the macOS it runs on, and from
/// 27.3 on says “Add Oko to …”, because its request no longer lists it (PrivacySettings.swift).
export const PERMISSIONS = Object.freeze({
  hear: handOff('hear', 'Turn on the microphone'),
  see: handOff('see', 'Turn on Screen Recording'),
  touch: handOff('touch', 'Turn on Accessibility'),
});

/// IslandSetupMode: .none, .required, or .waiting(IslandLiveActivity).
export const SETUP_NONE = Object.freeze({ kind: 'none' });
export const SETUP_REQUIRED = Object.freeze({ kind: 'required' });
export const waiting = (payload) => Object.freeze({ kind: 'waiting', activity: payload });
const isWaiting = (mode) => mode.kind === 'waiting';
const sameActivity = (a, b) => a.id === b.id && a.title === b.title && a.symbol === b.symbol && a.kind === b.kind;
const sameMode = (a, b) => a.kind === b.kind && (!isWaiting(a) || sameActivity(a.activity, b.activity));

/// What setup is waiting for, or null when it needs an answer in the card.
///   speak, while the voice downloads              → Preparing voice
///   think, while the browser sign-in is open      → Finish signing in
///   hear/see/touch, after Oko opened System
///   Settings for that permission and it is still missing → Turn on …
export function setupWait({ step, voiceActive, awaitingLogin, sentToSettings, missing }, rules = PORTED) {
  if (step === 'speak' && voiceActive) return VOICE_SETUP;
  if (!rules.handoffsWait) return null;
  if (step === 'think' && awaitingLogin) return SIGN_IN;
  if (PERMISSIONS[step] && sentToSettings && missing.has(step)) return PERMISSIONS[step];
  return null;
}
/// The one value the host sends to the island, from `syncSetupSurface()`.
export function setupMode(setup, rules = PORTED) {
  if (setup.step === 'complete') return SETUP_NONE;
  const wait = setupWait(setup, rules);
  return wait ? waiting(wait) : SETUP_REQUIRED;
}

export function initialState(displayKind = 'physicalNotch') {
  return {
    displayKind,                      // 'physicalNotch' | 'notchless'
    presentation: displayKind === 'physicalNotch' ? 'compact' : 'hidden',
    hovered: false,                   // the pointer is inside the measured region
    pinnedByShortcut: false,          // opened by a click or ⌃Space: open until put away
    setupMode: SETUP_NONE,
    setupPutAway: false,              // the person put the question away; .required only
    snapshotActivity: null,           // the agent's live activity, from its snapshot
    answerLine: null,
    generation: 0, dwellToken: null, exitToken: null, setupToken: null,
  };
}

/// Setup is folded into the notch: it waits on something, or its question was put away.
export const setupFolds = (s) => isWaiting(s.setupMode) || s.setupPutAway;
/// What a live turn shows comes first: a shortcut held during a put-away question still reads as listening.
export function liveActivity(s) {
  if (isWaiting(s.setupMode)) return s.setupMode.activity;
  return s.snapshotActivity ?? (s.setupPutAway ? PUT_AWAY : null);
}
const compactAnswerLine = (s) => (s.setupMode.kind === 'none' ? s.answerLine : null);
export function defaultPresentation(s) {
  if ((s.setupMode.kind === 'required' && !s.setupPutAway) || (isWaiting(s.setupMode) && s.setupToken != null)) return 'details';
  return setupFolds(s) || s.displayKind === 'physicalNotch' || liveActivity(s) || compactAnswerLine(s) ? 'compact' : 'hidden';
}

export function reduce(initial, input, { timing = TIMING, rules = PORTED } = {}) {
  const s = { ...initial };
  const effects = [];
  const token = () => (s.generation += 1);
  function scheduleExit() {
    s.exitToken = token();
    effects.push({ type: 'hoverCollapse', token: s.exitToken, after: timing.hoverExitGrace });
  }

  switch (input.type) {
    case 'setupChanged': {
      const mode = input.mode;
      if (sameMode(s.setupMode, mode)) break;
      // A new payload for the same wait moves nothing: no new explanation, no reopening.
      if (isWaiting(s.setupMode) && isWaiting(mode)) { s.setupMode = mode; break; }
      s.setupMode = mode; s.setupToken = null; s.pinnedByShortcut = false; s.setupPutAway = false;
      if (isWaiting(mode)) {
        s.presentation = 'details';
        s.setupToken = token();
        effects.push({ type: 'setupTuck', token: s.setupToken, after: timing.setupTuck });
      } else {
        s.presentation = mode.kind === 'required' || s.hovered ? 'details' : defaultPresentation(s);
      }
      break;
    }
    case 'setupTuckDeadlineReached':
      if (!isWaiting(s.setupMode) || s.setupToken !== input.token) break;
      s.setupToken = null;
      // The pointer owns an open surface. A timer may tuck it only after the
      // person leaves, using the usual exit grace.
      if (!s.hovered && s.exitToken == null && !s.pinnedByShortcut) s.presentation = defaultPresentation(s);
      break;
    case 'compactSelected':
      if (s.setupMode.kind !== 'none') {
        // Selecting setup (the folded notch, the open card, ⌃Space) makes its question the person's again.
        s.setupPutAway = false;
        s.presentation = 'details';
        // Opened without the pointer (VoiceOver, Switch Control): nothing will leave
        // to fold it, so it stays open until it is put away.
        if (isWaiting(s.setupMode) && !s.hovered) { s.pinnedByShortcut = true; s.setupToken = null; s.exitToken = null; }
      } else {
        effects.push({ type: 'hostAction', action: 'openConversation' });
      }
      break;
    case 'setupPutAway':
      // The cross or ⌃Space on the open card: it folds now, explanation or not. A pointer
      // resting on it must leave and come back before hover opens it again.
      if (s.setupMode.kind === 'none' || s.presentation !== 'details') break;
      s.dwellToken = null; s.exitToken = null; s.setupToken = null; s.pinnedByShortcut = false;
      if (s.setupMode.kind === 'required') s.setupPutAway = true;
      s.presentation = defaultPresentation(s);
      break;
    case 'toggleDetails':
      s.dwellToken = null; s.exitToken = null;
      if (s.presentation === 'details') {
        if (!rules.truthfulHover) s.hovered = false;
        s.pinnedByShortcut = false;
        s.presentation = defaultPresentation(s);
        if (s.presentation === 'hidden') s.hovered = false; // nothing left under the pointer
      } else {
        s.pinnedByShortcut = true;
        s.presentation = 'details';
      }
      break;
    case 'expandDetails':
      s.dwellToken = null; s.exitToken = null;
      s.pinnedByShortcut = true;
      s.presentation = 'details';
      break;
    case 'collapseDetails':
      s.dwellToken = null; s.exitToken = null;
      if (!rules.truthfulHover) s.hovered = false;
      s.pinnedByShortcut = false;
      if (s.presentation === 'details') s.presentation = defaultPresentation(s);
      if (s.presentation === 'hidden') s.hovered = false; // nothing left under the pointer
      break;
    case 'pointerEntered':
      if (s.presentation === 'hidden' || s.hovered) break;
      s.hovered = true; s.exitToken = null;
      // A setup card held open for a press without the pointer is the pointer's
      // again once the pointer arrives: leaving folds it.
      if (setupFolds(s)) s.pinnedByShortcut = false;
      s.dwellToken = token();
      effects.push({ type: 'hoverExpansion', token: s.dwellToken, after: timing.hoverDwell });
      break;
    case 'pointerExited':
      if (!s.hovered) break;
      s.hovered = false; s.dwellToken = null;
      if (!(s.pinnedByShortcut && s.presentation === 'details')) scheduleExit();
      break;
    case 'hoverDwellDeadlineReached':
      if (!s.hovered || s.presentation === 'hidden' || s.dwellToken !== input.token) break;
      s.dwellToken = null; s.presentation = 'details';
      break;
    case 'hoverGraceDeadlineReached':
      if (s.hovered || s.exitToken !== input.token) break;
      s.exitToken = null;
      if (s.pinnedByShortcut && s.presentation === 'details') break;
      s.presentation = defaultPresentation(s); // with no notification to return to, both Swift branches end here
      break;
    case 'snapshotChanged': // the two snapshot fields this study uses; the real snapshot carries the whole turn
      s.snapshotActivity = input.activity ?? null; s.answerLine = input.answerLine ?? null;
      if (s.presentation === 'compact' || s.presentation === 'hidden') s.presentation = defaultPresentation(s);
      break;
    case 'displayChanged':
      s.displayKind = input.kind;
      if (s.presentation === 'hidden' || s.presentation === 'compact') s.presentation = defaultPresentation(s);
      break;
    default:
      throw new Error(`Unknown input ${input.type}`);
  }
  return { state: s, effects };
}
