---
name: documents
description: Read, make and reshape documents with macOS's built-in tools. PDF page count and title, text by page, which pages mention something, extracting, merging or rotating pages. Word, RTF, ODT and text read as text. New PDF, Word or RTF documents from Markdown with headings, lists and emphasis. Edits to a formatted file happen in its own app; the original is never overwritten.
---

# Documents

Scripts are in this skill's `scripts/` folder. Run them with `osascript -l JavaScript <script> …`; the top of each lists its commands.

## Read

- **PDF:** `pdf.js info <pdf>`, `pdf.js text <pdf> [from] [to]`. For "the page about X", `pdf.js find <pdf> <words…>` ranks pages by hits; confirm with `text` on the top page.
- **Word (.docx, .doc), RTF, ODT, text:** `textutil -convert txt -stdout <file>`.
- **Pages, Keynote, Numbers, scanned PDFs** (`text` comes back empty): no text reader. Open the file and read the screen.

## Make

1. Write Markdown in the workspace: `#` headings, `-` or `1.` lists, `**bold**`, `*italic*`.
2. `make.js <in.md> <out.pdf|out.docx|out.rtf>`.
3. `open(path)` and look at it before saying it's done.

To convert, read the text, write it as Markdown and run `make.js` to the new format. (`textutil` can't write files here.)

## Change

- Write a new file, `<name> (edited).<ext>`, beside the original. Replace the original only when asked.
- **Formatted Word or Pages file** (a resume, a letter): edit it in its own app with computer use, so the user sees each change. Export a PDF from that app's File menu when asked. Scripts can't control apps.
- **Text, Markdown, simple RTF:** edit the text and rebuild.
- **PDF:** text can't be edited in place. Edit its source if one exists (search for it), or rebuild from its text with `make.js` and say the layout changes.
- **PDF pages:** `pdf.js pages|merge|rotate` write a new file.

## Save and show

- Work files stay in the workspace. Finished files go where the user looks, beside the original or in Downloads: ask for that folder in `resources` (write).
- Show with `open(path)`. For a page, say it: "Page 13: in Preview press ⌥⌘G and type 13."
