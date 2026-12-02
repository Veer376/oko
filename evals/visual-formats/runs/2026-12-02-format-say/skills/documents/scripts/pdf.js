// PDF work with macOS's own PDFKit. Run: osascript -l JavaScript pdf.js <command> …
//
//   info  <in.pdf>                       → pages: 23 · title: … · author: …
//   text  <in.pdf> [from] [to]           → "--- page 4 ---" then that page's text, for pages from..to (1-based)
//   find  <in.pdf> <word> [word…]        → pages ranked by hits: "page 13 · 9 hits · …snippet…"
//   pages <in.pdf> <out.pdf> <list>      → new PDF with only those pages, list like "3-5,8"
//   merge <out.pdf> <a.pdf> <b.pdf> …    → one PDF, in the given order
//   rotate <in.pdf> <out.pdf> <deg> [list] → pages turned by 90/180/270 (all pages without a list)
ObjC.import('PDFKit');

function open(path) {
  const doc = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(path));
  if (doc.isNil()) throw new Error(`can't open ${path} as a PDF`);
  return doc;
}
function pageText(doc, i) { return ObjC.unwrap(doc.pageAtIndex(i).string) || ''; }
function pageList(spec, count) {
  const out = [];
  for (const part of String(spec).split(',')) {
    const [a, b] = part.split('-').map((n) => parseInt(n, 10));
    for (let p = a; p <= (b || a); p++) if (p >= 1 && p <= count) out.push(p - 1);
  }
  if (!out.length) throw new Error(`no pages in "${spec}" (document has ${count})`);
  return out;
}
function save(doc, path) {
  if (!doc.writeToFile(path)) throw new Error(`couldn't write ${path}`);
  return `wrote ${path} · ${doc.pageCount} pages`;
}

function run(argv) {
  const [cmd, ...a] = argv;
  switch (cmd) {
    case 'info': {
      const doc = open(a[0]), attrs = doc.documentAttributes;
      const get = (k) => { const v = attrs.objectForKey(k); return v.isNil() ? null : ObjC.unwrap(v); };
      return [`pages: ${doc.pageCount}`, get('Title') && `title: ${get('Title')}`, get('Author') && `author: ${get('Author')}`]
        .filter(Boolean).join(' · ');
    }
    case 'text': {
      const doc = open(a[0]), n = doc.pageCount;
      const from = Math.max(1, parseInt(a[1] || '1', 10)), to = Math.min(n, parseInt(a[2] || String(n), 10));
      const out = [];
      for (let p = from; p <= to; p++) out.push(`--- page ${p} ---\n${pageText(doc, p - 1).trim()}`);
      return out.join('\n\n');
    }
    case 'find': {
      const doc = open(a[0]), words = a.slice(1).map((w) => w.toLowerCase().replace(/\s+/g, ' '));
      if (!words.length) throw new Error('give at least one word');
      const rows = [];
      for (let i = 0; i < doc.pageCount; i++) {
        const text = pageText(doc, i).replace(/\s+/g, ' '), low = text.toLowerCase();
        let hits = 0, first = -1;
        for (const w of words) {
          for (let at = low.indexOf(w); at >= 0; at = low.indexOf(w, at + w.length)) { hits++; if (first < 0 || at < first) first = at; }
        }
        if (hits) rows.push({ page: i + 1, hits, snippet: text.slice(Math.max(0, first - 60), first + 100).trim() });
      }
      rows.sort((x, y) => y.hits - x.hits || x.page - y.page);
      return rows.length ? rows.slice(0, 8).map((r) => `page ${r.page} · ${r.hits} hits · …${r.snippet}…`).join('\n') : 'no page mentions it';
    }
    case 'pages': {
      const src = open(a[0]), out = $.PDFDocument.alloc.init;
      pageList(a[2], src.pageCount).forEach((i, k) => out.insertPageAtIndex(src.pageAtIndex(i), k));
      return save(out, a[1]);
    }
    case 'merge': {
      const out = $.PDFDocument.alloc.init;
      for (const path of a.slice(1)) {
        const src = open(path);
        for (let i = 0; i < src.pageCount; i++) out.insertPageAtIndex(src.pageAtIndex(i), out.pageCount);
      }
      return save(out, a[0]);
    }
    case 'rotate': {
      const doc = open(a[0]), deg = parseInt(a[2], 10);
      if (![90, 180, 270, -90].includes(deg)) throw new Error('rotate by 90, 180 or 270');
      const list = a[3] ? pageList(a[3], doc.pageCount) : [...Array(doc.pageCount).keys()];
      for (const i of list) { const page = doc.pageAtIndex(i); page.rotation = (page.rotation + deg + 360) % 360; }
      return save(doc, a[1]);
    }
    default:
      return 'commands: info, text, find, pages, merge, rotate (see the top of pdf.js)';
  }
}
