import { icon, ICON_NAMES } from './icons.js';
import { ActionIcon } from './action-icon.js';
import { CopyButton } from './copy-button.js';
import { StateIcon } from './state-icon.js';

const $ = id => document.getElementById(id);
$('icons').append(...ICON_NAMES.map((name) => {
  const b = document.createElement('button');
  b.type = 'button'; b.title = name; b.setAttribute('aria-label', name); b.innerHTML = icon(name);
  return b;
}));
$('live-icons').append(...['search', 'pointer', 'file', 'tool'].map((name) => {
  const sample = document.createElement('span');
  sample.style.padding = '10px'; sample.title = name; sample.innerHTML = icon(name, true);
  return sample;
}));

// Feedback and outcome are separate: hovering never means "Copied".
const study = $('copy-study');
const studyTitle = document.createElement('p'); studyTitle.className = 'label'; studyTitle.textContent = 'Copy · feedback + state';
const samples = document.createElement('div'); samples.className = 'copy-study__row';
for (const [label, pose] of [['Rest', null], ['Hover', 'hover'], ['Focus', 'focus'], ['Press', 'pressed'], ['Copied', 'copied']]) {
  const figure = document.createElement('figure');
  if (pose === 'copied') {
    const slot = document.createElement('span'); slot.className = 'signature-copy';
    slot.append(new StateIcon(['copy', 'check'], 'check').element); figure.append(slot);
  } else {
    const control = new CopyButton('Your Mac, awake.');
    if (pose) control.element.dataset.feedback = pose;
    figure.append(control.element);
  }
  const caption = document.createElement('figcaption'); caption.textContent = label; figure.append(caption); samples.append(figure);
}
const liveCopy = document.createElement('div'); liveCopy.className = 'copy-study__row';
for (const [label, options, disabled, reduced] of [
  ['Try copy', { title: 'Copy example' }],
  ['With label', { title: 'Copy example with label', label: 'Copy' }],
  ['Simulated failure', { title: 'Simulate copy failure', label: 'Copy', write: async () => { throw new Error('Simulated'); } }],
  ['Disabled', { title: 'Copy disabled example' }, true],
  ['Reduce Motion', { title: 'Copy without motion', label: 'Copy' }, false, true],
]) {
  const figure = document.createElement('figure'), control = new CopyButton('Your Mac, awake.', options);
  control.element.disabled = Boolean(disabled);
  if (reduced) control.element.dataset.feedback = 'reduced';
  const caption = document.createElement('figcaption'); caption.textContent = label;
  figure.append(control.element, caption); liveCopy.append(figure);
}
const studyNote = document.createElement('p'); studyNote.className = 'copy-study__note';
studyNote.textContent = 'State samples above; live buttons below. Hover acknowledges the control. A successful write shows a check for 1.5 seconds. Failure keeps Copy available. Motion preferences preserve every result.';
study.append(studyTitle, samples, liveCopy, studyNote);

// Hover swaps are independent of explicit outcome state.
for (const [identity, action, title] of [['file', 'close', 'File to remove'], ['image', 'search', 'Image to preview']]) {
  const button = document.createElement('button'); button.type = 'button';
  button.title = title; button.setAttribute('aria-label', title); button.dataset.iconAction = action;
  button.append(new ActionIcon(identity, action).element); $('action-icons').append(button);
}
