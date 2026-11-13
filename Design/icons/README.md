# Signature icons

`icons.js` defines the artwork; `icon-motion.json` defines hover and live poses. From the repository root, run `python3 scripts/generate-signature-icons.py` to regenerate the Swift artwork, Swift motion, and `icon-motion.css`. The [notch study](../notch/README.md) shows the icon states.

## Attachment icons

The [attachment study](attachments.html) uses [attachment-icons.js](attachment-icons.js) and [attachment-icons.css](attachment-icons.css). Each 16 px glyph keeps its identity during hover and keyboard focus. File lines shorten and extend, the image's sun lifts, and the screenshot's capture corners focus inward around a solid signature pill. File and image reuse the canonical artwork. Reduce Motion keeps the geometry still and retains the button's color feedback.

The shared [attachment component](../notch/attachments.js) has two sibling buttons: icon + filename opens a click-triggered preview, and an always-visible × removes the item. Both have tooltips and keyboard focus; the × has a 24 px hit area. Background context has no entry. The native `ConversationAttachmentPill` and `ConversationDraftAttachments` use the same layout and the existing composer/preview owners.

Screenshot artwork now lives in `icons.js` and its hover poses in `icon-motion.json`; the generator exports both to `SignatureIcon`. `SignatureActionIcon` retains the separate identity/action class for native controls.

## Action icons

`ActionIcon` remains in [action-icon.js](action-icon.js), with its interaction in [action-icon.css](action-icon.css). This separate class intentionally swaps an identity glyph for an action glyph on hover, focus, or press. The glyphs crossfade and scale in a fixed 16 px slot; Reduce Motion changes them immediately. Its owning button has `data-icon-action` and owns activation. Attachment pills use stable identity icons instead.

```js
const glyph = new ActionIcon(identity, action);
button.setAttribute('data-icon-action', action);
button.append(glyph.element);
```
