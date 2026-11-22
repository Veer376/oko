import { parseOkoScore, buildBeats, evaluateTimeline } from './pacer.js?v=20261122-nib2';
import { PresentationRenderer, FINISHES, DEFAULT_TUNING, DEFAULT_NIB_TUNING } from './marks.js?v=20261122-nib2';

const PRESETS = [
  {
    id: 'code-walkthrough',
    name: 'Code Architecture (3 beats)',
    backdrop: 'editor',
    palette: 'glacier',
    score: `say("First, look at enqueueBeat — every say() call opens a beat and queues its marks without wall-clock guesses.")
ring(x: 270, y: 155, w: 465, h: 255, label: "1. enqueueBeat()")

say("When the first audio frame actually plays, onBeatAudioStart releases that exact beat to the overlay.")
arrow(from: [500, 415], to: [500, 492])
frame(x: 270, y: 498, w: 540, h: 245, label: "2. Audio clock callback")

say("Hit Build & Run here when you're ready, and notice how beat 1 quietly dimmed to keep the screen clean.")
point(x: 928, y: 44, label: "Build & Run")`,
  },
  {
    id: 'settings-guide',
    name: 'System Settings (3 beats)',
    backdrop: 'settings',
    palette: 'vermilion',
    score: `say("Start in the Privacy & Security pane on the left sidebar.")
ring(x: 22, y: 170, w: 235, h: 95, label: "Privacy & Security")

say("Make sure the Oko toggle is switched on so screen context and live overlays can run.")
arrow(from: [262, 220], to: [845, 290])
point(x: 882, y: 292, label: "Enable Oko")

say("If quick actions aren't responding yet, open Accessibility right below it.")
frame(x: 315, y: 425, w: 630, h: 165, label: "Accessibility permission")`,
  },
  {
    id: 'contrast-split',
    name: 'White / Black Contrast (2 beats)',
    backdrop: 'split',
    palette: 'amber',
    score: `say("Notice how the optical grounding halo keeps rings and arrows equally sharp across pure black and pure white.")
ring(x: 360, y: 210, w: 280, h: 185, label: "Crosses 50/50 split")
arrow(from: [220, 620], to: [770, 560], label: "Crisp on both halves")

say("Clear wipes the stage cleanly before pointing to a new spot on pure white.")
clear()
point(x: 720, y: 360, label: "Crisp on #FFFFFF")`,
  },
  {
    id: 'edge-clamping',
    name: 'Edge & Corner Clamping (2 beats)',
    backdrop: 'paper',
    palette: 'orchid',
    score: `say("Marks right against the top-left and top-right corners automatically flip and clamp their smoked-glass pills inside the viewport.")
ring(x: 10, y: 14, w: 120, h: 75, label: "Top-left clamped pill")
point(x: 985, y: 26, label: "Top-right clamped pill")

say("Bottom corners stay clear of the live caption bar so nothing ever clips or collides.")
frame(x: 760, y: 740, w: 220, h: 120, label: "Bottom-right safe margin")`,
  },
];

// DOM elements
const finishStrip = document.getElementById('finish-strip');
const markTuner = document.getElementById('mark-tuner');
const nibTuner = document.getElementById('nib-tuner');
const presetStrip = document.getElementById('preset-strip');
const backdropSelect = document.getElementById('backdrop-select');
const paletteSelect = document.getElementById('palette-select');
const glassSelect = document.getElementById('glass-select');
const coordReadout = document.getElementById('coord-readout');
const stageViewport = document.getElementById('stage-viewport');
const marksCanvas = document.getElementById('marks-canvas');
const marksOverlay = document.getElementById('marks-overlay');
const interruptToast = document.getElementById('interrupt-toast');
const captionBadge = document.getElementById('caption-badge');
const captionText = document.getElementById('caption-text');
const captionProgressFill = document.getElementById('caption-progress-fill');
const playBtn = document.getElementById('play-btn');
const prevBtn = document.getElementById('prev-btn');
const nextBtn = document.getElementById('next-btn');
const replayBtn = document.getElementById('replay-btn');
const timelineScrubber = document.getElementById('timeline-scrubber');
const timeReadout = document.getElementById('time-readout');
const beatReadout = document.getElementById('beat-readout');
const scrollBtn = document.getElementById('scroll-btn');
const bargeBtn = document.getElementById('barge-btn');
const voiceToggle = document.getElementById('voice-toggle');
const reducedMotionToggle = document.getElementById('reduced-motion-toggle');
const scoreEditor = document.getElementById('score-editor');
const parseStatus = document.getElementById('parse-status');
const beatList = document.getElementById('beat-list');

const renderer = new PresentationRenderer(marksCanvas, marksOverlay);

// Studio state
const urlFinish = new URLSearchParams(window.location.search).get('finish');
const initialFinish = FINISHES.some((f) => f.id === urlFinish) ? urlFinish : 'baseline';
const state = {
  presetId: PRESETS[0].id,
  finish: initialFinish,
  tuning: { ...DEFAULT_TUNING },
  nibTuning: { ...DEFAULT_NIB_TUNING },
  beats: [],
  totalDuration: 0,
  time: 0,
  playing: false,
  lastFrameMs: 0,
  palette: 'glacier',
  glassStyle: 'smoke',
  reducedMotion: window.matchMedia?.('(prefers-reduced-motion: reduce)').matches || false,
  voiceEnabled: false,
  lastSpokenBeat: -1,
  scrollInvalidatedAt: null,
  bargeInAt: null,
};

reducedMotionToggle.checked = state.reducedMotion;

function stopSpeech() {
  if ('speechSynthesis' in window) {
    window.speechSynthesis.cancel();
  }
}

function speakBeatIfNeeded(beatIndex) {
  if (!state.voiceEnabled || !state.playing) return;
  if (beatIndex < 0 || beatIndex === state.lastSpokenBeat) return;
  const beat = state.beats[beatIndex];
  if (!beat || !beat.text) return;
  state.lastSpokenBeat = beatIndex;
  if ('speechSynthesis' in window) {
    window.speechSynthesis.cancel();
    const utter = new SpeechSynthesisUtterance(beat.text);
    utter.rate = 1.04;
    window.speechSynthesis.speak(utter);
  }
}

function clearInterrupts() {
  state.scrollInvalidatedAt = null;
  state.bargeInAt = null;
  stageViewport.removeAttribute('data-scrolled');
  interruptToast.hidden = true;
}

function reparseScore(resetTime = false) {
  const { calls, errors } = parseOkoScore(scoreEditor.value);
  const { beats, totalDuration } = buildBeats(calls, 1.0);
  state.beats = beats;
  state.totalDuration = Math.max(0.5, totalDuration);

  timelineScrubber.max = state.totalDuration.toFixed(2);
  if (resetTime) {
    state.time = 0;
    state.lastSpokenBeat = -1;
    clearInterrupts();
  } else {
    state.time = Math.min(state.time, state.totalDuration);
  }

  if (errors.length) {
    parseStatus.classList.add('has-error');
    parseStatus.textContent = `⚠ ${errors[0]} (${calls.length} valid calls)`;
  } else {
    parseStatus.classList.remove('has-error');
    const markCount = calls.filter((c) => c.type !== 'say').length;
    parseStatus.textContent = `Parsed ${beats.length} beats · ${markCount} marks · ${state.totalDuration.toFixed(1)}s`;
  }

  renderBeatList();
  renderFrame();
}

function renderBeatList() {
  beatList.innerHTML = '';
  state.beats.forEach((beat, idx) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'beat-item';
    btn.dataset.beatIndex = String(idx);
    const marksHtml = beat.marks
      .map((m) => `<span class="mark-tag">${m.type}()${m.label ? ` · ${escapeHtml(m.label)}` : ''}</span>`)
      .join('');
    btn.innerHTML = `
      <div class="beat-item__top">
        <span>Beat ${idx + 1}</span>
        <span>${beat.startTime.toFixed(1)}s – ${beat.endTime.toFixed(1)}s</span>
      </div>
      <div class="beat-item__text">${escapeHtml(beat.text || '(Silent beat)')}</div>
      <div class="beat-item__marks">${marksHtml}</div>
    `;
    btn.addEventListener('click', () => {
      clearInterrupts();
      state.time = beat.startTime + 0.01;
      state.lastSpokenBeat = -1;
      if (state.playing) speakBeatIfNeeded(idx);
      renderFrame();
    });
    beatList.appendChild(btn);
  });
}

function escapeHtml(str) {
  return String(str).replace(/[&<>"']/g, (c) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  }[c]));
}

function selectPreset(preset) {
  state.presetId = preset.id;
  stopSpeech();
  clearInterrupts();
  scoreEditor.value = preset.score;
  backdropSelect.value = preset.backdrop;
  stageViewport.dataset.backdrop = preset.backdrop;
  paletteSelect.value = preset.palette;
  state.palette = preset.palette;

  for (const chip of presetStrip.querySelectorAll('.preset-chip')) {
    chip.setAttribute('aria-pressed', String(chip.dataset.presetId === preset.id));
  }

  reparseScore(true);
  startPlayback();
}

function startPlayback() {
  if (state.time >= state.totalDuration - 0.05) {
    state.time = 0;
    state.lastSpokenBeat = -1;
    clearInterrupts();
  }
  state.playing = true;
  state.lastFrameMs = performance.now();
  playBtn.textContent = '❚❚ Pause';
}

function pausePlayback() {
  state.playing = false;
  stopSpeech();
  playBtn.textContent = '▶ Play';
}

function stepBeat(delta) {
  if (!state.beats.length) return;
  clearInterrupts();
  const evalState = evaluateTimeline(state.beats, state.time);
  const nextIdx = Math.max(0, Math.min(state.beats.length - 1, evalState.activeBeatIndex + delta));
  state.time = state.beats[nextIdx].startTime + 0.02;
  state.lastSpokenBeat = -1;
  if (state.playing) speakBeatIfNeeded(nextIdx);
  renderFrame();
}

function renderFrame() {
  const evalState = evaluateTimeline(state.beats, state.time, {
    reducedMotion: state.reducedMotion,
    scrollInvalidatedAt: state.scrollInvalidatedAt,
    bargeInAt: state.bargeInAt,
  });

  if (state.playing && !evalState.clearedReason) {
    speakBeatIfNeeded(evalState.activeBeatIndex);
  }

  renderer.render(evalState, {
    finish: state.finish,
    palette: state.palette,
    backdrop: backdropSelect.value,
    tuning: state.tuning,
    nibTuning: state.nibTuning,
    glassStyle: state.glassStyle,
    reducedMotion: state.reducedMotion,
  });

  timelineScrubber.value = state.time.toFixed(2);
  timeReadout.textContent = `${state.time.toFixed(1)}s / ${state.totalDuration.toFixed(1)}s`;

  if (evalState.activeBeat) {
    const idx = evalState.activeBeatIndex;
    beatReadout.textContent = `Beat ${idx + 1} / ${state.beats.length}`;
    captionBadge.textContent = `Beat ${idx + 1}/${state.beats.length}`;
    captionText.textContent = evalState.activeBeat.text || '…';
    captionProgressFill.style.width = `${(evalState.beatProgress * 100).toFixed(1)}%`;

    for (const el of beatList.querySelectorAll('.beat-item')) {
      el.setAttribute('aria-current', Number(el.dataset.beatIndex) === idx ? 'step' : 'false');
    }
  } else {
    beatReadout.textContent = 'No beats';
    captionBadge.textContent = 'Idle';
    captionText.textContent = 'Add say() and mark calls in the score panel.';
    captionProgressFill.style.width = '0%';
  }

  if (evalState.clearedReason === 'scroll') {
    interruptToast.hidden = false;
    interruptToast.textContent = 'Cleared on scroll ≥ 24pt';
  } else if (evalState.clearedReason === 'barge-in') {
    interruptToast.hidden = false;
    interruptToast.textContent = 'Stopped on barge-in';
  } else {
    interruptToast.hidden = true;
  }
}

function tick(nowMs) {
  if (state.playing) {
    const dt = Math.min(0.1, (nowMs - state.lastFrameMs) / 1000);
    state.lastFrameMs = nowMs;
    state.time += dt;
    if (state.time >= state.totalDuration) {
      state.time = state.totalDuration;
      pausePlayback();
    }
  }
  renderFrame();
  requestAnimationFrame(tick);
}

// Build preset chips
function selectFinish(finishId, replay = true) {
  state.finish = finishId;
  for (const card of finishStrip.querySelectorAll('.finish-card')) {
    card.setAttribute('aria-pressed', String(card.dataset.finishId === finishId));
  }
  if (markTuner) markTuner.hidden = finishId !== 'baseline';
  if (nibTuner) nibTuner.hidden = finishId !== 'nib';
  if (replay) {
    clearInterrupts();
    state.time = 0;
    state.lastSpokenBeat = -1;
    startPlayback();
  }
  renderFrame();
}

FINISHES.forEach((finish) => {
  const btn = document.createElement('button');
  btn.type = 'button';
  btn.className = 'finish-card';
  btn.dataset.finishId = finish.id;
  btn.setAttribute('aria-pressed', String(finish.id === state.finish));
  btn.innerHTML = `<strong>${finish.name}</strong><small>${finish.tag}</small><p>${finish.summary}</p>`;
  btn.addEventListener('click', () => selectFinish(finish.id, true));
  finishStrip.appendChild(btn);
});

PRESETS.forEach((preset) => {
  const btn = document.createElement('button');
  btn.type = 'button';
  btn.className = 'preset-chip';
  btn.dataset.presetId = preset.id;
  btn.textContent = preset.name;
  btn.addEventListener('click', () => selectPreset(preset));
  presetStrip.appendChild(btn);
});

// Wire controls
backdropSelect.addEventListener('change', () => {
  stageViewport.dataset.backdrop = backdropSelect.value;
});
paletteSelect.addEventListener('change', () => {
  state.palette = paletteSelect.value;
});
glassSelect.addEventListener('change', () => {
  state.glassStyle = glassSelect.value;
});

playBtn.addEventListener('click', () => {
  if (state.playing) pausePlayback();
  else startPlayback();
});
prevBtn.addEventListener('click', () => stepBeat(-1));
nextBtn.addEventListener('click', () => stepBeat(1));
replayBtn.addEventListener('click', () => {
  clearInterrupts();
  state.time = 0;
  state.lastSpokenBeat = -1;
  startPlayback();
});

timelineScrubber.addEventListener('input', () => {
  clearInterrupts();
  state.time = Number(timelineScrubber.value);
  state.lastSpokenBeat = -1;
  stopSpeech();
  renderFrame();
});

scrollBtn.addEventListener('click', () => {
  state.scrollInvalidatedAt = state.time;
  stageViewport.dataset.scrolled = 'true';
  renderFrame();
});

bargeBtn.addEventListener('click', () => {
  state.bargeInAt = state.time;
  pausePlayback();
  renderFrame();
});

voiceToggle.addEventListener('change', () => {
  state.voiceEnabled = voiceToggle.checked;
  if (!state.voiceEnabled) stopSpeech();
});

reducedMotionToggle.addEventListener('change', () => {
  state.reducedMotion = reducedMotionToggle.checked;
});

let editTimer = null;
scoreEditor.addEventListener('input', () => {
  clearTimeout(editTimer);
  editTimer = setTimeout(() => reparseScore(false), 160);
});

stageViewport.addEventListener('mousemove', (e) => {
  const rect = stageViewport.getBoundingClientRect();
  const nx = Math.max(0, Math.min(1000, Math.round(((e.clientX - rect.left) / rect.width) * 1000)));
  const ny = Math.max(0, Math.min(1000, Math.round(((e.clientY - rect.top) / rect.height) * 1000)));
  coordReadout.textContent = `x: ${nx}   y: ${ny}`;
});
stageViewport.addEventListener('mouseleave', () => {
  coordReadout.textContent = 'x: —   y: —';
});

window.addEventListener('keydown', (e) => {
  if (e.target === scoreEditor || e.target.tagName === 'INPUT' || e.target.tagName === 'SELECT') return;
  if (e.code === 'Space') {
    e.preventDefault();
    if (state.playing) pausePlayback();
    else startPlayback();
  } else if (e.key === 'ArrowRight') {
    e.preventDefault();
    stepBeat(1);
  } else if (e.key === 'ArrowLeft') {
    e.preventDefault();
    stepBeat(-1);
  } else if (e.key === 's' || e.key === 'S') {
    scrollBtn.click();
  } else if (e.key === 'Escape') {
    bargeBtn.click();
  }
});

window.addEventListener('resize', () => renderFrame());

const bindRange = (id, outId, fmt, apply) => {
  const el = document.getElementById(id);
  const out = document.getElementById(outId);
  if (!el) return;
  el.addEventListener('input', () => {
    const v = Number(el.value);
    if (out) out.textContent = fmt(v);
    apply(v);
    renderFrame();
  });
};

bindRange('base-border', 'val-base-border', (v) => `${v.toFixed(2)}px`, (v) => { state.tuning.borderWidth = v; });
bindRange('base-corner', 'val-base-corner', (v) => `${v.toFixed(2)}px`, (v) => { state.tuning.cornerWidth = v; });
bindRange('base-radius', 'val-base-radius', (v) => `${v}px`, (v) => { state.tuning.radius = v; });
bindRange('base-dot-len', 'val-base-dot-len', (v) => `${v}px`, (v) => { state.tuning.dotLen = v; });
bindRange('base-dot-gap', 'val-base-dot-gap', (v) => `${v}px`, (v) => { state.tuning.dotGap = v; });
bindRange('base-naturalness', 'val-base-naturalness', (v) => `${v}%`, (v) => { state.tuning.naturalness = v / 100; });
bindRange('base-wash', 'val-base-wash', (v) => `${v}%`, (v) => { state.tuning.wash = v / 100; });

bindRange('nib-width', 'val-nib-width', (v) => `${v.toFixed(2)}px`, (v) => { state.nibTuning.strokeWidth = v; });
bindRange('nib-head', 'val-nib-head', (v) => `${v}px`, (v) => { state.nibTuning.headLen = v; });
bindRange('nib-fade', 'val-nib-fade', (v) => `${v.toFixed(2)}s`, (v) => { state.nibTuning.glowFade = v; });
bindRange('nib-overshoot', 'val-nib-overshoot', (v) => `${v}%`, (v) => { state.nibTuning.overshoot = v / 100; });

const nibTaperEl = document.getElementById('nib-taper');
if (nibTaperEl) {
  nibTaperEl.addEventListener('change', () => {
    state.nibTuning.taper = nibTaperEl.checked;
    renderFrame();
  });
}

selectFinish(state.finish, false);
selectPreset(PRESETS[0]);
requestAnimationFrame(tick);
