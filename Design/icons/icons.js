// Signature icons, on a 16 px grid.
//
// Rounded outlines and acting parts (class "a") share native SwiftUI paths.
// Anchors are in view-box coordinates. icon-motion.json owns the revised
// hover poses and live sequences; the generator emits their native and CSS forms.
import { searchGlass } from './search-glass.js';

const PATHS = {
  thinking: '<circle class="a" data-anchor="8 8.3" cx="8" cy="3.7" r="1.4"/><circle class="a" data-anchor="8 8.3" cx="4.0163" cy="10.6" r="1.4"/><circle class="a" data-anchor="8 8.3" cx="11.9837" cy="10.6" r="1.4"/>',
  // tools
  terminal: '<path d="M3.25 5.25 6.5 8l-3.25 2.75"/><rect class="a" x="8.25" y="9.9" width="4.75" height="1.8" rx=".9"/>',
  search: '<circle cx="6.7" cy="6.7" r="4.15" opacity=".83"/><path d="m9.65 9.65 3.6 3.6" opacity=".93"/>',
  pointer: '<path class="a r" data-anchor="7.8 7.8" d="M3.7 2.8 12 7.4 7.5 8.2 5.1 11.5z"/><path class="a s" data-anchor="7.8 7.8" d="m7.5 8.2 2.2 4.6"/>',
  file: '<path d="M8.9 2.2H4.6a1.3 1.3 0 0 0-1.3 1.3v9a1.3 1.3 0 0 0 1.3 1.3h6.8a1.3 1.3 0 0 0 1.3-1.3V6zM8.9 2.2v2.5A1.3 1.3 0 0 0 10.2 6h2.5"/><path class="a l" data-anchor="5.4 8.4" d="M5.4 8.4h5.2"/><path class="a l" data-anchor="5.4 10.8" d="M5.4 10.8h3.7"/>',
  tool: '<path class="a l" data-anchor="4.3 11.7" d="M9.1 2.5a3.1 3.1 0 0 0-3.2 4.1L2.8 9.8a2 2 0 0 0 2.8 2.8l3.1-3.2a3.1 3.1 0 0 0 4.2-3.2l-2.3 1-1.9-1.9z"/><circle class="a" data-anchor="4.3 11.7" cx="4.2" cy="11.2" r=".7"/>',
  skill: '<path class="a" d="m6.3 2.2 1.6 3.5 3.5 1.6-3.5 1.6-1.6 3.5-1.6-3.5-3.5-1.6 3.5-1.6z"/><path d="M12.4 2.2v3.1M10.85 3.75h3.1M11.7 10.9v2.7M10.35 12.25h2.7"/>',
  scrollDown: '<path d="M8 2.8v8.4"/><path class="a l" d="m4.4 7.8 3.6 3.6 3.6-3.6"/>',
  // voice
  mic: '<rect class="a" x="6.2" y="2.4" width="3.6" height="7" rx="1.8"/><path d="M4.1 7.9a3.9 3.9 0 0 0 7.8 0M8 11.9v1.6"/>',
  speak: '<rect class="a" x="3" y="5.5" width="2.1" height="5" rx="1.05"/><path d="M7.4 5.3a3.9 3.9 0 0 1 0 5.4M9.9 3.5a6.5 6.5 0 0 1 0 9"/>',
  mute: '<rect class="a" x="3" y="5.5" width="2.1" height="5" rx="1.05"/><path d="m8.25 6 4 4m0-4-4 4"/>',
  pause: '<rect class="a" x="4.9" y="4.2" width="2.2" height="7.6" rx="1.1"/><rect class="a" x="8.9" y="4.2" width="2.2" height="7.6" rx="1.1"/>',
  stop: '<rect class="a" x="4.4" y="4.4" width="7.2" height="7.2" rx="2.2"/>',
  // conversation
  copy: '<rect x="5.25" y="5.25" width="8.5" height="8.5" rx="2.15"/><path class="a l" d="M10.25 2.75h-5.5a2 2 0 0 0-2 2v5.5"/>',
  compose: '<path d="M7.5 3.25H5.25a2 2 0 0 0-2 2v5.5a2 2 0 0 0 2 2h5.5a2 2 0 0 0 2-2V8.5"/><path class="a s" d="M12.4 3.6 8.7 7.3"/>',
  send: '<path d="M4.6 7.4 8 4l3.4 3.4"/><rect class="a" x="7.05" y="4.4" width="1.9" height="8.2" rx=".95"/>',
  plus: '<path d="M3.75 8h8.5"/><rect class="a" x="7.05" y="3.6" width="1.9" height="8.8" rx=".95"/>',
  history: '<circle cx="8" cy="8" r="5.25"/><path d="m8 8 2.1 1.4"/><rect class="a" x="7.05" y="4.5" width="1.9" height="4.45" rx=".95"/>',
  // access and questions
  lock: '<rect x="3.75" y="7.25" width="8.5" height="6" rx="2"/><path d="M5.75 7.25V5.5a2.25 2.25 0 0 1 4.5 0v1.75"/><rect class="a" x="7.05" y="8.6" width="1.9" height="3.3" rx=".95"/>',
  question: '<path d="M5 3h6a2 2 0 0 1 2 2v3.75a2 2 0 0 1-2 2H7.6L5.25 13v-2.25H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z"/><rect class="a" x="7.05" y="4.75" width="1.9" height="4.25" rx=".95"/>',
  // places
  folder: '<path d="M2.75 5.5A1.5 1.5 0 0 1 4.25 4h2.2l1.4 1.5h3.9a1.5 1.5 0 0 1 1.5 1.5v4a1.5 1.5 0 0 1-1.5 1.5h-7.5a1.5 1.5 0 0 1-1.5-1.5z"/><rect class="a" x="5" y="8.6" width="3.6" height="1.7" rx=".85"/>',
  window: '<rect x="2.75" y="3.25" width="10.5" height="9.5" rx="2.2"/><rect class="a" x="4.6" y="5.1" width="3.2" height="1.7" rx=".85"/>',
  image: '<rect x="2.75" y="3.25" width="10.5" height="9.5" rx="2.2"/><path d="m3.6 10.9 2.8-2.7 2.3 2.1 1.6-1.4 2.2 2"/><circle class="a" cx="10" cy="6.2" r="1.15"/>',
  screenshot: '<path class="a l capture-corner capture-corner--tl" data-anchor="8 8" d="M5.25 2.75h-1a1.5 1.5 0 0 0-1.5 1.5v1"/><path class="a l capture-corner capture-corner--tr" data-anchor="8 8" d="M10.75 2.75h1a1.5 1.5 0 0 1 1.5 1.5v1"/><path class="a l capture-corner capture-corner--br" data-anchor="8 8" d="M13.25 10.75v1a1.5 1.5 0 0 1-1.5 1.5h-1"/><path class="a l capture-corner capture-corner--bl" data-anchor="8 8" d="M5.25 13.25h-1a1.5 1.5 0 0 1-1.5-1.5v-1"/><rect class="a capture-mark" data-anchor="8 8" x="7.05" y="5.9" width="1.9" height="4.2" rx=".95"/>',
  settings: '<path d="M2.75 5.5h10.5M2.75 10.5h10.5" opacity=".55"/><rect class="a" x="9.3" y="3.4" width="1.9" height="4.2" rx=".95"/><rect class="a" x="4.8" y="8.4" width="1.9" height="4.2" rx=".95"/>',
  hide: '<rect x="2.75" y="3.25" width="10.5" height="9.5" rx="2.2"/><rect class="a" x="9.4" y="5.3" width="1.9" height="5.4" rx=".95"/>',
  // marks
  check: '<path d="m3.75 8.4 2.9 2.85 5.6-6"/>',
  chevron: '<path d="m6 3.75 4.25 4.25L6 12.25"/>',
  close: '<path d="m4.5 4.5 7 7m0-7-7 7"/>',
};

export const ICON_NAMES = Object.keys(PATHS);
export function iconArtwork(name) { return PATHS[name] ?? ''; }

let searchID = 0;
function magnifier(artwork) {
  const id = `signature-search-${++searchID}`;
  const { centre: [cx, cy], apertureRadius, angle, band: [x, y, width, height], profile, falloffRange, falloff } = searchGlass;
  const rect = `x="${x}" y="${y}" width="${width}" height="${height}"`;
  const stops = values => values.map(([at, opacity]) => `<stop offset="${at}" stop-color="white" stop-opacity="${opacity}"/>`).join('');
  return `<defs>
    <clipPath id="${id}-lens"><circle cx="${cx}" cy="${cy}" r="${apertureRadius}"/></clipPath>
    <linearGradient id="${id}-light" x1="${x}" x2="${x + width}" y1="0" y2="0" gradientUnits="userSpaceOnUse">${stops(profile)}</linearGradient>
    <linearGradient id="${id}-falloff" x1="0" x2="0" y1="${falloffRange[0]}" y2="${falloffRange[1]}" gradientUnits="userSpaceOnUse">${stops(falloff)}</linearGradient>
    <mask id="${id}-beam" maskUnits="userSpaceOnUse" ${rect}><rect ${rect} fill="url(#${id}-falloff)" stroke="none"/></mask>
  </defs><g class="search-pose">${artwork}<g clip-path="url(#${id}-lens)">
    <g class="search-light" opacity="0"><rect ${rect} transform="rotate(${angle} ${cx} ${cy})" fill="url(#${id}-light)" stroke="none" mask="url(#${id}-beam)"/></g>
  </g></g>`;
}

export function icon(name, live = false) {
  const artwork = iconArtwork(name);
  return `<svg class="i${live ? ' is-live' : ''}" data-i="${name}" viewBox="0 0 16 16" width="16" height="16" aria-hidden="true">${name === 'search' ? magnifier(artwork) : artwork}</svg>`;
}
