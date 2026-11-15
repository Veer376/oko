import { createPreviewEyes } from '../eyes/preview.js';
import { icon } from '../icons/icons.js';
import { BURST_GROUPS, SCENES } from './scenes.js';

// Study drawings for the proposed SF Symbols. The shared signature library is unchanged.
const bubble = 'M5 3.25h6a2 2 0 0 1 2 2v3.75a2 2 0 0 1-2 2H7.5l-2.4 2v-2H5a2 2 0 0 1-2-2V5.25a2 2 0 0 1 2-2z';
const proposal = {
  'arrow-down': '<path d="M8 3v9.5m-3.6-3.6L8 12.5l3.6-3.6"/>',
  error: '<circle cx="8" cy="8" r="5.8"/><path d="M8 5.1v3.3"/><circle class="a" cx="8" cy="10.7" r=".75"/>',
  warning: '<path d="M7.1 3.15a1.05 1.05 0 0 1 1.8 0l5.05 8.65a1.05 1.05 0 0 1-.9 1.6H2.95a1.05 1.05 0 0 1-.9-1.6zM8 6.5v2.35"/><circle class="a" cx="8" cy="11" r=".7"/>',
  'mic-off': '<path d="M6.4 6.45V4.1a1.6 1.6 0 0 1 3.2 0v4.6M4.15 8a3.85 3.85 0 0 0 6 3.15M11.85 8a3.85 3.85 0 0 1-.23 1.3M8 11.85v1.65M2.6 2.6l10.8 10.8"/>',
  question: `<path d="${bubble}"/><path stroke-width="1.2" d="M6.65 6.05a1.4 1.4 0 0 1 2.73.26c0 .9-1.38.97-1.38 1.78"/><circle class="a" cx="8" cy="9.45" r=".55"/>`,
  bubble: `<path d="${bubble}M5.6 6.4h4.8M5.6 8.4h3.2"/>`,
};

export function burstIcon(name) {
  return Object.hasOwn(proposal, name)
    ? `<svg class="i" data-i="${name}" viewBox="0 0 16 16" width="16" height="16" aria-hidden="true">${proposal[name]}</svg>`
    : icon(name);
}

function span(className, text = '') {
  const element = document.createElement('span');
  element.className = className;
  element.textContent = text;
  return element;
}

export function renderBurst(root, cue) {
  const row = root.querySelector('.island__cue');
  root.dataset.tone = cue?.tone ?? '';
  row.hidden = !cue;
  if (!cue) { row.replaceChildren(); row.removeAttribute('title'); return; }

  const context = cue.detail ? `. ${cue.detail}` : '';
  row.title = cue.title + context;
  const glyph = span('island__cue-icon');
  glyph.setAttribute('aria-hidden', 'true');
  glyph.innerHTML = burstIcon(cue.icon);
  row.replaceChildren(span('island__cue-label', cue.title), span('island__cue-context', context), glyph);

  if (cue.appIcon) {
    const fallback = glyph.firstElementChild;
    const image = new Image(16, 16);
    image.alt = '';
    // Replacing a detached fallback is a no-op if the scene already changed.
    image.addEventListener('load', () => fallback.replaceWith(image), { once: true });
    image.src = cue.appIcon;
  }
}

export function mountBurstGallery(root, template) {
  const poses = new Map();
  for (const [label, samples] of BURST_GROUPS) {
    const group = document.createElement('section');
    group.className = 'burst-group';
    const heading = document.createElement('h3');
    heading.textContent = label;
    const list = document.createElement('ul');
    for (const [key, caption] of samples) {
      const { eyes: state, island: { cue } } = SCENES[key];
      const sample = template.content.cloneNode(true);
      const link = sample.querySelector('a');
      link.href = `?scene=${key}#preview`;
      link.setAttribute('aria-label', `${caption}: ${cue.title}. Preview in the notch.`);
      sample.querySelector('.burst-sample__caption').append(caption);
      sample.querySelector('.burst-sample__caption').insertAdjacentHTML('beforeend', icon('chevron'));
      renderBurst(sample.querySelector('.island'), cue);
      const pose = `${state} ${cue.tone}`;
      if (!poses.has(pose)) {
        const eyes = createPreviewEyes();
        eyes.setReducedMotion(true);
        eyes.setState(state);
        eyes.setSignal({ warn: 'attention', bad: 'failure' }[cue.tone] ?? null);
        poses.set(pose, eyes);
      }
      poses.get(pose).addView(sample.querySelector('.eyes'), { optical: 'micro' });
      list.append(sample);
    }
    group.append(heading, list);
    root.append(group);
  }
  for (const eyes of poses.values()) eyes.advance(1.2); // long enough for the signal light to arrive
}
