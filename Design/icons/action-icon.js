import { icon, ICON_NAMES } from './icons.js';
import { screenshotIcon } from './attachment-icons.js';
export { screenshotIcon } from './attachment-icons.js';

/** Identity at rest, action on hover/focus. The owning button handles the action. */
export class ActionIcon {
  constructor(identity, action = 'close') {
    if (!(identity === 'screenshot' || ICON_NAMES.includes(identity)) || !ICON_NAMES.includes(action)) {
      throw new RangeError('Unknown signature icon');
    }
    this.element = document.createElement('span');
    this.element.className = 'signature-action-icon';
    this.element.dataset.identity = identity;
    this.element.setAttribute('aria-hidden', 'true');
    const rest = identity === 'screenshot' ? screenshotIcon() : icon(identity);
    this.element.innerHTML = `<span class="signature-action-icon__identity">${rest}</span><span class="signature-action-icon__action">${icon(action)}</span>`;
    // This class animates the whole glyph. Individual acting-part hover poses
    // belong to the ordinary icon class and must not run at the same time.
    this.element.querySelectorAll('svg').forEach(svg => svg.removeAttribute('data-i'));
  }
}
