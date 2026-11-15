import { icon } from './icons.js';
import { searchDuration } from './search-glass.js';

const duration = searchDuration * 1000;
const $ = id => document.getElementById(id);
const liveSlots = ['search-hero', 'working-icon'].map($);
const stillSlots = ['hover-icon', 'field-icon', 'rest-icon'].map($);
const pause = $('pause'), replay = $('replay'), rate = $('slow');
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
let paused = false, slow = false;
for (const slot of liveSlots) slot.innerHTML = icon('search', true);
for (const slot of stillSlots) slot.innerHTML = icon('search');
const loops = () => liveSlots.flatMap(slot => slot.getAnimations({ subtree: true }));

function sync(restartAt) {
  const motionless = reduce.matches;
  const stopped = motionless || paused || document.hidden;
  for (const animation of loops()) {
    if (restartAt !== undefined) animation.currentTime = restartAt;
    animation.updatePlaybackRate(slow ? .5 : 1);
    if (stopped) animation.pause(); else animation.play();
  }
  pause.textContent = paused ? 'Resume' : 'Pause'; pause.setAttribute('aria-pressed', String(paused));
  rate.setAttribute('aria-pressed', String(slow));
  for (const button of [pause, replay, rate]) button.disabled = motionless;
  $('playback-status').textContent = motionless ? 'Reduce Motion · still preview' :
    paused ? 'Paused' : `Playing · ${searchDuration * (slow ? 2 : 1)} seconds`;
}
pause.addEventListener('click', () => { paused = !paused; sync(); });
rate.addEventListener('click', () => { slow = !slow; sync(); });
replay.addEventListener('click', () => { paused = false; sync(0); });
reduce.addEventListener('change', () => sync(0));
document.addEventListener('visibilitychange', () => sync());
sync(0);

// Deterministic frames for the native comparison.
window.searchStudy = {
  duration,
  seek(milliseconds) { paused = true; sync(milliseconds); },
};
