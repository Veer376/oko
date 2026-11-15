import { createPreviewEyes, startPreview } from '../eyes/preview.js';
import { mountIsland } from './island.js';
import { mountPanel } from './panel.js';
import { SCENES, GROUPS, TOOLS } from './scenes.js';
import { icon } from '../icons/icons.js';
import { createAttachmentPreview } from './attachments.js';
import { mountBurstGallery } from './bursts.js';

const $ = id => document.getElementById(id);
let island, pane, scene = null, draftAttachments = [];
const eyes = createPreviewEyes();
eyes.addView($('island-eyes'), { optical: 'micro' });
// The panel's empty state carries the mark too; one element, moved in and out.
const paneMark = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
paneMark.setAttribute('class', 'eyes'); paneMark.setAttribute('viewBox', '-125 -92 250 184'); paneMark.setAttribute('aria-hidden', 'true');
eyes.addView(paneMark);
const attachmentPreview = createAttachmentPreview();
function setAttachments(items) {
  draftAttachments = items;
  island?.setAttachments(items); pane?.setAttachments(items);
}
const host = {
  go: (key) => setScene(key), mark: paneMark,
  removeAttachment: id => setAttachments(draftAttachments.filter(item => item.id !== id)),
  addAttachment: item => { if (!draftAttachments.some(existing => existing.id === item.id)) setAttachments([...draftAttachments, item]); },
  clearAttachments: () => setAttachments([]),
  previewAttachment: id => { const item = draftAttachments.find(item => item.id === id); if (item) attachmentPreview.open(item); },
};
island = mountIsland(eyes, $('island'), host);
pane = mountPanel($('pane'), host);

// Product scenarios drive both surfaces.
const map = $('map'), sceneButtons = {};
let live = [], lastWord = 0, tour = 0, toolTimer = 0;
const SIGNALS = { warn: 'attention', bad: 'failure' };
const FOLLOWED = Object.keys(TOOLS).filter((key) => key !== 'think');
/// The tool in use changes; the eyes and both surfaces follow it, as in the app.
function useTool(key) { eyes.setTool(key); island.setTool(key); pane.setTool(key); }
const TOUR = [['rest', 900], ['preparing', 600], ['listening', 3600], ['sending', 1000], ['working', 2000], ['tool', 5200], ['speaking', 4600], ['done', 0]];
function setScene(key, touring = false) {
  if (!Object.hasOwn(SCENES, key)) return;
  if (!touring) clearTimeout(tour);
  attachmentPreview.close();
  scene = SCENES[key];
  island.render(scene.island, { touring }); pane.render(scene.panel);
  setAttachments(scene.attachments ?? []);
  for (const [k, b] of Object.entries(sceneButtons)) b.setAttribute('aria-pressed', String(k === key));
  $('scene-name').textContent = scene.label; $('scene-note').textContent = scene.note;
  // A message already half-said keeps its place; progress lives on the element.
  live = [...document.querySelectorAll('[data-live]')];
  lastWord = performance.now() + 250;
  // The eyes are told what the app would tell them: the state, the tool in use,
  // a signal the cue carries, and an outcome that has just happened.
  clearInterval(toolTimer);
  eyes.setTool(scene.tool ?? null);
  eyes.setState(scene.eyes);
  eyes.setSignal(SIGNALS[scene.island.cue?.tone] ?? null);
  if (scene.act) eyes.act(scene.act);
  if (scene.follows) { let at = 0; toolTimer = setInterval(() => useTool(FOLLOWED[(at += 1) % FOLLOWED.length]), 3200); }
  if (key === 'context') island.open();
}
function playTour(step = 0) {
  clearTimeout(tour);
  const [key, hold] = TOUR[step];
  setScene(key, true);
  if (step === 0) island.open(true);
  if (hold) tour = setTimeout(() => playTour(step + 1), hold);
}
const play = document.createElement('button');
play.type = 'button'; play.className = 'map__play'; play.innerHTML = `${icon('send')}Play a turn`;
play.addEventListener('click', () => playTour());
map.append(play);
for (const [id, label] of GROUPS) {
  const group = document.createElement('div'); group.className = 'map__group';
  const heading = document.createElement('p'); heading.className = 'label'; heading.textContent = label;
  group.append(heading);
  for (const [key, spec] of Object.entries(SCENES)) {
    if (spec.group !== id) continue;
    const b = document.createElement('button');
    b.type = 'button'; b.textContent = spec.label; b.setAttribute('aria-pressed', 'false');
    b.addEventListener('click', () => setScene(key));
    group.append(sceneButtons[key] = b);
  }
  map.append(group);
}
mountBurstGallery($('burst-groups'), $('burst-sample'));
// Live facts: level bars everywhere, and the words arriving while you talk.
const HEIGHTS = [7, 12, 9, 5, 11, 6, 12, 8, 5];
function frame(now) {
  requestAnimationFrame(frame);
  if (document.hidden) return;
  const level = eyes.reduced ? 0.4 : eyes.voice.env;
  for (const bars of document.querySelectorAll('.bars')) {
    for (let i = 0; i < bars.children.length; i++) bars.children[i].style.height = `${(3 + level * HEIGHTS[i] * (0.8 + 0.2 * Math.sin(now / 90 + i * 1.7))).toFixed(1)}px`;
  }
  if (eyes.voice.speaking && now - lastWord > 210) {
    for (const node of live) {
      const words = (node.dataset.live ?? '').split(' ').filter(Boolean), said = node.childElementCount;
      if (said >= words.length) continue;
      const word = document.createElement('span'); word.className = 'w'; word.textContent = `${words[said]} `;
      node.append(word);
    }
    lastWord = now;
  }
}
requestAnimationFrame(frame);
const initialScene = new URLSearchParams(location.search).get('scene');
setScene(Object.hasOwn(SCENES, initialScene) ? initialScene : 'rest');
window.island = island; window.setScene = setScene; window.eyes = eyes;
startPreview(eyes, $('favicon'));
