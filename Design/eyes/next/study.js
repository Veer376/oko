// Study page for the proposed rig. One scene map drives the board, the story,
// the wall and the "today" comparison, so every view tells the same moment.
import { Eyes, SHAPE_NAMES, drawStill } from './engine.js';
import { Eyes as CurrentEyes } from '../engine.js';

const work = (tool) => (e) => { e.setTool(tool); e.setState('working'); };
const currentWork = (gesture) => (o) => { o.setState('working'); if (gesture) o.play(gesture); };
const state = (name) => (e) => e.setState(name);

// go: the proposed rig. now: what today's rig does at the same moment (the
// app's own mapping). lead: the scene that plays first, and for how long.
const SCENES = [
  { id: 'sleep', group: 'Rest', label: 'Asleep', note: 'Two lines, low and dim, breathing.', go: state('sleep'), now: state('idle') },
  { id: 'wake', group: 'Rest', label: 'Wake', note: 'It tries, falls back, then it is suddenly here: wide, a double blink, a look each way, and it finds you.', lead: ['sleep', 800], hold: 3200, go: (e) => e.act('wake'), now: (o) => o.blink() },
  { id: 'idle', group: 'Rest', label: 'Idle', note: 'Whole eyes. Uneven blinks, glances, your pointer, and one small bit every several seconds.', go: state('idle'), now: state('idle') },
  { id: 'drowsy', group: 'Rest', label: 'Waited too long', note: 'Like someone asleep on a bus: heavy lids, the head slides down, a z or two, then it jolts awake, looks both ways, and starts again.', go: state('drowsy'), now: state('idle') },

  { id: 'perk', group: 'Voice', label: 'Mic opening', note: 'The shortcut is down. The eyes close to a point and open like an aperture; listening is the same motion, finished.', go: state('perk'), now: state('loading') },
  { id: 'listening', group: 'Voice', label: 'Listening', note: 'Round means receiving. The rounds open with your voice, lean in, and nod on your pauses. Simulated voice.', go: state('listening'), now: state('listening') },
  { id: 'transcribing', group: 'Voice', label: 'Transcribing', note: 'Your words are being written down: two dots hop in turn.', go: state('transcribing'), now: state('loading') },
  { id: 'speaking', group: 'Voice', label: 'Speaking', note: 'Every syllable is a stretch, the right eye a beat behind. Simulated voice.', go: state('speaking'), now: state('speaking') },

  { id: 'loading', group: 'Work', label: 'Connecting', note: 'The dots trade places once per beat.', go: state('loading'), now: state('loading') },
  { id: 'think', group: 'Work', label: 'Thinking', note: 'No tool yet. Up and away, one eye smaller, changing its mind.', go: work(null), now: currentWork() },
  { id: 'read', group: 'Work', label: 'Reading', note: 'Slits travel the line in fixations, snap back, and drop to the next line.', go: work('read'), now: currentWork() },
  { id: 'search', group: 'Work', label: 'Searching', note: 'One eye shut, the other a lens passed over the ground. It swaps eyes at each end.', go: work('search'), now: currentWork('sweep') },
  { id: 'type', group: 'Work', label: 'Terminal', note: 'The eyes become the prompt: a chevron and a cursor. The cursor types across, Return lands, and it blinks while the command runs.', go: work('type'), now: currentWork('type') },
  { id: 'point', group: 'Work', label: 'Pointer', note: 'Goes to a place and presses it. Every third press it goes under, into the window it is driving.', go: work('point'), now: currentWork('dive') },
  { id: 'write', group: 'Work', label: 'Writing', note: 'Tilted like a hand with a pen, drawing loops along a line.', go: work('write'), now: currentWork() },
  { id: 'run', group: 'Work', label: 'Running', note: 'Something is running. It winds up, goes all the way round, and holds the frown.', go: work('run'), now: currentWork('type') },
  { id: 'compare', group: 'Work', label: 'Comparing', note: 'Weighing two things: the eyes are the pans of a scale.', go: work('compare'), now: currentWork('compare') },

  { id: 'access', group: 'Needs you', label: 'Access', note: 'It jumps to get you, then one thing on repeat: down at what it wants, back up at you.', go: state('access'), now: state('asking') },
  { id: 'question', group: 'Needs you', label: 'Question', note: 'The same jump, then a tilted head with one eye larger. It changes sides while it waits.', go: state('question'), now: state('asking') },

  { id: 'approved', group: 'Outcomes', label: 'Allowed', note: 'Two quick nods, smiling through them, straight back to work.', lead: ['access', 1500], go: (e) => { work('type')(e); e.act('approved'); }, now: currentWork('type') },
  { id: 'denied', group: 'Outcomes', label: 'Not now', note: 'A small shake with lowered eyes. It accepts it and carries on.', lead: ['access', 1500], go: (e) => { work(null)(e); e.act('denied'); }, now: currentWork() },
  { id: 'found', group: 'Outcomes', label: 'Found it', note: 'One bright wide moment in the middle of the work.', lead: ['search', 1600], go: (e) => e.act('found'), now: () => {} },
  { id: 'steer', group: 'Outcomes', label: 'New direction', note: 'You sent a new direction mid-task: a double-take at it, a nod, back to work.', lead: ['type', 1500], go: (e) => e.act('steer'), now: () => {} },
  { id: 'lookDown', group: 'Outcomes', label: 'Look down', note: 'It leans over the edge of the notch and looks down at the Mac, across what it just placed, opened or changed. Used for Inserted; free for anything else.', lead: ['idle', 800], go: (e) => e.act('lookDown'), now: () => {} },
  { id: 'done', group: 'Outcomes', label: 'Done', note: 'A crouch, a jump, and the eyes smile on the way up.', lead: ['type', 1500], go: (e) => e.act('done'), now: state('idle') },
  { id: 'stopping', group: 'Outcomes', label: 'Stopping', note: 'Stop was pressed and it has not let go yet: two upright bars, pulsing.', lead: ['run', 1400], hold: 2600, go: state('stopping'), now: state('loading') },
  { id: 'interrupted', group: 'Outcomes', label: 'Interrupted', note: 'You stopped it. Not red and not a failure: two upright bars, dead still, then back to you.', lead: ['read', 1500], go: (e) => e.act('interrupted'), now: state('idle') },
  { id: 'failing', group: 'Outcomes', label: 'Failed', note: 'A flinch, a wince, the drop. One look back up at you.', lead: ['think', 1300], hold: 5200, go: state('failing'), now: state('failing') },
];
const BY_ID = Object.fromEntries(SCENES.map((scene) => [scene.id, scene]));
const GROUP_NOTES = { Outcomes: 'play once' };

// A whole turn: [scene, seconds]. Leads are skipped; the story is its own lead.
const STORY = [['sleep', 0.9], ['wake', 2.7], ['idle', 2.2], ['perk', 0.5], ['listening', 4.2], ['transcribing', 1.4], ['loading', 1.3],
  ['think', 2.6], ['search', 3.3], ['found', 0.9], ['read', 2.8], ['access', 3.8], ['approved', 1.0], ['type', 2.6], ['steer', 1.1],
  ['write', 2.8], ['point', 5.4], ['run', 3.0], ['speaking', 4.6], ['done', 1.6], ['idle', 1.6],
  ['think', 1.8], ['stopping', 1.4], ['interrupted', 1.9], ['idle', 1.2], ['think', 1.8], ['failing', 4.8]];

const $ = (id) => document.getElementById(id);
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
const rigs = [];
/// A proposed rig and today's rig that are always shown the same scene.
function makeRig(seed, { current = true } = {}) {
  const rig = { next: new Eyes({ seed }), now: current ? new CurrentEyes({ seed }) : null, svgs: [], nowSvgs: [], timer: 0 };
  if (rig.now) rig.now.autoRecover = false;
  rigs.push(rig);
  return rig;
}
function view(rig, svg, optical, which = 'next') {
  rig[which].addView(svg, { optical });
  (which === 'next' ? rig.svgs : rig.nowSvgs).push(svg);
}
/// Show a scene on a rig. `lead` plays the scene's lead-in first.
function show(rig, id, { lead = true } = {}) {
  const scene = BY_ID[id];
  clearTimeout(rig.timer);
  const go = (s) => { s.go(rig.next); if (rig.now) s.now(rig.now); };
  if (lead && scene.lead) {
    go(BY_ID[scene.lead[0]]);
    rig.timer = setTimeout(() => go(scene), scene.lead[1] / (rig.next.rate || 1));
  } else go(scene);
}
/// How long a scene takes before it can loop.
const span = (scene) => (scene.lead ? scene.lead[1] : 0) + (scene.hold ?? (scene.lead ? 2400 : 0));

// --- the main rig ------------------------------------------------------------
const main = makeRig(7);
const hero = $('hero');
view(main, hero, 'display');
view(main, $('new-x3'), 'micro'); view(main, $('new-true'), 'micro');
view(main, $('old-x3'), 'micro', 'now'); view(main, $('old-true'), 'micro', 'now');

const caption = $('caption');
let captionTimer;
function showCaption(scene) {
  caption.dataset.swap = '';
  clearTimeout(captionTimer);
  captionTimer = setTimeout(() => { $('scene-name').textContent = scene.label; $('scene-note').textContent = scene.note; delete caption.dataset.swap; }, 150);
}
const chips = {};
function mark(id) { for (const [key, chip] of Object.entries(chips)) chip.setAttribute('aria-pressed', String(key === id)); }
function select(id, options) { show(main, id, options); mark(id); showCaption(BY_ID[id]); }

const groups = $('groups');
for (const name of [...new Set(SCENES.map((scene) => scene.group))]) {
  const row = groups.appendChild(Object.assign(document.createElement('div'), { className: 'group' }));
  const title = row.appendChild(Object.assign(document.createElement('span'), { className: 'group__name', textContent: name }));
  if (GROUP_NOTES[name]) title.appendChild(Object.assign(document.createElement('small'), { textContent: GROUP_NOTES[name] }));
  const list = row.appendChild(Object.assign(document.createElement('div'), { className: 'chips', role: 'group' }));
  list.setAttribute('aria-label', name);
  for (const scene of SCENES.filter((item) => item.group === name)) {
    const chip = list.appendChild(Object.assign(document.createElement('button'), { type: 'button', textContent: scene.label }));
    chip.addEventListener('click', () => { stopStory(); select(scene.id); });
    chips[scene.id] = chip;
  }
}
$('scene-note').textContent = BY_ID.idle.note;
mark('idle');

// --- the story ---------------------------------------------------------------
const storyButton = $('story');
let storyTimer = 0, storyIndex = -1;
function stopStory() {
  clearTimeout(storyTimer); storyIndex = -1;
  storyButton.setAttribute('aria-pressed', 'false'); storyButton.textContent = 'Play a whole turn';
}
function stepStory() {
  storyIndex += 1;
  if (storyIndex >= STORY.length) { stopStory(); select('idle'); return; }
  const [id, seconds] = STORY[storyIndex];
  select(id, { lead: false });
  storyTimer = setTimeout(stepStory, (seconds * 1000) / main.next.rate);
}
storyButton.addEventListener('click', () => {
  if (storyIndex >= 0) { stopStory(); select('idle'); return; }
  storyButton.setAttribute('aria-pressed', 'true'); storyButton.textContent = 'Stop';
  stepStory();
});

function setSlow(on) {
  for (const rig of rigs) { rig.next.rate = on ? 0.25 : 1; if (rig.now) rig.now.rate = on ? 0.25 : 1; }
  $('slow').setAttribute('aria-pressed', String(on));
}
$('slow').addEventListener('click', () => setSlow(main.next.rate === 1));
addEventListener('keydown', (event) => {
  if (event.metaKey || event.ctrlKey || event.altKey) return;
  if (event.key.toLowerCase() === 's') setSlow(main.next.rate === 1);
});

// --- pointer: the eyes notice you --------------------------------------------
addEventListener('pointermove', (event) => {
  const box = hero.getBoundingClientRect();
  const x = (event.clientX - (box.left + box.width / 2)) / (box.width * 0.9), y = (event.clientY - (box.top + box.height / 2)) / (box.height * 1.1);
  main.next.setPointer(x, y); main.now.setPointer(x, y);
});
document.documentElement.addEventListener('pointerleave', () => { main.next.clearPointer(); main.now.clearPointer(); });
hero.addEventListener('pointerdown', () => main.next.poke());

// --- the wall: every state at once -------------------------------------------
const ns = 'http://www.w3.org/2000/svg';
const eyeSvg = () => { const svg = document.createElementNS(ns, 'svg'); svg.setAttribute('class', 'eyes'); svg.setAttribute('viewBox', '-78 -62 156 124'); svg.setAttribute('aria-hidden', 'true'); return svg; };
function specimen(label, k = 1) {
  const figure = document.createElement('figure');
  const shoulder = figure.appendChild(Object.assign(document.createElement('div'), { className: 'shoulder' }));
  if (k !== 1) shoulder.style.setProperty('--k', k);
  const svg = shoulder.appendChild(eyeSvg());
  figure.appendChild(Object.assign(document.createElement('figcaption'), { textContent: label }));
  return { figure, svg };
}
const wall = $('wall'), wallRigs = [];
let lastGroup;
SCENES.forEach((scene, index) => {
  if (scene.group !== lastGroup) { lastGroup = scene.group; wall.appendChild(Object.assign(document.createElement('p'), { className: 'wall__group', textContent: scene.group })); }
  const { figure, svg } = specimen(scene.label);
  wall.appendChild(figure);
  const rig = makeRig(31 + index * 17, { current: false });
  view(rig, svg, 'micro');
  rig.next.paused = true;
  const loop = span(scene);
  const play = () => { show(rig, scene.id); if (loop) rig.loop = setTimeout(play, (loop + 900) / rig.next.rate); };
  rig.play = play; wallRigs.push(rig);
  figure.addEventListener('click', () => { stopStory(); select(scene.id); hero.scrollIntoView({ behavior: reduce.matches ? 'auto' : 'smooth', block: 'center' }); });
});
// The wall only runs while it is on screen.
new IntersectionObserver((entries) => {
  const on = entries.some((entry) => entry.isIntersecting);
  for (const rig of wallRigs) {
    if (on === !rig.next.paused) continue;
    rig.next.paused = !on; clearTimeout(rig.loop); clearTimeout(rig.timer);
    if (on) rig.play();
  }
}).observe(wall);
for (const button of document.querySelectorAll('[data-wall]')) button.addEventListener('click', () => {
  wall.dataset.size = button.dataset.wall;
  for (const other of document.querySelectorAll('[data-wall]')) other.setAttribute('aria-pressed', String(other === button));
});

// --- the expression sheet ----------------------------------------------------
const sheet = $('sheet');
for (const name of SHAPE_NAMES) {
  const figure = document.createElement('figure');
  const row = figure.appendChild(Object.assign(document.createElement('div'), { className: 'shoulders' }));
  for (const k of [3, 1]) {
    const shoulder = row.appendChild(Object.assign(document.createElement('div'), { className: 'shoulder' }));
    shoulder.style.setProperty('--k', k);
    drawStill(shoulder.appendChild(eyeSvg()), name, 'micro');
  }
  figure.appendChild(Object.assign(document.createElement('figcaption'), { textContent: name }));
  sheet.appendChild(figure);
}

// --- run ---------------------------------------------------------------------
function applyMotion() { for (const rig of rigs) { rig.next.setReducedMotion(reduce.matches); rig.now?.setReducedMotion(reduce.matches); } }
reduce.addEventListener('change', applyMotion); applyMotion();
for (const rig of rigs) { rig.next.start(); rig.now?.start(); }
// The signal colour belongs to the state, so the page reads it from the rig.
const NOW_TONE = { asking: 'attention', failing: 'failure' };
(function tones() {
  requestAnimationFrame(tones);
  for (const rig of rigs) {
    for (const svg of rig.svgs) if (svg.dataset.tone !== (rig.next.tone ?? '')) svg.dataset.tone = rig.next.tone ?? '';
    for (const svg of rig.nowSvgs) if (svg.dataset.tone !== (NOW_TONE[rig.now.state] ?? '')) svg.dataset.tone = NOW_TONE[rig.now.state] ?? '';
  }
})();
window.study = { main, rigs, show, select, SCENES }; // Inspection handle for deterministic frames.
