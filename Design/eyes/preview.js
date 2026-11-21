import { Eyes, DEFAULT_GEOMETRY, eyePath } from './engine.js';

/// The eye geometry the page was built with (the tokens, as CSS variables).
export function canonicalGeometry() {
  const style = getComputedStyle(document.documentElement);
  return Object.fromEntries(Object.entries(DEFAULT_GEOMETRY).map(([key, fallback]) => {
    const text = style.getPropertyValue(`--eye-${key}`).trim(), value = Number(text);
    return [key, text !== '' && Number.isFinite(value) ? value : fallback];
  }));
}
export function createPreviewEyes(options = {}) {
  return new Eyes({ geometry: canonicalGeometry(), ...options });
}
/// Follow the motion preference, mirror the eyes into the tab icon, and run.
export function startPreview(eyes, favicon) {
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  eyes.setReducedMotion(reduce.matches);
  reduce.addEventListener('change', () => eyes.setReducedMotion(reduce.matches));
  setInterval(() => {
    if (!favicon || document.hidden) return;
    const marks = eyes.frame('micro').eyes.map((eye) => (eye ? `<path d="${eyePath(eye)}" fill="#f4f3ee" opacity="${eye.alpha.toFixed(2)}"/>` : '')).join('');
    favicon.href = 'data:image/svg+xml,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="-108 -108 216 216"><rect x="-108" y="-108" width="216" height="216" rx="48"/>${marks}</svg>`);
  }, 180);
  eyes.start();
}
