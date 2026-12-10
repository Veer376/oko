// Browser-side check of lighting in the page native Oko loads (native.js + native.html's own styles):
// what the sentence being spoken brought is lit, and only that.
//
//   okoCanvas.setSpokenBeat(1) ──► everything applied with beat 1 is lit, the rest is at rest
//   okoCanvas.setSpokenBeat(null) ──► nothing is lit, and the answer's parts forget their numbers
//
// Statements are applied the way CanvasCoordinator sends them: the spoken beat first, then what
// the sentence brought. Open /Design/present/canvas/test-native-light-browser.html from the
// repository-root server; results are listed on the page and left in window.okoNativeLightResults.
import './native.js';

const results = [];
globalThis.okoNativeLightResults = results;
const check = (name, ok, detail = '') => {
  results.push({ name, ok: !!ok, detail: String(detail) });
  document.querySelector('#results').innerHTML = results
    .map((r) => `<li class="${r.ok ? '' : 'fail'}">${r.ok ? 'ok' : 'FAIL'} · ${r.name}${r.ok ? '' : ` (${r.detail})`}</li>`).join('');
};
const frames = (n = 2) => new Promise((done) => { const step = () => (n-- > 0 ? requestAnimationFrame(step) : done()); step(); });
const pause = (ms) => new Promise((done) => setTimeout(done, ms));
// A canvas grows into its height over a transition; the page is settled once its layout has held still.
const settle = async () => {
  const shape = () => [...document.querySelectorAll('.oko-canvas, .oko-body')].map((n) => { const r = n.getBoundingClientRect(); return [r.left, r.top, r.width, r.height].map(Math.round).join(','); }).join('|');
  let last = null, held = 0;
  for (const deadline = performance.now() + 4000; performance.now() < deadline && held < 6;) {
    await frames(3);
    const now = shape();
    held = now === last ? held + 1 : 0;
    last = now;
  }
  await frames(2);
};

const nativePage = await (await fetch('./native.html')).text();
for (const css of nativePage.matchAll(/<style>([\s\S]*?)<\/style>/g)) {
  const style = document.createElement('style');
  style.textContent = css[1].replace(/html, body \{[^}]*\}/, '');
  document.head.append(style);
}

const spec = await (await fetch('./spec.json')).json();
const oko = globalThis.okoCanvas;
await oko.start({ spec, format: 'html', viewportWidth: innerWidth, viewportHeight: innerHeight });

let index = 0;
const apply = (beat, raw) => oko.apply(raw, { index: index++, beat });
const roots = () => [...document.querySelectorAll('.oko-canvas *')].filter((e) => e.shadowRoot).map((e) => e.shadowRoot);
const inParts = (selector) => roots().flatMap((r) => [...r.querySelectorAll(selector)]);
const label = (e) => (e.id ? `#${e.id}` : e.localName);
const lit = () => [...inParts('[data-oko-lit]').map(label), ...[...document.querySelectorAll('.oko-part.oko-lit')].map((n) => `part:${n.dataset.kind ?? n.className.match(/oko-(chart|diagram|card|image)/)?.[1] ?? '?'}`)].sort();
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const boxes = () => inParts('*').filter((e) => e.localName !== 'style').map((e) => { const r = e.getBoundingClientRect(); return [r.left, r.top, r.width, r.height].map((v) => Math.round(v * 2) / 2).join(','); }).join('|');

// Answer one. Sentence 0 brings two figures and a chart; 1 and 2 each add a row; 3 replaces a line.
apply(0, 'canvas(id: "bill", title: "Electricity bill")');
apply(0, 'html(on: "bill", id: "sum", text: """<div id="figs" class="row"><stat id="now" label="This month" value="₹2,480"></stat><stat id="then" label="A year ago" value="₹1,850"></stat></div>""")');
apply(0, 'chart(on: "bill", id: "trend", kind: "line", rows: """\nJan,1850\nApr,2100\nAug,2480\n""")');
await settle();
check('an answer that is not spoken lights nothing', lit().length === 0, lit().join(' '));

oko.setSpokenBeat(0);
await settle();
check('the sentence being spoken lights what it brought, a whole chart included', same(lit(), ['#figs', 'part:chart']), lit().join(' '));
// The look: an unclipped overlay outline in the canvas's colour that breathes, with nothing filled behind it.
const clear = (c) => c === 'transparent' || /(,|\/) 0\)$/.test(c);
const paint = (e) => {
  for (const a of e.getAnimations()) if (a instanceof CSSTransition) a.finish();
  const s = getComputedStyle(e);
  return { outline: s.outlineStyle === 'none' || clear(s.outlineColor) ? 'clear' : s.outlineColor, fill: clear(s.backgroundColor) ? 'clear' : s.backgroundColor, breath: e.getAnimations().map((a) => a.animationName).filter(Boolean).join(' ') };
};
const overlayBoxes = () => [...document.querySelectorAll('.oko-lit-layer .oko-lit-box:not(.is-unlit)')];
const boxNear = (target) => {
  const tr = target.getBoundingClientRect();
  return overlayBoxes().find((b) => {
    const br = b.getBoundingClientRect();
    return Math.abs(br.left - tr.left) <= 12 && Math.abs(br.top - tr.top) <= 12 && Math.abs(br.right - tr.right) <= 12 && Math.abs(br.bottom - tr.bottom) <= 12;
  });
};
const unclipped = (box) => {
  const lr = box.closest('.oko-lit-layer').getBoundingClientRect();
  const br = box.getBoundingClientRect();
  return br.left >= lr.left + 4 && br.right <= lr.right - 4 && br.top >= lr.top + 4 && br.bottom <= lr.bottom - 4;
};
const figBox = boxNear(inParts('#figs')[0]);
const litFig = figBox ? paint(figBox) : null;
check('a lit element is outlined in the overlay without clipping', !!figBox && litFig.outline !== 'clear' && unclipped(figBox), JSON.stringify(litFig));
check('nothing is filled behind a lit element', !!figBox && litFig.fill === 'clear' && paint(inParts('#figs')[0]).fill === 'clear', JSON.stringify(litFig));
check('the outline breathes while its sentence is spoken', !!figBox && litFig.breath === 'oko-lit-breathe', JSON.stringify(litFig));
const chartBox = boxNear(document.querySelector('.oko-part.oko-lit'));
const litChart = chartBox ? paint(chartBox) : null;
check('a lit chart is outlined, unfilled, unclipped and breathes too', !!chartBox && litChart.outline !== 'clear' && litChart.fill === 'clear' && litChart.breath === 'oko-lit-breathe' && unclipped(chartBox), JSON.stringify(litChart));

oko.setSpokenBeat(1);
apply(1, 'html(on: "bill", id: "why", text: """<table><tbody id="rows"><tr id="r1"><td>AC</td><td>+₹400</td></tr></tbody></table><p id="line">Summer did most of it.</p>""")');
await settle();
check('the next sentence lights its own parts and rests the last one\'s', lit().includes('table') && lit().includes('#line') && !lit().includes('#figs') && !lit().includes('part:chart'), lit().join(' '));
check('what was lit is marked so its light fades out', inParts('#figs')[0].hasAttribute('data-oko-unlit'));
check('what is no longer lit stops breathing', [...document.querySelectorAll('.oko-lit-box.is-unlit')].every((b) => paint(b).breath === ''), `${document.querySelectorAll('.oko-lit-box.is-unlit').length} unlit boxes`);

oko.setSpokenBeat(2);
await frames(3);
check('a sentence that brings nothing yet lights nothing', lit().length === 0, lit().join(' '));
apply(2, 'add(to: "bill.why:#rows", text: """<tr id="r2"><td>Fridge</td><td>+₹130</td></tr>""")');
await settle();
check('a part that lands after its sentence started is lit when it lands', same(lit(), ['#r2']), lit().join(' '));
check('a row added to a table is the only row lit', !inParts('#r1')[0].hasAttribute('data-oko-lit'));
const rowBox = boxNear(inParts('#r2')[0]);
check('a lit row is outlined in the overlay and breathes there', !!rowBox && paint(rowBox).outline !== 'clear' && paint(rowBox).breath === 'oko-lit-breathe' && unclipped(rowBox),
  rowBox ? JSON.stringify(paint(rowBox)) : 'no overlay box for #r2');

oko.setSpokenBeat(3);
apply(3, 'add(to: "bill.why:#line", text: """<p id="line">Summer did most of it, and it will ease by October.</p>""")');
await settle();
check('an element replaced by id is lit by the sentence that replaced it', same(lit(), ['#line']), lit().join(' '));

// Lighting must not move anything: the same content, lit and at rest, has the same layout.
const litBoxes = boxes();
oko.setSpokenBeat(2);
await settle();
const otherLitBoxes = boxes();
check('lighting moves nothing', litBoxes === otherLitBoxes, 'layout differs between two lit states');
oko.setSpokenBeat(3);
await settle();

oko.setTheme('dark');
await settle();
check('a redraw for a theme change keeps the light', same(lit(), ['#line']), lit().join(' '));
oko.setTheme('light');
const first = document.querySelector('.oko-canvas');
oko.resizeCanvas('bill', first.offsetLeft, first.offsetTop, first.offsetWidth + 40, first.offsetHeight);
oko.finishResize('bill');
await settle();
check('a redraw for a resize keeps the light', same(lit(), ['#line']), lit().join(' '));

oko.setSpokenBeat(null);
await settle();
check('when speech ends nothing is lit', lit().length === 0, lit().join(' '));
check('a finished answer forgets its sentence numbers', inParts('[data-oko-beat]').length === 0 && document.querySelectorAll('.oko-part[data-beat]').length === 0,
  `${inParts('[data-oko-beat]').length} elements, ${document.querySelectorAll('.oko-part[data-beat]').length} parts`);
await pause(900);
const remaining = document.querySelectorAll('.oko-lit-box').length;
check('the light has faded out fully and is still', remaining === 0, `${remaining} overlay boxes left`);

// Answer two counts its sentences from 0 again, on the canvas answer one left.
oko.setSpokenBeat(0);
await settle();
check('the next answer\'s sentence 0 does not light the first answer\'s', lit().length === 0, lit().join(' '));
apply(0, 'add(to: "bill.why:#rows", text: """<tr id="r3"><td>Geyser</td><td>+₹100</td></tr>""")');
await settle();
check('it lights only what it brings', same(lit(), ['#r3']), lit().join(' '));
oko.setSpokenBeat(1);
apply(1, 'chart(on: "bill", id: "trend", kind: "line", rows: """\nJan,1850\nApr,2100\nAug,2480\nOct,2200\n""")');
await settle();
check('a chart redrawn by the new answer is lit again', same(lit(), ['part:chart']), lit().join(' '));
oko.setSpokenBeat(null);
await settle();

oko.setSpokenBeat(5);
oko.reset();
await frames(3);
apply(0, 'canvas(id: "fresh", title: "After a reset")');
apply(0, 'html(on: "fresh", id: "a", text: """<p id="p">Nothing here is spoken.</p>""")');
await settle();
check('a reset page lights nothing', lit().length === 0, lit().join(' '));
document.body.dataset.done = '1';
