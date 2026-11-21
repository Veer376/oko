import { arrowSize, makeArrow } from './arrow.js';

const motions = {
  double: {
    duration: 360,
    reach: 6,
    note: 'Two short retreats along the arrow axis. The second is smaller, and both return to the target.',
    pose(t) {
      const first = t < .54;
      const beat = first ? t / .54 : (t - .54) / .46;
      return { travel: this.reach * (first ? 1 : .5) * Math.sin(Math.PI * beat) ** 2, tilt: 0 };
    },
  },
  glide: {
    duration: 540,
    reach: 11,
    note: 'One longer draw-back. The arrow takes its time covering the last few pixels.',
    pose(t) {
      return { travel: this.reach * Math.sin(Math.PI * t ** .7) ** 2, tilt: 0 };
    },
  },
  pivot: {
    duration: 460,
    reach: 0,
    note: 'The tip stays planted while the back of the arrow leans over and returns.',
    pose(t) {
      return { travel: 0, tilt: -13 * Math.sin(Math.PI * t) ** 2 };
    },
  },
};
const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));

export function mountPointing(root, settings) {
  const scene = root.querySelector('.scene');
  const surface = scene.querySelector('.point-surface');
  const anchor = scene.querySelector('.pointer-anchor');
  const direction = scene.querySelector('.pointer-direction');
  const pose = scene.querySelector('.pointer-pose');
  const draw = makeArrow(pose.querySelector('canvas'));
  const label = scene.querySelector('.glass-label');
  const phaseInput = root.querySelector('[name=phase]');
  const phaseOutput = root.querySelector('[data-readout=phase]');
  let width, height, labelWidth, labelHeight;
  // Fractional targets survive resizing. Flight interpolates the hotspot; only the gesture displaces the arrow.
  let target = { x: .49, y: .43 }, position = { ...target }, visibleTip = { ...target };
  let phase = settings.reduced ? 1 : Number(phaseInput.value) / 100;
  let animation = 0;

  function placeLabel(x, y, sx, sy, size) {
    if (label.hidden) return;
    const margin = 5;
    // Tuck the label behind the heel, clear of the entire gesture. Try the other side, then another row.
    const travel = settings.reduced && phase === 1 ? 0 : motions[settings.gesture].reach * settings.zoom;
    const tailX = size * .62 + travel * .61 + margin;
    const tailY = size * .68 + travel * .79 + margin;
    const besideHeel = sx > 0 ? x + tailX : x - tailX - labelWidth;
    const behindHeel = sy > 0 ? y + tailY : y - tailY - labelHeight;
    const besideTip = sx > 0 ? x - labelWidth - margin : x + margin;
    const aboveTip = sy > 0 ? y - labelHeight - margin : y + margin;
    const fitsX = leftEdge => leftEdge >= margin && leftEdge + labelWidth <= width - margin;
    const fitsY = top => top >= margin && top + labelHeight <= height - margin;
    let labelX = besideHeel, labelY = behindHeel;
    if (!fitsX(labelX) || !fitsY(labelY)) {
      if (fitsX(besideTip)) labelX = besideTip;
      else if (fitsY(aboveTip)) labelY = aboveTip;
      else labelY = sy > 0 ? y + size + travel + margin : y - size - travel - labelHeight - margin;
    }
    label.style.transform = 'translate(' + clamp(labelX, margin, width - margin - labelWidth) + 'px,'
      + clamp(labelY, margin, height - margin - labelHeight) + 'px)';
  }

  function render() {
    const x = position.x * width, y = position.y * height, size = arrowSize * settings.zoom;
    // Near a right/bottom edge, reflect ABOUT the hotspot so the same target pixel remains reachable.
    const sx = x > width / 2 && width - x < size * 1.5 ? -1 : 1;
    const sy = y > height / 2 && height - y < size * 1.5 ? -1 : 1;
    const motion = motions[settings.gesture].pose(phase);
    const dx = motion.travel * .61 * settings.zoom, dy = motion.travel * .79 * settings.zoom;
    anchor.style.transform = 'translate(' + x + 'px,' + y + 'px)';
    direction.style.transform = 'scale(' + sx + ',' + sy + ')';
    pose.style.transform = 'translate(' + dx + 'px,' + dy + 'px) rotate(' + motion.tilt + 'deg)';
    visibleTip = { x: position.x + sx * dx / width, y: position.y + sy * dy / height };
    draw(settings, size, phase);
    placeLabel(x, y, sx, sy, size);
    const percent = Math.round(phase * 100);
    phaseInput.value = percent;
    phaseOutput.textContent = percent === 100 ? 'Rest' : percent === 0 ? 'Arrival' : percent + '%';
    phaseInput.setAttribute('aria-valuetext', phaseOutput.textContent);
  }

  function stop() {
    cancelAnimationFrame(animation);
    animation = 0;
  }

  function refresh() {
    const bounds = scene.getBoundingClientRect();
    width = bounds.width;
    height = bounds.height;
    if (!width || !height) return;
    scene.dataset.backdrop = settings.backdrop;
    label.textContent = settings.label;
    label.hidden = !settings.label.trim();
    labelWidth = label.offsetWidth;
    labelHeight = label.offsetHeight;
    root.querySelector('[data-note=gesture]').textContent = settings.reduced
      ? 'Reduce motion places the tip directly on the target. Scrub the gesture to inspect individual frames.'
      : motions[settings.gesture].note;
    render();
  }

  function point(next) {
    stop();
    const from = { ...visibleTip };
    target = next;
    if (settings.reduced) {
      position = { ...target };
      phase = 1;
      render();
      return;
    }
    const deltaX = target.x - from.x, deltaY = target.y - from.y;
    const distance = Math.hypot(deltaX * width, deltaY * height);
    const flight = distance > 1 ? Math.min(310, 95 + distance * .32) : 0;
    const start = performance.now();
    const duration = motions[settings.gesture].duration;
    function tick(now) {
      const elapsed = Math.max(0, now - start);
      if (elapsed < flight) {
        const t = 1 - (1 - elapsed / flight) ** 3;
        position = { x: from.x + deltaX * t, y: from.y + deltaY * t };
        phase = 0;
      } else {
        position = { ...target };
        phase = clamp((elapsed - flight) / duration, 0, 1);
      }
      render();
      if (phase < 1) animation = requestAnimationFrame(tick);
      else animation = 0;
    }
    tick(start);
  }

  surface.addEventListener('click', event => {
    if (event.detail === 0) { point(target); return; }
    const rect = scene.getBoundingClientRect();
    point({ x: clamp((event.clientX - rect.left) / rect.width, 0, 1), y: clamp((event.clientY - rect.top) / rect.height, 0, 1) });
  });
  surface.addEventListener('keydown', event => {
    const steps = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
    const step = steps[event.key];
    if (!step) return;
    event.preventDefault();
    const amount = event.shiftKey ? 1 : 16;
    point({ x: clamp(target.x + step[0] * amount / width, 0, 1), y: clamp(target.y + step[1] * amount / height, 0, 1) });
  });
  root.querySelector('.replay').addEventListener('click', () => point(target));
  for (const button of root.querySelectorAll('[data-corner]')) {
    button.addEventListener('click', () => {
      const corner = button.dataset.corner;
      point({ x: corner.endsWith('r') ? 1 - 2 / width : 2 / width, y: corner.startsWith('b') ? 1 - 2 / height : 2 / height });
    });
  }
  function inspect(nextPhase) {
    stop();
    phase = nextPhase;
    position = { ...target };
    render();
  }
  phaseInput.addEventListener('input', () => inspect(Number(phaseInput.value) / 100));
  new ResizeObserver(refresh).observe(scene);
  refresh();
  return { refresh, inspect, replay: () => point(target) };
}
