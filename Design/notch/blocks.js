// The pieces both surfaces are built from. A block is a small spec, like
// ['say', 'text'] or ['access', {...}], and the same spec draws in the notch
// and in the panel, so a state can never look like two different products.
import { icon } from '../icons/icons.js';
import { TOOLS } from './scenes.js';
import { CopyButton, disposeCopyButtons } from '../icons/copy-button.js';
import { burstIcon } from './bursts.js';

export const h = (tag, cls, html) => { const n = document.createElement(tag); if (cls) n.className = cls; if (html != null) n.innerHTML = html; return n; };
export const button = (cls, label, html) => { const b = h('button', cls, html); b.type = 'button'; b.setAttribute('aria-label', label); b.title = label; return b; };
const text = (cls, label) => { const b = h('button', cls); b.type = 'button'; b.textContent = label; return b; };
const spin = '<i class="spin" aria-hidden="true"></i>';

export function toolRow(key, live = true) {
  const [name, label, target] = TOOLS[key] ?? TOOLS.read;
  const row = h('p', 'tool', `${icon(name, live)}<span>${label}</span>${target ? `<code>${target}</code>` : ''}`);
  row.dataset.tool = key;
  return row;
}

const ACTIONS = { copy: ['copy', 'Copy'], speak: ['speak', 'Speak'], speaking: ['speak', 'Stop speaking', true] };

/// The durations a request offers. Folder and network access lasts for a chat; a single
/// open or clipboard read is allowed once. Either way the narrowest grant is the loud one.
const DURATIONS = {
  chat: [
    ['btn btn--quiet', 'Not now', 'Skips this step. It will tell you what it could not do.', 'Not allowed', 'working'],
    ['btn btn--ghost', 'Always', 'Saved for future chats. Remove it any time in Settings, under Access.', 'Always allowed', 'tool'],
    ['btn btn--solid', 'This chat', 'Lasts until Oko quits.', 'Allowed for this chat', 'tool'],
  ],
  once: [
    ['btn btn--quiet', 'Not now', 'Oko won’t do it, and will say what it couldn’t do.', 'Not allowed', 'working'],
    ['btn btn--ghost', 'Always', 'It won’t ask again. Remove it any time in Settings, under Access.', 'Always allowed', 'tool'],
    ['btn btn--solid', 'Allow once', 'Just this time. Nothing is saved.', 'Allowed once', 'tool'],
  ],
};

/// Access: one decision, a few durations. `ask` names the thing in the user's words
/// ("Read your clipboard?"); without it the card asks for access to a named resource.
function access(ctx, data, inNotch) {
  const card = h('div', `ask${inNotch ? ' ask--bare' : ''}`);
  const ask = data.ask ?? `Allow access to ${data.title}?`;
  const head = h('div', 'ask__head', `<i class="sig sig--warn"></i><span>${inNotch ? ask : 'Access requested'}</span>${data.pending > 1 ? `<em>${data.pending} pending</em>` : ''}`);
  const title = inNotch ? null : h('p', 'ask__title', ask);
  const detail = h('p', 'ask__detail', `${data.detail}${data.reason ? ` <span>${data.reason}</span>` : ''}`);
  let more = null, facts = null;
  if (data.resource || data.address) {
    more = text('ask__more', data.address ? 'Show the address' : 'Access details'); more.insertAdjacentHTML('afterbegin', icon('chevron')); more.setAttribute('aria-expanded', 'false');
    facts = h('div', 'ask__facts', data.address ? `<code>${data.address}</code>` : `<p>${icon('folder')}<span>${data.resource}</span></p><code>${data.command}</code>`); facts.hidden = true;
    more.addEventListener('click', () => { facts.hidden = !facts.hidden; more.setAttribute('aria-expanded', String(!facts.hidden)); ctx.relayout?.(); });
  }
  const hint = h('p', 'ask__hint', '&nbsp;');
  const actions = h('div', 'ask__actions');
  const choices = DURATIONS[data.durations ?? 'chat'].map(([cls, label, explain, receipt, next], index) => {
    const b = text(cls, label);
    const show = () => { hint.textContent = explain; }, clear = () => { hint.innerHTML = '&nbsp;'; };
    b.addEventListener('pointerenter', show); b.addEventListener('focus', show);
    b.addEventListener('pointerleave', clear); b.addEventListener('blur', clear);
    b.addEventListener('click', () => { card.replaceChildren(h('p', 'receipt', `${icon('check')}<span>${receipt}</span>`)); ctx.relayout?.(); setTimeout(() => ctx.go(next), 900); });
    if (index === 0) b.style.marginRight = 'auto';
    return b;
  });
  actions.append(...choices);
  card.append(...[head, title, detail, more, facts, actions, hint].filter(Boolean));
  return card;
}

/// A question: options first, your own words always allowed, Skip is an answer.
function question(ctx, data, inNotch) {
  const card = h('div', `ask${inNotch ? ' ask--bare' : ''}`);
  const head = h('div', 'ask__head', `<i class="sig sig--warn"></i><span>${inNotch ? data.title : 'Input needed'}</span>`);
  const title = inNotch ? null : h('p', 'ask__title', data.title);
  const options = h('div', 'opts'); options.setAttribute('role', 'radiogroup');
  const field = h('input', 'opts__text'); field.type = 'text'; field.placeholder = data.text; field.setAttribute('aria-label', data.text);
  const submit = text('btn btn--solid', 'Submit'); submit.disabled = true;
  const pick = (chosen) => {
    for (const o of options.children) o.setAttribute('aria-checked', String(o === chosen));
    if (chosen) field.value = '';
    submit.disabled = !chosen && !field.value.trim();
  };
  for (const [label, hint] of data.options) {
    const o = h('button', 'opt', `<i class="opt__mark"></i><span>${label}</span><small>${hint}</small>`);
    o.type = 'button'; o.setAttribute('role', 'radio'); o.setAttribute('aria-checked', 'false');
    o.addEventListener('click', () => pick(o));
    options.append(o);
  }
  field.addEventListener('input', () => pick(null));
  const skip = text('btn btn--quiet', 'Skip'); skip.style.marginRight = 'auto';
  const finish = (receipt) => { card.replaceChildren(h('p', 'receipt', `${icon('check')}<span>${receipt}</span>`)); ctx.relayout?.(); setTimeout(() => ctx.go('tool'), 900); };
  skip.addEventListener('click', () => finish('Skipped'));
  submit.addEventListener('click', () => finish('Answered'));
  const actions = h('div', 'ask__actions'); actions.append(skip, submit);
  card.append(...[head, title, options, field, actions].filter(Boolean));
  return card;
}

const BLOCKS = {
  hello: () => h('p', 'hello', 'Hi, how can I help you?'),
  empty(ctx) {
    const box = h('div', 'empty');
    const again = text('empty__again', 'Continue “Rename the screenshots by date”');
    box.append(ctx.mark, h('p', 'empty__hello', 'Hi, how can I help you?'), again);
    return box;
  },
  say(ctx, words, { live = false, badge } = {}) {
    const bubble = h('p', `say${live ? ' say--live' : ''}`);
    if (live) bubble.dataset.live = words; else bubble.textContent = words;
    if (!badge) return bubble;
    const turn = h('div', 'turn'); turn.append(bubble, h('span', 'badge', `${icon('check')}${badge}`));
    return turn;
  },
  tool: (ctx, key) => toolRow(ctx.tool ?? key),
  status: (ctx, words) => h('p', 'status', `${spin}<span>${words}</span>`),
  cause: (ctx, words) => h('p', 'cause', words),
  draft(ctx, { text, status, tone, icon: glyph }) {
    const card = h('div', 'draft-result');
    card.dataset.tone = tone;
    const body = h('p'); body.textContent = text;
    const footer = h('div', 'draft-result__footer');
    const label = h('span', 'draft-result__status', burstIcon(glyph));
    label.append(status);
    footer.append(label, new CopyButton(text, { title: 'Copy draft', label: 'Copy' }).element);
    card.append(body, footer);
    return card;
  },
  /// One answer, drawn the same in the notch and the panel. Copy really copies.
  answer(ctx, html, actions = []) {
    const response = h('div', `response${actions.includes('speaking') ? ' is-speaking' : ''}`), answer = h('div', 'answer', html), row = h('div', 'response__actions');
    response.append(answer);
    // In the notch an answer is only its words; Copy and Speak are commands there.
    if (ctx.surface === 'island') return response;
    for (const key of actions) {
      if (key === 'copy') {
        row.append(new CopyButton(() => answer.innerText, { title: 'Copy response' }).element);
        continue;
      }
      const [name, label, live] = ACTIONS[key];
      const b = button('plain', label, icon(name, live));
      row.append(b);
    }
    response.append(row);
    return response;
  },
  notice(ctx, tone, title, words, action) {
    const box = h('div', 'notice', `<i class="sig sig--${tone}"></i><p><strong>${title}</strong><span>${words}</span></p>`);
    if (action) box.append(text('btn btn--ghost', action));
    return box;
  },
  /// The panel's record of work: live while it runs, one quiet line afterwards.
  activity(ctx, { state, time, rows, current }) {
    const LABEL = { working: 'Working', waiting: 'Waiting for you', worked: 'Worked', failed: 'Failed', stopping: 'Stopping' };
    const open = state !== 'worked';
    const box = h('div', 'act'); box.dataset.state = state;
    const lead = state === 'worked' ? icon('check') : state === 'failed' ? '<i class="sig sig--bad"></i>' : state === 'waiting' ? '<i class="sig sig--warn"></i>' : spin;
    const head = h('button', 'act__head', `<span class="act__lead">${lead}</span><span>${LABEL[state]}</span><time>${time}</time>${icon('chevron')}`);
    head.type = 'button'; head.setAttribute('aria-expanded', String(open));
    const list = h('div', 'act__rows'); list.hidden = !open;
    for (const [name, label, target] of rows) list.append(h('p', 'act__row', `${icon(name)}<span>${label}</span><code>${target}</code>${icon('check')}`));
    if (current) { const row = toolRow(ctx.tool ?? current); row.classList.add('act__row', 'is-current'); row.insertAdjacentHTML('beforeend', spin); list.append(row); }
    if (!list.childElementCount) list.hidden = true;
    head.addEventListener('click', () => { if (!list.childElementCount) return; list.hidden = !list.hidden; head.setAttribute('aria-expanded', String(!list.hidden)); });
    box.append(head, list);
    return box;
  },
  access, question,
};

export function block(spec, ctx) { const [type, ...rest] = spec; return BLOCKS[type](ctx, ...rest); }

const keyOf = ([type, first, extra]) => `${type}:${typeof first === 'string' ? first : JSON.stringify(first ?? '')}:${extra?.badge ?? ''}`;

/// Bring a container to a new list of blocks without disturbing what is
/// already there. A message that is still on screen is the same element, in
/// the same place, at the same size: nothing re-enters, nothing jumps. The
/// words you were saying become the message you sent without being redrawn.
export function reconcile(container, specs, ctx) {
  const old = new Map([...container.children].map((node) => [node.dataset.key, node]));
  let entering = 0;
  const nodes = specs.map((spec) => {
    const key = keyOf(spec), wantsLive = Boolean(spec[2]?.live);
    let node = old.get(key);
    if (node && wantsLive && !node.dataset.live) node = null; // a finished message cannot become a live one
    if (node) {
      old.delete(key);
      if (node.dataset.live && !wantsLive) { node.textContent = node.dataset.live; delete node.dataset.live; node.classList.remove('say--live'); }
    } else {
      node = block(spec, ctx);
      node.dataset.key = key;
      node.style.setProperty('--i', entering++);
    }
    return node;
  });
  for (const gone of old.values()) { disposeCopyButtons(gone); gone.remove(); }
  nodes.forEach((node, index) => { if (container.children[index] !== node) container.insertBefore(node, container.children[index] ?? null); });
  const answers = container.querySelectorAll('.response');
  answers.forEach((answer, index) => answer.classList.toggle('is-latest', index === answers.length - 1));
}
