// Browser-side check of the page native Oko loads (native.js + native.html's own styles): marks that
// point into a canvas are drawn by the page and stay attached to their canvas; marks on the screen are
// not, except an arrow from a canvas to a screen point, drawn where Oko says the screen lies.
//
//   statements (one per beat, as StagePacer releases them) ──► okoCanvas.apply ──► ink layer
//   checks read the ink layer's own geometry, so they hold in any engine that lays the page out.
//
// Open /Design/present/canvas/test-native-ink-browser.html from the repository-root server; results
// are listed on the page and left in window.okoNativeInkResults.
import './native.js';

const results = [];
globalThis.okoNativeInkResults = results;
const check = (name, ok, detail = '') => {
  results.push({ name, ok: !!ok, detail: String(detail) });
  document.querySelector('#results').innerHTML = results
    .map((r) => `<li class="${r.ok ? '' : 'fail'}">${r.ok ? 'ok' : 'FAIL'} · ${r.name}${r.ok ? '' : ` (${r.detail})`}</li>`).join('');
};
const frames = (n = 2) => new Promise((done) => { const step = () => (n-- > 0 ? requestAnimationFrame(step) : done()); step(); });
// A canvas grows into its height over a transition; the page is settled once its layout has held still.
const settle = async () => {
  const shape = () => [...document.querySelectorAll('.oko-canvas, .oko-body')].map((n) => { const r = n.getBoundingClientRect(); return [r.left, r.top, r.width, r.height].map(Math.round).join(','); }).join(';');
  let last = null, held = 0;
  for (const deadline = performance.now() + 4000; performance.now() < deadline && held < 6;) {
    await frames(3);
    const now = shape();
    held = now === last ? held + 1 : 0;
    last = now;
  }
  await frames(2);
};

// The page's own rules, so the check sees what the web view sees (the ink layer's display and stacking).
const nativePage = await (await fetch('./native.html')).text();
for (const css of nativePage.matchAll(/<style>([\s\S]*?)<\/style>/g)) {
  const style = document.createElement('style');
  style.textContent = css[1].replace(/html, body \{[^}]*\}/, '');
  document.head.append(style);
}

const spec = await (await fetch('./spec.json')).json();
await globalThis.okoCanvas.start({ spec, format: 'html', viewportWidth: innerWidth, viewportHeight: innerHeight });

// The app prompt's "Explain with data" answer, each statement on the beat its say() opened.
const answer = [
  [0, 'canvas(id: "gold", title: "Gold, $ an ounce", accent: "amber")'],
  [0, 'chart(on: "gold", id: "price", kind: "line", rows: """\nJul,2900\nAug,3050\nSep,3500\nOct,4000\nNov,3750\nDec,3600\n""")'],
  [1, 'dot(at: "gold.price:Oct", label: "Peak")'],
  [2, 'highlight(from: "gold.price:Oct", to: "gold.price:Dec")'],
  [3, 'line(on: "gold.price", y: 3000, label: "You bought", class: "dashed")'],
  [4, 'ring(at: "gold.price:Dec", label: "Today")'],
];
let index = 0;
const apply = (beat, raw) => globalThis.okoCanvas.apply(raw, { index: index++, beat });
for (const [beat, raw] of answer) apply(beat, raw);
await settle();

const ink = document.querySelector('.oko-ink');
const items = () => [...ink.querySelectorAll('.oko-ink-item')];
const box = (node) => node.getBoundingClientRect();
const mid = (r) => ({ x: r.left + r.width / 2, y: r.top + r.height / 2 });
const within = (p, r, slack = 0) => p.x >= r.left - slack && p.x <= r.right + slack && p.y >= r.top - slack && p.y <= r.bottom + slack;
const canvas = () => box(document.querySelector('.oko-canvas[data-id="gold"]') || document.querySelector('.oko-canvas'));
const labels = () => [...document.querySelectorAll('.oko-labels [data-ink]')].map((n) => n.textContent);

check('ink layer is shown', getComputedStyle(ink).display !== 'none');
check('three canvas marks are drawn (dot, highlight, ring)', items().length === 3, `${items().length} ink items`);
check('each mark sits on its canvas', items().every((g) => within(mid(box(g)), canvas(), 12)), JSON.stringify(items().map((g) => mid(box(g)))));
check('labels are drawn', ['Peak', 'Today'].every((l) => labels().includes(l)), labels().join(', '));
check('a mark the voice has left is dimmer than the newest', Math.min(...items().map((g) => Number(g.style.opacity))) < Number(items().at(-1)?.style.opacity),
  items().map((g) => g.style.opacity).join(' '));

// Marks on the screen belong to Oko's pen: the page draws none of them.
const before = items().length;
apply(4, 'ring(x: 120, y: 300, w: 80, h: 40, label: "On screen")');
await settle();
check('a screen ring is left to Oko', items().length === before, `${items().length} ink items`);

// An arrow from a canvas to a screen point is the page's to draw, once Oko says where the screen the
// model saw lies on the page; until then it is reported, not dropped silently.
const arrowIndex = index;
const unplaced = apply(4, 'arrow(from: "gold.price", to: [300, 500])');
await settle();
check('without a screen picture, a canvas-to-screen arrow is reported', unplaced.issues.some((m) => m.includes('no screen picture')) && items().length === before,
  `${unplaced.issues.join(' | ')}; ${items().length} ink items`);
// The page covers the visible frame; the screen picture starts 33 pt above it, under the menu bar.
const screen = { x: 0, y: -33, w: innerWidth, h: innerHeight + 33 };
globalThis.okoCanvas.setScreen(screen);
await settle();
const arrow = ink.querySelector(`.oko-ink-item[data-index="${arrowIndex}"]`);
// Points in the ink layer's own units, which are the page's points.
const pointsOf = (path) => [...(path?.getAttribute('d') ?? '').matchAll(/[ML]([-\d.]+),([-\d.]+)/g)].map((m) => [Number(m[1]), Number(m[2])]);
const tip = pointsOf(arrow?.querySelector(':scope > g path'))[1] ?? null;
const tail = pointsOf(arrow?.querySelector(':scope > path'))[0] ?? null;
const expected = [screen.x + 0.3 * screen.w, screen.y + 0.5 * screen.h];
check('with it, the arrow is drawn to the screen point', tip && Math.hypot(tip[0] - expected[0], tip[1] - expected[1]) < 0.6,
  `tip ${tip}, expected ${expected.map((v) => v.toFixed(1))}`);
const layer = box(ink);
check('and leaves from its canvas', tail && within({ x: layer.left + tail[0], y: layer.top + tail[1] }, canvas(), 8), `tail ${tail}`);
// A screen picture of another display: its points are off this page, so the arrow is reported.
globalThis.okoCanvas.setScreen({ x: innerWidth + 40, y: 0, w: 1440, h: 900 });
const offIndex = index;
const off = apply(4, 'arrow(from: "gold.price", to: [600, 400])');
await settle();
check('a screen end on another display is reported, not drawn', off.issues.some((m) => m.includes('off the screen')) && !ink.querySelector(`.oko-ink-item[data-index="${offIndex}"]`),
  off.issues.join(' | '));
globalThis.okoCanvas.setScreen(null);
await settle();
check('without a screen picture again, no screen arrow stays drawn', items().length === before, `${items().length} ink items`);

// The ink follows its canvas.
const ring = () => items().at(-1);
if (!ring()) throw new Error('no ink was drawn; see the checks above');
const start = { ink: mid(box(ring())), canvas: canvas() };
globalThis.okoCanvas.moveCanvas('gold', start.canvas.left - 140, start.canvas.top + 90);
globalThis.okoCanvas.finishMove('gold');
await settle();
const moved = { ink: mid(box(ring())), canvas: canvas() };
const drift = Math.hypot((moved.ink.x - start.ink.x) - (moved.canvas.left - start.canvas.left), (moved.ink.y - start.ink.y) - (moved.canvas.top - start.canvas.top));
check('a moved canvas takes its marks with it', moved.canvas.left !== start.canvas.left && drift < 1.5, `drift ${drift.toFixed(2)} px`);

globalThis.okoCanvas.toggleCollapse('gold');
await settle();
check('a collapsed canvas shows no marks', items().length === 0, `${items().length} ink items`);
globalThis.okoCanvas.toggleCollapse('gold');
await settle();
check('expanding brings them back', items().length === 3, `${items().length} ink items`);

// The voice moving on fades marks even when the new sentence draws nothing.
globalThis.okoCanvas.setBeat(9);
await settle();
// A dot placed on a canvas is part of the picture and stays; the ring and the wash are marks and fade.
const faded = items().filter((g) => !g.querySelector('.oko-pen-dot'));
check('marks fade once the voice is three sentences on', faded.length === 2 && faded.every((g) => Number(g.style.opacity) === 0), items().map((g) => g.style.opacity).join(' '));
check('a dot drawn on the canvas stays', items().some((g) => g.querySelector('.oko-pen-dot') && Number(g.style.opacity) === 1));

// Oko tells the page a new answer started; its sentences count from 0 again. Its marks show at full
// strength, though the last answer reached sentence 9. The last answer's marks and screen arrow go
// when it starts, as Oko's pen clears its marks at each new turn; the dot, on a part, stays.
globalThis.okoCanvas.setScreen(screen);
const kept = apply(9, 'arrow(from: "gold.price", to: [300, 500])');
await settle();
const keptIndex = index - 1;
check('a screen arrow lasts while its answer does', !!ink.querySelector(`.oko-ink-item[data-index="${keptIndex}"]`), kept.issues.join(' | '));
globalThis.okoCanvas.turnCompleted();
await settle();
check('and after the answer ended', !!ink.querySelector(`.oko-ink-item[data-index="${keptIndex}"]`));
globalThis.okoCanvas.answerStarted();
await settle();
check("it goes when the next answer starts", !ink.querySelector(`.oko-ink-item[data-index="${keptIndex}"]`));
const nextIndex = index;
apply(0, 'ring(at: "gold.price:Jul", label: "Next answer")');
await settle();
const next = ink.querySelector(`.oko-ink-item[data-index="${nextIndex}"]`);
check("the next answer's mark shows at full strength", next && Number(next.style.opacity) === 1, next?.style.opacity);
check("the last answer's marks and screen arrow are gone; its dot stays",
  !ink.querySelector(`.oko-ink-item[data-index="${keptIndex}"]`) && items().length === 2 && items().some((g) => g.querySelector('.oko-pen-dot')),
  `${items().length} ink items`);
check('finished', true);
