import { icon } from '../icons/icons.js';
import { attachmentIcon } from '../icons/attachment-icons.js';

export const ATTACHMENT_KINDS = ['file', 'image', 'screenshot'];

// The preview target and visible remove control are siblings, never nested.
// Background context is not an attachment-row entry.
export function attachmentPill(attachment, { onPreview, onRemove }) {
  const pill = document.createElement('span');
  pill.className = 'attachment-pill'; pill.dataset.id = attachment.id;
  const preview = document.createElement('button');
  preview.type = 'button'; preview.className = 'attachment-pill__preview';
  preview.setAttribute('data-attachment-preview', '');
  preview.setAttribute('aria-label', `Preview ${attachment.name}`);
  preview.title = `Preview ${attachment.name}`;
  const name = document.createElement('span');
  name.className = 'attachment-pill__name'; name.textContent = attachment.name;
  preview.append(attachmentIcon(attachment.kind), name);
  preview.addEventListener('click', () => onPreview(attachment.id));
  const remove = document.createElement('button');
  remove.type = 'button'; remove.className = 'attachment-pill__remove';
  remove.setAttribute('aria-label', `Remove ${attachment.name}`);
  remove.title = `Remove ${attachment.name}`;
  remove.innerHTML = icon('close');
  remove.addEventListener('click', () => onRemove(attachment.id));
  pill.append(preview, remove);
  return pill;
}

export function mountAttachments(actions) {
  const element = document.createElement('div');
  element.className = 'attachments'; element.hidden = true;
  element.setAttribute('role', 'list'); element.setAttribute('aria-label', 'Attachments');
  let count = 0;
  return {
    element,
    get count() { return count; },
    render(items) {
      const visible = items.filter(item => ATTACHMENT_KINDS.includes(item.kind) && !item.context);
      const existing = new Map([...element.children].map(child => [child.dataset.id, child]));
      const nodes = visible.map(item => {
        const node = existing.get(item.id) ?? attachmentPill(item, actions);
        node.setAttribute('role', 'listitem');
        return node;
      });
      count = nodes.length; element.hidden = count === 0;
      for (const old of existing.values()) if (!nodes.includes(old)) old.remove();
      nodes.forEach((node, i) => { if (element.children[i] !== node) element.insertBefore(node, element.children[i] ?? null); });
    },
  };
}

// One click-open preview for the design page. A native port uses the panel's
// existing preview owner. All content here comes from synthetic fixture data.
export function createAttachmentPreview() {
  const dialog = document.createElement('dialog'); dialog.className = 'attachment-preview';
  const header = document.createElement('header'), title = document.createElement('h2');
  const close = document.createElement('button'); close.type = 'button';
  close.setAttribute('aria-label', 'Close preview'); close.title = 'Close preview'; close.autofocus = true;
  close.innerHTML = icon('close'); close.addEventListener('click', () => dialog.close());
  const content = document.createElement('div'); content.className = 'attachment-preview__content';
  header.append(title, close); dialog.append(header, content); document.body.append(dialog);
  return {
    close: () => { if (dialog.open) dialog.close(); },
    open(attachment) {
      title.textContent = attachment.name; dialog.setAttribute('aria-label', attachment.name);
      const media = document.createElement(attachment.kind === 'file' ? 'pre' : 'img');
      if (attachment.kind === 'file') media.textContent = attachment.previewText;
      else { media.src = attachment.previewImage; media.alt = attachment.previewDescription ?? attachment.name; }
      content.replaceChildren(media);
      if (!dialog.open) dialog.showModal();
    },
  };
}
