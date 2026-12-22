// The site is run by one thing: the notch. It opens the page as a black
// curtain (the hello moment), shrinks into the notch and stays there, acts
// out the demonstrations on the page's windows, takes you where you ask,
// offers the sound of the recorded tutorials, and lowers the curtain again
// at the end. One pair of eyes does all of it.
import { LiveMark } from '../assets/brand/mark.js';
import { reduced } from '../assets/brand/shapes.js';
import { icon } from '../assets/icons/icons.js';
import { circle } from './pen.js';
import { setSound } from './tutorials.js';

const $ = (id) => document.getElementById(id);
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };

const root = document.documentElement, notch = $('notch'), face = $('face'), line = $('line'), body = $('notch-body'), end = $('end'), hint = $('hint');
const displayName = root.dataset.appName;
const mark = new LiveMark(face, { seed: 21, displayName }), eyes = mark.eyes;
const BAND = 34;

// --- the notch's three shapes ------------------------------------------------
let phase = 'hello';   // hello: the opening curtain · page: reading · final: the closing curtain
let asking = false;    // the "where to?" list is open

function shape(name, slow = false) {
  notch.style.setProperty('--t', slow ? '0.95s' : '0.5s');
  notch.dataset.state = name;
  face.setAttribute('aria-expanded', String(name === 'open'));
  body.inert = name !== 'open';
}
const fit = () => notch.style.setProperty('--open-h', `${BAND + body.offsetHeight}px`);
new ResizeObserver(fit).observe(body);
function open(...parts) { body.replaceChildren(...parts.filter(Boolean)); shape('open'); fit(); }
function rest() { asking = false; if (phase === 'page') shape('rest'); }

// Somebody left their email or took the install command with them.
for (const good of ['waitlist:joined', 'install:copied']) document.addEventListener(good, () => {
  if (phase !== 'page') return;
  stopDemo();
  rest();
  mark.spell(false);
  eyes.act('done');
});

// --- opening: the hello moment, then the black draws up into the notch --------
let stopHello = () => {}, leave = 0;
const skip = (event) => {
  if (event.type === 'keydown' && event.key === 'Tab') return;
  if (event.target instanceof Element && event.target.closest('#skip-intro')) return;
  retract();
};
const SKIPS = ['wheel', 'touchstart', 'keydown', 'pointerdown'];
$('skip-intro').addEventListener('click', () => {
  retract();
  document.querySelector('.hero__go .button').focus({ preventScroll: true });
});

function begin() {
  if (reduced.matches || scrollY > 40 || location.hash) { // arriving mid-page, or no motion wanted: no performance
    mark.spell(false, { instant: true });
    delete notch.dataset.dark;
    phase = 'page'; root.dataset.phase = 'page';
    shape('rest');
    return;
  }
  root.dataset.phase = 'hello';
  face.tabIndex = -1;
  document.querySelector('main').inert = true;
  document.querySelector('.site-footer').inert = true;
  stopHello = mark.hello('full', (step) => {
    if (step === 'appear') delete notch.dataset.dark;
    if (step === 'settle') delete line.dataset.hidden;
    if (step === 'release') leave = setTimeout(retract, 1300);
  });
  for (const type of SKIPS) addEventListener(type, skip, { passive: true });
}

function retract() {
  if (phase !== 'hello') return;
  const skipFocused = document.activeElement === $('skip-intro');
  phase = 'page';
  clearTimeout(leave); stopHello();
  for (const type of SKIPS) removeEventListener(type, skip);
  delete notch.dataset.dark;
  line.dataset.hidden = '';
  mark.release(); eyes.blink({ hold: 30 });
  mark.spell(false);
  shape('rest', true);
  root.dataset.phase = 'page';
  face.tabIndex = 0;
  document.querySelector('main').inert = false;
  document.querySelector('.site-footer').inert = false;
  if (skipFocused) document.querySelector('.hero__go .button').focus({ preventScroll: true });
  setTimeout(() => { if (phase === 'page' && scrollY < 200) delete hint.dataset.hidden; }, 1500);
  setTimeout(() => { hint.dataset.hidden = ''; }, 9000);
}
addEventListener('scroll', () => { hint.dataset.hidden = ''; }, { passive: true, once: true });

// --- closing: at the end the curtain comes down and the eyes spell the name ----
new IntersectionObserver(([entry]) => {
  if (phase === 'hello') return;
  if (entry.isIntersecting && phase === 'page') {
    stopDemo();
    phase = 'final';
    notch.dataset.final = ''; end.inert = false;
    shape('curtain', true);
    eyes.blink({ hold: 30 }); mark.spell(true);
    setTimeout(() => { if (phase === 'final') delete line.dataset.hidden; }, 800);
  } else if (!entry.isIntersecting && phase === 'final') {
    phase = 'page';
    delete notch.dataset.final; end.inert = true;
    line.dataset.hidden = '';
    eyes.blink({ hold: 30 }); mark.spell(false);
    shape('rest', true);
  }
}, { threshold: 0.5 }).observe($('end-space'));

// --- the eyes watch the pointer ----------------------------------------------
addEventListener('pointermove', (event) => {
  if (event.pointerType === 'touch') return;
  const box = face.getBoundingClientRect();
  eyes.setPointer(clamp((event.clientX - innerWidth / 2) / (innerWidth / 2), -1, 1) * 0.9,
    clamp((event.clientY - (box.top + box.height / 2)) / (innerHeight * 0.6), -1, 1));
}, { passive: true });
root.addEventListener('pointerleave', () => eyes.clearPointer());

// --- ask where to go -----------------------------------------------------------
const PLACES = [['Watch it work', '#watch'], ['Show me', '#show'], ['Guide me', '#guide'], ['Explain this', '#explain'], ['Write this', '#write'], ['Do this', '#do'], ['What leaves your Mac', '#privacy'],
  ['What you need', '#requirements'], ['Install', '#install'], ['Read the code on GitHub', 'https://github.com/Veer376/oko'], ['News by email', '#waitlist'], ['Contact', 'mailto:contact@withoko.com']];

function ask() {
  stopDemo();
  const input = el('input', 'n-input'), list = el('div', 'n-list');
  Object.assign(input, { type: 'text', placeholder: 'Where to?', autocomplete: 'off', spellcheck: false });
  input.setAttribute('aria-label', 'Where to? Type to filter, Enter to go');
  list.setAttribute('role', 'listbox');
  let found = [], active = 0;
  const draw = () => {
    const query = input.value.replace(/^\//, '').trim().toLowerCase();
    found = PLACES.filter(([name]) => name.toLowerCase().includes(query));
    active = clamp(active, 0, Math.max(0, found.length - 1));
    list.replaceChildren(...found.map(([name, href], index) => {
      const place = el('button', 'n-place', name);
      place.type = 'button'; place.setAttribute('role', 'option'); place.setAttribute('aria-selected', String(index === active));
      place.addEventListener('click', () => go(href));
      return place;
    }));
    if (!found.length) list.append(el('p', 'n-none', 'Nothing by that name.'));
    fit();
  };
  input.addEventListener('input', () => { active = 0; draw(); });
  input.addEventListener('keydown', (event) => {
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') { event.preventDefault(); active += event.key === 'ArrowDown' ? 1 : -1; draw(); }
    else if (event.key === 'Enter' && found[active]) { event.preventDefault(); go(found[active][1]); }
  });
  open(input, list);
  draw();
  asking = true;
  input.focus({ preventScroll: true });
}
function go(href) {
  rest();
  if (href[0] !== '#') { location.href = href; return; }
  document.querySelector(href).scrollIntoView({ behavior: reduced.matches ? 'auto' : 'smooth', block: 'start' });
}
face.addEventListener('click', () => { if (phase === 'page') asking ? rest() : ask(); });
addEventListener('keydown', (event) => {
  if (phase !== 'page') return;
  if (event.key === 'Escape' && asking) { rest(); face.focus(); }
  if (event.key === '/' && !event.metaKey && !event.ctrlKey && !(event.target instanceof HTMLInputElement)) { event.preventDefault(); ask(); }
});
addEventListener('pointerdown', (event) => { if (asking && !notch.contains(event.target)) rest(); });

// --- the demonstrations ----------------------------------------------------------
// Each is a short simulation acted out by the notch on a window of the page.
const CANCEL = Symbol('cancelled');
let token = null, playing = null;

const wait = (ms, t) => new Promise((done, cancel) => setTimeout(() => (t.cancelled ? cancel(CANCEL) : done()), reduced.matches ? 0 : ms));
async function type(target, text, t, perSecond = 26) {
  if (reduced.matches) { target.textContent = text; fit(); return; }
  target.textContent = '';
  for (const character of text) { target.textContent += character; fit(); await wait((1000 / perSecond) * (character === ' ' ? 1.7 : 1), t); }
}
const guard = (run) => () => run().catch((error) => { if (error !== CANCEL) throw error; });

// Window furnishings name their icon in the markup; the shared set draws it.
for (const spot of document.querySelectorAll('[data-icon]')) spot.innerHTML = icon(spot.dataset.icon);

const said = () => { const p = el('p', 'n-say'); p.innerHTML = icon('mic'); p.words = p.appendChild(el('span')); return p; };
const status = (text) => el('p', 'n-status', text);
const answer = (text) => el('p', 'n-answer', text);
const actions = (...list) => {
  const row = el('div', 'n-actions');
  for (const [label, run, primary] of list) { const b = el('button', primary ? 'is-primary' : '', label); b.type = 'button'; b.addEventListener('click', run); row.append(b); }
  return row;
};
/// The tool in hand picks how the eyes work.
const work = (tool) => { eyes.setTool(tool); eyes.setState('working'); };
/// The person speaks: the eyes listen while the words arrive.
async function hear(words, t) {
  eyes.setState('listening');
  const say = said();
  open(say);
  await type(say.words, words, t);
  await wait(480, t);
  return say;
}

const sel = $('sel'), draft = $('draft'), files = $('files'), folder = $('folder');
const shots = [...files.querySelectorAll('[data-shot]')], kept = [...files.querySelectorAll('.file:not([data-shot])')];
const DRAFT = {
  first: draft.textContent,
  kind: 'Hi Maya, hope the week is going well. Could you get the deck to me by Friday? Tell me if anything is in the way and I’ll help.',
  short: 'Hi Maya, could you send the deck by Friday? Happy to help if anything is blocking you.',
};
async function rewrite(text, t) {
  draft.dataset.out = '';
  await wait(260, t);
  draft.textContent = ''; delete draft.dataset.out;
  if (reduced.matches) { draft.textContent = text; return; }
  for (const character of text) { draft.textContent += character; await wait(character === ' ' ? 26 : 13, t); }
}

// The drawn answer is a recording of the app's canvas. The notch shows the words
// Oko says as the recording reaches them: [second of the recording, words].
const drawing = $('drawing');
const DRAWN = [
  [0.4, 'The rocket lifts off vertically to get clear of the launch pad.'],
  [3.5, 'Once the upper stage is moving fast enough to keep missing the ground as it falls, the engine shuts off and the spacecraft coasts in orbit.'],
];
/// Resolves when the video reaches `second` or ends, so the words stay with the picture even if it stalls.
const reach = (video, second, t) => new Promise((done, cancel) => {
  const check = () => {
    if (!t.cancelled && video.currentTime < second && !video.ended) return;
    video.removeEventListener('timeupdate', check);
    video.removeEventListener('ended', check);
    t.cancelled ? cancel(CANCEL) : done();
  };
  video.addEventListener('timeupdate', check);
  video.addEventListener('ended', check);
  check();
});

// The recorder behaves like an app whether or not Oko is guiding: a source can be
// selected and its properties opened.
const sources = [...document.querySelectorAll('.rec__row')], source = $('rec-source'), properties = $('rec-properties'), view = $('rec-view'), sheet = $('rec-sheet');
const NO_SOURCE = view.textContent;
for (const row of sources) {
  row.addEventListener('click', () => {
    for (const other of sources) other.classList.toggle('is-on', other === row);
    view.dataset.on = row.dataset.source;
    view.textContent = row.textContent.trim();
  });
}
properties.addEventListener('click', () => { delete sheet.dataset.hidden; });

/// One step of guidance: the pen circles a control, the eyes look down at it and
/// back at you, and nothing moves on until you click it.
let ring = null;
async function point(target, words, say, t) {
  const clicked = new Promise((done, cancel) => {
    t.dismiss = () => cancel(CANCEL);
    target.addEventListener('click', () => done(true), { once: true });
  });
  clicked.catch(() => {}); // a cancelled step is reported by whichever wait is running
  work('point');
  open(say, answer(words), status('Waiting for your click'));
  ring = circle(target);
  if (!await Promise.race([wait(800, t), clicked])) eyes.setState('access');
  await clicked;
  delete t.dismiss;
  eyes.setState('idle'); eyes.act('found');
  ring.done(); // it leaves by itself
  ring = null;
  await wait(900, t);
}

const DEMOS = {
  show: {
    reset() { drawing.pause(); if (drawing.readyState) drawing.currentTime = 0; },
    async run(t) {
      await wait(700, t);
      const say = await hear('Show me how a rocket reaches orbit.', t);
      work('write');
      open(say, status('Drawing'));
      await wait(600, t);
      // No motion wanted, or the browser will not play it: the finished drawing stays as the still picture.
      const moving = !reduced.matches && await drawing.play().then(() => true, () => false);
      if (t.cancelled) throw CANCEL;
      eyes.setState(moving ? 'speaking' : 'idle');
      for (const [second, words] of moving ? DRAWN : DRAWN.slice(-1)) {
        if (moving) await reach(drawing, second, t);
        open(say, answer(words));
      }
      if (!moving) return;
      await reach(drawing, Infinity, t);
      eyes.setState('idle'); eyes.act('done');
    },
  },
  guide: {
    reset() {
      ring?.remove(); ring = null;
      for (const row of sources) row.classList.remove('is-on');
      delete view.dataset.on;
      view.textContent = NO_SOURCE;
      sheet.dataset.hidden = '';
    },
    async run(t) {
      await wait(800, t);
      const say = await hear('Where are the capture settings?', t);
      work('read');
      open(say, status('Looking · Recorder'));
      await wait(1400, t);
      await point(source, 'Select Screen capture.', say, t);
      await point(properties, 'Now open its properties.', say, t);
      eyes.act('done');
      open(say, answer('There they are: the capture settings.'));
    },
  },
  explain: {
    reset() { sel.classList.remove('is-selected'); },
    async run(t) {
      await wait(700, t);
      sel.classList.add('is-selected');
      await wait(900, t);
      const say = await hear('What does this mean?', t);
      work('read');
      open(say, status('Reading · Lease agreement.pdf'));
      await wait(1900, t);
      eyes.act('done');
      open(say, answer('If someone makes a claim because of how you used the flat, you pay for it, not the landlord. Unless the landlord was careless.'));
    },
  },
  write: {
    reset() { draft.textContent = DRAFT.first; delete draft.dataset.out; },
    async run(t) {
      await wait(800, t);
      const say = await hear('Make this friendlier.', t);
      const write = async (text, done) => {
        work('write');
        open(say, status('Writing · Mail'));
        await rewrite(text, t);
        eyes.setState('idle'); eyes.act('lookDown'); // down at what it just placed in your draft
        offer(done, text);
      };
      const offer = (done, text) => open(say, answer(done), actions(
        ['Refine', guard(() => write(text === DRAFT.short ? DRAFT.kind : DRAFT.short, text === DRAFT.short ? 'Warmer again.' : 'Shorter now.'))],
        ['Undo', guard(async () => {
          draft.dataset.out = ''; await wait(200, t);
          draft.textContent = DRAFT.first; delete draft.dataset.out;
          open(say, answer('Undone. Your first draft is back.'), actions(['Write it again', guard(() => write(DRAFT.kind, 'Written. It’s in your draft.'))]));
        })]));
      await write(DRAFT.kind, 'Written. It’s in your draft.');
    },
  },
  do: {
    reset() {
      for (const file of [...shots, ...kept]) { file.classList.remove('is-moving', 'is-gone'); file.removeAttribute('style'); }
      folder.dataset.hidden = '';
    },
    async run(t) {
      await wait(800, t);
      const say = await hear('Put the screenshots in a folder called Launch.', t);
      eyes.setState('access'); // amber light: it needs you
      const choice = await new Promise((decide) => {
        t.dismiss = () => decide(false);
        open(say, answer(`Let ${displayName} control Finder?`), actions(['Not now', () => decide(false)], ['This chat', () => decide(true), true]));
      });
      delete t.dismiss;
      if (t.cancelled) throw CANCEL;
      if (!choice) { eyes.setState('idle'); eyes.act('denied'); open(say, answer('Okay. Nothing was changed.')); return; }
      work('point'); eyes.act('approved');
      open(say, status('Working · Finder'));
      delete folder.dataset.hidden;
      await wait(520, t);
      const home = folder.getBoundingClientRect();
      shots.forEach((file, index) => {
        const box = file.getBoundingClientRect();
        file.style.setProperty('--dx', `${home.left + home.width / 2 - (box.left + box.width / 2)}px`);
        file.style.setProperty('--dy', `${home.top - box.top}px`);
        file.style.transitionDelay = `${index * 90}ms`;
        file.classList.add('is-moving');
      });
      await wait(1150, t);
      // The files left behind close ranks from where they stood, not with a jump.
      const before = kept.map((file) => file.getBoundingClientRect());
      shots.forEach((file) => file.classList.add('is-gone'));
      kept.forEach((file, index) => {
        const now = file.getBoundingClientRect();
        file.style.transition = 'none';
        file.style.translate = `${before[index].left - now.left}px ${before[index].top - now.top}px`;
        file.getBoundingClientRect();
        file.style.transition = ''; file.style.translate = '';
      });
      await wait(650, t);
      eyes.act('done');
      open(say, answer('Done. 4 screenshots are in Launch.'));
    },
  },
};

function play(name) {
  if (phase !== 'page') return;
  stopDemo();
  playing = name;
  const t = token = { cancelled: false };
  DEMOS[name].reset();
  DEMOS[name].run(t).catch((error) => { if (error !== CANCEL) throw error; });
}
function stopDemo() {
  dropOffer();
  if (token) {
    token.cancelled = true;
    token.dismiss?.();
  }
  token = null;
  if (playing) DEMOS[playing].reset();
  playing = null;
  eyes.setState('idle');
  rest();
}
const stage = new IntersectionObserver((entries) => {
  for (const entry of entries) {
    const name = entry.target.closest('[data-demo]').dataset.demo;
    if (entry.isIntersecting && !asking) play(name);
    else if (!entry.isIntersecting && playing === name) stopDemo();
  }
}, { threshold: 0.6 });
document.querySelectorAll('[data-demo] .win').forEach((win) => stage.observe(win));
document.querySelectorAll('[data-replay]').forEach((button) => button.addEventListener('click', () => play(button.dataset.replay)));

// --- the tutorials: the notch offers their sound -------------------------------------
// A tutorial plays silently where you look. The eyes tilt at you and the notch
// asks once; after that only when your pointer is on a tutorial. "Not now" ends it.
//
//   tutorials:watching, still muted ─► eyes ask ─► Sound on ─► setSound(true) ─► tutorials:sound ─► a nod, rest
//                                               ├► Not now ─► a small shake, never asked again
//                                               └► no answer, or you scroll away ─► rest
const OFFER_FOR = 7000;
let offering = false, offered = false, declined = false, offerEnds = 0;

/// Forgets the offer without touching the notch: something else has taken it over.
function dropOffer() { offering = false; clearTimeout(offerEnds); }
function endOffer(act) {
  if (!offering) return;
  dropOffer();
  eyes.setState('idle');
  if (act) eyes.act(act);
  rest();
}
document.addEventListener('tutorials:watching', ({ detail }) => {
  if (!detail.muted || declined || offering || phase !== 'page' || asking || playing) return;
  if (offered && !detail.pointer) return;
  offering = offered = true;
  eyes.setState('question');
  open(answer('This one talks. Want the sound?'),
    actions(['Not now', () => { declined = true; endOffer('denied'); }], ['Sound on', () => setSound(true), true]));
  offerEnds = setTimeout(endOffer, OFFER_FOR);
});
document.addEventListener('tutorials:sound', ({ detail }) => { if (detail.on) endOffer('approved'); });
document.addEventListener('tutorials:left', () => endOffer());

// --- what leaves your Mac: each line is read as it arrives -------------------------
const lines = new IntersectionObserver((entries) => {
  for (const entry of entries) {
    if (!entry.isIntersecting) continue;
    entry.target.dataset.seen = '';
    lines.unobserve(entry.target);
    if (phase === 'page' && !playing) eyes.playBit('focus');
  }
}, { threshold: 0.9, rootMargin: '0px 0px -12% 0px' });
document.querySelectorAll('.plain__lines li').forEach((item) => lines.observe(item));

begin();
