// Browser-side test suite for HtmlParts update engine & recorded HTML replay.
import { HtmlParts } from './html.js';

/** Waits for every running CSS transition/animation inside a shadow root to finish. */
async function waitForTransitions(shadowRoot) {
  await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
  const anims = typeof shadowRoot.getAnimations === 'function' ? shadowRoot.getAnimations() : [];
  if (anims.length) {
    await Promise.allSettled(anims.map((a) => a.finished));
  }
  await new Promise((r) => requestAnimationFrame(r));
}

export async function runUnitChecks(stage) {
  const results = [];
  const check = (name, ok, detail = '') => results.push({ name, ok: !!ok, detail: String(detail) });

  // 1. Later add() styles beat higher earlier specificity AND inline styles.
  {
    stage.innerHTML = '';
    const parts = new HtmlParts();
    const chunks = [
      {
        text: '<style>#box .item.hi { color: rgb(255, 0, 0); }</style><div id="box"><span id="t" class="item hi" style="opacity: 0.2; background-color: rgb(10, 10, 10)">Hi</span></div>',
        into: null,
      },
    ];
    let res = parts.build('k1', chunks, stage);
    await waitForTransitions(res.node.shadowRoot);

    chunks.push({
      text: '<style>#box .item.hi { color: rgb(0, 0, 255); opacity: 0.5; background-color: rgb(20, 20, 20); }</style>',
      into: null,
    });
    res = parts.build('k1', chunks, stage);
    await waitForTransitions(res.node.shadowRoot);
    const el1 = res.node.shadowRoot.getElementById('t');
    const cs1 = getComputedStyle(el1);
    check(
      'add1-beats-inline-and-c0',
      cs1.color === 'rgb(0, 0, 255)' && Number(cs1.opacity) === 0.5,
      `color=${cs1.color} opacity=${cs1.opacity}`,
    );

    // Chunk 2: low specificity (0,1,0) must beat chunk 1's higher specificity (1,2,0).
    chunks.push({
      text: '<style>.item { color: rgb(0, 128, 0); opacity: 1; background-color: rgb(30, 40, 50); }</style>',
      into: null,
    });
    res = parts.build('k1', chunks, stage);
    await waitForTransitions(res.node.shadowRoot);
    const cs2 = getComputedStyle(el1);
    check(
      'add2-low-specificity-beats-add1-high-specificity',
      cs2.color === 'rgb(0, 128, 0)' && Number(cs2.opacity) === 1 && cs2.backgroundColor === 'rgb(30, 40, 50)',
      `color=${cs2.color} opacity=${cs2.opacity} bg=${cs2.backgroundColor}`,
    );
  }

  // 2. @keyframes inside later add() still works.
  {
    stage.innerHTML = '';
    const parts = new HtmlParts();
    const chunks = [{ text: '<div id="k" class="p">Pulse</div>', into: null }];
    parts.build('k2', chunks, stage);
    chunks.push({
      text: '<style>@keyframes okaPulse { from { opacity: 0.4; } to { opacity: 1; } } .p { animation: okaPulse 0.1s linear forwards; }</style>',
      into: null,
    });
    const res = parts.build('k2', chunks, stage);
    const cs = getComputedStyle(res.node.shadowRoot.getElementById('k'));
    check('keyframes-in-add-layer', cs.animationName === 'okaPulse', `animationName=${cs.animationName}`);
  }

  // 3. Top-level and nested in-place replacement by id + empty wrapper pruning.
  {
    stage.innerHTML = '';
    const parts = new HtmlParts();
    const chunks = [{ text: '<div id="list"><p id="p1">One</p><p id="p2">Two</p></div>', into: null }];
    parts.build('k3', chunks, stage);
    chunks.push({ text: '<div><p id="p2">Two-Nested</p></div>', into: null });
    const res = parts.build('k3', chunks, stage);
    const sr = res.node.shadowRoot;
    const p2s = sr.querySelectorAll('#p2');
    const list = sr.getElementById('list');
    const topDivs = [...sr.children].filter((e) => e.tagName === 'DIV');
    check(
      'nested-id-replaces-in-place',
      p2s.length === 1 && p2s[0].textContent === 'Two-Nested' && p2s[0].parentElement === list,
      `count=${p2s.length} text=${p2s[0]?.textContent} parent=${p2s[0]?.parentElement?.id}`,
    );
    check('empty-wrapper-pruned', topDivs.length === 1 && topDivs[0].id === 'list', `topDivs=${topDivs.length}`);
  }

  // 4. Transitionend fires when add() changes a transitioned property.
  {
    stage.innerHTML = '';
    const parts = new HtmlParts();
    let settled = 0;
    const chunks = [
      {
        text: '<style>#ball { width: 20px; height: 20px; transform: translateX(0px); transition: transform 40ms linear; }</style><div id="ball"></div>',
        into: null,
      },
    ];
    parts.build('k4', chunks, stage, () => { settled++; });
    await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
    chunks.push({ text: '<style>#ball { transform: translateX(80px); }</style>', into: null });
    const res = parts.build('k4', chunks, stage, () => { settled++; });
    await waitForTransitions(res.node.shadowRoot);
    check('transitionend-fires-on-add', settled >= 1, `settled=${settled}`);
  }

  // 5. A later rule beats one of Oko's loops on the properties the loop animates, and keeps beating it.
  {
    stage.innerHTML = '';
    const parts = new HtmlParts();
    const chunks = [{
      text: '<svg id="s" viewBox="0 0 100 40"><circle id="dot" class="anim-pulse" cx="20" cy="20" r="10"/><rect id="bar" class="anim-wave" x="50" y="10" width="8" height="20"/></svg>',
      into: null,
    }];
    parts.build('k5', chunks, stage);
    await new Promise((r) => setTimeout(r, 300));
    chunks.push({ text: '<style>#dot{opacity:0}#bar{transform:translateX(30px)}</style>', into: 's' });
    const sr = parts.build('k5', chunks, stage).node.shadowRoot;
    const seen = [];
    for (let i = 0; i < 4; i++) {
      await new Promise((r) => setTimeout(r, 330));
      seen.push(`${getComputedStyle(sr.getElementById('dot')).opacity} ${getComputedStyle(sr.getElementById('bar')).transform}`);
    }
    check('later-rule-beats-loop', seen.every((s) => s === '0 matrix(1, 0, 0, 1, 30, 0)'), seen.join(' | '));
  }

  // 6. Rules that arrive inside an element stay in force after that element is cleared.
  {
    stage.innerHTML = '';
    const parts = new HtmlParts();
    const chunks = [{
      text: '<svg id="s" viewBox="0 0 100 40"><g id="gone"><circle cx="20" cy="20" r="10"/></g><rect id="kept" x="50" y="10" width="8" height="20"/></svg>',
      into: null,
    }];
    parts.build('k6', chunks, stage);
    chunks.push({ text: '<circle cx="30" cy="20" r="4"/><style>#kept{opacity:.5}</style>', into: 'gone' });
    chunks.push({ remove: 'gone' });
    const res = parts.build('k6', chunks, stage);
    const sr = res.node.shadowRoot;
    await waitForTransitions(sr);
    const opacity = getComputedStyle(sr.getElementById('kept')).opacity;
    check('rules-outlive-cleared-element', !sr.getElementById('gone') && opacity === '0.5', `gone=${!sr.getElementById('gone')} opacity=${opacity}`);
  }

  return results;
}

export function runRecordedReplay(stage, sequences) {
  const summary = { total: sequences.length, passed: 0, failures: [], missingTargets: 0, duplicateIds: 0 };
  for (const seq of sequences) {
    stage.innerHTML = '';
    const parts = new HtmlParts();
    try {
      const builtChunks = [];
      let res = null;
      for (const chunk of seq.chunks) {
        builtChunks.push(chunk);
        res = parts.build(seq.key, builtChunks, stage);
      }
      const sr = res.node.shadowRoot;
      const ids = [...sr.querySelectorAll('[id]')].map((el) => el.id);
      const dups = ids.filter((id, i) => ids.indexOf(id) !== i);
      if (dups.length) {
        summary.duplicateIds += dups.length;
        summary.failures.push({ task: seq.task, key: seq.key, error: `duplicate ids: ${[...new Set(dups)].join(', ')}` });
      }
      if (res.missing.length) summary.missingTargets += res.missing.length;
      summary.passed++;
    } catch (err) {
      summary.failures.push({ task: seq.task, key: seq.key, error: String(err) });
    }
  }
  return summary;
}

export async function runAll(sequences) {
  const stage = document.getElementById('stage') || document.body.appendChild(document.createElement('div'));
  const unit = await runUnitChecks(stage);
  const replay = runRecordedReplay(stage, sequences);
  return { unit, replay };
}

if (typeof window !== 'undefined') {
  window.__okoRunAll = runAll;
}
