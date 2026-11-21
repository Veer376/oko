import { styles as palettes } from '../icons/listen/signal.js';
import { makeArrow } from './arrow.js';
import { mountPointing } from './pointing.js';

const root = document.getElementById('oko-cursor-studio');
const field = name => root.querySelector('[name="' + name + '"]');
const motionPreference = window.matchMedia('(prefers-reduced-motion: reduce)');
const settings = { finish: root.querySelector('[data-finish][aria-pressed=true]').dataset.finish, zoom: 1 };
const finishNotes = {
  plain: 'The rounded graphite arrow keeps a single flat tone throughout the pointing gesture.',
  sweep: 'A band of color travels inside the arrow, from heel to tip.',
  full: 'The whole face carries the gradient.',
};
const finishButtons = [...root.querySelectorAll('[data-finish]')];
const specimens = finishButtons.map(button => makeArrow(button.querySelector('canvas')));
const zoomButtons = [...root.querySelectorAll('[data-zoom]')];
const paletteField = field('palette');
for (const palette of palettes) paletteField.add(new Option(palette.name, palette.id));
paletteField.value = 'glacier';
field('reduced').checked = motionPreference.matches;
root.querySelector('form').addEventListener('submit', event => event.preventDefault());

function readFields() {
  const palette = palettes.find(item => item.id === paletteField.value);
  settings.colors = palette.dark;
  settings.palette = palette.id;
  for (const name of ['gesture', 'label', 'backdrop']) settings[name] = field(name).value;
  settings.reduced = field('reduced').checked;
}

function renderControls() {
  field('palette').closest('label').hidden = settings.finish === 'plain';
  finishButtons.forEach((button, i) => {
    const finish = button.dataset.finish;
    button.setAttribute('aria-pressed', finish === settings.finish);
    specimens[i]({ ...settings, finish }, 57, .56);
  });
  for (const button of zoomButtons) button.setAttribute('aria-pressed', Number(button.dataset.zoom) === settings.zoom);
  root.querySelector('.palette-field i').style.background = 'linear-gradient(120deg,' + settings.colors.join(',') + ')';
  root.querySelector('[data-note=finish]').textContent = finishNotes[settings.finish];
}

readFields();
renderControls();
const pointing = mountPointing(root, settings);
for (const button of finishButtons) {
  button.addEventListener('click', () => {
    settings.finish = button.dataset.finish;
    renderControls();
    pointing.inspect(settings.reduced ? 1 : .51);
  });
}
for (const button of zoomButtons) {
  button.addEventListener('click', () => {
    settings.zoom = Number(button.dataset.zoom);
    renderControls();
    pointing.refresh();
  });
}
root.addEventListener('input', event => {
  const name = event.target.name;
  if (!name || name === 'phase') return;
  readFields();
  renderControls();
  pointing.refresh();
  if (name === 'gesture') pointing.replay();
  if (name === 'reduced') pointing.inspect(1);
});
motionPreference.addEventListener('change', event => {
  field('reduced').checked = event.matches;
  readFields();
  pointing.refresh();
  pointing.inspect(1);
});
