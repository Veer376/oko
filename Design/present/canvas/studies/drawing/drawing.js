// Drawing-in study: replays a Pythagoras picture and an insertion, P6 answer 26 (bell curve), P6b answers
// 52/53/56/57, a bar chart, a line chart, and a growing diagram, with a Reduce Motion toggle
// and live per-element start/duration readout.
import { Stage, fontsReady } from '../../render.js';
import { ready } from '../../markdown.js';

const $ = (s) => document.querySelector(s);
const spec = await fetch('../../spec.json').then((r) => r.json());
await Promise.all([ready(), fontsReady()]);

const REPLAYS = [
  {
    id: 'pythagoras',
    name: 'Pythagoras',
    statements: [
      'say("Take a right triangle with short sides 3 and 4. Its long side is 5.")',
      'canvas(id: "py", title: "Pythagoras", w: 360, accent: "teal")',
      `html(on: "py", id: "pic", text: """
<style>#fig text{text-anchor:middle;fill:var(--text)}#fig .sq{fill:var(--fill);stroke:var(--focus);stroke-width:1.5}</style>
<svg id="fig" viewBox="0 0 328 280"><polygon points="116,104 116,176 212,176" fill="var(--fill-2)" stroke="var(--text)" stroke-width="1.5"/></svg>
<p id="cap" class="small muted">Sides 3, 4 and 5</p>
""")`,
      'say("Draw a square on each short side: 9 and 16.")',
      `add(to: "py.pic:#fig", text: """
<svg><g id="legs"><rect class="sq" x="44" y="104" width="72" height="72"/><rect class="sq" x="116" y="176" width="96" height="96"/><text x="80" y="144">9</text><text x="164" y="228">16</text></g></svg>
<p id="cap" class="small muted">3 × 3 = 9, 4 × 4 = 16</p>
""")`,
      'say("The square on the long side is 25, exactly 9 plus 16.")',
      `add(to: "py.pic:#fig", text: """
<svg><g id="long"><polygon class="sq" points="116,104 212,176 284,80 188,8"/><text x="200" y="96">25</text></g></svg>
<style>#legs .sq{stroke:var(--secondary)}</style><p id="cap" class="small muted">9 + 16 = 25</p>
""")`,
    ],
  },
  {
    id: 'insertion',
    name: 'Insertion',
    statements: [
      'say("To insert 5 into a sorted list, find the first number bigger than 5.")',
      'canvas(id: "ins", title: "Inserting in order", accent: "teal")',
      `html(on: "ins", id: "list", text: """
<style>#row{position:relative;height:76px}#row .box{position:absolute;top:0}</style>
<div id="row"><div id="n2" class="box big" style="left:0">2</div><div id="n4" class="box big" style="left:80px">4</div><div id="n7" class="box big" style="left:160px">7</div><div id="n9" class="box big" style="left:240px">9</div></div>
<p id="cap" class="small muted">Where does 5 go?</p>
""")`,
      'say("That is 7, so 7 and everything after it slides one place right.")',
      `add(to: "ins.list", text: """
<style>#n7{left:240px}#n9{left:320px}#n7,#n9{border-color:var(--focus);box-shadow:var(--lit)}#n2,#n4{opacity:var(--dim)}</style>
<p id="cap" class="small muted">7 and 9 move right</p>
""")`,
      'say("5 drops into the gap.")',
      `add(to: "ins.list:#row", text: """
<div id="n5" class="box big" style="left:160px">5</div>
<style>#n7,#n9{border-color:var(--edge);box-shadow:none;opacity:var(--dim)}#n5{border-color:var(--focus);box-shadow:var(--lit)}</style>
<p id="cap" class="small muted">5 goes in the gap</p>
""")`,
    ],
  },
  { id: 'p6-26', name: 'P6 #26 Bell curve', url: '/evals/visual-formats/runs/2026-11-24-p6-all51-html-skill-vs-noskill/answers/26-html+skill-1.json' },
  { id: 'p6b-52', name: 'P6b #52', url: '/evals/visual-formats/runs/2026-11-24-p6b-animation-skill-vs-noskill/answers/52-html+skill-1.json' },
  { id: 'p6b-53', name: 'P6b #53', url: '/evals/visual-formats/runs/2026-11-24-p6b-animation-skill-vs-noskill/answers/53-html+skill-1.json' },
  { id: 'p6b-56', name: 'P6b #56', url: '/evals/visual-formats/runs/2026-11-24-p6b-animation-skill-vs-noskill/answers/56-html+skill-1.json' },
  { id: 'p6b-57', name: 'P6b #57', url: '/evals/visual-formats/runs/2026-11-24-p6b-animation-skill-vs-noskill/answers/57-html+skill-1.json' },
  {
    id: 'bar-chart',
    name: 'Bar chart',
    statements: [
      'say("Weekly commits rise through Thursday.")',
      'canvas(id: "bc", title: "Weekly commits", accent: "blue")',
      `chart(on: "bc", id: "ch", kind: "bar", rows: """
Mon, 12
Tue, 19
Wed, 15
Thu, 24
Fri, 18
Sat, 9
""")`,
    ],
  },
  {
    id: 'line-chart',
    name: 'Line chart',
    statements: [
      'say("Both channels grow steadily across the year.")',
      'canvas(id: "lc", title: "Channel growth", accent: "violet")',
      `chart(on: "lc", id: "ch", kind: "line", rows: """
Quarter, Total, Web, Mac
Q1, 42, 18, 12
Q2, 48, 22, 15
Q3, 55, 27, 19
Q4, 64, 33, 24
""")`,
    ],
  },
  {
    id: 'diagram',
    name: 'Growing diagram',
    statements: [
      'say("Requests enter through the gateway.")',
      'canvas(id: "dg", title: "Request flow", accent: "orange")',
      `diagram(on: "dg", id: "flow", text: """
flowchart LR
  U[Client]:::blue -->|HTTPS| G[Gateway]:::teal
  class G focus
""")`,
      'say("Then the gateway fans out to cache and database.")',
      `add(to: "dg.flow", text: """
  G -->|hit| C[Cache]:::amber
  G -->|miss| D[(DB)]:::green
  class D focus
""")`,
    ],
  },
];

const frame = $('#frame');
const stage = new Stage(frame, { spec, format: 'html' });
stage.setTheme('light');

let activeReplay = REPLAYS[0];
let activeBeats = [];
let beatIdx = 0;
let playTimer = null;
let scheduleLog = [];

globalThis.__okoOnDrawSchedule = (entries) => {
  scheduleLog = [...scheduleLog, ...entries];
  renderReadout();
};

function renderReadout() {
  const tbody = $('#schedule-body');
  tbody.innerHTML = scheduleLog.map((e, i) => `
    <tr>
      <td class="num">${i + 1}</td>
      <td>&lt;${e.tag}&gt;${e.id ? `#${e.id}` : ''}</td>
      <td>${e.kind}</td>
      <td class="num">${e.length || '—'}</td>
      <td class="num">${e.startMs}ms</td>
      <td class="num">${e.durationMs}ms</td>
    </tr>
  `).join('');
}

function groupIntoBeats(statements) {
  const beats = [];
  let cur = { say: '', items: [] };
  for (const raw of statements) {
    if (/^\s*say\(/.test(raw)) {
      if (cur.items.length || cur.say) beats.push(cur);
      const m = raw.match(/say\("([\s\S]*?)"\)/);
      cur = { say: m ? m[1] : '', items: [raw] };
    } else {
      cur.items.push(raw);
    }
  }
  if (cur.items.length || cur.say) beats.push(cur);
  return beats;
}

async function loadReplay(rep) {
  stop();
  activeReplay = rep;
  document.querySelectorAll('#replays button').forEach((b) => b.setAttribute('aria-pressed', String(b.dataset.id === rep.id)));
  let statements = rep.statements;
  if (!statements && rep.url) {
    const data = await fetch(rep.url).then((r) => r.json());
    statements = (data.events || []).filter((e) => e.type === 'statement').map((e) => e.raw);
  }
  activeBeats = groupIntoBeats(statements || []);
  resetStage();
  stepBeat();
}

function resetStage() {
  stop();
  beatIdx = 0;
  scheduleLog = [];
  renderReadout();
  stage.clearDomCache();
  stage.reset();
  $('#caption').textContent = '';
  $('#clock').textContent = 'beat 0';
}

function stepBeat() {
  if (beatIdx >= activeBeats.length) return false;
  const b = activeBeats[beatIdx];
  const beatNum = beatIdx + 1;
  scheduleLog = [];
  for (const raw of b.items) {
    stage.apply(raw, { beat: beatNum, fresh: true });
  }
  stage.render({ beat: beatNum, animate: true });
  const r = stage.drawnRegion();
  if (r) {
    const pad = 16;
    const region = { x: Math.max(0, r.x - pad), y: Math.max(0, r.y - pad), w: r.w + pad * 2, h: r.h + pad * 2 };
    const w = frame.clientWidth || 560;
    frame.style.height = `${Math.max(420, Math.ceil(stage.showRegion(region, w)))}px`;
  }
  $('#caption').textContent = b.say ? `“${b.say}”` : '';
  $('#clock').textContent = `beat ${beatNum} / ${activeBeats.length}`;
  beatIdx++;
  return true;
}

function stop() {
  if (playTimer) { clearInterval(playTimer); playTimer = null; }
}

function playAll() {
  resetStage();
  stepBeat();
  playTimer = setInterval(() => {
    if (!stepBeat()) stop();
  }, 1700);
}

for (const rep of REPLAYS) {
  const b = document.createElement('button');
  b.dataset.id = rep.id;
  b.textContent = rep.name;
  b.onclick = () => loadReplay(rep);
  $('#replays').append(b);
}
$('#play').onclick = playAll;
$('#step').onclick = () => { stop(); stepBeat(); };
$('#reduce-motion').onchange = (e) => {
  if (e.target.checked) stage.root.dataset.motion = 'reduce';
  else delete stage.root.dataset.motion;
  resetStage();
  stepBeat();
};

window.__drawingStudy = {
  stage,
  loadReplayById: async (id) => {
    const rep = REPLAYS.find((r) => r.id === id);
    if (!rep) throw new Error(`Unknown replay ${id}`);
    await loadReplay(rep);
  },
  resetStage,
  stepBeat,
  getBeatCount: () => activeBeats.length,
  getSchedule: () => scheduleLog,
  setReduceMotion: (on) => {
    $('#reduce-motion').checked = !!on;
    if (on) stage.root.dataset.motion = 'reduce';
    else delete stage.root.dataset.motion;
  },
};

await loadReplay(REPLAYS[0]);
window.__drawingReady = true;
