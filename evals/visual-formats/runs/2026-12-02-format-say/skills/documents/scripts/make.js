// Builds a styled document from Markdown with macOS's own text system.
// Run: osascript -l JavaScript make.js <in.md> <out.pdf|out.docx|out.rtf>
//
//   # Title            → 20 pt bold        **bold**  *italic*   inline
//   ## Section         → 15 pt bold        - item / * item      bullet
//   ### Heading        → 12.5 pt bold      1. item              numbered
//   plain lines        → 11 pt paragraphs  blank line           new paragraph
//
// PDF pages are US Letter with 0.75 in margins; the reply names the page count.
ObjC.import('AppKit');
ObjC.import('PDFKit');

const BASE = 11;
function font(size, bold, italic) {
  let f = bold ? $.NSFont.boldSystemFontOfSize(size) : $.NSFont.systemFontOfSize(size);
  if (italic) f = $.NSFontManager.sharedFontManager.convertFontToHaveTrait(f, $.NSItalicFontMask);
  return f;
}
function style(before, after, indent) {
  const p = $.NSMutableParagraphStyle.alloc.init;
  p.paragraphSpacingBefore = before; p.paragraphSpacing = after; p.lineHeightMultiple = 1.15;
  if (indent) { p.headIndent = indent; p.firstLineHeadIndent = 0; p.defaultTabInterval = indent; p.tabStops = $([]); }
  return p;
}

function build(markdown) {
  const doc = $.NSMutableAttributedString.alloc.init;
  const add = (text, attrs) => {
    const start = doc.length;
    doc.mutableString.appendString(text);
    doc.setAttributesRange($(attrs), $.NSMakeRange(start, text.length));
  };
  const inline = (text, size, bold, para) => {
    for (const part of text.split(/(\*\*[^*]+\*\*|\*[^*\s][^*]*\*)/)) {
      if (!part) continue;
      const strong = part.startsWith('**'), em = !strong && part.startsWith('*') && part.length > 2;
      const body = strong ? part.slice(2, -2) : em ? part.slice(1, -1) : part;
      add(body, { NSFont: font(size, bold || strong, em), NSParagraphStyle: para, NSColor: $.NSColor.blackColor });
    }
    add('\n', { NSFont: font(size, bold, false), NSParagraphStyle: para });
  };
  let paragraph = [];
  const flush = () => { if (paragraph.length) inline(paragraph.join(' '), BASE, false, style(3, 7)); paragraph = []; };
  for (const raw of markdown.split(/\r?\n/)) {
    const line = raw.trimEnd();
    let m;
    if (!line.trim() || /^-{3,}$/.test(line.trim())) { flush(); continue; }
    if ((m = line.match(/^(#{1,3})\s+(.*)$/))) {
      flush();
      const level = m[1].length, size = [20, 15, 12.5][level - 1];
      inline(m[2], size, true, style(level === 1 ? 0 : 10, level === 1 ? 8 : 4));
    } else if ((m = line.match(/^\s*[-*•]\s+(.*)$/))) {
      flush(); inline(`•\t${m[1]}`, BASE, false, style(0, 3, 16));
    } else if ((m = line.match(/^\s*(\d+)[.)]\s+(.*)$/))) {
      flush(); inline(`${m[1]}.\t${m[2]}`, BASE, false, style(0, 3, 20));
    } else {
      paragraph.push(line.trim());
    }
  }
  flush();
  return doc;
}

function writePDF(doc, out) {
  const info = $.NSPrintInfo.sharedPrintInfo.copy;
  info.paperSize = $.NSMakeSize(612, 792);
  info.topMargin = 54; info.bottomMargin = 54; info.leftMargin = 54; info.rightMargin = 54;
  info.horizontalPagination = $.NSPrintingPaginationModeFit; info.verticallyCentered = false;
  info.jobDisposition = $.NSPrintSaveJob;
  info.dictionary.setObjectForKey($.NSURL.fileURLWithPath(out), $.NSPrintJobSavingURL);
  const view = $.NSTextView.alloc.initWithFrame($.NSMakeRect(0, 0, 612 - 108, 792 - 108));
  view.textStorage.setAttributedString(doc);
  const op = $.NSPrintOperation.printOperationWithViewPrintInfo(view, info);
  op.showsPrintPanel = false; op.showsProgressPanel = false;
  if (!op.runOperation) throw new Error(`couldn't write ${out}`);
  const check = $.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(out));
  return `wrote ${out} · ${check.isNil() ? '?' : check.pageCount} pages`;
}

function run(argv) {
  const [src, out] = argv;
  if (!src || !out) return 'usage: make.js <in.md> <out.pdf|out.docx|out.rtf>';
  const text = $.NSString.stringWithContentsOfFileEncodingError(src, $.NSUTF8StringEncoding, null);
  if (text.isNil()) throw new Error(`can't read ${src}`);
  const doc = build(ObjC.unwrap(text));
  const ext = out.split('.').pop().toLowerCase();
  if (ext === 'pdf') return writePDF(doc, out);
  const type = { docx: 'NSOfficeOpenXML', rtf: 'NSRTF' }[ext];
  if (!type) throw new Error('output must end in .pdf, .docx or .rtf');
  const data = doc.dataFromRangeDocumentAttributesError($.NSMakeRange(0, doc.length), $({ DocumentType: type }), null);
  if (data.isNil() || !data.writeToFileAtomically(out, false)) throw new Error(`couldn't write ${out}`);
  return `wrote ${out}`;
}
