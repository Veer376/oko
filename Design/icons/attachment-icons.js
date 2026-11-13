import { icon } from './icons.js';

export function screenshotIcon() {
  return '<svg class="i" viewBox="0 0 16 16" width="16" height="16" aria-hidden="true"><path class="capture-corner capture-corner--tl" d="M5.25 2.75h-1a1.5 1.5 0 0 0-1.5 1.5v1"/><path class="capture-corner capture-corner--tr" d="M10.75 2.75h1a1.5 1.5 0 0 1 1.5 1.5v1"/><path class="capture-corner capture-corner--br" d="M13.25 10.75v1a1.5 1.5 0 0 1-1.5 1.5h-1"/><path class="capture-corner capture-corner--bl" d="M5.25 13.25h-1a1.5 1.5 0 0 1-1.5-1.5v-1"/><rect class="a capture-mark" x="7.05" y="5.9" width="1.9" height="4.2" rx=".95"/></svg>';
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
