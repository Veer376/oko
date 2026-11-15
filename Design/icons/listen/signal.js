// Shared geometry and signal model for the enlarged and product-size specimens.
// Bars are [width, extra height at full signal, delay in meter samples].
export const styles = [
  {
    id: 'daybreak', name: 'Daybreak', note: 'Gold, coral, hot pink, violet',
    bars: [[2.5, 7, 2], [2.5, 12, 0], [2.5, 9, 1], [2.5, 5, 2]], gap: 1.6,
    dark: ['#ffc423', '#ff532d', '#ff349d', '#884bff'], light: ['#945100', '#b62f17', '#b20062', '#6127cf'],
    mesh: ['#ff5888', '#ff9c69', '#ffe3a3', '#b69afa', '#f4c5e6'],
  },
  {
    id: 'glacier', name: 'Glacier', note: 'Cobalt, cyan, ice',
    bars: [[1.8, 4, 2], [1.8, 8, 1], [1.8, 13, 0], [1.8, 8, 1], [1.8, 4, 2]], gap: 1.25,
    dark: ['#5067ff', '#1598ff', '#00d9ff', '#51ffdc', '#bcfff5'], light: ['#273eb8', '#005fc2', '#006d92', '#007460', '#3e6879'],
    mesh: ['#5b82ff', '#66c3f8', '#d1fffa', '#8d9cf2', '#b4ecf6'],
  },
  {
    id: 'citrus', name: 'Citrus Tide', note: 'Lemon, lime, lagoon',
    bars: [[2.3, 6, 0], [2.3, 10, 1], [2.3, 13, 2], [2.3, 7, 2]], gap: 1.7,
    dark: ['#ffe42a', '#b9f522', '#55f094', '#21d9ef'], light: ['#786000', '#556a00', '#087347', '#006982'],
    mesh: ['#ece12f', '#cde959', '#f3ef93', '#43b8dc', '#a8e8cb'],
  },
  {
    id: 'orchid', name: 'Orchid', note: 'Violet, fuchsia, rose',
    bars: [[2.8, 9, 1], [2.8, 13, 0], [2.8, 7, 2]], gap: 2,
    dark: ['#8050ff', '#d449ff', '#ff6a9c'], light: ['#6326c8', '#9a12bc', '#b62b59'],
    mesh: ['#7453ec', '#a76ee8', '#f2ccdb', '#8661e4', '#de9fe2'],
  },
];

export const snapshots = { quiet: 0.0014, soft: 0.022, speaking: 0.11 };
export const phaseNames = { quiet: 'Quiet', soft: 'Soft voice', speaking: 'Speaking' };
export const sampleDuration = 6.25;
export const meterInterval = 1 / 30;

// Two lines of synthetic syllables, separated by a breath. No audio is needed.
const syllables = [
  [0.58, 0.23, 0.031], [0.85, 0.26, 0.024], [1.13, 0.20, 0.041],
  [1.35, 0.34, 0.059], [1.66, 0.26, 0.034], [1.94, 0.22, 0.051],
  [2.18, 0.29, 0.028],
  [3.08, 0.25, 0.100], [3.34, 0.18, 0.063], [3.54, 0.38, 0.157],
  [3.90, 0.23, 0.053], [4.16, 0.30, 0.118], [4.51, 0.21, 0.072],
  [4.74, 0.26, 0.113], [5.03, 0.36, 0.091], [5.36, 0.21, 0.046],
];

export function sampleRMS(time) {
  return syllables.reduce((level, [start, duration, peak]) => {
    const f = (time - start) / duration;
    return f > 0 && f < 1 ? Math.max(level, peak * Math.sin(Math.PI * f) ** 1.35) : level;
  }, snapshots.quiet);
}

export function displayLevel(rms) {
  if (!Number.isFinite(rms) || rms <= 0) return 0;
  const db = 20 * Math.log10(rms);
  const x = Math.max(0, Math.min(1, (db + 48) / 34));
  return x * x * (3 - 2 * x);
}

export function createMeter() {
  const levels = [0, 0, 0];
  return {
    set(rms) { levels.fill(displayLevel(rms)); return levels; },
    push(rms, seconds = meterInterval) {
      const target = displayLevel(rms);
      const speed = target > levels[0] ? 0.029 : 0.093;
      const value = target + (levels[0] - target) * Math.exp(-seconds / speed);
      levels[2] = levels[1]; levels[1] = levels[0]; levels[0] = value < 0.028 ? 0 : value;
      return levels;
    },
  };
}

// One playback owner. A finite, user-started sample ends in quiet and never loops.
export function playPhrase({ render, finish, reduceMotion }) {
  const meter = createMeter();
  let raf, lastStep = -1, lastPhase;
  const started = performance.now();
  function tick(now) {
    const elapsed = (now - started) / 1000;
    if (elapsed >= sampleDuration) { finish(); return; }
    const step = Math.floor(elapsed / meterInterval);
    if (step > lastStep) {
      let levels;
      for (let i = lastStep + 1; i <= step; i++) levels = meter.push(sampleRMS(i * meterInterval));
      const phase = !levels.some(Boolean) ? 'quiet' : elapsed < 2.9 ? 'soft' : 'speaking';
      if (!reduceMotion()) render(levels, phase);
      else if (phase !== lastPhase) render(Array(3).fill(displayLevel(snapshots[phase])), phase);
      lastStep = step;
      lastPhase = phase;
    }
    raf = requestAnimationFrame(tick);
  }
  raf = requestAnimationFrame(tick);
  return () => cancelAnimationFrame(raf);
}

export function paintPalette(element, style) {
  style.mesh.forEach((color, index) => element.style.setProperty(`--mesh-${index + 1}`, color));
}

export function mountSignal(element, style) {
  const width = style.bars.reduce((sum, [w]) => sum + w, 0) + style.gap * (style.bars.length - 1);
  element.style.setProperty('--signal-width', width);
  element.style.setProperty('--bar-gap', style.gap);
  let x = 0;
  const anchors = [];
  const bars = style.bars.map(([w]) => {
    const bar = document.createElement('i');
    anchors.push(`${(100 * (x + w / 2) / width).toFixed(2)}%`);
    bar.style.setProperty('--bar-x', x);
    bar.style.setProperty('--bar-width', w);
    x += w + style.gap;
    return bar;
  });
  // Anchor colors at capsule centers so even three-point bars show the full sweep.
  for (const tone of ['dark', 'light']) {
    const stops = style[tone].map((color, index) => `${color} ${anchors[index]}`);
    element.style.setProperty(`--signal-${tone}`, `linear-gradient(to right, ${stops.join(', ')})`);
  }
  element.replaceChildren(...bars);
  return (levels) => {
    style.bars.forEach(([, rise, delay], index) => {
      bars[index].style.setProperty('--bar-height', (3 + rise * levels[delay]).toFixed(3));
    });
  };
}
