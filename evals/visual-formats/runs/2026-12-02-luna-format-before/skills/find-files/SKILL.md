---
name: find-files
description: Spotlight search for files on this Mac, instant and index-backed. Finds by name, kind (PDF, Word, slides, sheets, images, video, audio, apps, folders), words inside, date created, changed or last opened, the site it was downloaded from, tags, title, author, page count, image size or media length; prints a file's details (pages, title, source, last opened).
---

# Find files with Spotlight

`mdfind` returns paths; `mdls` prints one file's details. Add `2>/dev/null` (both log noise to stderr).

The open window's file is already in context as `window.document`. Search only for something else.

## Queries

| Find | Query |
|---|---|
| Name contains | `mdfind -onlyin ~ -name "resume"` |
| Words inside | `mdfind -onlyin ~ "quarterly forecast"` |
| Exact word, any case | `kMDItemTextContent == 'invoice*'cdw` |
| Kind | `kMDItemContentTypeTree == 'com.adobe.pdf'` |
| Changed in last N days | `kMDItemFSContentChangeDate >= $time.today(-7)` |
| Opened recently | `kMDItemLastUsedDate >= $time.today(-3)` |
| Created since a date | `kMDItemContentCreationDate >= $time.iso(2026-11-01)` |
| Downloaded from | `kMDItemWhereFroms == '*drive.google.com*'` |
| Extension | `kMDItemFSName == '*.pages'` |
| Tagged | `kMDItemUserTags == 'Orange'` |
| Folder by name | `kMDItemKind == 'Folder' && kMDItemFSName == '*taxes*'cd` |
| Big images | `kMDItemPixelWidth > 3000` |
| Long recordings | `kMDItemDurationSeconds > 600` |
| PDFs over 20 pages | `kMDItemNumberOfPages > 20` |

Kinds: `com.adobe.pdf`, `org.openxmlformats.wordprocessingml.document` (Word), `public.presentation`, `public.spreadsheet`, `public.image`, `public.movie`, `public.audio`, `public.plain-text`, `com.apple.application-bundle`.

- Combine with `&&`, `||`, parentheses; quote the whole query: `mdfind -onlyin ~ "kMDItemContentTypeTree == 'com.adobe.pdf' && kMDItemLastUsedDate >= \$time.today(-2)"`.
- After `==`: `*` is a wildcard; `c` ignores case, `d` accents, `w` matches whole words (`'*tax*'cd`).
- Narrow with `-onlyin <folder>`; count with `-count`; show a value with `-attr kMDItemLastUsedDate`, then sort.
- Drop noise: `| grep -v -e '/Library/' -e node_modules -e '/\.'`.
- Details: `mdls -name kMDItemNumberOfPages -name kMDItemTitle -name kMDItemWhereFroms -name kMDItemLastUsedDate <path>`.
- Skip `-interpret`: its natural-language guesses miss.

## Limits

- Spotlight skips hidden and system folders, and some external drives. There, `find <folder> -iname '*name*'` in one folder.
- Results are paths only. Reading or changing a file needs access to its folder: ask for it in `resources`.
- Several matches: pick by the user's words, recency and folder; say which one you used.
