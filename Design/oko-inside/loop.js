const state = {
  beat: 0,
  playing: true,
  canvasIcon: 'bento',
  backdrop: 'dark'
};

const BEATS = [
  { label: '1 / 8 · Working Block 1 (Inspecting)', duration: 2200 },
  { label: '2 / 8 · Block 1 collapses → Prose streams', duration: 2200 },
  { label: '3 / 8 · Block 2: Presenting Canvas (coalesced)', duration: 2500 },
  { label: '4 / 8 · Block 2: Press key + Type text', duration: 2400 },
  { label: '5 / 8 · Block 2: Random multi-gesture sketch', duration: 2800 },
  { label: '6 / 8 · Block 2: Waiting for your click', duration: 2600 },
  { label: '7 / 8 · You clicked Save → Right-justified Echo + Collapse', duration: 2600 },
  { label: '8 / 8 · Continuation + Kept Canvas Focus pill', duration: 3200 }
];

const CANONICAL_ARROW = 'M 3.74 6.10 A 2.15 2.15 0 0 1 6.86 3.84 L 15.52 8.42 A 2.15 2.15 0 0 1 14.88 12.44 L 12.91 12.78 A 2.79 2.79 0 0 0 11.24 13.74 L 9.08 16.32 A 2.15 2.15 0 0 1 5.31 15.31 Z';

function iconThink(live) {
  return `<svg width="14" height="14" viewBox="0 0 16 16" fill="none">
    <circle cx="4" cy="8" r="1.2" fill="#F4F3EE" opacity="0.35"/>
    <circle cx="8" cy="4" r="1.4" fill="#55F094" class="${live ? 'think-dot' : ''}"/>
    <circle cx="8" cy="8" r="1.2" fill="#F4F3EE" opacity="0.35"/>
    <circle cx="12" cy="8" r="1.2" fill="#F4F3EE" opacity="0.35"/>
    <circle cx="8" cy="12" r="1.2" fill="#F4F3EE" opacity="0.35"/>
    <path d="M4 8 L8 4" stroke="#8DE868" stroke-width="1.7" stroke-linecap="round"/>
  </svg>`;
}

function iconCanvas(live, size = 14) {
  if (!live) {
    return `<svg width="${size}" height="${size}" viewBox="0 0 16 16" fill="none"><rect x="2.2" y="2.6" width="11.6" height="10.8" rx="2.4" stroke="currentColor" stroke-width="1.3"/></svg>`;
  }
  if (state.canvasIcon === 'aperture') {
    return `<svg width="${size}" height="${size}" viewBox="0 0 16 16" fill="none">
      <g class="ap-corners" stroke="#F4F3EE" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round">
        <path d="M2.2 5.2 V3.2 Q2.2 2.2 3.2 2.2 H5.2"/><path d="M10.8 2.2 H12.8 Q13.8 2.2 13.8 3.2 V5.2"/>
        <path d="M13.8 10.8 V12.8 Q13.8 13.8 12.8 13.8 H10.8"/><path d="M5.2 13.8 H3.2 Q2.2 13.8 2.2 12.8 V10.8"/>
      </g>
      <rect class="ap-core" x="5.0" y="5.0" width="6.0" height="6.0" rx="1.6" fill="#6CC4FF"/>
    </svg>`;
  }
  if (state.canvasIcon === 'horizon') {
    return `<svg width="${size}" height="${size}" viewBox="0 0 16 16" fill="none">
      <rect class="hor-pane" x="2.6" y="2.6" width="10.8" height="7.6" rx="2.0" stroke="#F4F3EE" stroke-width="1.45" fill="rgba(108,196,255,0.16)"/>
      <line class="hor-beam" x1="1.8" y1="13.0" x2="14.2" y2="13.0" stroke="#6CC4FF" stroke-width="2.0" stroke-linecap="round"/>
    </svg>`;
  }
  return `<svg width="${size}" height="${size}" viewBox="0 0 16 16" fill="none">
    <rect class="bento-t1" x="2.2" y="2.4" width="11.6" height="4.2" rx="1.4" fill="#6CC4FF"/>
    <rect class="bento-t2" x="2.2" y="7.8" width="6.6" height="5.8" rx="1.4" fill="#F4F3EE"/>
    <rect class="bento-t3" x="10.0" y="7.8" width="3.8" height="5.8" rx="1.4" fill="#55E6C1"/>
  </svg>`;
}

function iconSketch(live, size = 14) {
  if (!live) {
    return `<svg width="${size}" height="${size}" viewBox="0 0 16 16" fill="none"><path d="M3.2 10.5 C4.2 4.2, 11.8 3.6, 12.6 8.6 C13.1 11.8, 7.6 13.4, 4.6 11.4" stroke="currentColor" stroke-width="1.45" stroke-linecap="round"/></svg>`;
  }
  return `<svg width="${size}" height="${size}" viewBox="0 0 16 16" fill="none">
    <defs><linearGradient id="pg" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="#FFE42A"/><stop offset="50%" stop-color="#55F094"/><stop offset="100%" stop-color="#21D9EF"/></linearGradient></defs>
    <path class="sketch-g g1" d="M3.2 10.5 C4.2 4.2, 11.8 3.6, 12.6 8.6 C13.1 11.8, 7.6 13.4, 4.6 11.4" stroke="url(#pg)" stroke-width="1.65" stroke-linecap="round"/>
    <path class="sketch-g g2" d="M2.2 9.2 Q5 5.2, 7.8 8.6 T13.6 7.4" stroke="url(#pg)" stroke-width="1.65" stroke-linecap="round"/>
    <path class="sketch-g g3" d="M2.6 12.0 Q7.2 5.2, 12.6 4.8 M9.6 3.8 L12.8 4.8 L11.4 7.8" stroke="url(#pg)" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/>
    <path class="sketch-g g4" d="M3.2 4.2 L12.8 4.0 L12.6 12.0 L3.4 11.8 Z" stroke="url(#pg)" stroke-width="1.55" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>`;
}

function iconKey() {
  return `<svg width="14" height="14" viewBox="0 0 16 16" fill="none"><rect x="2.2" y="3.2" width="11.6" height="9.2" rx="2.3" stroke="currentColor" stroke-width="1.3"/><path d="M5.5 7.8h5" stroke="currentColor" stroke-width="1.3" stroke-linecap="round"/></svg>`;
}

function iconType(live) {
  return `<svg width="14" height="14" viewBox="0 0 16 16" fill="none">
    <rect x="2.2" y="3.8" width="8.5" height="2" rx="1" fill="currentColor" fill-opacity="0.45"/>
    <rect x="2.2" y="8.4" width="6.5" height="2" rx="1" fill="currentColor"/>
    <rect x="10.2" y="7.4" width="1.6" height="4" rx="0.8" fill="currentColor" class="${live ? 'type-caret' : ''}"/>
  </svg>`;
}

function iconWait(size = 15) {
  return `<svg width="${size}" height="${size}" viewBox="0 0 20 20" fill="none">
    <circle class="pulse-ring" cx="4.6" cy="4.0" r="2.8" stroke="#F2B25C" stroke-width="1.3"/>
    <path d="${CANONICAL_ARROW}" stroke="#F4F3EE" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round"/>
  </svg>`;
}

function iconEchoClick() {
  return `<svg width="14" height="14" viewBox="0 0 20 20" fill="none">
    <circle cx="4.6" cy="4.0" r="2.3" fill="#71D69A" fill-opacity="0.35"/>
    <path d="${CANONICAL_ARROW}" fill="#71D69A"/>
  </svg>`;
}

function iconDone(size = 16) {
  return `<svg width="${size}" height="${size}" viewBox="0 0 16 16" fill="none"><path d="M3.5 8.5 L6.5 11.5 L12.5 4.5" stroke="#71D69A" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
}

const CHEV = `<svg class="work-chev" viewBox="0 0 12 12" fill="none"><path d="M4.2 2.5 L7.8 6 L4.2 9.5" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg>`;

function render() {
  const b = state.beat;
  const eyes = document.getElementById('sim-eyes');
  const wing = document.getElementById('sim-wing');

  eyes.className = 'notch-eyes' + (b === 5 ? ' is-wait' : b >= 6 ? ' is-done' : '');
  if (b === 0) wing.innerHTML = iconThink(true);
  else if (b === 1) wing.innerHTML = iconDone(16);
  else if (b === 2) wing.innerHTML = iconCanvas(true, 18);
  else if (b === 3) wing.innerHTML = iconType(true);
  else if (b === 4) wing.innerHTML = iconSketch(true, 18);
  else if (b === 5) wing.innerHTML = iconWait(18);
  else wing.innerHTML = iconDone(16);

  let html = `<div class="msg-user">Explain the export options and help me save Q4.pdf.</div>`;

  // WORKING BLOCK 1 (Beat 0 = live open; Beat >= 1 = collapsed "Worked")
  if (b === 0) {
    html += `<details class="work-block" open>
      <summary><span class="work-icon">${iconThink(true)}</span><span>Thinking</span>${CHEV}</summary>
      <div class="work-items">
        <div class="work-item is-live"><span>Inspecting Keynote window &amp; export sheet</span></div>
      </div>
    </details>`;
  } else {
    html += `<details class="work-block">
      <summary><span>Worked</span>${CHEV}</summary>
      <div class="work-items"><div class="work-item"><span>Inspected Keynote window &amp; export sheet</span></div></div>
    </details>`;
  }

  // PROSE (Beat >= 1)
  if (b >= 1) {
    html += `<div class="msg-ai">I put the export comparison on a canvas, opened Export, and filled in Q4.pdf. Click Save whenever you're ready.</div>`;
  }

  // WORKING BLOCK 2 (Beats 2..5 = live open with ONLY current step animating; Beats >= 6 = collapsed)
  if (b >= 2 && b <= 5) {
    const hdrIcon = b === 2 ? iconCanvas(true) : b === 3 ? iconType(true) : b === 4 ? iconSketch(true) : iconWait(14);
    const hdrText = b === 2 ? 'Presenting on screen' : b === 5 ? 'Waiting on you' : 'Guiding on screen';
    let items = '';
    // Step 1: Canvas
    items += `<div class="work-item ${b === 2 ? 'is-live' : ''}">
      <span class="work-icon">${iconCanvas(b === 2)}</span>
      <span>${b === 2 ? 'Showing <strong>Export options</strong>' : 'Showed Export options'}</span>
      <span class="sub-meta">canvas</span>
    </div>`;
    // Step 2: Key + Type
    if (b >= 3) {
      items += `<div class="work-item">
        <span class="work-icon">${iconKey()}</span>
        <span>Pressed <span class="kbd">⌘⇧E</span></span>
      </div>`;
      items += `<div class="work-item ${b === 3 ? 'is-live' : ''}">
        <span class="work-icon">${iconType(b === 3)}</span>
        <span>${b === 3 ? 'Typing <span class="mono-chip">Q4.pdf</span>' : 'Typed <span class="mono-chip">Q4.pdf</span>'}</span>
      </div>`;
    }
    // Step 3: Random Sketch
    if (b >= 4) {
      items += `<div class="work-item ${b === 4 ? 'is-live' : ''}">
        <span class="work-icon">${iconSketch(b === 4)}</span>
        <span>${b === 4 ? 'Circling <strong>Save</strong> on screen' : 'Circled Save on screen'}</span>
      </div>`;
    }
    // Step 4: wait_for
    if (b === 5) {
      items += `<div class="work-item is-wait">
        <span class="work-icon">${iconWait(14)}</span>
        <span>Waiting for you to click <strong>Save</strong></span>
      </div>`;
    }
    html += `<details class="work-block" open>
      <summary><span class="work-icon">${hdrIcon}</span><span>${hdrText}</span>${CHEV}</summary>
      <div class="work-items">${items}</div>
    </details>`;
  } else if (b >= 6) {
    html += `<details class="work-block">
      <summary><span>Guided</span><span class="work-count">· 4 steps</span>${CHEV}</summary>
      <div class="work-items">
        <div class="work-item"><span class="work-icon">${iconCanvas(false)}</span><span>Showed Export options</span></div>
        <div class="work-item"><span class="work-icon">${iconKey()}</span><span>Pressed <span class="kbd">⌘⇧E</span></span></div>
        <div class="work-item"><span class="work-icon">${iconType(false)}</span><span>Typed <span class="mono-chip">Q4.pdf</span></span></div>
        <div class="work-item"><span class="work-icon">${iconSketch(false)}</span><span>Circled Save on screen</span></div>
      </div>
    </details>`;
  }

  // RIGHT-JUSTIFIED USER ACTION ECHO (Beat >= 6)
  if (b >= 6) {
    html += `<div class="user-echo">${iconEchoClick()}<span>Clicked <strong>Save</strong></span><span class="app">Keynote</span></div>`;
  }

  // CONTINUATION + KEPT CANVAS PILL (Beat >= 7)
  if (b >= 7) {
    html += `<div class="msg-ai">Saved to Desktop. Your export comparison stays open if you need it.</div>`;
    html += `<div class="canvas-pill"><span class="canvas-dot"></span><span><strong>Export options</strong></span><span class="meta">kept</span><span class="show">Focus</span></div>`;
  }

  const reader = document.getElementById('sim-reader');
  reader.innerHTML = html;
  reader.scrollTop = reader.scrollHeight;

  document.getElementById('beat-caption').textContent = BEATS[b].label;
  document.getElementById('btn-play').textContent = state.playing ? 'Pause' : 'Play loop';
  document.querySelectorAll('.beat-pip').forEach((pip, i) => {
    pip.classList.toggle('is-now', i === b);
    pip.classList.toggle('is-past', i < b);
  });
  document.querySelectorAll('.icon-pick').forEach(btn => {
    btn.classList.toggle('is-active', btn.dataset.cicon === state.canvasIcon);
  });
}

let timer = null;
function scheduleNext() {
  clearTimeout(timer);
  if (!state.playing) return;
  timer = setTimeout(() => {
    state.beat = (state.beat + 1) % BEATS.length;
    render();
    scheduleNext();
  }, BEATS[state.beat].duration);
}

document.getElementById('btn-play').addEventListener('click', () => {
  state.playing = !state.playing;
  render();
  scheduleNext();
});

document.querySelectorAll('.beat-pip').forEach((pip, i) => {
  pip.addEventListener('click', () => {
    state.beat = i;
    render();
    scheduleNext();
  });
});

document.querySelectorAll('.icon-pick').forEach(btn => {
  btn.addEventListener('click', () => {
    state.canvasIcon = btn.dataset.cicon;
    state.beat = 2; // Jump to Presenting Canvas beat so you see it live immediately
    render();
    scheduleNext();
  });
});

document.querySelectorAll('[data-bg]').forEach(btn => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('[data-bg]').forEach(b => b.classList.remove('is-active'));
    btn.classList.add('is-active');
    document.getElementById('desktop-canvas').classList.toggle('is-light', btn.dataset.bg === 'light');
  });
});

render();
scheduleNext();
