// Markdown for cards and the answer canvas, close to what Oko renders natively
// (MarkdownUI with SwiftMath): GFM tables, lists and code; math with Oko's delimiter rules;
// raw HTML shown as text; links and images as their words. Line breaks inside a card are kept.
//
//   await ready()          loads marked and KaTeX once (pinned versions from jsDelivr)
//   renderMarkdown(text)   → HTML string; each line of a paragraph or code block is a .ln span,
//                            so names like "db.orders:user_id" can find one line
//   liftableBlocks(text)   → code blocks, tables and display equations in an answer's prose,
//                            with their character offsets, for the answer canvas

const MARKED = 'https://cdn.jsdelivr.net/npm/marked@12.0.2/lib/marked.esm.js';
const KATEX = 'https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.mjs';
const KATEX_CSS = 'https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.css';

let marked = null;
let katex = null;
let loading = null;

export const escapeHtml = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

function math(tex, display) {
  if (!katex) return `<code class="oko-math-source">${escapeHtml(tex)}</code>`;
  try {
    return katex.renderToString(tex, { displayMode: display, throwOnError: true, output: 'html' });
  } catch {
    // As in Oko: an equation that can't be typeset stays visible as its source.
    return `<code class="oko-math-source">${escapeHtml(tex)}</code>`;
  }
}

const lines = (html) => html.split(/<br\s*\/?>\n?/).map((l) => `<span class="ln">${l}</span>`).join('<br>');

function configure() {
  marked.use({
    gfm: true,
    breaks: true,
    extensions: [
      {
        name: 'mathBlock',
        level: 'block',
        start: (src) => src.match(/\$\$|\\\[/)?.index,
        tokenizer(src) {
          const m = /^\$\$([\s\S]+?)\$\$[ \t]*(?:\n|$)/.exec(src) || /^\\\[([\s\S]+?)\\\][ \t]*(?:\n|$)/.exec(src);
          if (m) return { type: 'mathBlock', raw: m[0], text: m[1].trim() };
        },
        renderer: (t) => `<div class="oko-math-block">${math(t.text, true)}</div>`,
      },
      {
        name: 'mathInline',
        level: 'inline',
        start: (src) => src.match(/\$|\\\(/)?.index,
        tokenizer(src) {
          // \( … \), or $ … $ where the opener is followed and the closer preceded by a non-space,
          // and the closer isn't followed by a digit, so "$5 and $10" stays text.
          const m = /^\\\(([\s\S]+?)\\\)/.exec(src) || /^\$(?=\S)((?:\\\$|[^$\n])+?)(?<=\S)\$(?!\d)/.exec(src);
          if (m) return { type: 'mathInline', raw: m[0], text: m[1] };
        },
        renderer: (t) => math(t.text, false),
      },
    ],
    renderer: {
      html(arg) { return escapeHtml(typeof arg === 'string' ? arg : arg.text); },
      link(...a) { const t = typeof a[0] === 'object' ? a[0] : { href: a[0], text: a[2] }; return `<span class="oko-link">${t.text}</span>`; },
      image(...a) { const t = typeof a[0] === 'object' ? a[0] : { text: a[2] }; return escapeHtml(t.text || ''); },
      paragraph(arg) {
        const text = typeof arg === 'string' ? arg : this.parser.parseInline(arg.tokens);
        return `<p>${lines(text)}</p>\n`;
      },
      code(...a) {
        const t = typeof a[0] === 'object' ? a[0] : { text: a[0], lang: a[1] };
        const body = String(t.text).split('\n').map((l) => `<span class="ln">${escapeHtml(l) || ' '}</span>`).join('\n');
        const lang = (t.lang || '').split(/\s/)[0];
        return `<pre class="oko-code"${lang ? ` data-lang="${escapeHtml(lang)}"` : ''}><code>${body}</code></pre>\n`;
      },
    },
  });
}

/** Loads the Markdown and math libraries. Resolves either way; without them, text still shows. */
export function ready() {
  if (!loading) {
    loading = (async () => {
      if (typeof document !== 'undefined' && !document.querySelector(`link[href="${KATEX_CSS}"]`)) {
        const link = document.createElement('link');
        link.rel = 'stylesheet';
        link.href = KATEX_CSS;
        document.head.append(link);
      }
      try { ({ marked } = await import(MARKED)); configure(); } catch { marked = null; }
      try { katex = (await import(KATEX)).default; } catch { katex = null; }
      return { markdown: !!marked, math: !!katex };
    })();
  }
  return loading;
}

/** Markdown → HTML. Falls back to escaped text with line breaks when marked couldn't load. */
export function renderMarkdown(text) {
  if (!marked) return `<p>${lines(escapeHtml(text).replace(/\n/g, '<br>'))}</p>`;
  return marked.parse(String(text));
}

/**
 * Blocks in an answer's prose that Oko shows instead of reading aloud: code (not oko), tables
 * and display equations. Offsets index into `text`, so the timeline can tell when each arrived.
 */
export function liftableBlocks(text) {
  if (!marked) return [];
  const out = [];
  let offset = 0;
  for (const token of marked.lexer(String(text))) {
    const start = text.indexOf(token.raw, offset);
    const at = start < 0 ? offset : start;
    const lift = (token.type === 'code' && !/^oko\b/.test(token.lang || '')) || token.type === 'table' || token.type === 'mathBlock';
    if (lift) out.push({ kind: token.type === 'mathBlock' ? 'equation' : token.type, markdown: token.raw.trim(), start: at, end: at + token.raw.length });
    offset = at + token.raw.length;
  }
  return out;
}
