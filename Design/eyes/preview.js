import { Eyes, DEFAULT_GEOMETRY } from './engine.js';

export const STORAGE = { geometry: 'signature.geometry.v2', variants: 'signature.variants.v2', idleLid: 'signature.idlelid.v1' };
export function readSetting(key) { try { return JSON.parse(localStorage.getItem(key)) ?? {}; } catch { return {}; } }
export function saveSetting(value, key) { try { localStorage.setItem(key, JSON.stringify(value)); } catch { /* ephemeral */ } }
export function canonicalGeometry() {
  const style = getComputedStyle(document.documentElement);
  return Object.fromEntries(Object.entries(DEFAULT_GEOMETRY).map(([key, fallback]) => {
    const text = style.getPropertyValue(`--eye-${key}`).trim(), value = Number(text);
    return [key, text !== '' && Number.isFinite(value) ? value : fallback];
  }));
}
export function createPreviewEyes(options = {}) {
  const eyes = new Eyes({ geometry: { ...canonicalGeometry(), ...readSetting(STORAGE.geometry) },
    variant: readSetting(STORAGE.variants), ...options });
  Object.assign(eyes.idleLid, readSetting(STORAGE.idleLid));
  return eyes;
}
export function startPreview(eyes, favicon) {
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  eyes.setReducedMotion(reduce.matches);
  reduce.addEventListener('change', () => eyes.setReducedMotion(reduce.matches));
  setInterval(() => {
    const frame = eyes.paths.micro;
    if (!frame || document.hidden) return;
    const marks = frame.d.map((d, i) => `<path d="${d}" fill="#f4f3ee" opacity="${frame.alpha[i].toFixed(2)}"/>`).join('');
    favicon.href = 'data:image/svg+xml,' + encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="-85 -85 170 170"><rect x="-85" y="-85" width="170" height="170" rx="40"/>${marks}</svg>`);
  }, 180);
  eyes.start();
}
