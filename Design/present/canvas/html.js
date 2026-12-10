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
//
// A <style> belongs to the part, wherever it arrived: append() moves it to the top of the part.
//   add(to: "sun.pic:#moon", text: "<circle …/><style>#earth{opacity:.4}</style>")
//     circle ─► inside #moon      style ─► top level of the part
//   clear(at: "sun.pic:#moon")    the circle goes; #earth stays dimmed
//
// Component tags (<card>, <stat>, <steps>, <note>, <icon>) are built by components.js. Two things in
// a part can be pressed, and the part's owner hears of each through build()'s `onAction`:
//   <button ask="Make it 5,000 a month">…</button>   ─► onAction({ kind: 'ask', text, pressed: true })
//   <a href="https://…">…</a>                         ─► onAction({ kind: 'link', url, pressed: true })
//   <button reveal="#maths">…</button>                ─► shows or hides #maths in the same part, then
//                                                        onAction({ kind: 'resize', pressed: true }): the part
//                                                        is taller or shorter, so what is stacked under it must move
// A part that changes height on its own (a picture loading) sends { kind: 'resize' } without `pressed`.
// Any other button is removed, and a link that is not a plain web address becomes its text.

export { HTML_PART_BASE } from './html-base.js';
import { HTML_PART_BASE } from './html-base.js';
import { arrive, leave, drawSvgElements, finishDrawing } from './motion.js';
import { expandComponents, settleComponents, webAddress } from './components.js';

/** SVG elements that may point at another element of the same part, by `href="#id"` only. */
const SAME_PART_REFS = new Set(['use', 'textpath', 'lineargradient', 'radialgradient', 'pattern', 'mpath', 'feimage']);
const FRAGMENT = /^\s*#[\w:.-]+\s*$/;
/** SVG animations, which could otherwise rewrite a link or a handler while the part plays. */
const SMIL = new Set(['animate', 'animatemotion', 'animatetransform', 'set', 'discard']);
/** Attributes that load something or go somewhere, on any element. */
const LOADS = new Set(['src', 'srcset', 'sizes', 'action', 'formaction', 'background', 'poster', 'data', 'ping', 'lowsrc', 'dynsrc', 'codebase', 'archive', 'usemap', 'ismap']);
const ACTIVE = 'script, iframe, object, embed, link, meta, video, audio, form, input, textarea, select, base, foreignObject';
/** What can be pressed in a part. */
const PRESSABLE = 'button[ask], button[reveal], a[data-href]';
export const MEDIA_URL = /^oko-canvas:\/\/app\/media\/[a-f0-9]{32}$/;
const SVG_NS = 'http://www.w3.org/2000/svg';

/**
 * Model HTML as nodes, with anything active or external removed: scripts, embeds, forms, images,
 * handlers, and every reference outside the part (url(), image-set(), @import, src, href).
 * What stays inside the part is kept: `<use href="#shape">`, `fill="url(#grad)"`, `clip-path="url(#under)"`.
 * A link keeps its address as `data-href` and loses `href`, so the web view never follows it.
 *
 *   <a href="https://x">Go</a>                              → <a data-href="https://x/" role="link">Go</a>
 *   <a href="javascript:…">Go</a>, <a href="/path">Go</a>     → Go
 *   ([bbc.com](https://www.bbc.com/news)) in text            → (<a data-href="https://www.bbc.com/news" role="link">bbc.com</a>)
 *   <img src="https://not-allowed" alt="Logo">               → <span class="oko-no-picture">[picture] Logo</span>
 *   <button onclick="…">Go</button>                          → removed
 *   <use href="#shape"/>, <use href="https://x/a.svg#b"/>     → kept, href dropped
 *   fill="url(https://x/p.svg#g)", fill="u\72l(…)"            → attribute dropped
 *   style="background:image-set('https://x' 1x);color:red"   → style="color: red;"
 *   <animate attributeName="href" values="javascript:…">      → removed
 *
 * It parses once, in an inert template, and the caller inserts these same nodes: markup that is
 * sanitized, serialized and parsed again can mean something else the second time.
 * When `svgContext` is true (e.g., appending into an `<svg>` or `<g>`), the fragment is parsed
 * inside a synthetic `<svg>` wrapper so HTML5 foreign-content rules assign the SVG namespace and
 * preserve camelCase tag/attribute names (`linearGradient`, `viewBox`, etc.).
 */
export function sanitizeFragment(html, { svgContext = false } = {}) {
  const t = document.createElement('template');
  let root;
  if (svgContext) {
    t.innerHTML = `<svg>${html}</svg>`;
    root = document.createDocumentFragment();
    const wrapper = t.content.firstElementChild;
    if (wrapper) {
      while (wrapper.firstChild) root.append(wrapper.firstChild);
      wrapper.remove();
    }
    while (t.content.firstChild) root.append(t.content.firstChild);
  } else {
    t.innerHTML = html;
    root = t.content;
  }
  root.querySelectorAll(ACTIVE).forEach((n) => n.remove());
  linkMarkdownAddresses(root);
  root.querySelectorAll('button').forEach((b) => {
    if (b.hasAttribute('ask') || b.hasAttribute('reveal')) b.setAttribute('type', 'button');
    else b.remove();
  });
  root.querySelectorAll('a').forEach((a) => {
    const url = webAddress(a.getAttribute('href'));
    if (!url) { a.replaceWith(...a.childNodes); return; }
    a.dataset.href = url;
    a.setAttribute('role', 'link');
    a.setAttribute('tabindex', '0');
  });
  root.querySelectorAll('*').forEach((n) => {
    const tag = n.localName.toLowerCase();
    const animates = (n.getAttribute('attributeName') || '').toLowerCase();
    if (SMIL.has(tag) && (animates.startsWith('on') || animates.endsWith('href'))) { n.remove(); return; }
    for (const a of [...n.attributes]) {
      const name = a.name.toLowerCase();
      const local = (a.localName || name).toLowerCase();
      if (name.startsWith('on') || local.startsWith('on')) {
        n.removeAttribute(a.name);
      } else if (tag === 'img' && local === 'src') {
        if (!MEDIA_URL.test(a.value.trim())) n.removeAttribute(a.name);
      } else if (tag === 'image' && local === 'href') {
        if (!MEDIA_URL.test(a.value.trim())) n.removeAttribute(a.name);
      } else if (LOADS.has(name) || LOADS.has(local)) {
        n.removeAttribute(a.name);
      } else if (local === 'href') {
        if (!(SAME_PART_REFS.has(tag) && FRAGMENT.test(a.value))) n.removeAttribute(a.name);
      } else if (name === 'style') {
        n.setAttribute('style', safeDeclarations(a.value));
      } else if (reachesOut(a.value)) {
        n.removeAttribute(a.name);
      }
    }
    if (tag === 'img' && !n.hasAttribute('src')) { n.replaceWith(pictureStandIn(n)); return; }
    if (tag === 'image' && !n.hasAttribute('href') && !n.hasAttribute('xlink:href')) {
      const frame = svgPictureStandIn(n);
      if (frame) n.replaceWith(frame); else n.remove();
      return;
    }
  });
  root.querySelectorAll('a').forEach((a) => { if (webAddress(a.dataset.href) !== a.dataset.href) a.replaceWith(...a.childNodes); });
  root.querySelectorAll('style').forEach((st) => { st.textContent = safeSheet(st.textContent); });
  expandComponents(root);
  return root;
}

/** Where Markdown links are left as they are: code shows source, and a link or a picture's words can't hold one. */
const LITERAL_TEXT = 'a, code, pre, kbd, samp, style, title, button, svg';
const MARKDOWN_LINK = /\[([^\[\]\n]{1,300})\]\((https?:\/\/[^\s()]+(?:\([^\s()]*\)[^\s()]*)*)\)/g;

/**
 * Turns a Markdown link written into the part's text, as a web search's citations come, into a link,
 * which the sanitizer then checks like any <a href>:
 *   "Sources: ([netflix.com](https://www.netflix.com/title/1))"  → "Sources: (" <a href=…>netflix.com</a> ")"
 */
function linkMarkdownAddresses(root) {
  const doc = root.ownerDocument || document;
  const walker = doc.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  const found = [];
  for (let t = walker.nextNode(); t; t = walker.nextNode()) {
    if (t.data.includes('](http') && !t.parentElement?.closest(LITERAL_TEXT)) found.push(t);
  }
  for (const t of found) {
    const out = [];
    let last = 0;
    for (const m of t.data.matchAll(MARKDOWN_LINK)) {
      if (m.index > last) out.push(t.data.slice(last, m.index));
      const a = doc.createElement('a');
      a.setAttribute('href', m[2]);
      a.textContent = m[1];
      out.push(a);
      last = m.index + m[0].length;
    }
    if (!out.length) continue;
    if (last < t.data.length) out.push(t.data.slice(last));
    t.replaceWith(...out);
  }
}

/**
 * What stands where a picture can't be shown (Oko refused its address, or it failed to load), so a
 * header or a heading never ends in an empty gap. It keeps the picture's id and classes.
 *   <img alt="Ada Lovelace" width="56">   → a 56 pt dashed slot with a picture glyph; the alt is its label
 *   <img alt="Signup form">               → [picture] Signup form       (dashed, small, muted)
 *   <img>                                 → [picture] Picture not shown
 */
function pictureStandIn(img) {
  const doc = img.ownerDocument;
  const words = (img.getAttribute('alt') || '').trim();
  const stand = doc.createElement('span');
  if (img.hasAttribute('style')) stand.setAttribute('style', img.getAttribute('style'));
  if (img.id) stand.id = img.id;
  stand.className = [...img.classList, 'oko-no-picture'].filter((c) => c !== 'plain' && c !== 'invert-dark').join(' ');
  stand.setAttribute('role', 'img');
  stand.setAttribute('aria-label', words || 'Picture not shown');
  stand.title = words ? `Picture not shown: ${words}` : 'Picture not shown';
  const glyph = doc.createElementNS(SVG_NS, 'svg');
  glyph.setAttribute('viewBox', '0 0 16 16');
  glyph.setAttribute('fill', 'none');
  glyph.setAttribute('stroke', 'currentColor');
  glyph.setAttribute('stroke-width', '1.3');
  glyph.setAttribute('aria-hidden', 'true');
  for (const d of ['M3 2.5h10a1.5 1.5 0 0 1 1.5 1.5v8a1.5 1.5 0 0 1-1.5 1.5H3A1.5 1.5 0 0 1 1.5 12V4A1.5 1.5 0 0 1 3 2.5Z', 'm2 11.5 3.5-3.5 3 3 2-2 3.5 3.5', 'M10.5 5.5h.01']) {
    const path = doc.createElementNS(SVG_NS, 'path');
    path.setAttribute('d', d);
    glyph.append(path);
  }
  stand.append(glyph);
  const w = parseFloat(img.getAttribute('width'));
  const h = parseFloat(img.getAttribute('height'));
  if (w > 0 && w <= 120) {
    stand.classList.add('is-slot');
    stand.style.width = `${w}px`;
    stand.style.height = `${h > 0 ? h : w}px`;
  } else {
    if (w > 0) stand.style.maxWidth = `min(100%, ${w}px)`;
    stand.append(words || 'Picture not shown');
  }
  return stand;
}

/** A refused SVG <image> leaves a dashed frame where it would have been, when its size is known. */
function svgPictureStandIn(image) {
  const w = parseFloat(image.getAttribute('width'));
  const h = parseFloat(image.getAttribute('height'));
  if (!(w > 0 && h > 0)) return null;
  const frame = image.ownerDocument.createElementNS(SVG_NS, 'rect');
  for (const k of ['x', 'y', 'width', 'height', 'id', 'class', 'transform']) {
    if (image.hasAttribute(k)) frame.setAttribute(k, image.getAttribute(k));
  }
  frame.setAttribute('rx', '6');
  frame.setAttribute('fill', 'none');
  frame.setAttribute('stroke', 'currentColor');
  frame.setAttribute('stroke-opacity', '.35');
  frame.setAttribute('stroke-dasharray', '4 3');
  return frame;
}

/** The same, as markup, for callers that need a string. */
export function sanitizeHtml(html) {
  const box = document.createElement('div');
  box.append(sanitizeFragment(html));
  return box.innerHTML;
}

/**
 * Whether CSS, or an attribute value, reaches outside the part: url() or src() to anything but
 * `#id`, image-set(), image() or @import. Escapes are read the way CSS reads them first, so
 * `u\72l(` counts as `url(`.
 */
function reachesOut(text) {
  const t = String(text).replace(/\\(?:([0-9a-f]{1,6})[ \t\n\r\f]?|([^0-9a-f\n\r\f]))/gi, (_, hex, ch) => {
    if (ch !== undefined) return ch;
    const n = parseInt(hex, 16);
    return n > 0 && n <= 0x10ffff && (n < 0xd800 || n > 0xdfff) ? String.fromCodePoint(n) : '�';
  }).toLowerCase();
  if (/@import|image-set\(|(?:^|[^\w-])image\(/.test(t)) return true;
  for (const m of t.matchAll(/(?:url|src)\(\s*['"]?\s*([^'"\s)]*)/g)) if (!m[1].startsWith('#')) return true;
  return false;
}

/** A style attribute without the declarations that reach outside the part; unchanged when none do. */
let inertDoc;
function safeDeclarations(css) {
  if (!reachesOut(css)) return css;
  // Drop reaching-out declarations before WebKit's CSS parser sees them so image-set()/url()
  // cannot trigger speculative preconnects even on an inert document.
  const kept = declarations(css).filter((d) => !reachesOut(d)).join('; ');
  if (!kept) return '';
  inertDoc ??= document.implementation.createHTMLDocument('');
  const style = inertDoc.createElement('div').style;
  style.cssText = kept;
  for (const prop of [...style]) if (reachesOut(style.getPropertyValue(prop))) style.removeProperty(prop);
  return style.cssText;
}

/**
 * A stylesheet without what reaches outside the part, read by the browser's own CSS parser:
 * such declarations go, and so do @import and @font-face. Unchanged when nothing does.
 */
function safeSheet(css) {
  if (!reachesOut(css)) return css;
  const sheet = new CSSStyleSheet();
  try { sheet.replaceSync(css); } catch { return ''; }
  const clean = (rules, drop) => {
    for (let i = rules.length - 1; i >= 0; i--) {
      const r = rules[i];
      if (r instanceof CSSFontFaceRule || r instanceof CSSImportRule) { drop(i, r); continue; }
      if (r.style) for (const prop of [...r.style]) if (reachesOut(r.style.getPropertyValue(prop))) r.style.removeProperty(prop);
      if (r.cssRules) clean(r.cssRules, (j, c) => (r instanceof CSSKeyframesRule ? r.deleteRule(c.keyText) : r.deleteRule(j)));
      else if (!r.style && reachesOut(r.cssText)) drop(i, r);
    }
  };
  clean(sheet.cssRules, (i) => sheet.deleteRule(i));
  return [...sheet.cssRules].map((r) => r.cssText).join('\n');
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

const sameChunk = (a, b) => a.text === b.text && a.into === b.into && a.remove === b.remove;

/**
 * Declares cascade layers so base < c0 for normal rules, while for !important rules (every later
 * add() chunk c1..cN), higher chunk indices sit earlier in the layer list and therefore always
 * beat earlier chunks regardless of selector specificity.
 */
function layerOrderDeclaration(maxChunkIndex) {
  const order = ['base'];
  for (let k = maxChunkIndex; k >= 1; k--) order.push(`c${k}`);
  order.push('c0');
  return `@layer ${order.join(', ')};`;
}

/** Wraps a sanitized stylesheet in a named cascade layer so later add() chunks always win. */
function wrapLayer(name, css) {
  if (!css || !css.trim()) return css;
  return `@layer ${name} {\n${css}\n}`;
}

function token(el, name, fallback) {
  const value = getComputedStyle(el).getPropertyValue(name).trim();
  return value || fallback;
}

function durationMs(el, name, fallback) {
  const value = token(el, name, '');
  if (value.endsWith('ms')) return parseFloat(value);
  if (value.endsWith('s')) return parseFloat(value) * 1000;
  return fallback;
}

/** Updates an existing DOM element in place so CSS transitions run on class/style changes. */
function updateElementInPlace(shown, incoming, animate, seen) {
  const oldText = shown.textContent;
  for (const attr of [...shown.attributes]) {
    if (attr.name !== 'id' && !incoming.hasAttribute(attr.name)) {
      shown.removeAttribute(attr.name);
    }
  }
  for (const attr of [...incoming.attributes]) {
    if (shown.getAttribute(attr.name) !== attr.value) {
      shown.setAttribute(attr.name, attr.value);
    }
  }
  if (incoming.children.length === 0 && shown.children.length === 0) {
    if (shown.textContent !== incoming.textContent) shown.textContent = incoming.textContent;
  } else {
    const newChildren = [];
    for (const child of [...incoming.childNodes]) {
      if (child.nodeType === 1 && child.id) {
        const existingChild = shown.querySelector(`#${CSS.escape(child.id)}`);
        if (existingChild && existingChild.tagName === child.tagName && existingChild.namespaceURI === child.namespaceURI) {
          updateElementInPlace(existingChild, child, animate, seen);
          newChildren.push(existingChild);
          continue;
        }
      }
      newChildren.push(child);
    }
    shown.replaceChildren(...newChildren);
  }
  seen.add(shown);
  for (const d of shown.querySelectorAll('*')) seen.add(d);
  if (animate && shown.textContent !== oldText) {
    arrive(shown, 0);
  }
}

/** Removes an element from an HTML part, playing leave() and gliding flow siblings into place. */
function removeElement(shadow, id, animate, onSettle) {
  const target = shadow.getElementById(id);
  if (!target) return false;
  const parent = target.parentElement;
  const measureFlowSiblings = () => {
    const map = new Map();
    if (!parent) return map;
    for (const sib of parent.children) {
      if (sib === target || sib.tagName === 'STYLE') continue;
      const pos = getComputedStyle(sib).position;
      if (pos === 'absolute' || pos === 'fixed') continue;
      map.set(sib, sib.getBoundingClientRect());
    }
    return map;
  };
  const finishRemoval = () => {
    const before = animate ? measureFlowSiblings() : null;
    target.remove();
    if (before && before.size && parent?.isConnected) {
      const dur = durationMs(parent, '--canvas-move', 520);
      const easing = token(parent, '--canvas-spring', 'cubic-bezier(0.2, 0.7, 0.2, 1)');
      if (dur > 0) {
        for (const [sib, r0] of before) {
          if (!sib.isConnected) continue;
          const r1 = sib.getBoundingClientRect();
          const dx = r0.left - r1.left;
          const dy = r0.top - r1.top;
          if (Math.abs(dx) > 0.5 || Math.abs(dy) > 0.5) {
            sib.animate([{ translate: `${dx}px ${dy}px` }, { translate: '0px 0px' }], { duration: dur, easing });
          }
        }
      }
    }
    onSettle?.();
  };
  if (!animate) {
    finishRemoval();
    return true;
  }
  leave(target).then(finishRemoval);
  return true;
}

/** Marks newly added elements in `seen`; draws new SVG shapes in order and plays arrive() on new HTML elements. */
function animateNewElements(shadow, seen, animate) {
  const fresh = [...shadow.querySelectorAll('*')].filter((e) => e.tagName !== 'STYLE' && !seen.has(e));
  // An icon drawn after its holder arrived (the library loads once) is not a new part of the picture.
  const outermost = fresh.filter((e) => (!e.parentElement || seen.has(e.parentElement)) && !e.parentElement?.hasAttribute('data-icon'));
  fresh.forEach((e) => seen.add(e));
  if (!animate || !outermost.length) return;
  const htmlRoots = [];
  const svgRoots = [];
  for (const el of outermost) {
    if (el instanceof SVGElement) svgRoots.push(el);
    else {
      htmlRoots.push(el);
      for (const nestedSvg of el.querySelectorAll('svg')) if (!nestedSvg.parentElement.hasAttribute('data-icon')) svgRoots.push(nestedSvg);
    }
  }
  htmlRoots.forEach((e, i) => arrive(e, i));
  if (svgRoots.length) drawSvgElements(svgRoots, { scope: shadow, host: shadow.host });
}

/** Ensures every <svg> in the shadow root carries Oko's signature <linearGradient id="glow">. */
function injectGlowGradients(shadow) {
  const stops = [
    ['0%', 'var(--oko-signature-downloadWarm)'],
    ['33%', 'var(--oko-signature-downloadRose)'],
    ['67%', 'var(--oko-signature-downloadViolet)'],
    ['100%', 'var(--oko-signature-downloadCool)'],
  ];
  for (const svgEl of shadow.querySelectorAll('svg')) {
    if (svgEl.parentElement?.hasAttribute('data-icon') || svgEl.querySelector('#glow')) continue;
    let defs = svgEl.querySelector(':scope > defs');
    if (!defs) {
      defs = document.createElementNS(SVG_NS, 'defs');
      svgEl.prepend(defs);
    }
    const grad = document.createElementNS(SVG_NS, 'linearGradient');
    grad.setAttribute('id', 'glow');
    grad.setAttribute('x1', '0%');
    grad.setAttribute('y1', '0%');
    grad.setAttribute('x2', '100%');
    grad.setAttribute('y2', '100%');
    for (const [offset, color] of stops) {
      const stop = document.createElementNS(SVG_NS, 'stop');
      stop.setAttribute('offset', offset);
      stop.setAttribute('stop-color', color);
      grad.append(stop);
    }
    defs.append(grad);
  }
}

const BEAT_ATTR = 'data-oko-beat';

/** Takes the sentence number off every element, so no later sentence can light it. */
export function forgetBeats(shadow) {
  for (const e of shadow.querySelectorAll(`[${BEAT_ATTR}]`)) e.removeAttribute(BEAT_ATTR);
}

/**
 * Marks the elements the beat `lit` brought as lit, and no others. `lit` null lights nothing.
 * An element that was lit keeps `data-oko-unlit`, which lets the light linger a moment and fade
 * instead of snapping off; an element never lit carries neither, so its own motion is untouched.
 */
export function lightElements(shadow, lit) {
  for (const e of shadow.querySelectorAll(`[${BEAT_ATTR}]`)) {
    const on = lit !== null && Number(e.getAttribute(BEAT_ATTR)) === lit;
    if (!on && e.hasAttribute('data-oko-lit')) e.setAttribute('data-oko-unlit', '');
    if (on) e.removeAttribute('data-oko-unlit');
    e.toggleAttribute('data-oko-lit', on);
  }
}

export class HtmlParts {
  constructor() {
    this.cache = new Map();
  }

  /**
   * The node for an HTML part, attached to container; reused and extended when it can be
   * without re-attaching an already-connected node (so CSS animations never restart).
   * Returns { node, missing }: missing lists chunks whose `into` or `remove` target wasn't shown.
   */
  build(key, chunks, container, onSettle, { animate = false, onAction } = {}) {
    const kept = this.cache.get(key);
    const extends_ = kept && kept.chunks.length <= chunks.length && kept.chunks.every((c, i) => sameChunk(c, chunks[i]));
    if (extends_) {
      if (kept.node.parentElement !== container) container.append(kept.node);
      kept.onSettle = onSettle;
      kept.onAction = onAction;
      if (chunks.length > kept.chunks.length) {
        if (animate) finishDrawing(kept.shadow);
        void kept.node.offsetHeight; // settle the current style first, so the new rules transition from it
        const maxIdx = Math.max(kept.maxChunkIndex, chunks.length - 1);
        if (maxIdx > kept.maxChunkIndex) {
          kept.maxChunkIndex = maxIdx;
          kept.layersEl.textContent = layerOrderDeclaration(maxIdx);
        }
        chunks.slice(kept.chunks.length).forEach((chunk, i) => {
          const ok = chunk.remove
            ? removeElement(kept.shadow, chunk.remove, animate, () => kept.onSettle?.())
            : append(kept.shadow, chunk, kept.chunks.length + i, animate, kept.seen);
          if (!ok) kept.missing.push(chunk);
        });
        settleComponents(kept.shadow);
        injectGlowGradients(kept.shadow);
        animateNewElements(kept.shadow, kept.seen, animate);
        kept.chunks = [...chunks];
      }
      return { node: kept.node, missing: kept.missing };
    }
    if (kept && kept.node.isConnected) kept.node.remove();
    const node = document.createElement('div');
    container.append(node);
    const shadow = node.attachShadow({ mode: 'open' });
    const maxChunkIndex = Math.max(0, chunks.length - 1);
    const layersEl = document.createElement('style');
    layersEl.setAttribute('data-oko-layers', '');
    layersEl.textContent = layerOrderDeclaration(maxChunkIndex);
    const baseEl = document.createElement('style');
    baseEl.textContent = wrapLayer('base', HTML_PART_BASE);
    shadow.append(layersEl, baseEl);
    const seen = new WeakSet();
    const entry = { node, shadow, layersEl, maxChunkIndex, chunks: [...chunks], missing: [], onSettle, onAction, seen };
    let settleRaf = 0;
    const scheduleSettle = () => {
      if (settleRaf) return;
      settleRaf = requestAnimationFrame(() => { settleRaf = 0; entry.onSettle?.(); });
    };
    shadow.addEventListener('transitionend', scheduleSettle);
    // A picture that loads, or fails to, changes its part's height after the part was stacked.
    const resized = () => { entry.onAction?.({ kind: 'resize' }); scheduleSettle(); };
    shadow.addEventListener('load', resized, true);
    shadow.addEventListener('error', (event) => { showAltFor(event.target); resized(); }, true);
    shadow.addEventListener('click', (e) => press(e, entry));
    shadow.addEventListener('keydown', (e) => { if (e.key === 'Enter' && e.target.matches?.('a[data-href]')) press(e, entry); });
    chunks.forEach((chunk, i) => {
      const ok = chunk.remove
        ? removeElement(shadow, chunk.remove, animate && i === chunks.length - 1, () => entry.onSettle?.())
        : append(shadow, chunk, i, animate && i === chunks.length - 1, seen);
      if (!ok) entry.missing.push(chunk);
    });
    settleComponents(shadow);
    injectGlowGradients(shadow);
    animateNewElements(shadow, seen, animate);
    if ([...shadow.querySelectorAll('img')].some((img) => img.complete)) scheduleSettle();
    this.cache.set(key, entry);
    return { node, missing: entry.missing };
  }
}

/** A picture that could not load gives way to its stand-in, so no broken frame is left on the canvas. */
function showAltFor(node) {
  if (node?.localName !== 'img' || !node.isConnected) return;
  node.replaceWith(pictureStandIn(node));
}

/**
 * A press on a button or link of a part. Only the user's own press counts: an event made by code is ignored.
 * An ask button rests for a moment after a press, so a double click asks once.
 */
function press(event, entry) {
  if (!event.isTrusted) return;
  const hit = event.target.closest?.(PRESSABLE);
  if (!hit || !entry.shadow.contains(hit)) return;
  event.preventDefault();
  if (hit.hasAttribute('reveal')) {
    const target = entry.shadow.getElementById(hit.getAttribute('reveal').replace(/^#/, ''));
    if (!target) return;
    target.hidden = !target.hidden;
    hit.setAttribute('aria-expanded', String(!target.hidden));
    if (!target.hidden) arrive(target, 0);
    entry.onAction?.({ kind: 'resize', pressed: true });
    entry.onSettle?.();
  } else if (hit.hasAttribute('ask')) {
    const text = (hit.getAttribute('ask') || hit.textContent).trim();
    if (!text || hit.disabled) return;
    hit.disabled = true;
    setTimeout(() => { hit.disabled = false; }, 3000);
    entry.onAction?.({ kind: 'ask', text, pressed: true });
  } else {
    const url = webAddress(hit.dataset.href);
    if (url) entry.onAction?.({ kind: 'link', url, pressed: true });
  }
}

/**
 * Appends one chunk: any element (top-level or nested) whose id is already shown is updated
 * in place (same node, updated attributes/children, arrive() if text changed), pruning any
 * plain wrapper left empty; the rest goes inside `into` (an element id) or at the end of the part.
 * Its `<style>`s go to the top level of the part, whatever `into` says.
 */
function append(shadow, { text, into, beat }, chunkIndex, animate = false, seen = new WeakSet()) {
  const target = into ? shadow.getElementById(into) : null;
  const svgContext = !!target && target.namespaceURI === SVG_NS;
  const frag = sanitizeFragment(text, { svgContext });
  // What this piece brings is what its sentence lights: its top-level elements, and any element
  // further in that replaces one already shown. Rules alone bring nothing to light.
  if (Number.isInteger(beat)) {
    for (const e of frag.children) if (e.localName !== 'style') e.setAttribute(BEAT_ATTR, beat);
    for (const e of frag.querySelectorAll('[id]')) if (shadow.getElementById(e.id)) e.setAttribute(BEAT_ATTR, beat);
  }
  const layerName = `c${chunkIndex}`;
  // Rules are lifted out of the fragment, so clearing or replacing the element they arrived in keeps
  // them in force. They are rebuilt as HTML <style> elements: one parsed inside an <svg> is an SVG one.
  const sheets = [...frag.querySelectorAll('style')].map((s) => {
    const sheet = document.createElement('style');
    sheet.textContent = wrapLayer(layerName, chunkIndex > 0 ? importantCss(s.textContent) : s.textContent);
    s.remove();
    return sheet;
  });
  const pruneEmptyWrappers = (parent) => {
    while (parent && frag.contains(parent) && !parent.id && parent.attributes.length === 0
           && parent.children.length === 0 && !parent.textContent.trim()) {
      const next = parent.parentElement;
      parent.remove();
      parent = next;
    }
  };
  const applyIdMatch = (el) => {
    const shown = el.id && shadow.getElementById(el.id);
    if (!shown) return false;
    const parent = el.parentElement;
    let incoming = el;
    // If an add() without :#svgId replaces an existing SVG element by #id, re-parse in SVG namespace.
    if (shown.namespaceURI === SVG_NS && el.namespaceURI !== SVG_NS) {
      const upgraded = sanitizeFragment(el.outerHTML, { svgContext: true }).firstElementChild;
      if (upgraded) incoming = upgraded;
    }
    if (shown.tagName === incoming.tagName && shown.namespaceURI === incoming.namespaceURI) {
      updateElementInPlace(shown, incoming, animate, seen);
      el.remove();
    } else {
      shown.replaceWith(incoming);
      if (incoming !== el) el.remove();
    }
    pruneEmptyWrappers(parent);
    return true;
  };
  // First update top-level matching ids so entire subtrees reconcile cleanly.
  for (const e of [...frag.children]) {
    if (e.id) applyIdMatch(e);
  }
  // Then update any nested element whose id is already shown in the shadow root.
  for (const d of [...frag.querySelectorAll('[id]')]) {
    if (!frag.contains(d)) continue;
    applyIdMatch(d);
  }
  (target || shadow).append(frag);
  shadow.append(...sheets);
  return !into || !!target;
}
