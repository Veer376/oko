// HTML parts: the model writes an HTML fragment (inline SVG and <style> allowed) and grows it with
// add(). Oko supplies the base stylesheet, so the model writes only its own layout, and animates
// every change a later add() makes:
//
//   html(on: "sort", id: "bars", text: "<style>#b1{left:0}</style><div id=b1>…")
//   add(to: "sort.bars", text: "<style>#b1{left:80px}</style>")     a later rule wins; b1 slides
//
//   parts.build(key, chunks, container)
//     same key, chunks extend what's shown → the node is kept and only the new chunks are appended
//     anything else (first build, seeking back, a replaced part) → a fresh node
//
// Keeping the node is what lets CSS transitions run: a node rebuilt from scratch has no earlier
// style to transition from. Native Oko does the same with insertAdjacentHTML in one web view.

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

/** Removes anything active or external from model HTML: scripts, embeds, handlers, links, images, url(). */
export function sanitizeHtml(html) {
  const doc = new DOMParser().parseFromString(`<body>${html}</body>`, 'text/html');
  doc.querySelectorAll('script, iframe, object, embed, link, meta, img, image, video, audio, form, input, button, textarea, select, base, foreignObject').forEach((n) => n.remove());
  doc.querySelectorAll('*').forEach((n) => {
    for (const a of [...n.attributes]) {
      const name = a.name.toLowerCase();
      if (name.startsWith('on') || ['href', 'xlink:href', 'src', 'srcset', 'action', 'formaction'].includes(name)) n.removeAttribute(a.name);
      else if (name === 'style') n.setAttribute('style', cssSafe(a.value));
    }
  });
  doc.querySelectorAll('style').forEach((s) => { s.textContent = cssSafe(s.textContent); });
  return doc.body.innerHTML;
}

/** CSS without imports or external urls; url(#id) for SVG gradients and markers is kept. */
function cssSafe(css) {
  return css.replace(/@import[^;]*;?/gi, '').replace(/url\(\s*(['"]?)(?!#)[^)]*\)/gi, 'none');
}

export class HtmlParts {
  constructor() {
    this.cache = new Map();
  }

  /** The node for an HTML part, appended to container; reused and extended when it can be. */
  build(key, chunks, container) {
    const kept = this.cache.get(key);
    const extends_ = kept && kept.chunks.length <= chunks.length && kept.chunks.every((c, i) => c === chunks[i]);
    if (extends_) {
      container.append(kept.node);
      void kept.node.offsetHeight; // settle the current style first, so the new rules transition from it
      for (const chunk of chunks.slice(kept.chunks.length)) append(kept.shadow, chunk);
      kept.chunks = [...chunks];
      return kept.node;
    }
    const node = document.createElement('div');
    container.append(node);
    const shadow = node.attachShadow({ mode: 'open' });
    shadow.innerHTML = `<style>${HTML_PART_BASE}</style>`;
    for (const chunk of chunks) append(shadow, chunk);
    this.cache.set(key, { node, shadow, chunks: [...chunks] });
    return node;
  }
}

function append(shadow, chunk) {
  const t = document.createElement('template');
  t.innerHTML = sanitizeHtml(chunk);
  shadow.append(t.content);
}
