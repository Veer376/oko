# Signature icons

Open `/icons/` on the [design preview](../README.md). This independent study owns the icon catalog, hover feedback, live activity, identity/action swaps, and Copy result states. Prototype icon changes here first; the [notch and floating panel study](../notch/README.md) consumes these components in context.

`icons.js` defines the artwork; `icons.css` owns shared glyph rendering and the original hover/live effects; `icon-motion.json` defines the generated poses. `study.js` and `study.css` own only the catalog and inspectable examples. From the repository root, run `python3 scripts/generate-signature-icons.py` to regenerate the Swift artwork, Swift motion, and `icon-motion.css`.

## Search

The [Search study](search.html) uses the shared icon. A soft diagonal reflection with a bright leading edge is clipped to the glass. The camera shoulder, activity rows and other hosts keep their existing 16-point slot. During live search the whole magnifier turns in two directions and returns home before the second reflection; the 4.8-second cycle repeats only while live. Hover or focus plays one 760 ms pass without moving the rim. Reduce Motion shows the plain magnifier.

`icon-motion.json` owns the timing and glass profile. The generator emits the CSS animation and `search-glass.js` for the browser and the corresponding tracks and gradient values for `SignatureSearchIcon` in SwiftUI. The light panel uses a low contrast dark reflection with the same sweep so it stays visible on white.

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

## State icons and Copy

Interaction feedback and action state have separate owners. `SignatureIcon` moves a glyph's acting parts on hover or focus; `live` is reserved for actual ongoing activity. `ActionIcon` / `SignatureActionIcon` previews an action by swapping glyphs on hover. `StateIcon` / `SignatureStateIcon` instead displays the state explicitly selected by its caller, crossfading in a fixed 16 px slot. Hover never selects an outcome.

The [Copy study](./#copy-study) uses [CopyButton](copy-button.js) and [copy-button.css](copy-button.css); native surfaces use `SignatureCopyButton`. Copy is two sheet outlines: the rear cap moves 1.2 px up and left on hover or keyboard focus; the front sheet stays fixed. There is no inner mark. `icons.js` and `icon-motion.json` own that artwork and motion.

Copy has an 8% ink hover wash, a 94% press scale and a 1.5 px focus ring. The host's write result selects the state: success changes Copy to a checkmark for 1.5 seconds; failure retains Copy in failure color with “Couldn’t copy. Try again.” in its tooltip and accessibility value. A labeled control changes “Copy” to “Copied” without changing width. Reduce Motion removes geometric motion and switches state immediately. Disabled controls remain static.

Each mounted button owns one confirmation deadline. Repeated copies replace it; a changed payload or removal clears it. The native host supplies a main-actor closure returning the clipboard write's `Bool`; the button never infers success from dispatch. Application copies use `ClipboardCopy.write` and preserve exact source text. Menu items and `/copy` keep their native presentation while sharing the checked write operation.

The native Copy button owns its focus binding. A response row uses `onFocusChange` to keep its controls visible during keyboard navigation.

```swift
SignatureCopyButton("Copy code", text: code, ink: ink) {
    ClipboardCopy.write(code)
}
```
