// Review viewer for evals/visual-formats runs. Draws each answer with the canvas renderer, replays it
// at Oko's pace with the run's recorded voice (voice.py) when it has one, lists what Oko would report, and saves your verdicts to runs/<run>/review.json
// through serve.py. Nothing here scores an answer; the numbers shown are what the runner recorded.
import { Stage, fontsReady } from '/Design/present/canvas/render.js';
import { ready, liftableBlocks, escapeHtml } from '/Design/present/canvas/markdown.js';
import { buildTimeline } from '/Design/present/canvas/timeline.js';

const Q2 = ['04', '05', '07', '08', '09', '12', '17', '21', '24', '27', '31', '36', '39', '41', '45', '47'];
const TAGS = ['overlap', 'cut off', 'link missed', 'mark missed', 'too much', 'too little', 'wrong data', 'timing'];
const CHECKS = [
  'Readable: nothing overlaps, is cut off or runs off a canvas',
  'Every arrow and mark lands on what its sentence is about',
  'The right amount: a canvas only when it helps more than a sentence',
  'Numbers and facts match what the task gave',
  'Parts appear with their sentence; the voice doesn’t wait long',
];

const $ = (s) => document.querySelector(s);
const spec = await fetch('/Design/present/canvas/spec.json').then((r) => r.json());
await ready();
await fontsReady();

const state = {
  runs: [], name: null, run: null, files: new Set(), key: {}, review: { answers: {}, compare: {} },
  mode: null, repeat: 1, task: null, filter: 'all', t: 0, playing: false,
  fade: true, light: true, theme: 'light', zoom: 'canvases', cache: new Map(),
  voice: null, speak: true, speaker: 0,
};
const voiceEl = new Audio();
let voiceAt = null;
let views = [];
let duration = 1;
let lastDrawKey = '';
let saveTimer = null;

// ── Data ───────────────────────────────────────────────────────────────────

async function getJSON(url) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(`${url}: ${r.status}`);
  return r.json();
}

async function loadAnswer(task, format, repeat) {
  const file = `${task}-${format}-${repeat}.json`;
  if (!state.files.has(file)) return null;
  if (!state.cache.has(file)) state.cache.set(file, getJSON(`/evals/visual-formats/runs/${state.name}/answers/${file}`).catch(() => null));
  return state.cache.get(file);
}

function saveReview() {
  clearTimeout(saveTimer);
  $('#side .saved') && ($('#side .saved').textContent = 'Saving…');
  saveTimer = setTimeout(async () => {
    const r = await fetch(`/api/review?name=${encodeURIComponent(state.name)}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(state.review) });
    const note = $('#side .saved');
    if (note) note.textContent = r.ok ? `Saved to runs/${state.name}/review.json` : 'Couldn’t save. Is serve.py running?';
    renderTaskList();
  }, 300);
}

// ── Header ─────────────────────────────────────────────────────────────────

function seg(el, items, selected, onPick) {
  el.replaceChildren(...items.map(([value, label]) => {
    const b = document.createElement('button');
    b.textContent = label;
    b.setAttribute('role', 'tab');
    b.setAttribute('aria-selected', String(value === selected));
    b.onclick = () => onPick(value);
    return b;
  }));
}

function renderHeader() {
  const formats = state.run.formats;
  const modes = formats.map((f) => [f, f]);
  if (formats.length > 1) modes.push(['compare', 'Blind A/B']);
  seg($('#mode'), modes, state.mode, (m) => { state.mode = m; renderHeader(); showTask(); });
  seg($('#zoom'), [['canvases', 'Canvases'], ['screen', 'Screen']], state.zoom, (z) => { state.zoom = z; renderHeader(); writeHash(); layoutStages(); drawAt(state.t); });
  seg($('#repeat'), Array.from({ length: state.run.repeats }, (_, i) => [i + 1, `${i + 1}`]), state.repeat, (r) => { state.repeat = r; renderHeader(); showTask(); });
  seg($('#filter'), [['all', `All ${state.run.tasks.length}`], ['q2', 'Words 16']], state.filter, (f) => { state.filter = f; renderHeader(); renderTaskList(); });
}

function taskIds() {
  return state.run.tasks.filter((id) => state.filter === 'all' || Q2.includes(id));
}

function renderTaskList() {
  const list = $('#taskList');
  list.replaceChildren(...taskIds().map((id) => {
    const t = state.run.taskMeta[id];
    const li = document.createElement('li');
    li.setAttribute('aria-current', String(id === state.task));
    const dots = Array.from({ length: state.run.repeats }, (_, i) => {
      const r = i + 1;
      if (state.mode === 'compare') {
        const c = state.review.compare[`${id}-${r}`];
        return `<span class="dot ${c ? (c.better === 'same' ? 'same' : 'works') : ''}"></span>`;
      }
      const v = state.review.answers[`${id}-${state.mode}-${r}`];
      return `<span class="dot ${v?.verdict || ''}"></span>`;
    }).join('');
    li.innerHTML = `<span class="id">${id}</span><span class="name">${escapeHtml(t?.title || '')}</span><span class="dots">${dots}</span>`;
    li.onclick = () => { state.task = id; renderTaskList(); showTask(); };
    return li;
  }));
}

// ── Stages ─────────────────────────────────────────────────────────────────

async function showTask() {
  stop();
  writeHash();
  const task = state.run.taskMeta[state.task];
  const screen = state.run.screens?.[task.screen]?.window;
  const formats = state.mode === 'compare' ? ['A', 'B'].map((l) => [l, state.key[l]]).filter(([, f]) => f) : [[null, state.mode]];
  const host = $('#stages');
  host.replaceChildren();
  views = [];
  for (const [letter, format] of formats) {
    const wrap = document.createElement('div');
    wrap.className = 'stage-wrap';
    const label = document.createElement('div');
    label.className = 'stage-label';
    const frame = document.createElement('div');
    frame.className = 'frame';
    wrap.append(label, frame);
    host.append(wrap);
    // A run may label an arm with its own name (`app`, `html+skill`); its jobs say which spec format it is.
    const specFormat = state.run.jobs.find((j) => j.format === format)?.baseFormat ?? format;
    const stage = new Stage(frame, { spec, format: specFormat });
    stage.onOpenLink = (url) => window.open(url, '_blank', 'noopener');
    stage.setTheme(state.theme);
    // A diagram draws a moment after the stage; refresh the labels and the issue list then.
    stage.onRedraw = () => {
      // A diagram's size changes the drawn region, so the zoom is measured again at the end state.
      if (state.t >= duration - 1e-6) { measureRegions(); layoutStages(); drawAt(state.t); }
      for (const v of views) v.label.innerHTML = labelFor(v);
      if (!$('#side').contains(document.activeElement)) renderSide(); // never under a note being typed
    };
    const answer = await loadAnswer(state.task, format, state.repeat);
    const seconds = state.voice ? (text) => state.voice[text]?.seconds : undefined;
    const tl = answer ? buildTimeline(answer, { lift: liftableBlocks, seconds }) : null;
    views.push({ letter, format, stage, frame, wrap, label, answer, tl });
    await stage.setScreen({ src: `/evals/visual-formats/screens/${task.screen}.png`, window: screen && { x: screen.x, y: screen.y, w: screen.w, h: screen.h } });
  }
  duration = Math.max(1, ...views.map((v) => v.tl?.duration || 0));
  layoutStages();
  state.t = duration;
  lastDrawKey = '';
  drawAt(state.t);
  // Zoom to what the finished answer drew, so the frame holds still while it plays.
  measureRegions();
  layoutStages();
  drawAt(state.t);
  renderTrack();
  renderSide();
  renderVoice();
}

const FULL = { x: 0, y: 0, w: 1280, h: 800 };
const GAP = 12, LABEL = 28, MAX_ZOOM = 2.2;

/** The region each view shows: everything it drew, in the Canvases zoom; the whole screen otherwise. */
function measureRegions() {
  for (const v of views) v.region = v.stage.drawnRegion() || FULL;
}

/** Sizes the frames as large as the space allows: side by side or stacked, whichever is bigger. */
function layoutStages() {
  const host = $('#stages');
  const n = Math.max(1, views.length);
  const regions = views.map((v) => (state.zoom === 'canvases' && v.region ? v.region : FULL));
  const W = host.clientWidth, H = host.clientHeight;
  const fit = (w, h) => Math.min(MAX_ZOOM, ...regions.map((r) => Math.min(w / r.w, (h - LABEL) / r.h)));
  const row = fit((W - GAP * (n - 1)) / n, H);
  const column = fit(W, (H - GAP * (n - 1)) / n);
  const stacked = n > 1 && column > row;
  host.classList.toggle('stacked', stacked);
  const scale = stacked ? column : row;
  views.forEach((v, i) => {
    const r = regions[i];
    v.frame.style.width = `${r.w * scale}px`;
    v.frame.style.height = `${v.stage.showRegion(r, r.w * scale)}px`;
    v.wrap.style.width = `${r.w * scale}px`;
  });
  lastDrawKey = '';
}

/** The beat of the sentence being spoken at t, when lighting is on; null between sentences. */
function litAt(v, t) {
  return state.light ? v.tl?.captionAt(t)?.beat ?? null : null;
}

function drawAt(t, { animate = false } = {}) {
  const key = views.map((v) => (v.tl ? `${v.tl.items.filter((i) => i.t <= t).length}:${state.fade ? v.tl.beatAt(t) : '-'}:${litAt(v, t) ?? '-'}` : 'x')).join('|');
  if (key !== lastDrawKey) {
    lastDrawKey = key;
    for (const v of views) {
      v.frame.querySelector('.missing')?.remove();
      if (!v.tl) {
        v.stage.reset();
        v.stage.render();
        const m = document.createElement('div');
        m.className = 'missing';
        m.textContent = 'No answer recorded for this job yet.';
        v.frame.append(m);
        continue;
      }
      v.stage.reset();
      const visibleItems = v.tl.items.filter((item) => item.t <= t);
      const completedIndices = new Set(visibleItems.filter((item) => item.kind === 'statement').map((item) => item.index));
      const latestPartialByIndex = new Map();
      for (const item of visibleItems) {
        if (item.kind === 'partial' && !completedIndices.has(item.index)) latestPartialByIndex.set(item.index, item);
      }
      for (const item of visibleItems) {
        const meta = { ...item, fresh: animate && item.t > t - 0.4 };
        if (item.kind === 'lift') v.stage.lift(item.markdown, meta);
        else if (item.kind === 'partial') {
          if (latestPartialByIndex.get(item.index) === item) v.stage.applyPartial(item.raw, meta);
        } else {
          v.stage.apply(item.raw, meta);
        }
      }
      v.stage.render({ beat: state.fade ? v.tl.beatAt(t) : undefined, lit: litAt(v, t) });
    }
    markStatements(t);
  }
  renderCaption(t);
  $('#clock').textContent = `${t.toFixed(1)} / ${duration.toFixed(1)} s`;
  $('#time').value = String(Math.round((t / duration) * 1000));
  for (const v of views) v.label.innerHTML = labelFor(v);
}

function renderCaption(t) {
  const el = $('#caption');
  const lines = views.map((v) => {
    if (!v.tl) return null;
    const c = v.tl.captionAt(t);
    const waiting = v.tl.waits.find((w) => w.from <= t && t < w.to);
    const prefix = v.letter ? `${v.letter}: ` : '';
    if (c) return { text: `${prefix}${c.text}`, waiting: false };
    if (waiting) return { text: `${prefix}The voice is waiting for the model…`, waiting: true };
    return null;
  }).filter(Boolean);
  el.classList.toggle('waiting', lines.length > 0 && lines.every((l) => l.waiting));
  el.innerHTML = lines.length ? lines.map((l) => escapeHtml(l.text)).join('<br>') : '&nbsp;';
}

function labelFor(v) {
  const name = v.letter ? `Answer ${v.letter}` : v.format;
  if (!v.tl) return `<span>${escapeHtml(name)}</span>`;
  const f = v.tl.facts;
  const issues = v.stage.issues.length + v.stage.layoutIssues.length;
  const bits = [
    f.firstSound !== null ? `voice ${f.firstSound.toFixed(1)} s` : 'silent',
    f.firstPart !== null ? `first part ${f.firstPart.toFixed(1)} s` : 'no parts',
    f.waits ? `${f.waits} wait${f.waits > 1 ? 's' : ''} (${f.waitSeconds.toFixed(1)} s)` : 'no waits',
    issues ? `${issues} issue${issues > 1 ? 's' : ''}` : null,
  ].filter(Boolean);
  return `<span>${escapeHtml(name)}</span><span class="facts">${bits.join(' · ')}</span>`;
}

function renderTrack() {
  const svg = $('#track');
  const rows = views.filter((v) => v.tl);
  const h = 20, rowH = h / Math.max(1, rows.length);
  const x = (t) => (t / duration) * 1000;
  svg.setAttribute('viewBox', `0 0 1000 ${h}`);
  svg.innerHTML = rows.map((v, i) => {
    const y = i * rowH;
    const speech = v.tl.speech.map((s) => `<rect class="track-speech" x="${x(s.start)}" y="${y + rowH * 0.3}" width="${Math.max(1, x(s.end) - x(s.start) - 1)}" height="${rowH * 0.4}"/>`).join('');
    const waits = v.tl.waits.map((w) => `<rect class="track-wait" x="${x(w.from)}" y="${y + rowH * 0.15}" width="${Math.max(1, x(w.to) - x(w.from))}" height="${rowH * 0.7}"/>`).join('');
    const items = v.tl.items.filter((it) => !it.isSay).map((it) => `<rect class="track-item" x="${x(it.t)}" y="${y}" width="1.6" height="${rowH}"/>`).join('');
    return speech + waits + items;
  }).join('');
}

// ── Side panel ─────────────────────────────────────────────────────────────

function field(label, value) {
  return value ? `<dt>${label}</dt><dd>${value}</dd>` : '';
}

function renderSide() {
  const task = state.run.taskMeta[state.task];
  const side = $('#side');
  const taskHtml = `
    <section>
      <h3>Task ${escapeHtml(task.id)} · ${escapeHtml(task.title)}</h3>
      <p class="say">“${escapeHtml(task.say)}”</p>
      ${task.given?.length ? `<div class="given">${escapeHtml(task.given.join('\n'))}</div>` : ''}
      <p class="good"><b>A good answer:</b> ${escapeHtml(task.good_answer || '')}</p>
      <dl class="facts-grid meta">
        ${field('Needs', escapeHtml((task.needs || []).join(', ')))}
        ${field('Visuals', task.panels ? escapeHtml(String(task.panels)) : '')}
        ${field('Links', escapeHtml((task.links || []).join('; ')))}
        ${field('Point at', escapeHtml((task.point_at || []).join('; ')))}
        ${field('Screen', escapeHtml(task.screen))}
      </dl>
    </section>`;
  side.innerHTML = taskHtml + (state.mode === 'compare' ? compareHtml() : reviewHtml()) + views.map(answerHtml).join('');
  wireSide();
}

function reviewHtml() {
  const k = `${state.task}-${state.mode}-${state.repeat}`;
  const v = state.review.answers[k] || {};
  return `
    <section>
      <h3>Your review · repeat ${state.repeat}</h3>
      <ul class="checklist">${CHECKS.map((c) => `<li>${c}</li>`).join('')}</ul>
      <div class="verdict">
        <button class="works" data-verdict="works" aria-pressed="${v.verdict === 'works'}">✓ Works</button>
        <button class="broken" data-verdict="broken" aria-pressed="${v.verdict === 'broken'}">✗ Broken</button>
      </div>
      <div class="tags">${TAGS.map((t) => `<button data-tag="${t}" aria-pressed="${(v.tags || []).includes(t)}">${t}</button>`).join('')}</div>
      <textarea placeholder="What broke, or anything worth remembering">${escapeHtml(v.note || '')}</textarea>
      <div class="saved"></div>
    </section>`;
}

function compareHtml() {
  const c = state.review.compare[`${state.task}-${state.repeat}`] || {};
  return `
    <section>
      <h3>Which looks better? · repeat ${state.repeat}</h3>
      <p class="meta">Formats are hidden. Judge how it looks and reads, not which you expect.</p>
      <div class="verdict">
        ${['A', 'same', 'B'].map((b) => `<button class="pick" data-better="${b}" aria-pressed="${c.better === b}">${b === 'same' ? 'Same' : `${b} better`}</button>`).join('')}
      </div>
      <textarea placeholder="Why">${escapeHtml(c.note || '')}</textarea>
      <div class="saved"></div>
    </section>`;
}

function answerHtml(v) {
  const title = v.letter ? `Answer ${v.letter}` : 'Answer';
  if (!v.answer) return `<section><h3>${title}</h3><p class="meta">Not recorded yet.</p></section>`;
  const a = v.answer, f = v.tl.facts, u = a.usage || {};
  const issues = [
    ...v.stage.issues.map((i) => ({ ...i, kind: i.level })),
    ...v.stage.layoutIssues.map((i) => ({ ...i, kind: 'layout' })),
  ];
  const tools = (a.events || []).filter((e) => e.type === 'toolCall');
  const commentary = (a.events || []).filter((e) => e.type === 'commentary').map((e) => e.text).join('');
  const statements = (a.events || []).filter((e) => e.type === 'statement');
  const bad = new Set(issues.map((i) => i.index));
  const fmt = (x) => (x === null || x === undefined ? '—' : `${x.toFixed(1)} s`);
  return `
    <section data-view="${v.letter || ''}">
      <h3>${title}</h3>
      <dl class="facts-grid">
        ${field('Voice starts', fmt(f.firstSound))}
        ${field('First part', fmt(f.firstPart))}
        ${field('Voice waits', f.waits ? `${f.waits}, ${f.waitSeconds.toFixed(1)} s in all, longest ${f.longestWait.toFixed(1)} s` : 'none')}
        ${field('Parts after their sentence', f.lateParts ? String(f.lateParts) : 'none')}
        ${field('Statements', `${statements.length}${f.ignored ? `, ${f.ignored} in commentary (ignored)` : ''}`)}
        ${field('Tool calls', tools.length ? tools.map((t) => escapeHtml(t.name)).join(', ') : 'none')}
        ${field('Tokens', `${u.inputTokens ?? '—'} in · ${u.outputTokens ?? '—'} out · ${u.reasoningTokens ?? 0} reasoning`)}
        ${field('Model', `${escapeHtml(a.model || '')} · ${escapeHtml(a.effort || '')}`)}
        ${a.error ? field('Error', `<span style="color:var(--bad)">${escapeHtml(a.error)}</span>`) : ''}
      </dl>
      ${issues.length ? `<h3 style="margin-top:12px">What Oko would report</h3><ul class="issues">${issues.map((i) => `<li class="${i.kind}" data-index="${i.index ?? ''}">${escapeHtml(i.message)}</li>`).join('')}</ul>` : ''}
      <h3 style="margin-top:12px">Statements</h3>
      <ol class="statements">${statements.map((e) => {
        const item = v.tl.items.find((it) => it.index === e.index);
        const shown = item ? item.t : e.ms / 1000;
        const cls = [e.source !== 'answer' ? 'ignored' : '', bad.has(e.index) ? 'bad' : ''].join(' ');
        return `<li class="${cls}" data-index="${e.index}" data-t="${shown}"><span class="t">${shown.toFixed(1)}</span><span class="raw">${escapeHtml(e.raw)}</span></li>`;
      }).join('')}</ol>
      <details><summary>Answer text</summary><pre>${escapeHtml(a.answerText || '')}</pre></details>
      ${commentary ? `<details><summary>Commentary (Oko ignores blocks here)</summary><pre>${escapeHtml(commentary)}</pre></details>` : ''}
      ${tools.length ? `<details><summary>Tool calls</summary><pre>${escapeHtml(tools.map((t) => `${t.name} ${t.arguments}`).join('\n\n'))}</pre></details>` : ''}
    </section>`;
}

function wireSide() {
  const side = $('#side');
  side.querySelectorAll('[data-verdict]').forEach((b) => (b.onclick = () => setVerdict(b.dataset.verdict)));
  side.querySelectorAll('[data-tag]').forEach((b) => (b.onclick = () => toggleTag(b.dataset.tag)));
  side.querySelectorAll('[data-better]').forEach((b) => (b.onclick = () => setBetter(b.dataset.better)));
  const note = side.querySelector('textarea');
  if (note) note.oninput = () => {
    const entry = currentEntry();
    entry.note = note.value;
    entry.at = new Date().toISOString();
    saveReview();
  };
  side.querySelectorAll('.statements li').forEach((li) => (li.onclick = (ev) => {
    if (ev.detail === 2) { li.classList.toggle('open'); return; }
    seek(Number(li.dataset.t));
  }));
  side.querySelectorAll('.issues li').forEach((li) => (li.onclick = () => {
    const row = side.querySelector(`.statements li[data-index="${li.dataset.index}"]`);
    if (row) { seek(Number(row.dataset.t)); row.scrollIntoView({ block: 'nearest' }); }
  }));
  markStatements(state.t);
}

function currentEntry() {
  if (state.mode === 'compare') {
    const k = `${state.task}-${state.repeat}`;
    return (state.review.compare[k] ||= {});
  }
  const k = `${state.task}-${state.mode}-${state.repeat}`;
  return (state.review.answers[k] ||= {});
}

function setVerdict(verdict) {
  const e = currentEntry();
  e.verdict = e.verdict === verdict ? undefined : verdict;
  e.at = new Date().toISOString();
  saveReview();
  renderSide();
}

function toggleTag(tag) {
  const e = currentEntry();
  const tags = new Set(e.tags || []);
  tags.has(tag) ? tags.delete(tag) : tags.add(tag);
  e.tags = [...tags];
  if (tags.size && !e.verdict) e.verdict = 'broken';
  e.at = new Date().toISOString();
  saveReview();
  renderSide();
}

function setBetter(better) {
  const e = currentEntry();
  e.better = e.better === better ? undefined : better;
  e.at = new Date().toISOString();
  saveReview();
  renderSide();
}

function markStatements(t) {
  document.querySelectorAll('#side .statements li').forEach((li) => {
    const at = Number(li.dataset.t);
    li.classList.toggle('future', at > t + 1e-6);
  });
}

// ── Playback ───────────────────────────────────────────────────────────────

let raf = 0;
function play() {
  if (state.playing) return stop();
  if (state.t >= duration - 0.05) state.t = 0;
  state.playing = true;
  $('#play').textContent = 'Pause';
  const t0 = performance.now() - state.t * 1000;
  const tick = (now) => {
    state.t = Math.min(duration, (now - t0) / 1000);
    drawAt(state.t, { animate: true });
    speakAt(state.t);
    if (state.t < duration && state.playing) raf = requestAnimationFrame(tick);
    else stop();
  };
  raf = requestAnimationFrame(tick);
}

/** Plays the sentence the speaking view is on, from where the playhead is in it. */
function speakAt(t) {
  const v = views[state.speaker] || views[0];
  const s = state.speak && state.voice && v?.tl ? v.tl.captionAt(t) : null;
  const clip = s && state.voice[s.text];
  if (!clip) { voiceEl.pause(); voiceAt = null; return; }
  if (voiceAt === s) return;
  voiceAt = s;
  voiceEl.src = `/evals/visual-formats/runs/${state.name}/voice/${clip.file}`;
  voiceEl.currentTime = Math.max(0, t - s.start);
  voiceEl.play().catch(() => {});
}

function renderVoice() {
  const toggle = $('#voiceToggle');
  toggle.hidden = !state.voice;
  $('#voice').checked = state.speak;
  toggle.lastChild.textContent = views.length > 1 ? ` Voice ${views[state.speaker]?.letter ?? 'A'}` : ' Voice';
}

function stop() {
  state.playing = false;
  voiceEl.pause();
  voiceAt = null;
  cancelAnimationFrame(raf);
  $('#play').textContent = 'Play';
}

function seek(t) {
  stop();
  state.t = Math.max(0, Math.min(duration, t));
  drawAt(state.t);
}

function step(direction) {
  const times = [...new Set(views.flatMap((v) => (v.tl ? v.tl.items.map((i) => i.t) : [])))].sort((a, b) => a - b);
  const next = direction > 0 ? times.find((x) => x > state.t + 1e-3) : [...times].reverse().find((x) => x < state.t - 1e-3);
  seek(next ?? (direction > 0 ? duration : 0));
}

// ── Wiring ─────────────────────────────────────────────────────────────────

function writeHash() {
  const p = new URLSearchParams({ run: state.name, task: state.task, mode: state.mode, repeat: state.repeat, zoom: state.zoom });
  history.replaceState(null, '', `#${p}`);
}

async function openRun(name) {
  const data = await getJSON(`/api/run?name=${encodeURIComponent(name)}`);
  Object.assign(state, { name, run: data.run, files: new Set(data.answers), key: data.key || {}, review: data.review || { answers: {}, compare: {} }, cache: new Map(), voice: data.voice || null });
  state.review.answers ||= {};
  state.review.compare ||= {};
  const hash = new URLSearchParams(location.hash.slice(1));
  const fromHash = hash.get('run') === name;
  state.mode = fromHash && [...state.run.formats, 'compare'].includes(hash.get('mode')) ? hash.get('mode') : state.run.formats[0];
  state.repeat = fromHash ? Math.min(state.run.repeats, Number(hash.get('repeat')) || 1) : 1;
  state.task = fromHash && state.run.tasks.includes(hash.get('task')) ? hash.get('task') : state.run.tasks[0];
  if (['canvases', 'screen'].includes(hash.get('zoom'))) state.zoom = hash.get('zoom');
  renderHeader();
  renderTaskList();
  await showTask();
}

async function start() {
  const { runs } = await getJSON('/api/runs');
  state.runs = runs;
  const select = $('#run');
  if (!runs.length) {
    $('#stages').innerHTML = '<div class="empty">No runs yet. Prepare and run one with <code>evals/visual-formats/run.py</code>.</div>';
    return;
  }
  select.innerHTML = runs.map((r) => `<option value="${escapeHtml(r.name)}">${escapeHtml(r.name)} · ${r.answers}/${r.jobs} answers · ${escapeHtml(r.model || '')}</option>`).join('');
  const wanted = new URLSearchParams(location.hash.slice(1)).get('run');
  select.value = runs.some((r) => r.name === wanted) ? wanted : runs[0].name;
  select.onchange = () => openRun(select.value);
  await openRun(select.value);
}

$('#play').onclick = play;
$('#toStart').onclick = () => seek(0);
$('#toEnd').onclick = () => seek(duration);
$('#time').oninput = (e) => seek((Number(e.target.value) / 1000) * duration);
$('#voice').onchange = (e) => { state.speak = e.target.checked; voiceAt = null; if (state.playing) speakAt(state.t); };
$('#fade').onchange = (e) => { state.fade = e.target.checked; lastDrawKey = ''; drawAt(state.t); };
$('#light').onchange = (e) => { state.light = e.target.checked; lastDrawKey = ''; drawAt(state.t); };
$('#theme').onchange = (e) => { state.theme = e.target.value; for (const v of views) v.stage.setTheme(state.theme); lastDrawKey = ''; drawAt(state.t); };
$('#help').onclick = () => $('#keys').showModal();
addEventListener('resize', () => { if (views.length) { layoutStages(); drawAt(state.t); } });
addEventListener('keydown', (e) => {
  if (e.target.closest('textarea, input, select') || e.metaKey || e.ctrlKey || e.altKey) return;
  const ids = taskIds();
  const at = ids.indexOf(state.task);
  const go = (i) => { if (ids[i]) { state.task = ids[i]; renderTaskList(); showTask(); } };
  switch (e.key) {
    case ' ': e.preventDefault(); play(); break;
    case 'v':
      // One view: on/off. Two: A, then B, then off.
      if (views.length > 1 && state.speak && state.speaker < views.length - 1) state.speaker++;
      else if (state.speak) { state.speak = false; state.speaker = 0; } else state.speak = true;
      voiceAt = null; renderVoice(); if (state.playing) speakAt(state.t);
      break;
    case 'z': state.zoom = state.zoom === 'canvases' ? 'screen' : 'canvases'; renderHeader(); writeHash(); layoutStages(); drawAt(state.t); break;
    case 'ArrowRight': e.preventDefault(); step(1); break;
    case 'ArrowLeft': e.preventDefault(); step(-1); break;
    case 'Home': seek(0); break;
    case 'End': seek(duration); break;
    case 'j': go(at + 1); break;
    case 'k': go(at - 1); break;
    case '1': case '2': case '3':
      if (Number(e.key) <= state.run.repeats) { state.repeat = Number(e.key); renderHeader(); showTask(); }
      break;
    case 'y': if (state.mode !== 'compare') setVerdict('works'); break;
    case 'n': if (state.mode !== 'compare') setVerdict('broken'); break;
    case 'a': if (state.mode === 'compare') setBetter('A'); break;
    case 'b': if (state.mode === 'compare') setBetter('B'); break;
    case 's': if (state.mode === 'compare') setBetter('same'); break;
    case '?': $('#keys').showModal(); break;
  }
});

start();
