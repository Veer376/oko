import { canvasSurface, measureSheet, penColors } from './sheet.js';
import { paintStroke, paintSwatch } from './strokes.js';

const studies = [
  {
    id: 'ring', title: 'Split ring', call: 'ring()', duration: 1.6,
    note: 'Two tapered arcs grow from opposite sides, leaving a gap above and below the number.',
    cues: [{ at: 0, text: 'The ferry horn peaks at minus 6.2 decibels.' }],
  },
  {
    id: 'frame', title: 'Paper window', call: 'frame()', duration: 1.6,
    note: 'A hatched tint closes around the region. The selected rows keep their original contrast.',
    cues: [{ at: 0, text: 'Read the room tone and the ferry horn together.' }],
  },
  {
    id: 'arrow', title: 'Folded arrow', call: 'arrow()', duration: 2.0,
    note: 'A flat ribbon folds twice in the margin, then opens an arrowhead beside the destination.',
    cues: [{ at: 0, text: 'Follow the ferry horn down to its stereo output.' }],
  },
  {
    id: 'point', title: 'Plumb line', call: 'point()', duration: 1.5,
    note: 'A weighted tip drops from a short stem and stops just above the sample, keeping the peak visible.',
    cues: [{ at: 0, text: 'Here is the loudest transient in the horn.' }],
  },
  {
    id: 'clear', title: 'Ink lift', call: 'clear()', duration: 1.8,
    note: 'The ring and arrow thin along their centerlines and disappear in 220 ms. The mix sheet stays still.',
    cues: [
      { at: 0, text: 'Keep the peak and its route in view.' },
      { at: 0.85, text: 'Clear the sheet.' },
    ],
  },
  {
    id: 'bracket', title: 'Margin bracket', call: 'bracket() · proposed', duration: 4.4,
    note: 'A spine groups three lines of code. Each point() moves one tab to the line being explained.',
    cues: [
      { at: 0, text: 'Trim the silence first.' },
      { at: 1.5, text: 'Then match the level.' },
      { at: 2.9, text: 'Limit the peaks last.' },
    ],
  },
  {
    id: 'walkthrough', title: 'Mix walkthrough', call: 'say() + marks', duration: 7.6,
    note: 'Five narration cues trace one peak from its take to the output.',
    cues: [
      { at: 0, mark: 'frame', text: 'Compare the first two takes.' },
      { at: 1.5, mark: 'ring', text: 'The ferry horn is the louder one.' },
      { at: 3.0, hold: 'ring', mark: 'point', text: 'This transient sets its peak.' },
      { at: 4.5, hold: 'ring', mark: 'arrow', text: 'The take feeds the stereo output.' },
      { at: 6.6, mark: 'clear', text: 'That finishes the routing check.' },
    ],
  },
];

const byID = new Map(studies.map(study => [study.id, study]));
const library = document.querySelector('#library');
const desk = document.querySelector('#desk');
const sheet = document.querySelector('#sheet');
const ink = document.querySelector('#ink');
const mixView = document.querySelector('#mix-view');
const scriptView = document.querySelector('#script-view');
const themeButtons = document.querySelectorAll('.surfaces button');
const playButton = document.querySelector('#play');
const playLabel = document.querySelector('#play-label');
const playhead = document.querySelector('#playhead');
const cueTicks = document.querySelector('#cue-ticks');
const timeOutput = document.querySelector('#time');
const narration = document.querySelector('#narration');
const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');

for (const study of studies) {
  const link = document.createElement('a');
  link.href = '#' + study.id;
  link.className = 'study-link';
  const sample = document.createElement('canvas');
  sample.setAttribute('aria-hidden', 'true');
  const copy = document.createElement('span');
  const title = document.createElement('strong');
  const signature = document.createElement('small');
  title.textContent = study.title;
  signature.textContent = study.call;
  copy.append(title, signature);
  link.append(sample, copy);
  library.append(link);
}

let selected = studies[0];
let geometry;
let colors;
let position = 0;
let playing = false;
let origin = 0;
let animation = 0;

function drawSwatches() {
  const palette = penColors(library);
  for (const link of library.children) {
    const surface = canvasSurface(link.querySelector('canvas'));
    if (!surface) continue;
    const { ctx, width, height } = surface;
    if (link.hash === '#walkthrough') {
      ctx.translate(width * 0.05, 0);
      paintSwatch(ctx, 'ring', width * 0.46, height, palette);
      ctx.translate(width * 0.35, 0);
      paintSwatch(ctx, 'arrow', width * 0.55, height, palette);
    } else {
      paintSwatch(ctx, link.hash.slice(1), width, height, palette);
    }
  }
}

function draw() {
  if (!geometry) return;
  const { ctx, width, height } = geometry;
  ctx.clearRect(0, 0, width, height);
  const cueIndex = selected.cues.findLastIndex(cue => position >= cue.at);
  const cue = selected.cues[cueIndex];
  const elapsed = position - cue.at;
  const reduced = reduceMotion.matches;
  if (cue.mark) {
    // A held ring survives the pointer and the arrow. The clear cue then
    // lifts that ring and the completed route together.
    if (cue.hold) paintStroke(ctx, cue.hold, geometry, colors, 1, 0, 1, true);
    paintStroke(ctx, cue.mark, geometry, colors, elapsed, cue.mark === 'clear' ? 1 : 0, elapsed, reduced);
  } else {
    paintStroke(ctx, selected.id, geometry, colors, position, cueIndex, elapsed, reduced);
  }
  if (narration.textContent !== cue.text) narration.textContent = cue.text;
  playhead.value = String(Math.round(position / selected.duration * 1000));
  const time = position.toFixed(1) + ' / ' + selected.duration.toFixed(1) + ' s';
  if (timeOutput.textContent !== time) {
    timeOutput.textContent = time;
    playhead.setAttribute('aria-valuetext', time);
  }
}

function measure() {
  colors = penColors(desk);
  geometry = measureSheet(sheet, ink, !scriptView.hidden);
  draw();
}

function updateTransport() {
  playButton.dataset.playing = String(playing);
  playLabel.textContent = playing ? 'Pause' : position >= selected.duration ? 'Replay' : position > 0 ? 'Resume' : 'Play';
}

function pause() {
  cancelAnimationFrame(animation);
  playing = false;
  updateTransport();
}

function tick(now) {
  position = Math.min(selected.duration, Math.max(0, (now - origin) / 1000));
  draw();
  if (position >= selected.duration) pause();
  else animation = requestAnimationFrame(tick);
}

function play() {
  if (position >= selected.duration) position = 0;
  cancelAnimationFrame(animation);
  origin = performance.now() - position * 1000;
  playing = true;
  updateTransport();
  draw();
  animation = requestAnimationFrame(tick);
}

function selectStudy(animate) {
  pause();
  selected = byID.get(location.hash.slice(1)) || studies[0];
  const script = selected.id === 'bracket';
  mixView.hidden = script;
  scriptView.hidden = !script;
  document.querySelector('#sheet-kind').textContent = script ? 'Edit script' : 'Mix sheet';
  document.querySelector('#sheet-meta').textContent = script ? 'Swift' : '48 kHz / 24 bit';
  document.querySelector('#sheet-title').textContent = script ? 'Prepare a take' : 'Harbor takes';
  document.querySelector('#motion-title').textContent = selected.title;
  document.querySelector('#motion-note').textContent = selected.note;
  cueTicks.replaceChildren(...selected.cues.slice(1).map(cue => {
    const tick = document.createElement('i');
    tick.style.left = (cue.at / selected.duration * 100) + '%';
    return tick;
  }));
  for (const link of library.children) {
    if (link.hash === '#' + selected.id) link.setAttribute('aria-current', 'true');
    else link.removeAttribute('aria-current');
  }
  const firstStateMatters = selected.cues.length > 1;
  position = animate || firstStateMatters ? 0 : selected.duration;
  measure();
  updateTransport();
  if (animate) play();
}

playButton.addEventListener('click', () => playing ? pause() : play());
playhead.addEventListener('input', () => {
  pause();
  position = Number(playhead.value) / 1000 * selected.duration;
  draw();
  updateTransport();
});
for (const button of themeButtons) {
  button.addEventListener('click', () => {
    desk.dataset.surface = button.dataset.theme;
    for (const choice of themeButtons) choice.setAttribute('aria-pressed', String(choice === button));
    measure();
  });
}
window.addEventListener('hashchange', () => selectStudy(!reduceMotion.matches));
document.addEventListener('visibilitychange', () => { if (document.hidden) pause(); });
reduceMotion.addEventListener('change', draw);
const resize = new ResizeObserver(() => { drawSwatches(); measure(); });
resize.observe(sheet);
resize.observe(library);
selectStudy(Boolean(byID.get(location.hash.slice(1))) && !reduceMotion.matches);
drawSwatches();
