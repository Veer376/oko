import { icon, ICON_NAMES } from './icons.js';

/** The owner selects the state. Hover only moves the current glyph's acting parts. */
export class StateIcon {
  constructor(names, initial = names[0]) {
    if (!names.length || names.some(name => !ICON_NAMES.includes(name))) throw new RangeError('Unknown signature icon');
    this.element = document.createElement('span');
    this.element.className = 'signature-state-icon';
    this.element.setAttribute('aria-hidden', 'true');
    this.parts = new Map(names.map(name => {
      const part = document.createElement('span');
      part.innerHTML = icon(name);
      this.element.append(part);
      return [name, part];
    }));
    this.show(initial);
  }

  show(name) {
    if (!this.parts.has(name)) throw new RangeError('Unknown icon state');
    this.element.dataset.state = name;
    for (const [key, part] of this.parts) part.classList.toggle('is-current', key === name);
  }
}
