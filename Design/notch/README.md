# Notch and panel study

Open `/notch/` on the [design preview](../README.md) to inspect interaction states, icons, and the eye rig. `scenes.js` defines the scenarios; `island.js`, `panel.js`, and `blocks.js` render them. `main.js` wires up the lab controls.

Open [Attachments](./?scene=context#product) to try the shared attachment row. Each explicit file, image, or screenshot has a stable signature icon, filename, and always-visible ×. Hovering or focusing the preview target moves the icon's acting parts. Clicking the icon or name opens a preview; clicking × removes the attachment from both surfaces and preserves the draft. `/screenshot` adds a sample explicit screenshot. Background context has no row entry, thumbnail, metadata, or preview.

`attachments.js` and `attachments.css` own the reusable row and click-open sample preview; `main.js` owns the attachment list and one preview instance shared by notch and panel. The [icon study](../icons/attachments.html) shows file, image, and screenshot hover poses. `ActionIcon` is retained separately. `fixtures/` holds synthetic preview artwork; the page never captures the user's desktop.

Native `ConversationDraftAttachments` reads the existing `ComposerModel` in both surfaces. `ConversationAttachmentPill` supplies the separate preview/remove targets; notch clicks open the existing panel preview. Background context is excluded from the row. Removing an explicit attachment does not alter automatic context capture or its settings. Submitted attachments cannot be retracted. The voice shortcut keeps its existing submission flow. Source and fixture checks are separate from signed-app acceptance.

Open `/notch/glass.html` to compare surface materials over sample windows. See the [native notch contract](../../docs/NOTCH_PANEL.md) for production behavior.
