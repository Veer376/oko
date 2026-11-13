// The conversation panel: the one place with a full transcript and a composer.
// Structure follows the app (docs/PANEL_PRESENCE.md): three floating action
// groups over the transcript, activity above each answer, and a composer with
// the editor above one action row whose primary button changes meaning.
import { icon } from '../icons/icons.js';
import { reconcile, h, button, toolRow } from './blocks.js';
import { mountAttachments } from './attachments.js';

const PRIMARY = {
  send: ['send', 'Send message', 'composer__primary'],
  steer: ['send', 'Steer current request', 'composer__primary'],
  wait: ['send', 'Preparing context…', 'composer__primary'],
  stop: ['stop', 'Stop', 'composer__primary composer__primary--stop'],
  force: ['stop', 'Force stop', 'composer__primary composer__primary--force'],
};

export function mountPanel(root, host) {
  const bar = h('div', 'pane__bar');
  const group = (...items) => { const g = h('span', 'glass'); g.append(...items.map(([name, label]) => button('glass__button', label, icon(name)))); return g; };
  bar.append(group(['folder', 'Workspace']), h('span', 'pane__gap'), group(['history', 'Conversation history'], ['compose', 'New conversation']), group(['settings', 'Settings'], ['hide', 'Hide panel · Control Space']));
  const scroll = h('div', 'pane__scroll'), content = h('div', 'pane__content');
  scroll.append(content);
  const menu = h('div', 'pane__menu'); menu.hidden = true;
  const composer = h('div', 'composer');
  const veil = h('p', 'pane__veil', 'Panel hidden');
  root.append(bar, scroll, menu, composer, veil);

  const ctx = { surface: 'panel', go: host.go, tool: null, mark: host.mark };
  let refreshPrimary = () => {};
  const attachments = mountAttachments({
    onPreview: host.previewAttachment,
    onRemove: id => { host.removeAttachment(id); composer.querySelector('input')?.focus({ preventScroll: true }); },
  });

  function compose({ mode, text = '', live = false, pending = false, primary, menu: commands } = {}) {
    const dictating = mode === 'dictate';
    const field = dictating ? h('p', 'composer__field composer__field--voice') : h('input', 'composer__field');
    if (dictating) { if (live) field.dataset.live = text; else field.textContent = text; }
    else { field.type = 'text'; field.value = text; field.placeholder = 'Message Oko'; field.setAttribute('aria-label', 'Message'); field.autocomplete = 'off'; field.spellcheck = false; }
    const row = h('div', 'composer__row');
    const attach = button('composer__icon', 'Attach', icon('plus'));
    const voice = dictating
      ? button('composer__voice', 'Finish voice input', pending ? '<i class="spin"></i>' : '<span class="bars bars--wide">' + '<i></i>'.repeat(9) + '</span>')
      : button('composer__icon', 'Start voice input', icon('mic'));
    const slot = h('span', 'composer__slot');
    // One primary action; what it means depends on the draft and on the work.
    const setPrimary = (kind) => {
      slot.replaceChildren();
      if (!kind) return;
      const [name, label, cls] = PRIMARY[kind];
      const b = button(cls, label, kind === 'wait' ? '<i class="spin"></i>' : icon(name));
      b.disabled = kind === 'wait';
      slot.append(b);
    };
    const settle = () => {
      const has = !dictating && (field.value.trim() !== '' || attachments.count > 0);
      setPrimary(primary === 'stop' ? (has ? 'steer' : 'stop') : primary === 'force' || primary === 'wait' ? primary : has ? 'send' : null);
    };
    if (!dictating) field.addEventListener('input', settle);
    refreshPrimary = settle;
    settle();
    row.append(attach, h('span', 'pane__gap'), voice, slot);
    composer.replaceChildren(attachments.element, field, row);
    composer.toggleAttribute('data-voice', dictating);

    menu.hidden = !commands;
    if (commands) menu.replaceChildren(...commands.map(([name, label, meta], i) => { const b = h('button', `command${i ? '' : ' is-first'}`, `${icon(name)}<span>${label}</span><small>${meta}</small>`); b.type = 'button'; return b; }));
  }

  return {
    setAttachments(items) { attachments.render(items); refreshPrimary(); },
    render(scene) {
      ctx.tool = null;
      root.toggleAttribute('data-hidden', Boolean(scene.hidden));
      reconcile(content, scene.blocks, ctx);
      content.classList.toggle('is-empty', scene.blocks[0]?.[0] === 'empty');
      compose(scene.composer);
      scroll.scrollTop = scroll.scrollHeight;
    },
    setTool(key) {
      const current = content.querySelector('.act__row.is-current');
      if (!current) return;
      ctx.tool = key;
      const row = toolRow(key); row.classList.add('act__row', 'is-current'); row.insertAdjacentHTML('beforeend', '<i class="spin"></i>');
      current.replaceWith(row);
    },
  };
}
