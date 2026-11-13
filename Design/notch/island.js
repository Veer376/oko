// The island: the notch as a surface. It follows the app's notch contract
// compact (nothing at rest, two shoulders while something is live, a wider cue
// when there are words) and changes what the expansion is:
//
//   - It shows the conversation, not just the current turn, so what it last
//     said is still there while you answer it.
//   - It is steady. A message stays the same element at the same size from the
//     moment you start saying it. The height only grows while you are in it or
//     a turn is running; it settles when you look away.
//   - It has a one-line composer, and a slash turns the thread into the list
//     of commands, in the room the thread already had: the notch does not grow.
//     Copy and Speak are commands, not buttons under each answer.
import { icon } from '../icons/icons.js';
import { reconcile, h, button, toolRow } from './blocks.js';
import { TOOLS, EXAMPLE_ATTACHMENTS } from './scenes.js';
import { mountAttachments } from './attachments.js';
import { screenshotIcon } from '../icons/attachment-icons.js';

const DWELL = 150, GRACE = 220; // hover intent and exit grace, as in the app
const PRIMARY = { send: ['send', 'Send'], steer: ['send', 'Steer current request'], stop: ['stop', 'Stop'], force: ['stop', 'Force stop'] };
// Everything the notch can do sits behind one key: icon, title, command, and
// (on this page) the state it leads to.
const COMMANDS = [
  ['compose', 'New conversation', 'new', 'fresh'],
  ['copy', 'Copy last answer', 'copy'],
  ['speak', 'Speak last answer', 'speak', 'speaking'],
  ['stop', 'Stop', 'stop', 'interrupted'],
  ['window', 'Add window context', 'context'],
  ['screenshot', 'Attach a screenshot', 'screenshot'],
  ['history', 'History', 'history'],
  ['hide', 'Open the panel', 'panel'],
  ['settings', 'Settings', 'settings'],
];

export function mountIsland(eyes, root, host) {
  const body = root.querySelector('.island__body'), content = root.querySelector('.island__content');
  const glyph = root.querySelector('.island__glyph'), title = root.querySelector('.island__title'), detail = root.querySelector('.island__detail');
  const mark = root.querySelector('.island__mark');
  const bars = h('span', 'bars'); for (let i = 0; i < 4; i++) bars.append(h('i'));

  const thread = h('div', 'island__thread'), turns = h('div', 'island__turns');
  const commands = h('div', 'island__commands'); commands.hidden = true; commands.setAttribute('role', 'listbox');
  const composer = h('div', 'island__composer');
  const row = h('div', 'island__compose-row');
  const field = h('input'); field.type = 'text'; field.placeholder = 'Ask, or type / for commands'; field.setAttribute('aria-label', 'Message'); field.autocomplete = 'off'; field.spellcheck = false;
  const slot = h('span', 'composer__slot');

  const attachments = mountAttachments({
    onPreview: host.previewAttachment,
    onRemove: id => { host.removeAttachment(id); field.focus({ preventScroll: true }); },
  });
  thread.append(turns); row.append(field, slot); composer.append(attachments.element, row); content.append(thread, commands, composer);
  body.inert = true;

  let open = false, pinned = false, inside = false, hold = false, timer = 0, scene = null;
  let held = 0, atBottom = true, commanding = false, selected = 0;
  const ctx = { surface: 'island', go: host.go, tool: null, relayout: () => layout() };

  // Steady height: it may grow at any time, but it gives height back only when
  // nobody is in it and no turn is running. Spare room goes above the thread,
  // so the composer never moves under the pointer.
  function layout() {
    root.toggleAttribute('data-open', open);
    if (!open) { held = 0; content.style.marginTop = ''; body.style.height = '0px'; return; }
    const natural = content.offsetHeight;
    held = inside || hold ? Math.max(held, natural) : natural;
    content.style.marginTop = `${held - natural}px`;
    body.style.height = `${held}px`;
  }
  function setOpen(next) {
    if (open === next) return;
    open = next;
    body.inert = !open;
    layout();
    if (open) stick(true);
  }
  function stick(force = false) { if (!thread.hidden && (force || atBottom)) { thread.scrollTop = thread.scrollHeight; atBottom = true; } }
  thread.addEventListener('scroll', () => { if (!thread.hidden) atBottom = thread.scrollHeight - thread.scrollTop - thread.clientHeight < 24; });

  // The right shoulder carries one fact: real level, a wait, or the current tool.
  function setGlyph(name) {
    const old = glyph.firstElementChild;
    if (old?.dataset.name === (name ?? '') && !old.classList.contains('is-out')) return;
    if (old) { old.classList.add('is-out'); setTimeout(() => old.remove(), 150); }
    if (!name) return;
    const next = name === 'bars' ? bars : name === 'spin' ? h('i', 'spin') : h('span', 'glyph', icon(name, true));
    next.dataset.name = name; next.classList.remove('is-out');
    glyph.append(next);
  }

  // --- composer: explicit attachments share the panel's row and owner --------
  function showReader() {
    thread.hidden = commanding;
    commands.hidden = !commanding;
  }
  function submitDraft() {
    field.value = ''; host.clearAttachments(); settle(); layout();
    field.focus({ preventScroll: true });
  }

  function setPrimary(kind) {
    if (slot.firstElementChild?.dataset.kind === (kind ?? '')) return;
    slot.replaceChildren();
    if (!kind) return;
    const [name, label] = PRIMARY[kind];
    const b = button(`composer__primary${kind === 'stop' ? ' composer__primary--stop' : kind === 'force' ? ' composer__primary--force' : ''}`, label, icon(name));
    b.dataset.kind = kind;
    b.addEventListener('click', () => {
      if (kind === 'stop') host.go('stopping'); else if (kind === 'force') host.go('interrupted'); else submitDraft();
    });
    slot.append(b);
  }
  function settle() {
    const has = !commanding && (field.value.trim() !== '' || attachments.count > 0), base = scene?.primary;
    setPrimary(base === 'force' ? 'force' : base === 'stop' ? (has ? 'steer' : 'stop') : has ? 'send' : null);
  }

  // --- commands: a slash swaps the thread for the list, in the same room -------
  function matches() {
    const query = field.value.slice(1).trim().toLowerCase();
    // What you typed is the command's own word first, then anything that mentions it.
    const named = COMMANDS.filter(([, , name]) => name.startsWith(query));
    return [...named, ...COMMANDS.filter((command) => !named.includes(command) && command[1].toLowerCase().includes(query))];
  }
  function drawCommands() {
    const list = matches();
    selected = Math.max(0, Math.min(selected, list.length - 1));
    commands.replaceChildren(...(list.length ? list.map((command, index) => {
      const [name, label, word] = command;
      const row = h('button', 'command', `${name === 'screenshot' ? screenshotIcon() : icon(name)}<span>${label}</span><small>/${word}</small>`);
      row.type = 'button'; row.setAttribute('role', 'option'); row.setAttribute('aria-selected', String(index === selected));
      row.addEventListener('pointerenter', () => { selected = index; for (const [i, r] of [...commands.children].entries()) r.setAttribute('aria-selected', String(i === index)); });
      row.addEventListener('click', () => run(command));
      return row;
    }) : [h('p', 'command command--none', 'No command by that name')]));
    commands.children[selected]?.scrollIntoView({ block: 'nearest' });
  }
  function setCommands(on) {
    if (on !== commanding) {
      // The list takes exactly the room the thread had, and scrolls inside it.
      if (on) commands.style.height = `${thread.offsetHeight}px`;
      commanding = on; selected = 0; showReader();
    }
    if (on) drawCommands(); else stick(true);
    settle(); layout();
  }
  function say(words) { const was = field.placeholder; field.placeholder = words; setTimeout(() => { field.placeholder = was; }, 1500); }
  function run([, label, word, next]) {
    field.value = ''; setCommands(false);
    if (word === 'copy') { const last = [...turns.querySelectorAll('.response .answer')].at(-1); if (last) navigator.clipboard?.writeText(last.innerText.trim()).catch(() => {}); say(last ? 'Copied the last answer' : 'Nothing to copy yet'); }
    else if (word === 'context') { field.focus({ preventScroll: true }); } // Background context has no attachment entry.
    else if (word === 'screenshot') { host.addAttachment(EXAMPLE_ATTACHMENTS[0]); field.focus({ preventScroll: true }); }
    else if (next) host.go(next);
    else say(`${label}: opens in the panel`);
  }
  field.addEventListener('input', () => setCommands(field.value.startsWith('/')));
  field.addEventListener('keydown', (event) => {
    if (commanding && (event.key === 'ArrowDown' || event.key === 'ArrowUp')) { selected += event.key === 'ArrowDown' ? 1 : -1; drawCommands(); event.preventDefault(); }
    else if (event.key === 'Enter') {
      if (commanding) { const command = matches()[selected]; if (command) run(command); }
      else if (['send', 'steer'].includes(slot.firstElementChild?.dataset.kind)) submitDraft();
    }
    else if (event.key === 'Escape' && (commanding || field.value)) { field.value = ''; setCommands(false); event.stopPropagation(); }
  });

  function render(next, { touring = false } = {}) {
    scene = next; hold = touring; ctx.tool = null;
    const { mode, glyph: fact = null, cue, blocks, draft = '' } = scene;
    root.dataset.mode = mode;
    root.dataset.tone = cue?.tone ?? '';
    title.innerHTML = cue ? `<span>${cue.title}</span>` : ''; // the eyes carry the signal; nothing sits beside them
    detail.textContent = cue?.detail ?? '';
    setGlyph(mode === 'live' ? fact : null);
    field.value = '';
    setCommands(false); // measure the thread as a thread before anything replaces it
    reconcile(turns, blocks, ctx);
    layout();
    field.value = draft;
    setCommands(draft.startsWith('/'));
    stick(true); layout();
  }

  // --- hover intent, exit grace, and a pin for touch and keyboards -----------
  root.addEventListener('pointerenter', (event) => {
    if (event.pointerType !== 'mouse') return;
    inside = true; clearTimeout(timer); timer = setTimeout(() => setOpen(true), DWELL);
  });
  root.addEventListener('pointerleave', (event) => {
    if (event.pointerType !== 'mouse') return;
    inside = false; clearTimeout(timer);
    timer = setTimeout(() => { if (pinned) layout(); else setOpen(false); }, GRACE); // settles once you have left
  });
  const toggle = () => { pinned = !open || !pinned; setOpen(pinned); };
  root.querySelector('.island__camera').addEventListener('click', toggle);
  mark.addEventListener('click', () => { eyes.poke(); toggle(); });
  root.addEventListener('keydown', (event) => {
    if (event.key !== 'Escape') return;
    pinned = false; setOpen(false);
  });
  new ResizeObserver(() => { if (open) { stick(); layout(); } }).observe(turns);

  return {
    render,
    setAttachments(items) { attachments.render(items); settle(); layout(); },
    /// The tool in use changed (scenes that follow the eyes' working gestures).
    setTool(key) {
      const current = turns.querySelector('.tool');
      if (!current || !scene?.blocks.some(([type]) => type === 'tool')) return;
      ctx.tool = key;
      setGlyph(TOOLS[key]?.[0] ?? 'file');
      const row = toolRow(key); row.dataset.key = current.dataset.key;
      current.replaceWith(row);
    },
    open: (flag = true) => { pinned = flag; setOpen(flag); },
  };
}
