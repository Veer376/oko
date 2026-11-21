import { makeArrow } from '../cursor/arrow.js';
import { styles as palettes } from '../icons/listen/signal.js';

const glacier = palettes.find(p => p.id === 'glacier')?.dark || ['#5067ff', '#1598ff', '#00d9ff', '#51ffdc', '#bcfff5'];

const SMALL_ICONS = {
  copy: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round"><rect x="5.25" y="5.25" width="8.5" height="8.5" rx="2.15"/><path d="M10.25 2.75h-5.5a2 2 0 0 0-2 2v5.5"/></svg>',
  check: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="m3.75 8.4 2.9 2.85 5.6-6"/></svg>',
  terminal: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M3.25 5.25 6.5 8l-3.25 2.75"/><rect x="8.25" y="9.9" width="4.75" height="1.8" rx=".9" fill="currentColor" stroke="none"/></svg>',
  thinking: '<svg viewBox="0 0 16 16" fill="currentColor"><circle cx="8" cy="3.7" r="1.4"/><circle cx="4.02" cy="10.6" r="1.4"/><circle cx="11.98" cy="10.6" r="1.4"/></svg>',
};

const state = {
  scenario: 'interleaved',
  finish: 'sweep',
  surface: 'notch',
  outcome: 'done',
  liveTimers: [],
};

const reader = document.getElementById('reader');
const scenarioBadge = document.getElementById('scenario-badge');

function clearLiveTimers() {
  state.liveTimers.forEach(clearTimeout);
  state.liveTimers = [];
}

function esc(str) {
  return String(str).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function arrowColors(outcome) {
  if (outcome === 'unconfirmed') return ['#ffd38a', '#f2b25c', '#c87d1a'];
  if (outcome === 'failed') return ['#ff9b9b', '#ff6a6a', '#c92e3d'];
  return glacier;
}

/**
 * Mounts the exact Oko cursor from Design/cursor/arrow.js into every .js-oko-cursor canvas
 * and plays one calm sweep reflection on mount or click.
 */
function mountCursors(container = reader) {
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  container.querySelectorAll('canvas.js-oko-cursor').forEach(canvas => {
    if (canvas._mounted) return;
    canvas._mounted = true;
    const draw = makeArrow(canvas);
    const outcome = canvas.dataset.outcome || 'done';
    const settings = { colors: arrowColors(outcome), finish: state.finish };

    const play = () => {
      if (reduced || state.finish !== 'sweep') {
        draw(settings, 16, 0.56);
        return;
      }
      const start = performance.now();
      const duration = 640;
      const step = (now) => {
        const t = Math.min(1, (now - start) / duration);
        draw(settings, 16, t);
        if (t < 1) requestAnimationFrame(step);
      };
      requestAnimationFrame(step);
    };

    play();
    const row = canvas.closest('.inline-action-flow');
    if (row && !row._cursorBound) {
      row._cursorBound = true;
      row.addEventListener('click', play);
    }
  });
}

function renderPaper({ kind, text, mono = false, target = '', meta = '', outcome = state.outcome }) {
  const labels = {
    insert_here: {
      done: `Inserted in <span class="target">${esc(target)}</span>`,
      unconfirmed: `Sent to <span class="target">${esc(target)}</span> — couldn’t confirm`,
      failed: `Couldn’t insert in <span class="target">${esc(target)}</span>`,
    },
    copy_to_clipboard: {
      done: `Copied`,
      unconfirmed: `Clipboard unconfirmed`,
      failed: `Couldn’t copy`,
    },
  };
  return `
    <div class="paper-block" data-outcome="${outcome}" data-copy-payload="${esc(text)}">
      <div class="paper-sheet ${mono ? 'is-mono' : ''}">${esc(text)}</div>
      <div class="paper-caption">
        <span class="paper-status">
          <span>${labels[kind][outcome]}</span>
          ${meta ? `<span class="dot">·</span><span class="meta">${esc(meta)}</span>` : ''}
        </span>
        <button class="copy-link js-copy" type="button">
          ${SMALL_ICONS.copy}
          <span>Copy</span>
        </button>
      </div>
    </div>
  `;
}

function formatStep(step, outcome) {
  const { kind, target = '', typed = '', keys = '', submit = false, failReason = '' } = step;
  if (outcome === 'failed') {
    const verb = kind === 'open' ? 'open' : kind === 'point_on_screen' ? 'point at' : kind === 'click' ? 'click' : kind === 'type_text' ? 'type' : 'press';
    const subject = target || (typed ? `“${typed}”` : keys);
    return `<span class="verb">Couldn’t ${verb}</span> <span class="target">${esc(subject)}</span>${failReason ? ` <span class="cause">— ${esc(failReason)}</span>` : ''}`;
  }

  switch (kind) {
    case 'open':
      return `<span class="verb">${outcome === 'unconfirmed' ? 'Opening' : 'Opened'}</span> <span class="target">${esc(target)}</span><span class="arrow-ext">↗</span>`;
    case 'point_on_screen':
      return `<span class="verb">Pointed at</span> <span class="target">${esc(target)}</span>`;
    case 'click':
      return `<span class="verb">${outcome === 'unconfirmed' ? 'Click unconfirmed on' : 'Clicked'}</span> <span class="target">${esc(target)}</span>`;
    case 'type_text':
      return `<span class="verb">Typed</span> <span class="quote">“${esc(typed)}”</span>${submit ? ` <span class="key-inline">↵</span>` : ''}`;
    case 'press_key':
      return `<span class="verb">Pressed</span> <span class="key-inline">${esc(keys)}</span>`;
    default:
      return esc(target);
  }
}

function renderInlineFlow(steps, outcome = state.outcome) {
  const joined = steps.map(s => formatStep(s, outcome)).join('<span class="sep">·</span>');
  return `
    <div class="inline-action-flow" data-outcome="${outcome}" title="Click to replay cursor sweep">
      <span class="cursor-slot"><canvas class="js-oko-cursor" data-outcome="${outcome}"></canvas></span>
      <span class="flow-copy">${joined}</span>
    </div>
  `;
}

function renderInterleaved() {
  scenarioBadge.textContent = 'Interleaved Flow';
  const o = state.outcome;
  reader.innerHTML = `
    <div class="turn-user"><div class="user-bubble">Reply to Maya in Mail, filter urgent issues in Linear, and copy the deck link.</div></div>
    <div class="turn-assistant">
      <div class="prose">Dropped a quick reply into your open Mail draft:</div>

      ${renderPaper({
        kind: 'insert_here',
        target: 'Mail',
        text: 'Sounds good Maya — let’s lock Thursday at 2 PM. I’ll share the updated deck right before.',
        outcome: o,
      })}

      <div class="prose">Then pulled up Linear and filtered down to urgent P0s:</div>

      ${renderInlineFlow([
        { kind: 'open', target: 'Linear', failReason: 'App not found' },
        { kind: 'point_on_screen', target: 'Export CSV' },
        { kind: 'click', target: 'Filter bar' },
        { kind: 'type_text', typed: 'priority:urgent', submit: true },
        { kind: 'press_key', keys: '⌘K' },
      ], o)}

      <div class="prose">And put the deck link on your clipboard:</div>

      ${renderPaper({
        kind: 'copy_to_clipboard',
        mono: true,
        meta: '38 chars',
        text: 'https://oko.app/r/q4-review-deck-final',
        outcome: o,
      })}
    </div>
  `;
  bindInteractions();
  mountCursors();
}

function renderStates() {
  scenarioBadge.textContent = 'Outcome States';
  reader.innerHTML = `
    <div class="turn-user"><div class="user-bubble">Insert my update and press Send.</div></div>
    <div class="turn-assistant">
      <div class="prose">Calm alabaster when it works, amber when unconfirmed, red only on failure:</div>

      ${renderPaper({
        kind: 'insert_here',
        target: 'Slack',
        text: 'Pushed the notch spacing fix — ready for review whenever you have a minute.',
        outcome: 'done',
      })}

      ${renderPaper({
        kind: 'insert_here',
        target: 'Notes',
        text: 'Draft preserved here in case the target field didn’t accept paste.',
        outcome: 'unconfirmed',
      })}

      ${renderInlineFlow([{ kind: 'click', target: 'Send message' }, { kind: 'press_key', keys: '⌘↵' }], 'done')}
      ${renderInlineFlow([{ kind: 'press_key', keys: '⌘↵' }], 'unconfirmed')}
      ${renderInlineFlow([{ kind: 'type_text', typed: 'LGTM', failReason: 'Accessibility permission needed' }], 'failed')}
    </div>
  `;
  bindInteractions();
  mountCursors();
}

function renderCompare() {
  scenarioBadge.textContent = 'Before vs. After';
  reader.innerHTML = `
    <div class="compare-block">
      <div>
        <div class="compare-label">Before — bordered box, mono footnote, hidden quick actions</div>
        <div class="legacy-draft">
          <div class="legacy-draft-text">Sounds good Maya — let’s lock Thursday at 2 PM.</div>
          <div class="legacy-draft-foot"><span>Inserted in Mail</span><span>Copy</span></div>
        </div>
        <div class="legacy-mono-receipt">Copied to clipboard · Opened Linear</div>
        <div class="legacy-missing">(click, type_text, press_key, point_on_screen not shown)</div>
      </div>

      <div class="compare-divider"></div>

      <div>
        <div class="compare-label">After — quiet paper, pure monochrome typography, real Oko cursor</div>
        <div style="display:flex;flex-direction:column;gap:12px;">
          <div class="prose">Dropped a quick reply into Mail:</div>
          ${renderPaper({
            kind: 'insert_here',
            target: 'Mail',
            text: 'Sounds good Maya — let’s lock Thursday at 2 PM.',
            outcome: 'done',
          })}
          ${renderInlineFlow([
            { kind: 'open', target: 'Linear' },
            { kind: 'click', target: 'Filter bar' },
            { kind: 'type_text', typed: 'priority:urgent', submit: true },
            { kind: 'press_key', keys: '⌘K' },
          ], 'done')}
        </div>
      </div>
    </div>
  `;
  bindInteractions();
  mountCursors();
}

function renderLiveReplay() {
  clearLiveTimers();
  scenarioBadge.textContent = 'Live Stream';
  reader.innerHTML = `
    <div class="turn-user"><div class="user-bubble">Reply to Alex on Slack and send it.</div></div>
    <div class="activity-row" id="live-activity">
      <div class="activity-head" id="live-activity-head">
        <span class="thinking-dots">${SMALL_ICONS.thinking}</span>
        <span>Thinking</span>
      </div>
      <div class="activity-list" id="live-activity-list"></div>
    </div>
    <div class="turn-assistant" id="live-assistant" style="display:none;"></div>
  `;

  const list = document.getElementById('live-activity-list');
  const head = document.getElementById('live-activity-head');
  const assistant = document.getElementById('live-assistant');

  state.liveTimers.push(setTimeout(() => {
    list.innerHTML = `<div class="activity-tool-line">${SMALL_ICONS.terminal}<span>Checking active Slack composer</span></div>`;
  }, 420));

  state.liveTimers.push(setTimeout(() => {
    list.classList.add('collapsed');
    head.innerHTML = `<span>Worked</span>`;
    head.onclick = () => list.classList.toggle('collapsed');
    assistant.style.display = 'flex';
    assistant.innerHTML = `<div class="prose" id="live-prose-1"></div>`;
    const words = 'Dropped your reply into Slack:'.split(' ');
    let i = 0;
    const tick = () => {
      const el = document.getElementById('live-prose-1');
      if (!el || i >= words.length) return;
      el.textContent += (i ? ' ' : '') + words[i++];
      state.liveTimers.push(setTimeout(tick, 52));
    };
    tick();
  }, 1050));

  state.liveTimers.push(setTimeout(() => {
    assistant.insertAdjacentHTML('beforeend', renderPaper({
      kind: 'insert_here',
      target: 'Slack',
      text: 'On it — I’ll have the updated build ready before standup.',
      outcome: state.outcome,
    }));
    bindInteractions();
  }, 1520));

  state.liveTimers.push(setTimeout(() => {
    assistant.insertAdjacentHTML('beforeend', renderInlineFlow([
      { kind: 'press_key', keys: '⌘↵', failReason: 'Input blocked' },
    ], state.outcome));
    mountCursors(assistant);
  }, 2050));
}

function bindInteractions() {
  reader.querySelectorAll('.js-copy').forEach(btn => {
    if (btn.dataset.bound) return;
    btn.dataset.bound = '1';
    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const card = btn.closest('.paper-block');
      const payload = card?.dataset.copyPayload || '';
      navigator.clipboard?.writeText(payload).catch(() => {});
      btn.classList.add('copied');
      btn.innerHTML = `${SMALL_ICONS.check}<span>Copied</span>`;
      clearTimeout(btn._t);
      btn._t = setTimeout(() => {
        btn.classList.remove('copied');
        btn.innerHTML = `${SMALL_ICONS.copy}<span>Copy</span>`;
      }, 1500);
    });
  });
}

function render() {
  clearLiveTimers();
  if (state.scenario === 'interleaved') renderInterleaved();
  else if (state.scenario === 'states') renderStates();
  else if (state.scenario === 'compare') renderCompare();
  else if (state.scenario === 'live') renderLiveReplay();
}

document.querySelectorAll('#scenario-list .seg-item').forEach(btn => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('#scenario-list .seg-item').forEach(b => b.classList.remove('active'));
    btn.classList.add('active');
    state.scenario = btn.dataset.scenario;
    render();
  });
});

document.querySelectorAll('#finish-toggle .pill-btn').forEach(btn => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('#finish-toggle .pill-btn').forEach(b => b.classList.remove('active'));
    btn.classList.add('active');
    state.finish = btn.dataset.finish;
    render();
  });
});

document.querySelectorAll('#surface-toggle .pill-btn').forEach(btn => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('#surface-toggle .pill-btn').forEach(b => b.classList.remove('active'));
    btn.classList.add('active');
    state.surface = btn.dataset.surface;
    document.body.dataset.surface = state.surface;
  });
});

document.querySelectorAll('#outcome-toggle .pill-btn').forEach(btn => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('#outcome-toggle .pill-btn').forEach(b => b.classList.remove('active'));
    btn.classList.add('active');
    state.outcome = btn.dataset.outcome;
    render();
  });
});

document.getElementById('replay-btn').addEventListener('click', () => render());

render();
