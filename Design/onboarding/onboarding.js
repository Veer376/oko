// First run, as a playable study. Oko wakes up one sense at a time: think,
// speak, hear, see, touch. Everything Oko shows is in the notch; the alert,
// the settings pane and the browser are stand-ins for what macOS shows.
import { LiveMark } from '../brand/mark.js';

const $ = (id) => document.getElementById(id);
const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
const button = (label, cls, run) => { const b = el('button', cls, label); b.type = 'button'; b.addEventListener('click', run); return b; };
const screen = $('screen'), isle = $('isle'), card = $('card'), inner = $('inner'), sys = $('sys'), win = $('win'), doc = $('doc');
const lip = $('lip'), whisper = $('whisper'), caption = $('caption');

const mark = new LiveMark($('stage'), { seed: 5 }), eyes = mark.eyes;

const STEPS = ['wake', 'think', 'speak', 'hear', 'see', 'touch', 'keys', 'rest'];
const LABEL = { wake: 'Wake', think: 'Think', speak: 'Speak', hear: 'Hear', see: 'See', touch: 'Touch', keys: 'Keys', rest: 'Awake' };
const SENSES = ['think', 'speak', 'hear', 'see', 'touch'];
const WORD = { closed: 'not yet', now: 'now', open: 'awake', skipped: 'skipped' };
const CASES = [['refused', 'Key is refused'], ['plan', 'Plan can’t run Oko'], ['stall', 'Download stops at 41%'], ['granted', 'Permissions already allowed'], ['nonotch', 'Mac without a notch'], ['byhand', 'macOS 27.3'], ['intel', 'Intel Mac']];
const fresh = (done = false) => ({ got: +done, p: done * 100, v: 0, is: done ? 'done' : 'idle', stalled: false, quiet: false });
const S = { step: 'wake', sense: {}, cases: new Set(), dl: fresh() };

// The ways in, the fastest first. A key is pasted into the card; ChatGPT signs in through the browser.
const KEYS = { claude: { name: 'Claude', company: 'Anthropic' }, openai: { name: 'OpenAI', company: 'OpenAI' } };
const WAYS = [
  { label: 'Claude key', why: 'Paid by use', pill: 'Fastest', run: () => keyCard('claude') },
  { label: 'ChatGPT', why: 'Uses your plan', run: () => signIn() },
  { label: 'OpenAI key', why: 'Paid by use', run: () => keyCard('openai') },
];

// Timers belong to the step that set them: entering another step drops them.
let run = 0;
const later = (ms, fn) => { const mine = run; setTimeout(() => { if (mine === run) fn(); }, ms); };

// --- the notch -----------------------------------------------------------------
const shape = (state) => { isle.dataset.state = state; };
const fit = () => isle.style.setProperty('--inner', `${inner.offsetHeight}px`);
addEventListener('resize', fit);
document.fonts?.ready.then(fit);

const SIGNALS = { warn: 'attention', bad: 'failure' };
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
  eyes.setSignal(SIGNALS[tone] ?? null); // the eyes carry the signal themselves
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

// --- the download: a line of light along the bottom lip ---------------------------
// `got` is what the network has reported (0…1) and arrives in uneven bursts.
// `p` is what the line shows: it follows `got` on a critically damped spring, so
// it never jumps and never runs ahead. The last tenth is the models warming up.
// No sizes and no percentages: the line says how far, the card says roughly how long.
let feed, frame = 0, last = 0, line = null, away;
const active = () => S.dl.is === 'running' || S.dl.is === 'warming';
const left = () => S.dl.is === 'warming' ? 'Warming up its voice.' : S.dl.got < 0.3 ? 'A few minutes to go.' : S.dl.got < 0.72 ? 'About a minute to go.' : 'Almost there.';
function download() {
  clearTimeout(feed); S.dl.is = 'running';
  const report = () => {
    S.dl.got = Math.min(1, S.dl.got + 0.012 + Math.random() * 0.05);
    if (S.cases.has('stall') && !S.dl.stalled && S.dl.got >= 0.41) { S.dl.got = 0.41; S.dl.stalled = true; stop('dropped'); return; }
    if (S.dl.got < 1) feed = setTimeout(report, 250 + Math.random() * 900);
    else { S.dl.is = 'warming'; S.dl.warm = performance.now(); feed = setTimeout(ready, 3400); }
    paintDownload();
  };
  feed = setTimeout(report, 400);
  paintDownload();
}
function draw(now) {
  const dl = S.dl, dt = Math.max(0, (now - last) / 1000 || 0); last = now;
  const goal = dl.is === 'done' ? 100 : dl.is === 'warming' ? 90 + 9 * (1 - Math.exp((dl.warm - now) / 1500)) : dl.got * 90;
  // Critically damped, solved exactly, so a slow or skipped frame lands where a fast one would.
  const stiff = 2.4, off = dl.p - goal, push = dl.v + stiff * off, fade = Math.exp(-stiff * dt);
  dl.p = goal + (off + push * dt) * fade; dl.v = (dl.v - push * stiff * dt) * fade;
  lip.style.setProperty('--p', dl.p.toFixed(2));
  frame = active() || Math.abs(goal - dl.p) > 0.02 ? requestAnimationFrame(draw) : 0;
}
function paintDownload() {
  lip.dataset.is = S.dl.is;
  if (line?.isConnected && active()) line.textContent = `${left()} Oko opens when it is ready.`;
  if (!frame) { last = performance.now(); frame = requestAnimationFrame(draw); }
}

/// While the voice downloads the notch tucks away. Only the line stays; pointing at it opens the card.
function progress(title = 'Getting its voice.') {
  clearTimeout(away);
  say(title, { sub: `${left()} Oko opens when it is ready.`, actions: [{ label: 'Pause', kind: 'quiet', run: () => stop('paused') }] });
  line = card.querySelector('.sub');
}
function tuck() {
  if (!active() || S.step !== 'speak') return;
  if (!S.dl.quiet) tell('You can go back to your work. Oko opens when its voice is ready.', 5200);
  S.dl.quiet = true; shape('peek'); isle.tabIndex = 0; isle.setAttribute('aria-label', 'Voice download. Open for details.');
}
const untuck = () => { S.dl.quiet = false; clearTimeout(away); isle.removeAttribute('tabindex'); isle.removeAttribute('aria-label'); };
function start() { download(); progress(); later(2600, tuck); }
function stop(why) {
  clearTimeout(feed); untuck(); S.dl.is = why; paintDownload();
  if (why === 'dropped') eyes.playBit('doubt');
  say(why === 'dropped' ? 'The download stopped.' : 'Paused.', { tone: why === 'dropped' ? 'warn' : null,
    sub: why === 'dropped' ? 'The connection dropped. Everything so far is kept, so it carries on from here.' : 'Everything so far is kept.',
    actions: [{ label: 'Resume', kind: 'solid', run: start }] });
}
function ready() {
  untuck(); S.dl.is = 'done'; paintDownload(); got('speak');
  const all = S.cases.has('granted');
  if (all) { for (const id of ['hear', 'see', 'touch']) S.sense[id] = 'open'; paint(); }
  say('Oko has a voice.', { sub: all ? 'The microphone, Screen Recording and Accessibility are already allowed on this Mac, so there is nothing left to grant.' : 'It lives on this Mac. What you say is turned into words here.',
    actions: [next(all ? 'keys' : 'hear')] });
}
isle.addEventListener('pointerenter', () => { if (S.dl.quiet && active()) progress(); });
isle.addEventListener('pointerleave', () => { if (S.dl.quiet && active()) away = setTimeout(tuck, 700); });
isle.addEventListener('focusin', () => { if (S.dl.quiet && active() && isle.dataset.state !== 'open') progress(); });
isle.addEventListener('focusout', (event) => { if (S.dl.quiet && active() && !isle.contains(event.relatedTarget)) away = setTimeout(tuck, 700); });

// --- stand-ins for macOS and the browser ------------------------------------------
const APP_ICON = '<svg class="appicon" viewBox="0 0 32 32" aria-hidden="true"><rect width="32" height="32" rx="7.5"/><rect x="9.2" y="9" width="5" height="14" rx="2.5" fill="#F4F3EE"/><rect x="17.8" y="9" width="5" height="14" rx="2.5" fill="#F4F3EE"/></svg>';
function system(node, note = 'Stand-in for macOS') {
  sys.replaceChildren(node, el('p', 'sys__note', note));
  sys.hidden = false; sys.style.animation = 'none'; void sys.offsetWidth; sys.style.animation = '';
}
const closeSystem = () => { sys.hidden = true; sys.replaceChildren(); delete sys.dataset.by; $('steps273')?.remove(); };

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
/// From macOS 27.3 on, asking no longer puts Oko on the list: the person adds it, through a file
/// picker, a choice, five warnings and Touch ID. The card folds as in every other wait, and the
/// steps stand in a small panel at the side until macOS reports the access on.
///
///   Settings page ── + ── picker ── Add ──┬─ Touch: Override ── warnings ── Touch ID ── on
///                                         └─ See: Quit & Reopen ── on
const BY_HAND = {
  see: { title: 'Add Oko to the top list', note: 'Is Oko in the list already? Just turn it on.',
    steps: ['Press + under the top list. macOS may ask for your password.', 'Choose Oko, then press Add.', 'Choose Quit & Reopen.', 'Keep System Settings open until Oko is back, about 3 seconds.'] },
  touch: { title: 'Add Oko to the list', note: 'Choose Apps instead limits Oko to the apps you pick.',
    steps: ['Press + under the list.', 'Choose Oko, then press Add.', 'Choose Override System Protections.', 'Read each warning and press OK, then Allow at the bottom.', 'Confirm with Touch ID or your password.'] },
};
function stepsBeside(id) {
  const { title, steps, note } = BY_HAND[id], box = el('aside', 'steps273'), list = el('ol');
  box.id = 'steps273'; box.setAttribute('aria-label', 'Steps in System Settings');
  for (const step of steps) list.append(el('li', '', step));
  const close = button('', 'steps273__x', () => box.remove());
  close.setAttribute('aria-label', 'Hide the steps'); close.innerHTML = '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="M2.5 2.5l7 7m0-7l-7 7"/></svg>';
  box.append(close, el('h4', '', title), list, el('p', '', note)); screen.append(box);
}
function addByHand(id, name, text, done) {
  const page = (title, body, ...buttons) => {
    const box = el('div', 'pane'), inside = el('div', 'pane__body'), row = el('div', 'pane__go');
    box.append(el('div', 'pane__bar')); box.firstChild.innerHTML = `<i></i><i></i><i></i><span>${title}</span>`;
    row.append(...buttons); inside.append(...body, row); box.append(inside); system(box); sys.dataset.by = 'hand';
  };
  const row = (label, ...rest) => { const r = el('div', 'pane__row'); r.append(el('span', '', label), ...rest); return r; };
  const list = () => page(`<em>Privacy &amp; Security ›</em> ${name}`, [el('p', '', text), row('Another app')], button('+', 'plus', picker));
  const picker = () => page('Applications', [row('Mail'), row('Oko'), row('Preview')], button('Cancel', '', list), button('Add', 'dark', id === 'touch' ? choose : added));
  const choose = () => page('Choose Apps', [el('p', '', 'Choose which apps “Oko” can control.')], button('Override System Protections', '', warnings), button('Choose Apps…', 'dark', touchID));
  const warnings = () => {
    const allow = button('Allow System & App Protection Override', '', touchID); allow.disabled = true;
    const rows = ['Read, Change, Delete, and Export All Your Data', 'View Hidden and Recently Deleted Photos', 'View History and Browse As You on Websites', 'Control Your Mac, Apps, and Settings', 'Read and Monitor Everything'].map((line) => {
      const ok = button('OK', '', () => { ok.disabled = true; allow.disabled = rows.some((r) => !r.querySelector('button').disabled); });
      return row(line, ok);
    });
    page('Your Mac will not be able to protect your data from “Oko”.', rows, allow, button('Cancel', '', list));
  };
  const touchID = () => page('System Settings', [el('p', '', 'Touch ID or enter your password to allow this.')], button('Modify Settings', 'dark', done));
  const added = () => page(`<em>Privacy &amp; Security ›</em> ${name}`, [row('Another app'), row('Oko'), el('p', '', '“Oko” may not be able to record the contents of your screen until it is quit.')], button('Later', '', list), button('Quit & Reopen', 'dark', done));
  list(); stepsBeside(id);
  later(2600, () => { shape('peek'); eyes.setSignal('attention'); });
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
  const going = active(); clearTimeout(feed); untuck(); lip.dataset.is = 'idle'; // a quit app shows nothing
  closeSystem(); shape('bare');
  later(1300, () => {
    mark.sleep(); shape('peek');
    later(350, () => mark.release());
    later(1000, () => { if (going) download(); then(); });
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
    clearTimeout(feed); untuck(); S.dl = fresh(); paintDownload();
    seeing = false; shape('bare'); card.replaceChildren(); mark.sleep();
    if (S.cases.has('intel')) {
      later(500, () => shape('peek'));
      later(900, () => mark.release());
      later(1500, () => {
        eyes.setState('failing');
        say('Oko needs a Mac with Apple silicon.', { tone: 'bad', sub: 'This Mac has an Intel chip, so Oko can’t run on it. Nothing was installed.',
          actions: [{ label: 'Quit Oko', kind: 'solid', run: () => { run++; shape('bare'); } }] });
      });
      return;
    }
    // Dark, closed, wakes, looks around, sees you, says its name.
    later(500, () => shape('peek'));
    later(1100, () => eyes.act('wake')); // it looks each way and finds you on its own
    later(3250, () => { seeing = true; });
    later(3900, () => { mark.spell(true); hello(false); });
    later(5500, () => { mark.spell(false); mark.release(); });
  },
  think() {
    S.sense.think = 'now';
    const ways = el('div', 'ways');
    for (const way of WAYS) {
      const tile = button('', way.pill ? 'way best' : 'way', way.run);
      tile.append(el('b', '', way.label), el('span', '', way.why));
      if (way.pill) tile.append(el('i', 'pill', way.pill));
      ways.append(tile);
    }
    say('First, a mind.', { sub: 'Choose what Oko thinks with. You can add the others later in Settings.', extra: ways });
  },
  speak() {
    if (S.dl.is === 'done') { enter('hear'); return; }
    S.sense.speak = 'now';
    if (active()) { progress('Still getting its voice.'); later(2600, tuck); return; }
    if (S.dl.is !== 'idle') { stop(S.dl.is); return; }
    say('Next, words.', { sub: 'Oko listens and speaks with a voice that lives on this Mac, so what you say stays here. It takes one download, a few minutes on Wi-Fi.',
      actions: [{ label: 'Give Oko a voice', kind: 'solid', run: start }] });
  },
  hear() {
    S.sense.hear = 'now';
    say('Oko can’t hear you yet.', { sub: 'macOS will ask once. Oko listens only while you hold its keys, or after you tap them.',
      actions: [{ label: 'Let Oko hear', kind: 'solid', run: askMicrophone }, { label: 'Not now', kind: 'quiet', run: skip('hear', 'see') }] });
  },
  see() {
    S.sense.see = 'now';
    say('Oko sees only its own notch.', { sub: 'With Screen Recording, it looks at your whole screen when you ask by voice, and sends the picture with your question.',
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
    const missing = SENSES.filter((id) => !have(id)).map((id) => LABEL[id]);
    say('Your Mac, awake.', { sub: missing.length ? `Not set up: ${missing.join(', ')}. Oko asks again the first time it needs one, and Settings has “Set up again”.` : 'Oko rests in the notch. Hold ⌘ and ⌥ whenever you want it.',
      actions: [{ label: 'Done', kind: 'solid', run: () => {
        run++; shape('peek'); eyes.blink({ hold: 60 }); tell('Hold ⌘ ⌥ to wake Oko', 4200);
        later(3000, () => shape('bare'));
      } }] });
  },
};

function hello(listed) {
  const needs = el('dl', 'needs');
  for (const [name, why] of [['Think', 'A Claude key, your ChatGPT account or an OpenAI key.'], ['Speak', 'Two voice models, about 770 MB, kept on this Mac.'], ['Hear', 'The microphone, only while you hold its keys.'], ['See', 'Screen Recording, to look at the window you ask about.'], ['Touch', 'Accessibility, to read a selection and write at your cursor.']]) needs.append(el('dt', '', name), el('dd', '', why));
  say(`This is Oko. It lives ${S.cases.has('nonotch') ? 'up here' : 'in your notch'}.`, { sub: listed ? null : 'It wakes up one sense at a time. About two minutes, and you can skip any of them.', extra: listed ? needs : el('p', 'sub', 'It can run commands on your Mac without asking first.'),
    actions: [next('think', 'Wake Oko'), ...(listed ? [] : [{ label: 'What will it ask for?', kind: 'quiet', run: () => hello(true) }])] });
}

/// A key goes into the card itself. Getting one means leaving: the card folds away and a click brings it back.
function keyCard(id, note) {
  const { name, company } = KEYS[id], row = el('div', 'keyrow'), field = el('input');
  Object.assign(field, { type: 'password', placeholder: `Paste your ${name} key`, autocomplete: 'off', spellcheck: false });
  field.setAttribute('aria-label', `${name} key`);
  const use = button('Use this key', 'solid', () => checkKey(id)); use.disabled = true;
  field.addEventListener('input', () => { use.disabled = !field.value.trim(); });
  field.addEventListener('keydown', (event) => { if (event.key === 'Enter' && field.value.trim()) checkKey(id); });
  row.append(field, use);
  say(`Paste your ${name} key.`, { tone: note ? 'warn' : null, extra: row,
    sub: note ?? `It stays in a file on this Mac and goes only to ${company}. They bill you for what you use.`,
    actions: [{ label: 'Where do I get one?', kind: 'quiet', run: () => keysPage(id) }, { label: 'Back', kind: 'quiet', run: () => enter('think') }] });
  field.focus();
}
function keysPage(id) {
  const { name } = KEYS[id];
  shape('peek'); eyes.setSignal('attention'); tell('Oko waits in the notch. Click it when you have your key.', 5200);
  const box = el('div', 'pane'), body = el('div', 'pane__body'), row = el('div', 'pane__go');
  box.innerHTML = `<div class="pane__bar"><i></i><i></i><i></i><span>${name} · API keys</span></div>`;
  row.append(button('Copy the key and go back', 'dark', () => { closeSystem(); keyCard(id); }));
  body.append(el('p', '', `The page where ${KEYS[id].company} makes a key for you opens here.`), row); box.append(body);
  system(box, 'Stand-in for your browser');
}
function checkKey(id) {
  const { name } = KEYS[id];
  eyes.setState('loading'); say('Checking the key…', { sub: `Oko asks ${KEYS[id].company} whether it works. This is free.` });
  later(1200, () => {
    eyes.setState('idle');
    if (S.cases.has('refused')) { eyes.playBit('doubt'); keyCard(id, `${name} didn’t accept this key. Copy it again.`); return; }
    got('think'); say(`${name} is connected.`, { sub: 'Oko can think now.' }); later(1700, () => enter('speak'));
  });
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
    closeSystem(); eyes.playBit('doubt');
    say('Oko can’t hear you.', { tone: 'warn', sub: 'The microphone was not allowed. You can still type to Oko, and allow it later in System Settings.',
      actions: [{ label: 'Open System Settings', run: () => { say('Turn on Oko in the list.', { sub: 'Oko is watching for the switch.' }); pane('Microphone', 'Allow the apps below to access your microphone.', () => later(500, heardYou)); } },
        { label: 'Type instead', kind: 'quiet', run: skip('hear', 'see') }] });
  });
}
function heardYou() {
  closeSystem(); got('hear'); eyes.setState('listening');
  const heard = el('p', 'heard'), sentence = 'Hello Oko, can you hear me?';
  const result = () => say(`I heard: “${sentence}”`, { sub: 'That became text on this Mac. Nothing was sent anywhere.', actions: [next('see')] });
  say('Say something.', { sub: 'This study has no microphone, so the button speaks for you.', extra: heard,
    actions: [{ label: 'Say “Hello, Oko”', run: (event) => { event.currentTarget.disabled = true; stream(heard, sentence, () => later(500, () => { eyes.setState('idle'); result(); })); } }] });
}

function screenPane() {
  eyes.look(0, 0.9, false);
  if (S.cases.has('byhand')) {
    say('Add Oko to Screen Recording.', { sub: 'The steps stay at the side of the screen.', tone: 'warn' });
    addByHand('see', 'Screen & System Audio Recording', 'Allow the apps below to record the contents of your screen and audio.', seeAgain);
    return;
  }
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

/// Drawn as on macOS 26, and with **What if → macOS 27.3** as on 27.3, where the page has another
/// name and the person adds Oko to it (docs/ui/NOTCH_ONBOARDING.md, “The pages in System Settings”).
function touchPane() {
  eyes.look(0, 0.9, false);
  const allowed = () => later(600, () => {
    closeSystem(); got('touch');
    say('Select any text in the window below.', { sub: 'This shows Oko reading a selection. It works in any app.', actions: [{ label: 'Skip the test', kind: 'quiet', run: () => enter('keys') }] });
    reading = (text) => {
      reading = null; eyes.setTool('read'); eyes.setState('working'); later(1500, () => eyes.setState('idle'));
      say(`I read: “${text.length > 70 ? `${text.slice(0, 67)}…` : text}”`, { sub: 'That is how Oko knows what “this” means when you say “explain this”.', actions: [next('keys')] });
    };
  });
  if (S.cases.has('byhand')) {
    say('Add Oko to System & App Protection Override.', { sub: 'The steps stay at the side of the screen. Setup carries on here when it is on.', tone: 'warn' });
    addByHand('touch', 'System & App Protection Override', 'Apps that override system and app protections can fully control your Mac and apps.', allowed);
    return;
  }
  say('Turn on Oko in the list.', { sub: 'Oko is watching for the switch.' });
  pane('Accessibility', 'Allow the apps below to control your computer.', allowed);
}

function enter(step) {
  run++; S.step = step; talk = null; reading = null; line = null;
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
  clearTimeout(feed); untuck(); S.dl = fresh(voices);
  if (step !== 'wake') { seeing = true; mark.spell(false); mark.release(); }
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
/// Quit and reopen, as from the menu bar. Setup picks up at the same step, and a download carries on.
function quit() {
  const step = S.step;
  if (step === 'wake' || step === 'rest' || isle.dataset.state === 'bare') { jump(step); return; }
  run++; talk = null; reading = null;
  const going = active();
  reopen(() => going ? enter('speak') : say('Back where you left off.', { sub: `Next: ${LABEL[step]}.`, actions: [next(step, 'Continue')] }));
}
$('quit').addEventListener('click', quit);

jump('wake');
