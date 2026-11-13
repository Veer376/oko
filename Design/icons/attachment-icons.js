import { icon } from './icons.js';

export function screenshotIcon() {
  return icon('screenshot');
}

// Stable identity with acting parts, like the ordinary signature icons.
// File and image use the canonical artwork; screenshot adds capture corners.
export function attachmentIcon(kind) {
  if (!['file', 'image', 'screenshot'].includes(kind)) throw new RangeError('Unknown attachment kind');
  const element = document.createElement('span');
  element.className = 'attachment-icon'; element.dataset.kind = kind;
  element.setAttribute('aria-hidden', 'true');
  element.innerHTML = kind === 'screenshot' ? screenshotIcon() : icon(kind);
  // Keep hover poses local to this component rather than inheriting a second
  // set from the page's ordinary toolbar controls.
  element.querySelector('svg').removeAttribute('data-i');
  return element;
}
