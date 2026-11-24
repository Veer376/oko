// Browser-side P7 motion engine verification checks (100 ms spacing, in-place #id, remove(at), Reduce Motion).
import { Stage } from './render.js';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

export async function runMotionChecks() {
  const spec = await fetch('./spec.json').then((r) => r.json());
  const host = document.createElement('div');
  document.body.append(host);
  const stage = new Stage(host, { spec, format: 'html' });

  // A. 100 ms spaced arrivals keep the exact same DOM nodes and finish arriving without restarting.
  stage.apply('canvas(id: "m", title: "Motion")', { index: 0, beat: 0, fresh: true });
  stage.apply('card(on: "m", id: "c1", text: "First card")', { index: 1, beat: 0, fresh: true });
  stage.render({ beat: 0, animate: true });
  const canvasEl0 = stage.canvasLayer.querySelector('.oko-canvas');
  const cardEl0 = stage.canvasLayer.querySelector('.oko-card');
  let animationStarts = 0;
  cardEl0.addEventListener('animationstart', () => { animationStarts++; });

  await sleep(100);
  stage.apply('card(on: "m", id: "c2", text: "Second card")', { index: 2, beat: 1, fresh: true });
  stage.render({ beat: 1, animate: true });
  await sleep(100);
  stage.apply('html(on: "m", id: "h1", text: "<div id=\\"wrap\\"><p id=\\"item1\\">One</p><p id=\\"item2\\">Two</p></div>")', { index: 3, beat: 2, fresh: true });
  stage.render({ beat: 2, animate: true });
  await sleep(450);

  const canvasEl1 = stage.canvasLayer.querySelector('.oko-canvas');
  const cardEl1 = stage.canvasLayer.querySelector('.oko-card');
  const sameNodesAt100ms = canvasEl0 === canvasEl1 && cardEl0 === cardEl1;
  const arrivalsFinished = parseFloat(getComputedStyle(canvasEl1).opacity) >= 0.99 && parseFloat(getComputedStyle(cardEl1).opacity) >= 0.99;

  // B. In-place #id update keeps the exact same DOM node and updates attributes/text.
  const sr = stage.canvasLayer.querySelector('.oko-html').shadowRoot;
  const item1Before = sr.getElementById('item1');
  stage.apply('add(to: "m.h1", text: "<p id=\\"item1\\" class=\\"hi\\">One updated</p>")', { index: 4, beat: 3, fresh: true });
  stage.render({ beat: 3, animate: true });
  const item1After = sr.getElementById('item1');
  const inPlaceIdKept = item1Before === item1After && item1After.classList.contains('hi') && item1After.textContent === 'One updated';

  // C. remove(at) on HTML #id + flow sibling + whole part + missing target issue.
  const item2YBefore = sr.getElementById('item2').getBoundingClientRect().top;
  stage.apply('remove(at: "m.h1:#item1")', { index: 5, beat: 4, fresh: true });
  stage.render({ beat: 4, animate: true });
  await sleep(400);
  const item1Removed = !sr.getElementById('item1');
  const item2YAfter = sr.getElementById('item2').getBoundingClientRect().top;
  const siblingMovedUp = item2YAfter < item2YBefore - 2;

  stage.apply('remove(at: "m.c2")', { index: 6, beat: 5, fresh: true });
  stage.render({ beat: 5, animate: true });
  const c2Leaving = !!stage.canvasLayer.querySelector('.oko-card.oko-leave');
  await sleep(350);
  const c2Gone = stage.canvasLayer.querySelectorAll('.oko-card').length === 1;

  const issuesBefore = stage.issues.length;
  stage.apply('remove(at: "m.nope:#ghost")', { index: 7, beat: 5, fresh: true });
  const missingReported = stage.issues.length > issuesBefore;

  // D. Reduce Motion tokens: fades only, zero travel/move/draw/stagger.
  stage.root.dataset.motion = 'reduce';
  const cs = getComputedStyle(stage.canvasLayer);
  const reduceTokens = {
    enter: cs.getPropertyValue('--canvas-enter').trim(),
    move: cs.getPropertyValue('--canvas-move').trim(),
    draw: cs.getPropertyValue('--canvas-draw').trim(),
    stagger: cs.getPropertyValue('--canvas-stagger').trim(),
    rise: cs.getPropertyValue('--canvas-rise').trim(),
    grow: cs.getPropertyValue('--canvas-grow').trim(),
  };
  const reduceOk = reduceTokens.rise === '0px' && reduceTokens.move === '0ms' && reduceTokens.draw === '0ms' && reduceTokens.stagger === '0ms' && reduceTokens.grow === '1' && reduceTokens.enter === '160ms';

  // E. Per-frame replay of the motion study #moves queue (EngineStandIn deleted from play.js).
  const studyFrame = document.createElement('iframe');
  studyFrame.src = './studies/motion/index.html#moves';
  studyFrame.style.cssText = 'width:1100px;height:760px;border:0;';
  document.body.append(studyFrame);
  await new Promise((r) => { studyFrame.onload = r; });
  await sleep(600);
  const doc = studyFrame.contentDocument;
  const playBtn = doc.querySelector('#play');
  const frames = [];
  let sampling = true;
  const sample = () => {
    const canvas = doc.querySelector('.oko-canvas');
    const card = doc.querySelector('.oko-card');
    const sr = doc.querySelector('.oko-html')?.shadowRoot;
    const arrowPath = doc.querySelector('.oko-draw .oko-arrow .oko-path');
    frames.push({
      canvasOp: canvas ? parseFloat(studyFrame.contentWindow.getComputedStyle(canvas).opacity) : null,
      cardOp: card ? parseFloat(studyFrame.contentWindow.getComputedStyle(card).opacity) : null,
      hasA: !!sr?.getElementById('a'),
      capText: sr?.getElementById('cap')?.textContent || null,
      arrowPathLength: arrowPath?.getAttribute('pathLength') || null,
    });
    if (sampling) studyFrame.contentWindow.requestAnimationFrame(sample);
  };
  playBtn.click();
  studyFrame.contentWindow.requestAnimationFrame(sample);
  await sleep(300);
  const deadline = performance.now() + 20000;
  while (playBtn.textContent.trim() !== 'Play' && performance.now() < deadline) {
    await sleep(100);
  }
  await sleep(700);
  sampling = false;
  let canvasSettled = false, cardSettled = false;
  let canvasUnexpectedDrop = false, cardUnexpectedDrop = false;
  for (const f of frames) {
    if (f.canvasOp !== null) {
      if (f.canvasOp >= 0.99) canvasSettled = true;
      else if (canvasSettled && f.canvasOp < 0.95) canvasUnexpectedDrop = true;
    }
    if (f.cardOp !== null) {
      if (f.cardOp >= 0.99) cardSettled = true;
      else if (cardSettled && f.cardOp < 0.95) cardUnexpectedDrop = true;
    }
  }
  const last = frames[frames.length - 1] || {};
  studyFrame.remove();

  host.remove();
  return {
    engineChecks: {
      sameNodesAt100ms,
      animationStarts,
      restartsAfterInitial: Math.max(0, animationStarts - 1),
      arrivalsFinished,
      inPlaceIdKept,
      item1Removed,
      siblingMovedUp,
      c2Leaving,
      c2Gone,
      missingReported,
      reduceOk,
      reduceTokens,
    },
    studyResult: {
      frameCount: frames.length,
      canvasSettled,
      cardSettled,
      canvasUnexpectedDrop,
      cardUnexpectedDrop,
      finalHasA: last.hasA,
      finalCapText: last.capText,
      arrowPathLength: last.arrowPathLength,
    },
  };
}

if (typeof window !== 'undefined') {
  window.__okoRunMotionChecks = runMotionChecks;
  runMotionChecks().then((res) => {
    const pre = document.createElement('pre');
    pre.id = 'oko-motion-result';
    pre.textContent = JSON.stringify(res);
    document.body.append(pre);
  }).catch((err) => {
    const pre = document.createElement('pre');
    pre.id = 'oko-motion-result';
    pre.textContent = JSON.stringify({ error: String(err) });
    document.body.append(pre);
  });
}
