// First run, as a playable study. Oko wakes up one sense at a time: think,
// speak, hear, see, touch. Everything Oko shows is in the notch; the alert,
// the settings pane and the browser are stand-ins for what macOS shows.
import { LiveMark } from '../brand/mark.js';

const $ = (id) => document.getElementById(id);
const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
const button = (label, cls, run) => { const b = el('button', cls, label); b.type = 'button'; b.addEventListener('click', run); return b; };
const screen = $('screen'), isle = $('isle'), card = $('card'), inner = $('inner'), sys = $('sys'), win = $('win'), doc = $('doc');
const lip = $('lip'), status = $('status'), whisper = $('whisper'), caption = $('caption');

const mark = new LiveMark($('stage'), { seed: 5 }), eyes = mark.eyes;

const STEPS = ['wake', 'think', 'speak', 'hear', 'see', 'touch', 'keys', 'rest'];
const LABEL = { wake: 'Wake', think: 'Think', speak: 'Speak', hear: 'Hear', see: 'See', touch: 'Touch', keys: 'Keys', rest: 'Awake' };
const SENSES = ['think', 'speak', 'hear', 'see', 'touch'];
const WORD = { closed: 'not yet', now: 'now', open: 'awake', skipped: 'skipped' };
const CASES = [['plan', 'Plan can’t run Oko'], ['stall', 'Download stops at 41%'], ['nonotch', 'Mac without a notch'], ['intel', 'Intel Mac']];
const S = { step: 'wake', sense: {}, cases: new Set(), dl: { p: 0, is: 'idle', stalled: false } };

// Timers belong to the step that set them: entering another step drops them.
let run = 0;
const later = (ms, fn) => { const mine = run; setTimeout(() => { if (mine === run) fn(); }, ms); };

// --- the notch -----------------------------------------------------------------
const shape = (state) => { isle.dataset.state = state; };
const fit = () => isle.style.setProperty('--inner', `${inner.offsetHeight}px`);
addEventListener('resize', fit);
document.fonts?.ready.then(fit);

/// One sentence, at most one more, and the answers as buttons.
function say(text, { sub, extra, actions = [], tone } = {}) {
  const keep = card.contains(document.activeElement);
  card.replaceChildren(el('p', 'say', text));
  if (sub) card.append(el('p', 'sub', sub));
  if (extra) card.append(extra);
  if (actions.length) {
    const row = el('div', 'actions');
    for (const action of actions) row.append(button(action.label, action.kind ?? 'soft', action.run));
    card.append(row);
  }
  if (tone) isle.dataset.tone = tone; else delete isle.dataset.tone;
  shape('open'); fit();
  if (keep) card.querySelector('button')?.focus();
}

let hush;
function tell(text, ms = 3200) {
  whisper.textContent = text; whisper.removeAttribute('data-hidden');
  clearTimeout(hush); hush = setTimeout(() => whisper.setAttribute('data-hidden', ''), ms);
}

// Five lids, one for each sense.
const lids = Object.fromEntries(SENSES.map((id) => {
  const lid = el('span', 'sense'); lid.setAttribute('role', 'listitem');
  lid.addEventListener('pointerenter', () => { caption.textContent = `${LABEL[id]} · ${WORD[S.sense[id] ?? 'closed']}`; });
  lid.addEventListener('pointerleave', paint);
  $('senses').append(lid);
  return [id, lid];
}));
function paint() {
  for (const id of SENSES) {
    const is = S.sense[id] ?? 'closed';
    lids[id].dataset.is = is; lids[id].setAttribute('aria-label', `${LABEL[id]}: ${WORD[is]}`);
  }
  caption.textContent = SENSES.includes(S.step) ? LABEL[S.step] : '';
}
const have = (id) => S.sense[id] === 'open';
const got = (id) => { S.sense[id] = 'open'; paint(); eyes.poke(); };
const skip = (id, next) => () => { S.sense[id] = 'skipped'; enter(next); };

// --- the download: a line along the bottom lip ----------------------------------
let ticking, onVoices = null;
function download() {
  clearInterval(ticking); S.dl.is = 'running'; paintDownload();
  ticking = setInterval(() => {
    S.dl.p = Math.min(100, S.dl.p + 1.1 + Math.random());
    if (S.cases.has('stall') && !S.dl.stalled && S.dl.p >= 41) { S.dl.p = 41; S.dl.stalled = true; S.dl.is = 'stopped'; clearInterval(ticking); eyes.idleGesture(); }
    if (S.dl.p >= 100) {
      S.dl.is = 'done'; clearInterval(ticking); S.sense.speak = 'open'; paint(); onVoices?.();
      setTimeout(() => { S.dl.told = true; paintDownload(); }, 2600); // say it once, then leave
    }
    paintDownload();
  }, 260);
}
function paintDownload() {
  const { p, is } = S.dl, whole = Math.floor(p);
  lip.style.setProperty('--p', p); lip.dataset.is = is;
  status.hidden = is === 'idle' || (is === 'done' && S.dl.told);
  status.disabled = is !== 'stopped'; status.toggleAttribute('data-act', is === 'stopped');
  status.textContent = { running: `Voices ${whole}%`, stopped: `Stopped at ${whole}% · Resume`, done: 'Voices ready' }[is] ?? '';
}
status.addEventListener('click', () => { if (S.dl.is === 'stopped') download(); });

// --- stand-ins for macOS and the browser ------------------------------------------
const APP_ICON = '<svg class="appicon" viewBox="0 0 32 32" aria-hidden="true"><rect width="32" height="32" rx="7.5"/><rect x="9.2" y="9" width="5" height="14" rx="2.5" fill="#F4F3EE"/><rect x="17.8" y="9" width="5" height="14" rx="2.5" fill="#F4F3EE"/></svg>';
function system(node, note = 'Stand-in for macOS') {
  sys.replaceChildren(node, el('p', 'sys__note', note));
  sys.hidden = false; sys.style.animation = 'none'; void sys.offsetWidth; sys.style.animation = '';
}
const closeSystem = () => { sys.hidden = true; sys.replaceChildren(); };

/// The one-time permission alert.
function ask(title, text, allow, deny) {
  const box = el('div', 'alert'); box.setAttribute('role', 'alertdialog'); box.setAttribute('aria-label', title);
  box.innerHTML = APP_ICON;
  const row = el('div');
  row.append(button('Don’t Allow', '', deny), button('Allow', '', allow));
  box.append(el('h4', '', title), el('p', '', text), row);
  system(box);
}
/// A Privacy & Security pane with Oko's switch in it. `done(body)` runs when it is turned on.
function pane(name, text, done) {
  const box = el('div', 'pane');
  box.innerHTML = `<div class="pane__bar"><i></i><i></i><i></i><span><em>Privacy &amp; Security ›</em> ${name}</span></div>`;
  const body = el('div', 'pane__body'), row = el('div', 'pane__row');
  row.innerHTML = APP_ICON;
  const toggle = button('', 'toggle', () => {
    if (toggle.getAttribute('aria-checked') === 'true') return;
    toggle.setAttribute('aria-checked', 'true'); done(body);
  });
  toggle.setAttribute('role', 'switch'); toggle.setAttribute('aria-checked', 'false'); toggle.setAttribute('aria-label', `Oko, ${name}`);
  row.append(el('span', '', 'Oko'), toggle);
  body.append(el('p', '', text), row); box.append(body);
  system(box);
}
function browser(finish, close) {
  const box = el('div', 'pane');
  box.innerHTML = '<div class="pane__bar"><i></i><i></i><i></i><span>Sign in with ChatGPT</span></div>';
  const body = el('div', 'pane__body'), row = el('div', 'pane__go');
  row.append(button('Close the window', '', close), button('Finish sign-in', 'dark', finish));
  body.append(el('p', '', 'The ChatGPT sign-in page opens here. Oko never sees your password: the browser tells it only that you signed in.'), row);
  box.append(body);
  system(box, 'Stand-in for your browser');
}

/// The app quits and comes back: the notch goes bare, then the eyes wake again.
function reopen(then) {
  const running = S.dl.is === 'running'; clearInterval(ticking);
  closeSystem(); shape('bare');
  later(1300, () => {
    mark.sleep(); shape('peek');
    later(350, () => mark.wake());
    later(1000, () => { mark.release(); if (running) download(); then(); });
  });
}

// --- words appearing as they are heard -------------------------------------------
function stream(into, sentence, done) {
  const words = sentence.split(' '); let i = 0;
  const timer = setInterval(() => {
    if (i >= words.length) { clearInterval(timer); done?.(); return; }
    into.append(el('span', '', (i ? ' ' : '') + words[i++]));
    fit();
  }, 230);
  return () => clearInterval(timer);
}

// The two keys. `talk` is set only while the Keys step is listening for them.
let talk = null;
addEventListener('keydown', (event) => { if (talk && event.metaKey && event.altKey) talk.press(); });
addEventListener('keyup', (event) => { if (talk && !(event.metaKey && event.altKey)) talk.release(); });
addEventListener('blur', () => talk?.release());

// The pointer, once Oko has noticed you.
let seeing = false;
screen.addEventListener('pointermove', (event) => {
  if (!seeing) return;
  const box = screen.getBoundingClientRect();
  eyes.setPointer(((event.clientX - box.left) / box.width - 0.5) * 2, ((event.clientY - box.top) / box.height) * 1.5 - 0.15);
});
screen.addEventListener('pointerleave', () => eyes.clearPointer());

// Reading a selection in the stand-in window.
let reading = null;
const selected = () => { const pick = getSelection(); return pick.rangeCount && doc.contains(pick.anchorNode) ? String(pick).replace(/\s+/g, ' ').trim() : ''; };
for (const type of ['pointerup', 'keyup']) doc.addEventListener(type, () => { const text = selected(); if (reading && text.length >= 3) reading(text); });

// --- the steps ---------------------------------------------------------------------
const next = (step, label = 'Next') => ({ label, kind: 'solid', run: () => enter(step) });

const FLOW = {
  wake() {
    for (const id of SENSES) S.sense[id] = 'closed';
    clearInterval(ticking); S.dl = { p: 0, is: 'idle', stalled: false }; paintDownload();
    seeing = false; shape('bare'); card.replaceChildren(); mark.sleep();
    if (S.cases.has('intel')) {
      later(500, () => shape('peek'));
      later(900, () => { mark.wake(); mark.release(); });
      later(1500, () => {
        eyes.setState('failing');
        say('Oko needs a Mac with Apple silicon.', { tone: 'bad', sub: 'This Mac has an Intel chip, so Oko can’t run on it. Nothing was installed.',
          actions: [{ label: 'Quit Oko', kind: 'solid', run: () => { run++; shape('bare'); } }] });
      });
      return;
    }
    // Dark, closed, wakes, looks around, sees you, says its name.
    later(500, () => shape('peek'));
    later(1100, () => mark.wake(true));
    later(1900, () => eyes.look(-0.7, 0, false));
    later(2350, () => eyes.look(0.7, -0.05, false));
    later(2850, () => { eyes.look(0, 0, false); eyes.G.fs.v += 0.45; seeing = true; });
    later(3500, () => { mark.spell(true); hello(false); });
    later(5100, () => { mark.spell(false); mark.release(); });
  },
  think() {
    S.sense.think = 'now';
    say('First, a mind.', { sub: 'Oko thinks with your ChatGPT account. It has no account of its own, so there is nothing new to sign up for.',
      actions: [{ label: 'Sign in with ChatGPT', kind: 'solid', run: signIn }] });
  },
  speak() {
    if (S.dl.is === 'done') { enter('hear'); return; }
    S.sense.speak = 'now';
    say('Next, words.', { sub: 'To understand speech and to speak, Oko downloads two voice models, about 770 MB. They stay on this Mac, and so does your voice.',
      actions: [{ label: S.dl.p ? 'Resume download' : 'Download', kind: 'solid', run: () => { download(); enter('hear'); } },
        { label: 'Not now, I’ll type', kind: 'quiet', run: () => { S.sense.speak = S.sense.hear = 'skipped'; enter('see'); } }] });
  },
  hear() {
    S.sense.hear = 'now';
    say('Oko can’t hear you yet.', { sub: 'macOS will ask once. Oko listens only while you hold its keys, or after you tap them.',
      actions: [{ label: 'Let Oko hear', kind: 'solid', run: askMicrophone }, { label: 'Not now', kind: 'quiet', run: skip('hear', 'see') }] });
  },
  see() {
    S.sense.see = 'now';
    say('Oko sees only its own notch.', { sub: 'To look at the window you ask about, it needs Screen Recording. It looks only when you ask, and what it sees goes to ChatGPT with your question.',
      actions: [{ label: 'Open System Settings', kind: 'solid', run: screenPane }, { label: 'Not now', kind: 'quiet', run: skip('see', 'touch') }] });
  },
  touch() {
    S.sense.touch = 'now';
    say(have('see') ? 'Oko can see, but it can’t touch.' : 'Oko can’t touch anything yet.', { sub: 'To read what you select and to write where your cursor is, it needs Accessibility.',
      actions: [{ label: 'Open System Settings', kind: 'solid', run: touchPane }, { label: 'Not now', kind: 'quiet', run: skip('touch', 'keys') }] });
  },
  keys() {
    if (!have('hear')) {
      say('Click the notch and type.', { sub: 'That is how you ask without a voice. To talk to Oko later, allow the microphone in Settings.', actions: [next('rest')] });
      return;
    }
    const heard = el('p', 'heard'), keys = el('div', 'keys'), box = el('div');
    const question = have('see') ? 'What is this window?' : 'Hello.';
    let held = false, stop = null;
    talk = {
      press() {
        if (held) return;
        held = true; heard.replaceChildren(); eyes.setState('listening');
        for (const key of keys.children) key.setAttribute('data-down', '');
        stop = stream(heard, question);
      },
      release() {
        if (!held) return;
        held = false; stop?.();
        for (const key of keys.children) key.removeAttribute('data-down');
        if (!heard.childElementCount) { eyes.setState('idle'); tell('That was a tap. Hold the keys while you talk.'); return; }
        heard.textContent = question; talk = null; eyes.setState('loading');
        later(1200, () => {
          eyes.setState('speaking'); later(2200, () => eyes.setState('idle'));
          say(have('see') ? 'It is a lease agreement. Clause 7.3 says the tenant covers claims that come from their own use of the place.' : 'Hello, Maya.',
            { sub: 'Hold, say it, let go. A quick tap keeps Oko listening until you tap again.', actions: [next('rest')] });
        });
      },
    };
    for (const [glyph, name] of [['⌘', 'command'], ['⌥', 'option']]) {
      const key = el('button', 'key'); key.type = 'button'; key.setAttribute('aria-label', `${name} key: hold to talk`);
      key.append(el('b', '', glyph), el('small', '', name));
      key.addEventListener('pointerdown', () => talk?.press());
      for (const type of ['pointerup', 'pointerleave', 'pointercancel']) key.addEventListener(type, () => talk?.release());
      key.addEventListener('keydown', (event) => { if (event.key === ' ' || event.key === 'Enter') talk?.press(); });
      key.addEventListener('keyup', (event) => { if (event.key === ' ' || event.key === 'Enter') talk?.release(); });
      keys.append(key);
    }
    box.append(keys, heard);
    say('Hold ⌘ and ⌥, and ask.', { sub: `Try: “${question}” Let go when you are done. The keys on your keyboard work here.`, extra: box });
  },
  rest() {
    const missing = SENSES.filter((id) => !have(id) && !(id === 'speak' && S.dl.is === 'running')).map((id) => LABEL[id]);
    paintDownload();
    say('Your Mac, awake.', { sub: missing.length ? `Not set up: ${missing.join(', ')}. Oko asks again the first time it needs one, and Settings has “Set up again”.` : 'Oko rests in the notch. Hold ⌘ and ⌥ whenever you want it.',
      actions: [{ label: 'Done', kind: 'solid', run: () => {
        run++; shape('peek'); eyes.blink({ hold: 60 }); tell('Hold ⌘ ⌥ to wake Oko', 4200);
        later(3000, () => shape('bare'));
      } }] });
  },
};

function hello(listed) {
  const needs = el('dl', 'needs');
  for (const [name, why] of [['Think', 'Your ChatGPT account. Oko has none of its own.'], ['Speak', 'Two voice models, about 770 MB, kept on this Mac.'], ['Hear', 'The microphone, only while you hold its keys.'], ['See', 'Screen Recording, to look at the window you ask about.'], ['Touch', 'Accessibility, to read a selection and write at your cursor.']]) needs.append(el('dt', '', name), el('dd', '', why));
  say(`This is Oko. It lives ${S.cases.has('nonotch') ? 'up here' : 'in your notch'}.`, { sub: listed ? null : 'It wakes up one sense at a time. About two minutes, and you can skip any of them.', extra: listed ? needs : null,
    actions: [next('think', 'Wake Oko'), ...(listed ? [] : [{ label: 'What will it ask for?', kind: 'quiet', run: () => hello(true) }])] });
}

function signIn() {
  eyes.setState('loading');
  say('Finish signing in, in your browser.', { sub: 'Oko is waiting here.', actions: [{ label: 'Cancel', kind: 'quiet', run: () => enter('think') }] });
  browser(() => {
    closeSystem();
    if (S.cases.has('plan')) {
      eyes.setState('failing');
      say('This ChatGPT plan can’t run Oko.', { tone: 'warn', sub: 'Nothing on your account was changed. Oko needs a plan that includes Codex.',
        actions: [{ label: 'Try another account', kind: 'solid', run: signIn }, { label: 'Which plans work?', kind: 'quiet', run: () => tell('Opens the plans page on okoagent.com.') }] });
      return;
    }
    eyes.setState('idle'); got('think');
    say('Signed in as Maya.', { sub: 'Oko can think now.' });
    later(1700, () => enter('speak'));
  }, () => {
    closeSystem(); eyes.setState('idle');
    say('The sign-in window was closed.', { sub: 'Nothing was changed.', actions: [{ label: 'Try again', kind: 'solid', run: signIn }] });
  });
}

function askMicrophone() {
  say('macOS is asking for the microphone.', { sub: 'Choose Allow to let Oko hear you.' });
  ask('“Oko” would like to access the microphone.', 'Oko listens only while you hold its keys or after you tap them. Your voice is turned into text on this Mac.', heardYou, () => {
    closeSystem(); eyes.idleGesture();
    say('Oko can’t hear you.', { tone: 'warn', sub: 'The microphone was not allowed. You can still type to Oko, and allow it later in System Settings.',
      actions: [{ label: 'Open System Settings', run: () => { say('Turn on Oko in the list.', { sub: 'Oko is watching for the switch.' }); pane('Microphone', 'Allow the apps below to access your microphone.', () => later(500, heardYou)); } },
        { label: 'Type instead', kind: 'quiet', run: skip('hear', 'see') }] });
  });
}
function heardYou() {
  closeSystem(); got('hear'); eyes.setState('listening');
  const heard = el('p', 'heard'), sentence = 'Hello Oko, can you hear me?';
  const result = () => {
    onVoices = null;
    if (S.dl.is === 'done') say(`I heard: “${sentence}”`, { sub: 'That became text on this Mac. Nothing was sent anywhere.', actions: [next('see')] });
    else {
      say('Oko hears your voice.', { sub: `It will understand the words when the voices finish downloading. ${S.dl.is === 'stopped' ? 'The download has stopped: resume it below.' : 'You can keep going.'}`, actions: [next('see')] });
      const mine = run; onVoices = () => { if (mine === run) result(); };
    }
  };
  say('Say something.', { sub: 'This study has no microphone, so the button speaks for you.', extra: heard,
    actions: [{ label: 'Say “Hello, Oko”', run: (event) => { event.currentTarget.disabled = true; stream(heard, sentence, () => later(500, () => { eyes.setState('idle'); result(); })); } }] });
}

function screenPane() {
  eyes.look(0, 0.9, false);
  say('Turn on Oko in the list.', { sub: 'System Settings is open below. Oko is watching for the switch.' });
  pane('Screen & System Audio Recording', 'Allow the apps below to record the contents of your screen and audio.', (body) => {
    eyes.poke();
    say('Switched on. macOS needs Oko to reopen once.', { sub: 'It comes back to this step.' });
    const sheet = el('div', 'pane__sheet'), row = el('div');
    row.append(button('Later', '', () => {
      closeSystem();
      say('Oko will see after it reopens.', { sub: 'You can keep going and reopen it at the end.',
        actions: [{ label: 'Reopen now', kind: 'solid', run: seeAgain }, { label: 'Keep going', kind: 'quiet', run: skip('see', 'touch') }] });
    }), button('Quit & Reopen', 'dark', seeAgain));
    sheet.append(el('p', '', '“Oko” may not be able to record the contents of your screen until it is quit.'), row);
    body.append(sheet);
  });
}
function seeAgain() {
  reopen(() => {
    got('see'); win.setAttribute('data-seen', ''); eyes.look(0.1, 0.9, false);
    say('I see Preview: “Lease agreement.pdf”.', { sub: 'That is the window in front. Oko looks only when you ask.', actions: [next('touch')] });
    later(2600, () => win.removeAttribute('data-seen'));
  });
}

function touchPane() {
  eyes.look(0, 0.9, false);
  say('Turn on Oko in the list.', { sub: 'Oko is watching for the switch.' });
  pane('Accessibility', 'Allow the apps below to control your computer.', () => later(600, () => {
    closeSystem(); got('touch');
    say('Select any text in the window below.', { sub: 'This shows Oko reading a selection. It works in any app.', actions: [{ label: 'Skip the test', kind: 'quiet', run: () => enter('keys') }] });
    reading = (text) => {
      reading = null; eyes.play('read'); later(1500, () => eyes.setState('idle'));
      say(`I read: “${text.length > 70 ? `${text.slice(0, 67)}…` : text}”`, { sub: 'That is how Oko knows what “this” means when you say “explain this”.', actions: [next('keys')] });
    };
  }));
}

function enter(step) {
  run++; S.step = step; talk = null; reading = null; onVoices = null;
  closeSystem(); win.removeAttribute('data-seen'); eyes.setState('idle');
  for (const b of $('steps').children) b.setAttribute('aria-pressed', String(b.dataset.step === step));
  FLOW[step]();
  paint(); paintDownload();
}

// --- the study's own controls --------------------------------------------------------
/// Arrive at a step as a person would: every earlier sense awake, every later one not yet.
function jump(step) {
  const at = STEPS.indexOf(step), voices = at > STEPS.indexOf('speak');
  for (const id of SENSES) S.sense[id] = STEPS.indexOf(id) < at ? 'open' : 'closed';
  clearInterval(ticking); S.dl = { p: voices ? 100 : 0, is: voices ? 'done' : 'idle', stalled: false, told: voices };
  if (step !== 'wake') { seeing = true; mark.spell(false); mark.wake(); mark.release(); }
  enter(step);
}
for (const step of STEPS) { const b = button(LABEL[step], '', () => jump(step)); b.dataset.step = step; $('steps').append(b); }
for (const [id, label] of CASES) {
  const b = button(label, '', () => {
    const on = !S.cases.has(id);
    if (on) S.cases.add(id); else S.cases.delete(id);
    b.setAttribute('aria-pressed', String(on));
    if (id === 'nonotch') { screen.dataset.notch = on ? 'no' : 'yes'; fit(); }
    if (id === 'intel') jump('wake');
  });
  b.setAttribute('aria-pressed', 'false'); $('cases').append(b);
}
$('again').addEventListener('click', () => jump('wake'));
$('quit').addEventListener('click', () => {
  const step = S.step;
  if (step === 'wake' || step === 'rest' || isle.dataset.state === 'bare') { jump(step); return; }
  run++; talk = null; reading = null;
  reopen(() => say('Back where you left off.', { sub: `Next: ${LABEL[step]}.${S.dl.is === 'running' ? ' The download kept its place.' : ''}`, actions: [next(step, 'Continue')] }));
});

jump('wake');
