// Who holds the notch, playable. handoff-core.js decides whether the notch is open;
// this file plays everything around it, the way the app does:
//
//   pointer, clicks, keys ──→ controller ──→ reduce() ──→ IslandViewState ──→ render, timers
//                                 ↑                              │
//   setup host ── setupMode() ────┘          re-check the pointer ┘  (right after a change the
//   (NotchOnboarding)                                                 measured frame is still the
//                                                                     old size, as in the app)
//
// Everything on the desktop except the notch is a stand-in for macOS or the browser.
import { LiveMark } from '../brand/mark.js';
import { icon } from '../icons/icons.js';
import { initialState, reduce, liveActivity, activity, setupMode, PORTED, BEFORE, SETUP_NONE } from './handoff-core.js';

const $ = (id) => document.getElementById(id);
const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
const button = (label, cls, run) => { const b = el('button', cls, label); b.type = 'button'; b.addEventListener('click', run); return b; };
const screen = $('screen'), isle = $('isle'), shell = $('shell'), card = $('card'), inner = $('inner'), sys = $('sys'), win = $('win');
const lip = $('lip'), glyph = $('glyph'), caption = $('caption'), hint = $('try'), log = $('log');

const mark = new LiveMark($('stage'), { seed: 5 }), eyes = mark.eyes;

// --- the controller: IslandController's part ------------------------------------------
let rules = PORTED;
let island = initialState('physicalNotch');
let running = true;                   // false while Oko is quit
let pointer = null;                   // the last pointer position, in client coordinates
const timers = new Map();             // token → { id, name, at, after }
const DEADLINE = { hoverExpansion: 'hoverDwellDeadlineReached', hoverCollapse: 'hoverGraceDeadlineReached', setupTuck: 'setupTuckDeadlineReached' };
const TIMER = { hoverExpansion: 'dwell', hoverCollapse: 'exit', setupTuck: 'tuck' };

function dispatch(input) {
  if (!running) return;
  const before = island;
  const { state, effects } = reduce(island, input, { rules });
  island = state;
  for (const effect of effects) {
    if (effect.type === 'hostAction') { queueMicrotask(openConversation); continue; }
    const id = setTimeout(() => { timers.delete(effect.token); dispatch({ type: DEADLINE[effect.type], token: effect.token }); }, effect.after);
    timers.set(effect.token, { id, name: TIMER[effect.type], at: performance.now(), after: effect.after });
  }
  // A deadline whose token the state no longer holds would be ignored: cancel it.
  const live = [island.dwellToken, island.exitToken, island.setupToken];
  for (const [token, timer] of timers) if (!live.includes(token)) { clearTimeout(timer.id); timers.delete(token); }
  record(input, before, effects);
  render();
  reconcile();
}

/// reconcilePointer(): the pointer against the measured frame, with the eight-point
/// corridor while open. Read right after a change, the frame is still the old size,
/// so a pointer on a closing card still reads as inside it.
function reconcile() {
  if (!running) return;
  const inside = pointer != null && island.presentation !== 'hidden' && within(pointer, island.presentation === 'details' ? 8 : 0);
  if (inside !== island.hovered) dispatch({ type: inside ? 'pointerEntered' : 'pointerExited' });
}
function within(point, pad) {
  const r = shell.getBoundingClientRect();
  return point.x >= r.left - pad && point.x <= r.right + pad && point.y >= r.top - pad && point.y <= r.bottom + pad;
}

addEventListener('pointermove', (event) => { pointer = { x: event.clientX, y: event.clientY }; reconcile(); watch(event); });
document.addEventListener('mouseout', (event) => { if (!event.relatedTarget) { pointer = null; reconcile(); eyes.clearPointer(); } });
addEventListener('scroll', () => reconcile(), { passive: true });
shell.addEventListener('click', (event) => {
  if (island.presentation === 'details' || event.target.closest('button')) return;
  dispatch({ type: 'compactSelected' });
});
// A click in a peeked, put-away card makes its question the person's again. The cross's
// own press lands here first, then puts the card away.
shell.addEventListener('pointerdown', () => {
  if (running && island.presentation === 'details' && island.setupPutAway) dispatch({ type: 'compactSelected' });
});
// A click anywhere else on the Mac. The controller collapses on it outside setup only.
screen.addEventListener('pointerdown', (event) => {
  if (!running || island.presentation !== 'details' || within({ x: event.clientX, y: event.clientY }, 0)) return;
  if (island.setupMode.kind === 'none') dispatch({ type: 'collapseDetails' });
});
addEventListener('keydown', (event) => {
  if (event.key === 'Escape') dispatch({ type: 'collapseDetails' });
  else if (event.ctrlKey && event.code === 'Space') { event.preventDefault(); shortcut(); }
});
$('toggle').addEventListener('click', () => shortcut());
/// ⌃Space as the app wires it: during setup it puts the card away, or brings it back.
function shortcut() {
  if (scene === 'setup') dispatch({ type: island.presentation === 'details' ? 'setupPutAway' : 'compactSelected' });
  else dispatch({ type: 'toggleDetails' });
}
$('escape').addEventListener('click', () => dispatch({ type: 'collapseDetails' }));

/// The eyes watch the pointer while it is over the stand-in desktop.
function watch(event) {
  const box = screen.getBoundingClientRect();
  if (event.clientY > box.bottom + 24 || event.clientX < box.left - 24 || event.clientX > box.right + 24) { eyes.clearPointer(); return; }
  eyes.setPointer(((event.clientX - box.left) / box.width - 0.5) * 2, ((event.clientY - box.top) / box.height) * 1.5 - 0.15);
}

// --- the surface -------------------------------------------------------------------------
const SIGNALS = { warn: 'attention', bad: 'failure' };
let cardTone = null;
function render() {
  const now = running ? liveActivity(island) : null;
  const open = running && island.presentation === 'details';
  isle.dataset.state = open ? 'open' : !running || island.presentation === 'hidden' || !now ? 'bare' : 'peek';
  // The right shoulder's glyph: the pointer while Oko waits for you, the speaker for the voice.
  const symbol = now?.kind === 'waitingForUser' ? 'pointer' : now?.kind === 'voiceSetup' ? 'speak' : null;
  if (symbol) {
    isle.dataset.glyph = symbol;
    if (glyph.dataset.i !== symbol) { glyph.innerHTML = icon(symbol, symbol === 'pointer'); glyph.dataset.i = symbol; }
  } else delete isle.dataset.glyph;
  shell.title = open ? '' : now?.title ?? '';   // .help(activity.title)
  shell.setAttribute('aria-label', open ? 'Oko' : now?.title ?? 'Oko');
  eyes.setSignal(open && SIGNALS[cardTone] ? SIGNALS[cardTone] : now?.kind === 'waitingForUser' ? 'attention' : null);
  inspect();
}
const fit = () => isle.style.setProperty('--inner', `${inner.offsetHeight}px`);
addEventListener('resize', fit);
document.fonts?.ready.then(fit);

/// The card's words. What the card says belongs to setup; whether it shows belongs to the island.
function say(text, { sub, actions = [], tone } = {}) {
  const keep = card.contains(document.activeElement);
  card.replaceChildren(el('p', 'say', text));
  if (sub) card.append(el('p', 'sub', sub));
  if (actions.length) {
    const row = el('div', 'actions');
    for (const action of actions) row.append(button(action.label, action.kind ?? 'soft', action.run));
    card.append(row);
  }
  cardTone = tone ?? null; fit(); render();
  if (keep) card.querySelector('button')?.focus();
}

// --- the inspector -------------------------------------------------------------------------
const FIELDS = [
  ['presentation', (s) => `.${s.presentation}`],
  ['hovered', (s) => String(s.hovered)],
  ['pinnedByShortcut', (s) => String(s.pinnedByShortcut)],
  ['setupMode', (s) => modeName(s.setupMode)],
  ['setupPutAway', (s) => String(s.setupPutAway)],
  ['liveActivity', (s) => activityName(liveActivity(s))],
];
const modeName = (mode) => (mode.kind === 'waiting' ? `.waiting(.${mode.activity.kind})` : `.${mode.kind}`);
const activityName = (a) => (a ? `.${a.kind} “${a.title}”` : 'nil');
const ms = (n) => (n >= 1000 ? `${n / 1000} s` : `${n} ms`);
const cells = FIELDS.map(([name]) => { const dd = el('dd'); $('fields').append(el('dt', '', name), dd); return dd; });
const shown = [];
function inspect() {
  FIELDS.forEach(([, read], i) => {
    const value = running ? read(island) : '—';
    if (shown[i] === value) return;
    const cell = cells[i];
    cell.textContent = value; cell.removeAttribute('data-changed'); void cell.offsetWidth;
    if (shown[i] != null) cell.setAttribute('data-changed', '');
    shown[i] = value;
  });
  const now = performance.now();
  $('timers').replaceChildren(...[...timers].map(([token, timer]) => {
    const row = el('div', 'timer'), bar = el('i');
    bar.style.setProperty('--after', `${timer.after}ms`); bar.style.setProperty('--delay', `${-(now - timer.at)}ms`);
    row.append(el('span', '', `${timer.name} #${token}`), bar, el('span', '', ms(timer.after)));
    return row;
  }));
}
function inputName(input) {
  switch (input.type) {
    case 'setupChanged': return `.setupChanged(${modeName(input.mode)})`;
    case 'snapshotChanged': return `.snapshotChanged(${input.activity ? `.${input.activity.kind}` : 'nothing waiting'})`;
    case 'displayChanged': return `.displayChanged(.${input.kind})`;
    default: return input.token != null ? `.${input.type}(#${input.token})` : `.${input.type}`;
  }
}
function record(input, before, effects) {
  const changes = [];
  for (const [name, read] of FIELDS) { const value = read(island); if (read(before) !== value) changes.push(`${name} ${value}`); }
  for (const effect of effects) changes.push(effect.type === 'hostAction' ? `host .${effect.action}` : `${TIMER[effect.type]} ${ms(effect.after)}`);
  const row = el('li');
  row.append(el('b', '', inputName(input)), el('span', '', changes.join(' · ') || 'no change'));
  if (!changes.length) row.dataset.quiet = '';
  log.prepend(row);
  while (log.childElementCount > 14) log.lastElementChild.remove();
}
function note(text) {
  const row = el('li'); row.dataset.quiet = ''; row.append(el('span', '', text));
  log.prepend(row);
}

// --- the setup host: NotchOnboarding and AppCoordinator's part ----------------------------
const SENSES = ['think', 'speak', 'hear', 'see', 'touch'];
const STEPS = [...SENSES, 'awake'];
const PERMISSION_IDS = ['hear', 'see', 'touch'];
const LABEL = { think: 'Think', speak: 'Speak', hear: 'Hear', see: 'See', touch: 'Touch', awake: 'Awake' };
const WORD = { closed: 'not yet', now: 'now', open: 'awake', skipped: 'skipped' };
let scene = 'setup', chatKind = 'rest';
const setup = {
  step: 'think', voiceActive: false, awaitingLogin: false, sentToSettings: false,
  missing: new Set(),     // what Oko's own checks read
  switchedOn: new Set(),  // what the stand-in System Settings shows
  senses: {},
};
// Timers belong to the step that set them: entering another step drops them.
let run = 0;
const later = (ms, fn) => { const mine = run; setTimeout(() => { if (mine === run) fn(); }, ms); };

const modeKey = (mode) => (mode.kind === 'waiting' ? `waiting:${mode.activity.id}` : mode.kind);
/// syncSetupSurface(): the one writer. It tells the island what setup is waiting for.
function syncSetupSurface() {
  const mode = scene === 'setup' ? setupMode(setup, rules) : SETUP_NONE;
  if (modeKey(mode) !== modeKey(island.setupMode)) dispatch({ type: 'setupChanged', mode });
}

/// The one-second check NotchOnboarding owns from opening System Settings until the
/// switch is on. It belongs to setup, not to the card's view, so it runs while folded.
let poll = 0;
function watchPermissions() { clearInterval(poll); poll = setInterval(refreshPrerequisites, 1000); }
function refreshPrerequisites() {
  // macOS applies the microphone and Accessibility at once, Screen Recording after Oko reopens.
  for (const id of ['hear', 'touch']) if (setup.switchedOn.has(id)) setup.missing.delete(id);
  const id = setup.step;
  if (!setup.sentToSettings || !PERMISSION_IDS.includes(id) || setup.missing.has(id)) return;
  setup.sentToSettings = false; clearInterval(poll);
  RESULT[id]();
  syncSetupSurface(); // the wait is over: .required opens the card with the answer
}

// Five lids, one for each sense.
const lidState = (id) => (['open', 'skipped'].includes(setup.senses[id]) ? setup.senses[id] : id === setup.step ? 'now' : 'closed');
const lids = Object.fromEntries(SENSES.map((id) => {
  const lid = el('span', 'sense'); lid.setAttribute('role', 'listitem');
  lid.addEventListener('pointerenter', () => { caption.textContent = `${LABEL[id]} · ${WORD[lidState(id)]}`; });
  lid.addEventListener('pointerleave', paint);
  $('senses').append(lid);
  return [id, lid];
}));
function paint() {
  for (const id of SENSES) {
    const is = lidState(id);
    lids[id].dataset.is = is; lids[id].setAttribute('aria-label', `${LABEL[id]}: ${WORD[is]}`);
  }
  caption.textContent = SENSES.includes(setup.step) ? LABEL[setup.step] : '';
}
const have = (id) => setup.senses[id] === 'open';
const got = (id) => { if (have(id)) return; setup.senses[id] = 'open'; paint(); eyes.poke(); };
const next = (step) => ({ label: 'Next', kind: 'solid', run: () => enterStep(step) });
const skip = (id, step) => () => { setup.senses[id] = 'skipped'; setup.sentToSettings = false; clearInterval(poll); enterStep(step); };

// The voice download: a line of light along the bottom lip. `got` is what the network has
// reported (0…1); `p` is what the line shows, following it on a critically damped spring.
const fresh = (done = false) => ({ got: +done, p: done * 100, v: 0, is: done ? 'done' : 'idle' });
let dl = fresh(), feed = 0, frame = 0, last = 0, line = null;
const downloading = () => dl.is === 'running' || dl.is === 'warming';
const left = () => (dl.is === 'warming' ? 'Warming up its voice.' : dl.got < 0.3 ? 'A few minutes to go.' : dl.got < 0.72 ? 'About a minute to go.' : 'Almost there.');
function download() {
  clearTimeout(feed); dl.is = 'running';
  const report = () => {
    dl.got = Math.min(1, dl.got + 0.03 + Math.random() * 0.06);
    if (dl.got < 1) feed = setTimeout(report, 300 + Math.random() * 700);
    else { dl.is = 'warming'; dl.warm = performance.now(); feed = setTimeout(voiceArrived, 2000); }
    paintDownload();
  };
  feed = setTimeout(report, 400);
  paintDownload();
}
const stopFeed = () => clearTimeout(feed);
function draw(now) {
  const dt = Math.max(0, (now - last) / 1000 || 0); last = now;
  const goal = dl.is === 'done' ? 100 : dl.is === 'warming' ? 90 + 9 * (1 - Math.exp((dl.warm - now) / 1500)) : dl.got * 90;
  // Critically damped, solved exactly, so a slow or skipped frame lands where a fast one would.
  const stiff = 2.4, off = dl.p - goal, push = dl.v + stiff * off, fade = Math.exp(-stiff * dt);
  dl.p = goal + (off + push * dt) * fade; dl.v = (dl.v - push * stiff * dt) * fade;
  lip.style.setProperty('--p', dl.p.toFixed(2));
  frame = downloading() || Math.abs(goal - dl.p) > 0.02 ? requestAnimationFrame(draw) : 0;
}
function paintDownload() {
  lip.dataset.is = dl.is;
  if (line?.isConnected && downloading()) line.textContent = `${left()} Oko opens when it is ready.`;
  if (!frame) { last = performance.now(); frame = requestAnimationFrame(draw); }
}
function voiceArrived() {
  setup.voiceActive = false; dl.is = 'done'; paintDownload(); got('speak');
  if (scene === 'setup' && setup.step === 'speak') voiceReady();
  syncSetupSurface();
}

// --- stand-ins for macOS and the browser ---------------------------------------------------
const APP_ICON = '<svg class="appicon" viewBox="0 0 32 32" aria-hidden="true"><rect width="32" height="32" rx="7.5"/><rect x="9.2" y="9" width="5" height="14" rx="2.5" fill="#F4F3EE"/><rect x="17.8" y="9" width="5" height="14" rx="2.5" fill="#F4F3EE"/></svg>';
function system(node, note = 'Stand-in for macOS') {
  sys.replaceChildren(node, el('p', 'sys__note', note));
  sys.hidden = false; sys.style.animation = 'none'; void sys.offsetWidth; sys.style.animation = '';
}
const closeSystem = () => { sys.hidden = true; sys.replaceChildren(); };
/// The one-time permission alert, in the middle of the screen.
function ask(title, text, allow, deny) {
  const box = el('div', 'alert'); box.setAttribute('role', 'alertdialog'); box.setAttribute('aria-label', title);
  box.innerHTML = APP_ICON;
  const row = el('div');
  row.append(button('Don’t Allow', '', deny), button('Allow', '', allow));
  box.append(el('h4', '', title), el('p', '', text), row);
  system(box);
}
const PANES = {
  hear: ['Microphone', 'Allow the apps below to access your microphone.'],
  see: ['Screen & System Audio Recording', 'Allow the apps below to record the contents of your screen and audio.'],
  touch: ['Accessibility', 'Allow the apps below to control your computer.'],
};
/// A Privacy & Security pane with Oko's switch in it.
function pane(id) {
  const [name, text] = PANES[id];
  const box = el('div', 'pane');
  box.innerHTML = `<div class="pane__bar"><i></i><i></i><i></i><span><em>Privacy &amp; Security ›</em> ${name}</span></div>`;
  const body = el('div', 'pane__body'), row = el('div', 'pane__row');
  row.innerHTML = APP_ICON;
  const toggle = button('', 'toggle', () => {
    if (toggle.getAttribute('aria-checked') === 'true') return;
    toggle.setAttribute('aria-checked', 'true'); setup.switchedOn.add(id);
    if (id === 'see') body.append(reopenSheet());
  });
  toggle.setAttribute('role', 'switch'); toggle.setAttribute('aria-checked', String(setup.switchedOn.has(id))); toggle.setAttribute('aria-label', `Oko, ${name}`);
  row.append(el('span', '', 'Oko'), toggle);
  body.append(el('p', '', text), row); box.append(body);
  system(box);
}
function reopenSheet() {
  const sheet = el('div', 'pane__sheet'), row = el('div');
  row.append(button('Later', '', () => sheet.remove()), button('Quit & Reopen', 'dark', () => { closeSystem(); quit(); }));
  sheet.append(el('p', '', '“Oko” may not be able to record the contents of your screen until it is quit.'), row);
  return sheet;
}
function browser() {
  const box = el('div', 'pane');
  box.innerHTML = '<div class="pane__bar"><i></i><i></i><i></i><span>Sign in with ChatGPT</span></div>';
  const body = el('div', 'pane__body'), row = el('div', 'pane__go');
  row.append(button('Close the window', '', () => { closeSystem(); explain('closedBrowser'); }), button('Finish sign-in', 'dark', signedIn));
  body.append(el('p', '', 'The ChatGPT sign-in page. Oko never sees your password: the browser tells it only that you signed in.'), row);
  box.append(body);
  system(box, 'Stand-in for your browser');
}

/// Quit & Reopen, and the menu bar's Quit. A new process starts with a new island; setup
/// reads the permissions again (Screen Recording now applies) and picks up at the same step.
function quit() {
  run++; clearInterval(poll); stopFeed();
  const voice = setup.voiceActive;
  for (const timer of timers.values()) clearTimeout(timer.id);
  timers.clear();
  running = false; closeSystem(); mark.sleep(); render();
  note('Oko quit');
  later(1300, () => {
    island = initialState(displayKind()); running = true;
    note('Oko reopened: a new IslandViewState');
    mark.release();
    setup.sentToSettings = false; setup.awaitingLogin = false; // resetTransient()
    for (const id of setup.switchedOn) setup.missing.delete(id);
    if (voice) download();
    enterStep(setup.step);
  });
}
/// The cross is Later: the host's put-away. The island folds the card; setup keeps its place.
$('x').addEventListener('click', () => { dispatch({ type: 'setupPutAway' }); explain('later'); });

// --- the setup steps: what the card says ----------------------------------------------------
const STEP = {
  think() {
    if (have('think')) return signedInCard();
    if (setup.awaitingLogin) return waitingForSignIn();
    say('First, a mind.', { sub: 'Oko thinks with your ChatGPT account. It has no account of its own, so there is nothing new to sign up for.',
      actions: [{ label: 'Sign in with ChatGPT', kind: 'solid', run: signIn }] });
  },
  speak() {
    if (dl.is === 'done') return voiceReady();
    if (downloading()) return gettingVoice();
    if (dl.is === 'paused') return pausedCard();
    say('Next, words.', { sub: 'Oko listens and speaks with a voice that lives on this Mac, so what you say stays here. It takes one download, a few minutes on Wi-Fi.',
      actions: [{ label: 'Give Oko a voice', kind: 'solid', run: startVoice }] });
  },
  hear() {
    if (!setup.missing.has('hear')) return heard();
    if (setup.sentToSettings) return turnOn('hear');
    say('Oko can’t hear you yet.', { sub: 'macOS will ask once. Oko listens only while you hold its keys.',
      actions: [{ label: 'Let Oko hear', kind: 'solid', run: askMicrophone }, { label: 'Not now', kind: 'quiet', run: skip('hear', 'see') }] });
  },
  see() {
    if (!setup.missing.has('see')) return seen();
    if (setup.sentToSettings) return turnOn('see');
    say('Oko sees only its own notch.', { sub: 'With Screen Recording, it looks at your whole screen when you ask by voice, and sends the picture with your question.',
      actions: [{ label: 'Open System Settings', kind: 'solid', run: () => openSettings('see') }, { label: 'Not now', kind: 'quiet', run: skip('see', 'touch') }] });
  },
  touch() {
    if (!setup.missing.has('touch')) return touched();
    if (setup.sentToSettings) return turnOn('touch');
    say(have('see') ? 'Oko can see, but it can’t touch.' : 'Oko can’t touch anything yet.', { sub: 'To read what you select and to write where your cursor is, it needs Accessibility.',
      actions: [{ label: 'Open System Settings', kind: 'solid', run: () => openSettings('touch') }, { label: 'Not now', kind: 'quiet', run: skip('touch', 'awake') }] });
  },
  awake() {
    const missing = SENSES.filter((id) => !have(id)).map((id) => LABEL[id]);
    say('Your Mac, awake.', { sub: missing.length ? `Not set up: ${missing.join(', ')}. Oko asks again the first time it needs one.` : 'Oko rests in the notch. Hold ⌘ and ⌥ whenever you want it.',
      actions: [{ label: 'Done', kind: 'solid', run: () => { eyes.blink({ hold: 60 }); enterChat('rest'); } }] });
  },
};

function signIn() {
  setup.awaitingLogin = true; // AccountStore sets it once the browser has opened
  waitingForSignIn(); browser(); explain('signIn');
  syncSetupSurface();
}
function waitingForSignIn() {
  say('Finish signing in, in your browser.', { sub: 'Oko opens here again as soon as the browser says you are in.',
    actions: [{ label: 'Open the page again', run: browser }, { label: 'Cancel', kind: 'quiet', run: () => { setup.awaitingLogin = false; enterStep('think'); } }] });
}
/// The browser's push to AccountStore: the wait is over.
function signedIn() {
  setup.awaitingLogin = false; closeSystem(); got('think'); signedInCard();
  syncSetupSurface();
}
const signedInCard = () => say('Signed in as Maya.', { sub: 'Oko can think now.', actions: [next('speak')] });

function startVoice() { setup.voiceActive = true; download(); gettingVoice(); syncSetupSurface(); }
function gettingVoice() {
  say('Getting its voice.', { sub: `${left()} Oko opens when it is ready.`, actions: [{ label: 'Pause', kind: 'quiet', run: pauseVoice }] });
  line = card.querySelector('.sub');
}
function pauseVoice() { stopFeed(); dl.is = 'paused'; setup.voiceActive = false; paintDownload(); pausedCard(); syncSetupSurface(); }
const pausedCard = () => say('Paused.', { sub: 'Everything so far is kept.', actions: [{ label: 'Resume', kind: 'solid', run: startVoice }] });
const voiceReady = () => say('Oko has a voice.', { sub: 'It lives on this Mac. What you say is turned into words here.', actions: [next('hear')] });

function askMicrophone() {
  say('macOS is asking for the microphone.', { sub: 'Choose Allow to let Oko hear you.' });
  ask('“Oko” would like to access the microphone.', 'Oko listens only while you hold its keys. Your voice becomes text on this Mac.', () => {
    closeSystem(); setup.switchedOn.add('hear'); setup.missing.delete('hear'); heard();
  }, () => {
    closeSystem(); eyes.playBit('doubt');
    say('Oko can’t hear you.', { tone: 'warn', sub: 'The microphone was not allowed. You can still type to Oko, or turn it on in System Settings.',
      actions: [{ label: 'Open System Settings', kind: 'solid', run: () => openSettings('hear') }, { label: 'Not now', kind: 'quiet', run: skip('hear', 'see') }] });
  });
}

/// openSetupSettings(_:): System Settings opens, and setup now waits for that switch.
function openSettings(id) {
  setup.sentToSettings = true;
  turnOn(id); pane(id); watchPermissions(); explain('settings');
  syncSetupSurface();
}
function turnOn(id) {
  say('Turn on Oko in the list.', { sub: id === 'see' ? 'If macOS asks, choose Quit & Reopen. Setup picks up here.' : 'Oko opens here again the moment you do.',
    actions: [{ label: 'Open System Settings again', kind: 'quiet', run: () => pane(id) }] });
}
function heard() { got('hear'); say('Oko can hear you.', { sub: 'What you say becomes text on this Mac.', actions: [next('see')] }); }
function seen() {
  got('see'); win.setAttribute('data-seen', ''); later(2600, () => win.removeAttribute('data-seen'));
  say('I see Preview: “Lease agreement.pdf”.', { sub: 'That is the window in front. Oko looks only when you ask.', actions: [next('touch')] });
}
function touched() { got('touch'); say('Oko can touch.', { sub: 'It can read what you select and write where your cursor is.', actions: [next('awake')] }); }
const RESULT = { hear: heard, see: seen, touch: touched };

function enterStep(step) {
  run++; scene = 'setup'; setup.step = step;
  closeSystem(); win.removeAttribute('data-seen'); eyes.setState('idle');
  inner.dataset.scene = isle.dataset.scene = 'setup';
  STEP[step]();
  paint(); press(); explain();
  syncSetupSurface();
}

// --- after setup: the conversation --------------------------------------------------------
const GUIDED = activity('turn-2:wait', 'Click Control Centre', 'wait.cursor', 'waitingForUser');
function setActivity(next) {
  if ((island.snapshotActivity?.id ?? null) !== (next?.id ?? null)) dispatch({ type: 'snapshotChanged', activity: next });
}
function enterChat(kind) {
  run++; clearInterval(poll); closeSystem();
  scene = 'chat'; chatKind = kind; setup.step = 'complete';
  inner.dataset.scene = isle.dataset.scene = 'chat';
  chatCard();
  syncSetupSurface(); // .none: the everyday rules
  screen.toggleAttribute('data-guided', kind === 'guided');
  setActivity(kind === 'guided' ? GUIDED : null);
  press(); explain();
}
function chatCard() {
  const thread = el('div', 'thread');
  const msg = (who, text) => el('p', `msg msg--${who}`, text);
  thread.append(msg('you', 'What does clause 7.3 mean?'), msg('oko', 'The tenant covers claims that come from their own use of the place, unless the landlord was negligent.'));
  if (chatKind === 'guided') thread.append(msg('you', 'Turn on Do Not Disturb.'), msg('oko', 'Click Control Centre in the menu bar, top right. I’ll take it from there.'));
  card.replaceChildren(thread, el('div', 'composer', 'Ask Oko anything'));
  cardTone = null; fit(); render();
}
/// The host's answer to .openConversation.
function openConversation() { dispatch({ type: 'expandDetails' }); }
$('cc').addEventListener('click', () => {
  if (scene !== 'chat' || island.snapshotActivity?.id !== GUIDED.id) return;
  // The step happened. Finished work is silent: the waiting face just goes.
  screen.removeAttribute('data-guided');
  setActivity(null); explain('guidedDone');
});

// --- the study's own controls --------------------------------------------------------------
const HINTS = {
  think: 'Click <b>Sign in with ChatGPT</b>. The card says what to do, folds into the notch while the browser is open, and comes back when you finish.',
  speak: 'Click <b>Give Oko a voice</b>. The card explains the download, then folds to the line. Point at the notch to peek.',
  hear: 'Choose <b>Don’t Allow</b> in the alert, then <b>Open System Settings</b> and turn Oko on.',
  see: 'Click <b>Open System Settings</b>, turn Oko on, then choose <b>Quit &amp; Reopen</b>. Screen Recording applies after Oko reopens.',
  touch: 'Click <b>Open System Settings</b> and turn Oko on. Oko notices within a second, even while its card is folded.',
  awake: '<b>Done</b> hands the notch back to the everyday rules.',
  later: 'Put away. Point at the notch to peek; it folds again when you leave. Click it or press <b>⌃Space</b> to bring the question back.',
  rest: 'Point at the notch until it opens, then press <b>Esc</b> without moving the pointer. It stays closed until you leave and come back.',
  guided: 'Oko waits for you to click Control Centre in the menu bar: amber eyes and the pointer glyph. It never opens by itself.',
  signIn: 'The card shows for 2.6 seconds, then folds. <b>Finish sign-in</b> brings it back.',
  closedBrowser: 'Closing the window tells Oko nothing, so it keeps waiting. Point at the notch to open the page again or cancel.',
  settings: 'The card shows for 2.6 seconds, then folds. Turn Oko on in the stand-in.',
  guidedDone: 'Done. Finished work is silent: the waiting face just goes.',
};
const BEFORE_HINTS = {
  signIn: 'Before, the card stayed open over the browser until you finished.',
  settings: 'Before, the card stayed open over System Settings until the switch was on.',
  rest: 'Point at the notch until it opens, then press <b>Esc</b> without moving the pointer. Before, it opened again 150 ms later.',
};
function explain(key = scene === 'chat' ? chatKind : setup.step) {
  hint.innerHTML = (rules === BEFORE && BEFORE_HINTS[key]) || HINTS[key] || '';
}

const displayKind = () => (screen.dataset.notch === 'no' ? 'notchless' : 'physicalNotch');
/// Arrive at a step as a person would: earlier senses awake, later ones not yet.
function jump(step) {
  run++; clearInterval(poll); stopFeed(); closeSystem();
  const at = STEPS.indexOf(step);
  setup.awaitingLogin = false; setup.sentToSettings = false; setup.voiceActive = false;
  setup.switchedOn = new Set(PERMISSION_IDS.filter((id) => STEPS.indexOf(id) < at));
  setup.missing = new Set(PERMISSION_IDS.filter((id) => STEPS.indexOf(id) >= at));
  for (const id of SENSES) setup.senses[id] = STEPS.indexOf(id) < at ? 'open' : 'closed';
  dl = fresh(at > STEPS.indexOf('speak')); line = null; paintDownload();
  screen.removeAttribute('data-guided');
  scene = 'setup';
  setActivity(null);
  enterStep(step);
}
function setRules(value) {
  rules = value;
  note(value === BEFORE ? 'Compare: before the port' : 'Compare: ported');
  if (scene === 'chat') enterChat(chatKind); else jump(setup.step);
}

const stepButtons = STEPS.map((step) => { const b = button(LABEL[step], '', () => jump(step)); b.dataset.step = step; $('steps').append(b); return b; });
const chatButtons = [['rest', 'At rest'], ['guided', 'Guided step']].map(([kind, label]) => {
  const b = button(label, '', () => enterChat(kind)); b.dataset.kind = kind; $('chat').append(b); return b;
});
const compareButtons = [[PORTED, 'Ported'], [BEFORE, 'Before']].map(([value, label]) => {
  const b = button(label, '', () => setRules(value)); b.rules = value; $('compare').append(b); return b;
});
function press() {
  for (const b of stepButtons) b.setAttribute('aria-pressed', String(scene === 'setup' && b.dataset.step === setup.step));
  for (const b of chatButtons) b.setAttribute('aria-pressed', String(scene === 'chat' && b.dataset.kind === chatKind));
  for (const b of compareButtons) b.setAttribute('aria-pressed', String(b.rules === rules));
}
for (const [id, label] of [['notchless', 'Mac without a notch'], ['reduced', 'Reduce Motion']]) {
  const b = button(label, '', () => {
    const on = b.getAttribute('aria-pressed') !== 'true';
    b.setAttribute('aria-pressed', String(on));
    if (id === 'notchless') {
      screen.dataset.notch = on ? 'no' : 'yes';
      dispatch({ type: 'displayChanged', kind: displayKind() });
      fit();
    } else {
      screen.toggleAttribute('data-reduced', on);
      eyes.setReducedMotion(on || matchMedia('(prefers-reduced-motion: reduce)').matches);
    }
  });
  b.setAttribute('aria-pressed', 'false'); $('cases').append(b);
}

jump('think');
