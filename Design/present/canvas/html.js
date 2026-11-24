// HTML parts: the model writes an HTML fragment (inline SVG and <style> allowed) and grows it with
// add(). Oko supplies the base stylesheet, so the model writes only its own layout, and animates
// every change a later add() makes:
//
//   html(on: "sun", id: "pic", text: "<style>#earth{left:0}</style><div id=earth>…<p id=note>Day</p>")
//   add(to: "sun.pic", text: "<style>#earth{left:80px}</style>")   a later add() wins; earth slides
//   add(to: "sun.pic", text: "<p id=note>Night</p>")               an element with a shown id replaces it
//   add(to: "sun.pic:#list", text: "<li>…</li>")                    appends inside #list
//
//   parts.build(key, chunks, container, onSettle)     chunks: [{ text, into?, index? }, …]
//     same key, chunks extend what's shown → the node is kept and only the new chunks are appended
//     anything else (first build, seeking back, a replaced part) → a fresh node
//
// Keeping the node is what lets CSS transitions run: a node rebuilt from scratch has no earlier
// style to transition from. onSettle runs when a transition ends, so marks named by #id can be
// measured again where the element came to rest. Native Oko does the same in one web view.
//
// Every declaration in a later add()'s <style> is marked !important, so it also beats an inline
// style="…" from an earlier chunk; transitions still run. Rules inside @keyframes are left as they
// are, since !important is invalid there.

/** Oko's look inside an HTML part: tokens, type, defaults, a few classes, and transitions. */
export const HTML_PART_BASE = `
:host{display:block;color:var(--oko-text);font:14px/1.45 var(--oko-font);
--text:var(--oko-text);--secondary:var(--oko-secondary);--faint:var(--oko-faint);--line:var(--oko-line);
--tint:var(--oko-tint);--accent:var(--oko-text);--success:var(--oko-success);--warning:var(--oko-warning);
--danger:var(--oko-error);--error:var(--oko-error);--mono:var(--oko-font-mono)}
*,*::before,*::after{box-sizing:border-box;transition:left .5s ease,top .5s ease,right .5s ease,bottom .5s ease,
transform .5s ease,width .5s ease,height .5s ease,background-color .35s,color .35s,border-color .35s,opacity .35s,
fill .35s,stroke .35s,cx .5s ease,cy .5s ease,x .5s ease,y .5s ease,r .5s ease}
p,ul,ol,table,pre,h1,h2,h3,h4{margin:0 0 6px} :is(p,ul,ol,table,pre):last-child{margin-bottom:0}
h1,h2,h3,h4{font-weight:600;line-height:1.3} h1{font-size:17px} h2{font-size:15.5px} h3{font-size:14.5px}
h4{font-size:12px;color:var(--secondary)} ul,ol{padding-left:20px} li{margin:2px 0} li::marker{color:var(--faint)}
b,strong,th{font-weight:600} small,.small{font-size:12px} .muted{color:var(--secondary)}
code,.mono{font:12.5px/1.4 var(--mono)} code{padding:1px 4px;border-radius:4px;background:color-mix(in srgb,var(--text) 7%,transparent)}
pre{padding:8px 10px;border-radius:8px;overflow-x:auto;background:color-mix(in srgb,var(--text) 5%,transparent)} pre code{padding:0;background:none}
table{width:100%;border-collapse:collapse;font-size:13px} th{text-align:left;font-size:12px;color:var(--secondary)}
th,td{padding:5px 8px 5px 0;border-bottom:1px solid var(--line);vertical-align:top}
svg{overflow:visible;max-width:100%} svg text:not([fill]){fill:currentColor} svg text{font:12px var(--oko-font)}
svg :is(line,polyline):not([stroke]){stroke:var(--secondary)}
.card{padding:9px 12px;border-radius:10px;background:var(--tint);border:1px solid var(--line)}
.row{display:flex;gap:8px;align-items:center;flex-wrap:wrap} .col{display:flex;flex-direction:column;gap:8px}
.pill{display:inline-block;padding:2px 9px;border-radius:999px;font-size:12px;background:var(--tint);border:1px solid var(--line)}
.accent{--tone:var(--accent)} .success{--tone:var(--success)} .warning{--tone:var(--warning)} .danger{--tone:var(--danger)}
:is(.accent,.success,.warning,.danger):not(.card,.pill){color:var(--tone)}
:is(.card,.pill):is(.accent,.success,.warning,.danger){border-color:var(--tone);background:color-mix(in srgb,var(--tone) 13%,var(--tint))}
.accent{font-weight:600}
`;

/** SVG elements that may point at another element of the same part, by `href="#id"` only. */
const SAME_PART_REFS = new Set(['use', 'textpath', 'lineargradient', 'radialgradient', 'pattern', 'mpath', 'feimage']);
const FRAGMENT = /^\s*#[\w:.-]+\s*$/;
/** SVG animations, which could otherwise rewrite a link or a handler while the part plays. */
const SMIL = new Set(['animate', 'animatemotion', 'animatetransform', 'set', 'discard']);

/**
 * Removes anything active or external from model HTML: scripts, embeds, forms, images, links,
 * handlers, and every reference outside the part (url(), image-set(), href). What stays inside the
 * part is kept: `<use href="#shape">`, `fill="url(#grad)"`, `clip-path="url(#under)"`.
 *
 *   <a href="https://x">Go</a>                           → Go
 *   <use href="#shape"/>, <use href="https://x/a.svg#b"/>  → kept, href dropped
 *   fill="url(https://x/p.svg#g)", image-set("https://x") → none
 *   <animate attributeName="href" values="javascript:…">   → removed
 */
export function sanitizeHtml(html) {
  const doc = new DOMParser().parseFromString(`<body>${html}</body>`, 'text/html');
  doc.querySelectorAll('script, iframe, object, embed, link, meta, img, image, video, audio, form, input, button, textarea, select, base, foreignObject').forEach((n) => n.remove());
  doc.querySelectorAll('a').forEach((a) => a.replaceWith(...a.childNodes));
  doc.querySelectorAll('*').forEach((n) => {
    const tag = n.localName.toLowerCase();
    const animates = (n.getAttribute('attributeName') || '').toLowerCase();
    if (SMIL.has(tag) && (animates.startsWith('on') || animates.endsWith('href'))) { n.remove(); return; }
    for (const a of [...n.attributes]) {
      const name = a.name.toLowerCase();
      if (name.startsWith('on') || ['src', 'srcset', 'action', 'formaction'].includes(name)) n.removeAttribute(a.name);
      else if (name === 'href' || name === 'xlink:href') {
        if (!(SAME_PART_REFS.has(tag) && FRAGMENT.test(a.value))) n.removeAttribute(a.name);
      } else if (/url\(|src\(|image-set\(/i.test(a.value)) n.setAttribute(a.name, cssSafe(a.value));
    }
  });
  doc.querySelectorAll('style').forEach((s) => { s.textContent = cssSafe(s.textContent); });
  return doc.body.innerHTML;
}

/** CSS (or an attribute value) without imports or outside resources; url(#id) for SVG gradients, clips and markers is kept. */
function cssSafe(css) {
  return css.replace(/@import[^;]*;?/gi, '')
    .replace(/(?:url|\bsrc)\(\s*(['"]?)(?!#)[^)]*\)/gi, 'none')
    .replace(/(?:-webkit-)?image-set\((?:[^()]|\([^()]*\))*\)/gi, 'none');
}

/**
 * The same CSS with every declaration of its style rules marked !important, including rules nested
 * in @media, @supports or other rules. Custom properties too, so `--x: 2` beats `style="--x:0"`.
 * CSS the browser can't read comes back unchanged.
 */
export function importantCss(css) {
  const sheet = new CSSStyleSheet();
  try { sheet.replaceSync(css); } catch { return css; }
  const mark = (rules) => {
    for (const r of rules) {
      if (r instanceof CSSStyleRule && r.style.length) {
        // cssText keeps shorthands whole (background: var(--warning)); their longhands would read as empty.
        r.style.cssText = declarations(r.style.cssText).map((d) => (/!\s*important$/i.test(d) ? d : `${d} !important`)).join('; ');
      }
      if (r.cssRules && !(r instanceof CSSKeyframesRule)) mark(r.cssRules);
    }
  };
  mark(sheet.cssRules);
  return [...sheet.cssRules].map((r) => r.cssText).join('\n');
}

/** The declarations of a serialized declaration block, split on semicolons outside quotes and brackets. */
function declarations(text) {
  const out = [];
  let depth = 0, quote = '', buf = '';
  for (const c of text) {
    if (quote) { if (c === quote) quote = ''; buf += c; continue; }
    if (c === '"' || c === "'") quote = c;
    else if (c === '(' || c === '[') depth++;
    else if (c === ')' || c === ']') depth--;
    else if (c === ';' && depth === 0) { if (buf.trim()) out.push(buf.trim()); buf = ''; continue; }
    buf += c;
  }
  if (buf.trim()) out.push(buf.trim());
  return out;
}

const sameChunk = (a, b) => a.text === b.text && a.into === b.into;

export class HtmlParts {
  constructor() {
    this.cache = new Map();
  }

  /**
   * The node for an HTML part, appended to container; reused and extended when it can be.
   * Returns { node, missing }: missing lists the chunks whose `into` id wasn't shown, which were
   * appended to the end of the part instead.
   */
  build(key, chunks, container, onSettle) {
    const kept = this.cache.get(key);
    const extends_ = kept && kept.chunks.length <= chunks.length && kept.chunks.every((c, i) => sameChunk(c, chunks[i]));
    if (extends_) {
      container.append(kept.node);
      kept.onSettle = onSettle;
      void kept.node.offsetHeight; // settle the current style first, so the new rules transition from it
      chunks.slice(kept.chunks.length).forEach((chunk, i) => {
        if (!append(kept.shadow, chunk, kept.chunks.length + i > 0)) kept.missing.push(chunk);
      });
      kept.chunks = [...chunks];
      return { node: kept.node, missing: kept.missing };
    }
    const node = document.createElement('div');
    container.append(node);
    const shadow = node.attachShadow({ mode: 'open' });
    shadow.innerHTML = `<style>${HTML_PART_BASE}</style>`;
    const entry = { node, shadow, chunks: [...chunks], missing: [], onSettle };
    shadow.addEventListener('transitionend', () => entry.onSettle?.());
    chunks.forEach((chunk, i) => { if (!append(shadow, chunk, i > 0)) entry.missing.push(chunk); });
    this.cache.set(key, entry);
    return { node, missing: entry.missing };
  }
}

/**
 * Appends one chunk: a top-level element whose id is already shown takes that element's place, and
 * the rest goes inside `into` (an element id) or at the end of the part. Returns false when `into`
 * isn't shown; the chunk is then appended at the end.
 */
function append(shadow, { text, into }, later) {
  const t = document.createElement('template');
  t.innerHTML = sanitizeHtml(text);
  const frag = t.content;
  if (later) frag.querySelectorAll('style').forEach((s) => { s.textContent = importantCss(s.textContent); });
  for (const e of [...frag.children]) {
    const shown = e.id && shadow.getElementById(e.id);
    if (shown) shown.replaceWith(e);
  }
  const target = into ? shadow.getElementById(into) : null;
  (target || shadow).append(frag);
  return !into || !!target;
}
