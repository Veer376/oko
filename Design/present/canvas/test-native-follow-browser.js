// Browser-side check of scroll-following in the page native Oko loads (native.js + follow.js +
// native.html's own styles): a canvas taller than the screen allows shows what the voice is on,
// and a person's own scroll wins over it.
//
//   answer grows the body past its height ──► the body follows its new end
//   setSpokenBeat(k) lights rows off show  ──► the body scrolls them on show; Oko's scroll posts no 'interact'
//   the person scrolls up during the answer ──► one 'interact' post, and following stops
//   a late statement of that answer         ──► still left alone
//   okoCanvas.answerStarted()               ──► following starts again
//
// Open /Design/present/canvas/test-native-follow-browser.html from the repository-root server;
// results are listed on the page and left in window.okoNativeFollowResults.
import './native.js';

const results = [];
globalThis.okoNativeFollowResults = results;
const check = (name, ok, detail = '') => {
  results.push({ name, ok: !!ok, detail: String(detail) });
  document.querySelector('#results').innerHTML = results
    .map((r) => `<li class="${r.ok ? '' : 'fail'}">${r.ok ? 'ok' : 'FAIL'} · ${r.name}${r.ok ? '' : ` (${r.detail})`}</li>`).join('');
};
// What the page tells Oko, as the web view's message handler would receive it.
const posts = [];
globalThis.webkit = { messageHandlers: { oko: { postMessage: (m) => posts.push(m) } } };
const touches = () => posts.filter((m) => m.type === 'interact').length;
const frames = (n = 2) => new Promise((done) => { const step = () => (n-- > 0 ? requestAnimationFrame(step) : done()); step(); });
const pause = (ms) => new Promise((done) => setTimeout(done, ms));
const OWN_PAUSE = 1600; // past follow.js's OWN_SCROLL_MS, so the test's scroll is plainly not Oko's
// Settled once every canvas, body and scroll position has held still.
const settle = async () => {
  const shape = () => [...document.querySelectorAll('.oko-canvas, .oko-body')].map((n) => { const r = n.getBoundingClientRect(); return [r.left, r.top, r.width, r.height, n.scrollTop].map(Math.round).join(','); }).join('|');
  let last = null, held = 0;
  for (const deadline = performance.now() + 5000; performance.now() < deadline && held < 8;) {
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
// A short screen, so the canvas scrolls.
await oko.start({ spec, format: 'html', viewportWidth: innerWidth, viewportHeight: 520 });

let index = 0;
const apply = (beat, raw) => oko.apply(raw, { index: index++, beat });
const body = () => document.querySelector('.oko-canvas[data-id="trip"] .oko-body');
const atEnd = () => body().scrollHeight - body().clientHeight - body().scrollTop <= 4;
const row = (id, n) => `<div id="${id}" style="height:${n}px"><p>${id}</p></div>`;
const onShow = (id) => {
  const el = [...document.querySelectorAll('.oko-canvas *')].filter((e) => e.shadowRoot).map((e) => e.shadowRoot.getElementById(id)).find(Boolean);
  const r = el?.getBoundingClientRect(), b = body().getBoundingClientRect();
  return !!r && r.top >= b.top - 1 && r.bottom <= b.bottom + 1;
};

// Answer one, paced as Oko sends it: each sentence's beat first, then what that sentence brings.
oko.setSpokenBeat(0);
apply(0, 'canvas(id: "trip", title: "A long trip")');
apply(0, `html(on: "trip", id: "plan", text: """${row('day1', 260)}""")`);
await settle();
for (const [beat, id, h] of [[1, 'day2', 260], [2, 'day3', 300]]) {
  oko.setSpokenBeat(beat);
  apply(beat, `add(to: "trip.plan", text: """${row(id, h)}""")`);
  await settle();
}
check('the body follows the rows the answer adds', body().scrollTop > 0 && onShow('day3'), `scrollTop ${body().scrollTop}`);
check("Oko's own scroll is not the person's touch", touches() === 0, `${touches()} interact posts`);

// The screen grows, so the canvas grows into more of its body: the browser pulls the scroll back to
// the nearer end. That is layout, not the person.
await pause(OWN_PAUSE);
const before = body().scrollTop;
oko.setViewport({ width: innerWidth, height: 760 });
await settle();
check('a body pulled back by its own growth is not a touch', touches() === 0 && body().scrollTop < before, `${touches()} interact posts, scrollTop ${before} → ${body().scrollTop}`);
oko.setViewport({ width: innerWidth, height: 520 });
await settle();

// The next answer adds to the first row, far above: a long jump back up.
oko.setSpokenBeat(null);
oko.turnCompleted();
oko.answerStarted();
oko.setSpokenBeat(0);
apply(0, `add(to: "trip.plan:#day1", text: """<p id="more">One more stop on day one.</p>""")`);
await settle();
check('a lit row above is brought on show', onShow('more') && body().scrollTop < 120, `scrollTop ${body().scrollTop}`);
check('still no touch after the long jump', touches() === 0, `${touches()} interact posts`);

// The person scrolls part way down themselves during that answer.
await pause(OWN_PAUSE);
body().scrollTop = 200;
await settle();
check("the person's scroll is their touch", touches() === 1, `${touches()} interact posts`);
oko.setSpokenBeat(1);
apply(1, `add(to: "trip.plan", text: """${row('day4', 200)}""")`);
await settle();
check('after it, the answer leaves the body where the person put it', Math.abs(body().scrollTop - 200) <= 1, `scrollTop ${body().scrollTop}`);

// A statement a silent answer's reading clock releases after its end still leaves the person's scroll.
oko.setSpokenBeat(null);
oko.turnCompleted();
apply(2, `add(to: "trip.plan", text: """${row('late', 120)}""")`);
await settle();
check("a late statement of the same answer leaves the person's scroll", Math.abs(body().scrollTop - 200) <= 1, `scrollTop ${body().scrollTop}`);

// Oko starts the next answer; it follows again.
oko.answerStarted();
oko.setSpokenBeat(0);
apply(0, `add(to: "trip.plan", text: """${row('day5', 200)}""")`);
await settle();
check('the next answer follows again', onShow('day5') && atEnd(), `scrollTop ${body().scrollTop}`);
check('and its scroll is still not a touch', touches() === 1, `${touches()} interact posts`);

// A press on a part (a reveal growing the body) is the person's act; native.js hands it to
// follow.touched. A press only counts when the person makes it, so this is checked on follow.js
// itself, on an answer that ended and then got a late statement from its reading clock.
const { ScrollFollow } = await import('./follow.js');
const grownBody = (pressed) => {
  const follow = new ScrollFollow({ smooth: () => false });
  const box = document.createElement('div'), inner = document.createElement('div');
  Object.assign(box.style, { position: 'fixed', right: '0', top: '0', width: '200px', height: '100px', overflow: 'auto' });
  inner.style.height = '300px';
  box.append(inner);
  document.body.append(box);
  const canvas = { body: box, bodyH: 100, collapsed: false };
  follow.grown(canvas); // its height before the answer: nothing to follow yet
  follow.answerStarted([canvas]);
  follow.answerEnded([canvas]);
  follow.answerContinued();
  if (pressed) follow.touched(canvas);
  inner.style.height = '500px';
  canvas.bodyH = 120;
  follow.grown(canvas);
  const top = box.scrollTop;
  box.remove();
  return top;
};
check('without a press, a late statement that grows the body is followed', grownBody(false) > 0);
check('after a press, the body stays where the person has it', grownBody(true) === 0);
check('finished', true);
