// Canvas sound study: synthesizes all 6 E-major-pentatonic cues with Web Audio,
// draws waveforms, measures peak (dBFS) and length (ms), auditions alone or under a
// Phonon voice clip, and exports 48 kHz mono 16-bit PCM WAV files (< 30 KB each).

const SAMPLE_RATE = 48000;
const VOICE_CLIP = '/evals/visual-formats/runs/2026-11-24-p6b-animation-skill-vs-noskill/voice/02532aee738b9480.m4a';

const H2_GAIN = Math.pow(10, -14 / 20); // -14 dB
const H3_GAIN = Math.pow(10, -22 / 20); // -22 dB
const dbToGain = (db) => Math.pow(10, db / 20);

const CUES = [
  {
    id: 'canvasOpen',
    wired: true,
    lengthMs: 300,
    targetPeakDb: -22,
    desc: 'E5 (659.3 Hz), B5 (987.8 Hz) +45 ms; attack 6 ms, τ 90 ms; 2.5 kHz Q 0.8 breath noise to −30 dB.',
    render: (ctx, dur) => {
      const lpf = makeLpf(ctx, 6000);
      addTone(ctx, lpf, { freq: 659.3, start: 0, attack: 0.006, tau: 0.09, dur });
      addTone(ctx, lpf, { freq: 987.8, start: 0.045, attack: 0.006, tau: 0.09, dur: dur - 0.045 });
      lpf.connect(ctx.destination);
      // Breath noise: band-passed at 2.5 kHz (Q 0.8), rising to -30 dB relative to 0 dBFS over 80 ms, fading over 120 ms.
      const noise = makeNoiseBuffer(ctx, 0.22, 101);
      const src = ctx.createBufferSource();
      src.buffer = noise;
      const bpf = ctx.createBiquadFilter();
      bpf.type = 'bandpass';
      bpf.frequency.value = 2500;
      bpf.Q.value = 0.8;
      const g = ctx.createGain();
      const breathGain = dbToGain(-8); // -30 dB when cue is normalized to -22 dBFS
      g.gain.setValueAtTime(0.0001, 0);
      g.gain.linearRampToValueAtTime(breathGain, 0.08);
      g.gain.exponentialRampToValueAtTime(0.0001, 0.20);
      src.connect(bpf);
      bpf.connect(g);
      g.connect(ctx.destination);
      src.start(0);
      src.stop(0.21);
    },
  },
  {
    id: 'canvasClose',
    wired: true,
    lengthMs: 220,
    targetPeakDb: -26,
    desc: 'B5 (987.8 Hz), E5 (659.3 Hz) +40 ms; attack 6 ms, τ 70 ms; no breath.',
    render: (ctx, dur) => {
      const lpf = makeLpf(ctx, 6000);
      addTone(ctx, lpf, { freq: 987.8, start: 0, attack: 0.006, tau: 0.07, dur });
      addTone(ctx, lpf, { freq: 659.3, start: 0.04, attack: 0.006, tau: 0.07, dur: dur - 0.04 });
      lpf.connect(ctx.destination);
    },
  },
  {
    id: 'markLand',
    wired: true,
    lengthMs: 140,
    targetPeakDb: -24,
    desc: 'G♯6 (1661 Hz) falling 4% over 30 ms; attack 2 ms, τ 45 ms; 5 ms noise click at −36 dB.',
    render: (ctx, dur) => {
      const lpf = makeLpf(ctx, 6000);
      addTone(ctx, lpf, { freq: 1661, endFreq: 1661 * 0.96, glideDur: 0.03, start: 0, attack: 0.002, tau: 0.045, dur });
      lpf.connect(ctx.destination);
      const click = makeNoiseBuffer(ctx, 0.005, 202);
      const src = ctx.createBufferSource();
      src.buffer = click;
      const g = ctx.createGain();
      const clickGain = dbToGain(-12); // -36 dB when cue is normalized to -24 dBFS
      g.gain.setValueAtTime(clickGain, 0);
      g.gain.exponentialRampToValueAtTime(0.0001, 0.005);
      src.connect(g);
      g.connect(ctx.destination);
      src.start(0);
      src.stop(0.005);
    },
  },
  {
    id: 'listenStart',
    wired: false,
    lengthMs: 180,
    targetPeakDb: -24,
    desc: 'Audition only: glide E5 (659.3 Hz) → G♯5 (830.6 Hz) over 70 ms; τ 80 ms.',
    render: (ctx, dur) => {
      const lpf = makeLpf(ctx, 6000);
      addTone(ctx, lpf, { freq: 659.3, endFreq: 830.6, glideDur: 0.07, start: 0, attack: 0.006, tau: 0.08, dur });
      lpf.connect(ctx.destination);
    },
  },
  {
    id: 'listenEnd',
    wired: false,
    lengthMs: 180,
    targetPeakDb: -24,
    desc: 'Audition only: glide G♯5 (830.6 Hz) → E5 (659.3 Hz) over 70 ms; τ 80 ms.',
    render: (ctx, dur) => {
      const lpf = makeLpf(ctx, 6000);
      addTone(ctx, lpf, { freq: 830.6, endFreq: 659.3, glideDur: 0.07, start: 0, attack: 0.006, tau: 0.08, dur });
      lpf.connect(ctx.destination);
    },
  },
  {
    id: 'listenCancel',
    wired: false,
    lengthMs: 200,
    targetPeakDb: -26,
    desc: 'Audition only: B4 (493.88 Hz), G♯4 (415.30 Hz) +50 ms; 2 kHz LPF; τ 60 ms.',
    render: (ctx, dur) => {
      const lpf = makeLpf(ctx, 2000);
      addTone(ctx, lpf, { freq: 493.88, start: 0, attack: 0.006, tau: 0.06, dur });
      addTone(ctx, lpf, { freq: 415.30, start: 0.05, attack: 0.006, tau: 0.06, dur: dur - 0.05 });
      lpf.connect(ctx.destination);
    },
  },
];

function makeLpf(ctx, freq) {
  const f = ctx.createBiquadFilter();
  f.type = 'lowpass';
  f.frequency.value = freq;
  f.Q.value = 0.707;
  return f;
}

/** Deterministic PRNG noise buffer so exported WAVs are byte-reproducible. */
function makeNoiseBuffer(ctx, seconds, seed) {
  const len = Math.max(1, Math.round(seconds * SAMPLE_RATE));
  const buf = ctx.createBuffer(1, len, SAMPLE_RATE);
  const data = buf.getChannelData(0);
  let s = seed >>> 0;
  for (let i = 0; i < len; i++) {
    s = (1664525 * s + 1013904223) >>> 0;
    data[i] = (s / 0x80000000) - 1;
  }
  return buf;
}

function addTone(ctx, dest, { freq, endFreq, glideDur = 0, start = 0, attack = 0.006, tau = 0.08, dur = 0.2 }) {
  const harmonics = [[1, 1.0], [2, H2_GAIN], [3, H3_GAIN]];
  const env = ctx.createGain();
  env.gain.setValueAtTime(0.0001, start);
  env.gain.linearRampToValueAtTime(1.0, start + attack);
  // Exponential decay with time constant tau: g(t) = exp(-(t - attack) / tau)
  const decayEnd = Math.max(start + attack + 0.005, start + dur);
  env.gain.setTargetAtTime(0.0001, start + attack, tau);
  // Soft tail fade over last 8 ms to prevent click at end of buffer.
  env.gain.setValueAtTime(Math.max(0.0001, Math.exp(-(dur - attack - 0.008) / tau)), Math.max(start + attack, decayEnd - 0.008));
  env.gain.linearRampToValueAtTime(0, decayEnd);
  env.connect(dest);

  for (const [mult, amp] of harmonics) {
    const osc = ctx.createOscillator();
    osc.type = 'sine';
    osc.frequency.setValueAtTime(freq * mult, start);
    if (endFreq && glideDur > 0) {
      osc.frequency.exponentialRampToValueAtTime(endFreq * mult, start + glideDur);
    }
    const g = ctx.createGain();
    g.gain.value = amp;
    osc.connect(g);
    g.connect(env);
    osc.start(start);
    osc.stop(decayEnd + 0.002);
  }
}

async function renderCue(cue) {
  const frameCount = Math.round((cue.lengthMs / 1000) * SAMPLE_RATE);
  const Offline = window.OfflineAudioContext || window.webkitOfflineAudioContext;
  const ctx = new Offline(1, frameCount, SAMPLE_RATE);
  cue.render(ctx, cue.lengthMs / 1000);
  const rendered = await ctx.startRendering();
  const samples = new Float32Array(rendered.getChannelData(0));

  // Normalize peak to exact targetPeakDb.
  let maxAbs = 0;
  for (let i = 0; i < samples.length; i++) {
    const a = Math.abs(samples[i]);
    if (a > maxAbs) maxAbs = a;
  }
  const targetLinear = dbToGain(cue.targetPeakDb);
  const scale = maxAbs > 0 ? targetLinear / maxAbs : 1;
  for (let i = 0; i < samples.length; i++) samples[i] *= scale;

  // Re-measure peak after 16-bit PCM quantization.
  const wavBytes = encodeWav16Mono(samples, SAMPLE_RATE);
  let qPeak = 0;
  for (let i = 0; i < samples.length; i++) {
    const q = Math.max(-32768, Math.min(32767, Math.round(samples[i] * 32767))) / 32768;
    if (Math.abs(q) > qPeak) qPeak = Math.abs(q);
  }
  const measuredPeakDb = qPeak > 0 ? 20 * Math.log10(qPeak) : -Infinity;
  const measuredMs = (samples.length / SAMPLE_RATE) * 1000;
  return {
    cue,
    samples,
    wavBytes,
    measuredPeakDb,
    measuredMs,
    byteLength: wavBytes.byteLength,
  };
}

function encodeWav16Mono(samples, sampleRate) {
  const dataBytes = samples.length * 2;
  const buf = new ArrayBuffer(44 + dataBytes);
  const view = new DataView(buf);
  const str = (off, s) => { for (let i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i)); };
  str(0, 'RIFF');
  view.setUint32(4, 36 + dataBytes, true);
  str(8, 'WAVE');
  str(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); // PCM
  view.setUint16(22, 1, true); // mono
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  str(36, 'data');
  view.setUint32(40, dataBytes, true);
  let off = 44;
  for (let i = 0; i < samples.length; i++, off += 2) {
    const s = Math.max(-1, Math.min(1, samples[i]));
    view.setInt16(off, s < 0 ? Math.round(s * 32768) : Math.round(s * 32767), true);
  }
  return new Uint8Array(buf);
}

function drawWaveform(canvas, samples) {
  const ctx = canvas.getContext('2d');
  const w = canvas.width = 640;
  const h = canvas.height = 144;
  ctx.clearRect(0, 0, w, h);
  ctx.strokeStyle = 'rgba(11, 11, 12, 0.14)';
  ctx.beginPath();
  ctx.moveTo(0, h / 2);
  ctx.lineTo(w, h / 2);
  ctx.stroke();

  // Scale waveform visually relative to cue peak so low-volume cues (-24 dBFS) are clearly visible.
  let peak = 0;
  for (let i = 0; i < samples.length; i++) peak = Math.max(peak, Math.abs(samples[i]));
  const norm = peak > 0 ? (h * 0.42) / peak : 1;

  ctx.strokeStyle = '#1E8FEE';
  ctx.lineWidth = 1.5;
  ctx.beginPath();
  const step = Math.max(1, Math.floor(samples.length / w));
  for (let x = 0; x < w; x++) {
    let mn = 0, mx = 0;
    const base = x * step;
    for (let j = 0; j < step && base + j < samples.length; j++) {
      const v = samples[base + j];
      if (v < mn) mn = v;
      if (v > mx) mx = v;
    }
    ctx.moveTo(x + 0.5, h / 2 - mx * norm);
    ctx.lineTo(x + 0.5, h / 2 - mn * norm);
  }
  ctx.stroke();
}

let liveCtx = null;
const voiceAudio = new Audio(VOICE_CLIP);

function playRendered(item) {
  const AC = window.AudioContext || window.webkitAudioContext;
  liveCtx ??= new AC({ sampleRate: SAMPLE_RATE });
  if (liveCtx.state === 'suspended') liveCtx.resume();
  const underVoice = document.querySelector('#under-voice').checked;
  if (underVoice) {
    voiceAudio.currentTime = 0;
    voiceAudio.play().catch(() => {});
  }
  const buf = liveCtx.createBuffer(1, item.samples.length, SAMPLE_RATE);
  buf.copyToChannel(item.samples, 0);
  const src = liveCtx.createBufferSource();
  src.buffer = buf;
  src.connect(liveCtx.destination);
  src.start(liveCtx.currentTime + (underVoice ? 0.35 : 0));
}

function downloadWav(item) {
  const blob = new Blob([item.wavBytes], { type: 'audio/wav' });
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = `${item.cue.id}.wav`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

const renderedItems = [];
const grid = document.querySelector('#cues');

for (const cue of CUES) {
  const item = await renderCue(cue);
  renderedItems.push(item);
  const card = document.createElement('div');
  card.className = 'cue-card';
  card.innerHTML = `
    <div class="cue-head">
      <strong>${cue.id}</strong>
      <span class="badge">${cue.wired ? 'Wired' : 'Audition only'}</span>
    </div>
    <p class="cue-desc">${cue.desc}</p>
    <canvas class="wave"></canvas>
    <div class="metrics">
      <div class="metric"><span>Peak (target ${cue.targetPeakDb} dBFS)</span>${item.measuredPeakDb.toFixed(2)} dBFS</div>
      <div class="metric"><span>Length (target ${cue.lengthMs} ms)</span>${item.measuredMs.toFixed(1)} ms</div>
      <div class="metric"><span>48 kHz mono WAV</span>${(item.byteLength / 1024).toFixed(1)} KB</div>
    </div>
    <div class="cue-actions">
      <button class="play-btn">Play</button>
      <button class="dl-btn">Export WAV</button>
    </div>
  `;
  drawWaveform(card.querySelector('canvas.wave'), item.samples);
  card.querySelector('.play-btn').onclick = () => playRendered(item);
  card.querySelector('.dl-btn').onclick = () => downloadWav(item);
  grid.append(card);
}

document.querySelector('#export-all').onclick = () => {
  for (const item of renderedItems) downloadWav(item);
};

window.__soundStudyResults = renderedItems.map((item) => ({
  id: item.cue.id,
  wired: item.cue.wired,
  targetPeakDb: item.cue.targetPeakDb,
  measuredPeakDb: Number(item.measuredPeakDb.toFixed(2)),
  peakDiffDb: Number(Math.abs(item.measuredPeakDb - item.cue.targetPeakDb).toFixed(2)),
  targetMs: item.cue.lengthMs,
  measuredMs: Number(item.measuredMs.toFixed(1)),
  lengthDiffMs: Number(Math.abs(item.measuredMs - item.cue.lengthMs).toFixed(1)),
  byteLength: item.byteLength,
  wavBase64: btoa(String.fromCharCode(...item.wavBytes)),
}));
window.__soundStudyReady = true;
