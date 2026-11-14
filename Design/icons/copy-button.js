import { StateIcon } from './state-icon.js';

const owners = new WeakMap();
const FAILURE = 'Couldn’t copy. Try again.';

export async function writeClipboard(text) {
  try { await navigator.clipboard.writeText(text); return true; } catch { return false; }
}

/** One owner for the write result and its cancellable confirmation deadline. */
export class CopyButton {
  constructor(text, { title = 'Copy', label = null, write = writeClipboard, element = document.createElement('button') } = {}) {
    this.element = element;
    this.text = text;
    this.title = title;
    this.label = label;
    this.write = write;
    this.generation = 0;
    this.pending = false;
    this.glyph = new StateIcon(['copy', 'check']);
    element.type = 'button';
    element.classList.add('signature-copy');
    element.classList.toggle('signature-copy--labeled', label !== null);
    element.replaceChildren(this.glyph.element);
    if (label !== null) {
      const slot = document.createElement('span'); slot.className = 'signature-copy__label';
      const reserve = document.createElement('span'); reserve.textContent = 'Copied'; reserve.setAttribute('aria-hidden', 'true');
      const original = document.createElement('span'); original.textContent = label; original.setAttribute('aria-hidden', 'true');
      this.caption = document.createElement('span'); this.caption.textContent = label;
      slot.append(reserve, original, this.caption); element.append(slot);
    }
    this.receipt = document.createElement('span');
    this.receipt.className = 'signature-copy__receipt';
    this.receipt.setAttribute('role', 'status'); this.receipt.setAttribute('aria-atomic', 'true');
    element.append(this.receipt);
    element.setAttribute('aria-label', title);
    this.onClick = () => this.copy();
    element.addEventListener('click', this.onClick);
    owners.set(element, this);
    this.reset();
  }

  setText(text) {
    if (text === this.text) return;
    this.text = text; this.reset();
  }

  reset() {
    this.generation += 1; this.pending = false;
    clearTimeout(this.deadline);
    this.show('idle');
  }

  show(state) {
    this.element.dataset.copyState = state;
    this.glyph.show(state === 'copied' ? 'check' : 'copy');
    this.element.title = state === 'copied' ? 'Copied' : state === 'failed' ? FAILURE : this.title;
    if (this.caption) this.caption.textContent = state === 'copied' ? 'Copied' : this.label;
    this.receipt.textContent = state === 'copied' ? 'Copied' : state === 'failed' ? FAILURE : '';
  }

  async copy() {
    if (this.element.disabled || this.pending) return;
    clearTimeout(this.deadline);
    const generation = ++this.generation;
    this.pending = true;
    let succeeded = false;
    try { succeeded = await this.write(typeof this.text === 'function' ? this.text() : this.text) !== false; } catch { /* Keep failure distinct from success. */ }
    if (generation !== this.generation) return;
    this.pending = false;
    if (!this.element.isConnected) { this.reset(); return; }
    this.show(succeeded ? 'copied' : 'failed');
    this.deadline = setTimeout(() => {
      if (generation === this.generation) this.show('idle');
    }, 1500);
  }

  dispose() {
    this.reset();
    this.element.removeEventListener('click', this.onClick);
    owners.delete(this.element);
  }
}

export function disposeCopyButtons(root) {
  for (const element of root.querySelectorAll('.signature-copy')) owners.get(element)?.dispose();
}
