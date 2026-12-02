// Specimen page: every canvas function and class drawn on a made-up screen, plus the worked examples of
// the eval prompt and of the app's own prompt (Sources/Agent/prompts.md) replayed at Oko's pace. Serve the repository root (evals/visual-formats/serve.py).
import { Stage, fontsReady } from './render.js';
import { ready, liftableBlocks } from './markdown.js';
import { buildTimeline, exampleAnswer } from './timeline.js';
import { okoBlocks, parseBlock } from './spec.js';

const SCREENS = '/evals/visual-formats/screens/';
const spec = await (await fetch('./spec.json')).json();
const screens = await (await fetch(`${SCREENS}screens.json`)).json();
await ready();
await fontsReady();

const windowOf = (name) => {
  const w = screens[name]?.window;
  return w ? { x: w.x, y: w.y, w: w.w, h: w.h } : undefined;
};

const SPECIMENS = [
  {
    title: 'Cards: stacked Markdown, classes and tones',
    screen: 'desktop',
    statements: [
      'canvas(id: "notes", title: "Cold brew")',
      'card(on: "notes", id: "steps", text: """\n### Four steps\n1. Coarse-grind 100 g of coffee\n2. Stir into 1 litre of cold water\n3. Steep 12–18 hours in the fridge\n""")',
      'add(to: "notes.steps", text: "4. Strain, then dilute **1 : 1**")',
      'card(on: "notes", text: """\n| | Hot | Cold brew |\n| --- | --- | --- |\n| Time | 4 min | 12–18 h |\n| Acidity | Higher | Lower |\n""")',
      'card(on: "notes", class: "success", text: "**Tip:** it keeps for two weeks in the fridge.")',
      'card(on: "notes", class: "plain small muted", text: "Plain card: words straight on the canvas. Compound interest: $A = P(1 + r/n)^{nt}$")',
      'canvas(id: "code", title: "Fibonacci")',
      'card(on: "code", id: "fib", text: """\n~~~python\ndef fib(n):\n    a, b = 0, 1\n    for _ in range(n):\n        a, b = b, a + b\n    return a\n~~~\n""")',
      'ring(at: "code.fib:a, b = b, a + b", label: "Keeps two numbers")',
    ],
  },
  {
    title: 'A diagram: placed cards, circles, arrows by name',
    screen: 'desktop',
    statements: [
      'canvas(id: "loop", title: "Thermostat", w: 460)',
      'card(on: "loop", id: "sensor", x: 24, y: 24, text: "Sensor")',
      'card(on: "loop", id: "control", x: 250, y: 24, text: "**Controller**\\nCompares with 21 °C")',
      'card(on: "loop", id: "heater", x: 250, y: 140, class: "warning", text: "Heater")',
      'circle(on: "loop", id: "room", x: 80, y: 168, r: 44, text: "Room")',
      'arrow(from: "loop.sensor", to: "loop.control", label: "temperature")',
      'arrow(from: "loop.control", to: "loop.heater", label: "on / off")',
      'arrow(from: "loop.heater", to: "loop.room", label: "heat")',
      'arrow(from: "loop.room", to: "loop.sensor", class: "dashed")',
      'text(on: "loop", x: 24, y: 236, text: "A loop: the room feeds back into the sensor.", class: "small muted")',
      'ring(at: "loop.control", label: "Decides")',
    ],
  },
  {
    title: 'Charts: rows by name, levels and ranges',
    screen: 'desktop',
    statements: [
      'canvas(id: "sleep", title: "Sleep, hours")',
      'chart(on: "sleep", id: "week", kind: "bar", unit: "h", rows: """\nMon,7.5\nTue,6\nWed,8\nThu,5.5\nFri,7\n""")',
      'ring(at: "sleep.week:Thu", label: "5.5 h")',
      'canvas(id: "pop", title: "Population, billions")',
      'chart(on: "pop", id: "lines", kind: "line", rows: """\nyear,India,China\n1975,0.62,0.92\n1990,0.87,1.14\n2005,1.15,1.31\n2015,1.32,1.38\n2023,1.43,1.42\n2025,1.46,1.41\n""")',
      'line(on: "pop.lines", y: 1.4, label: "1.4 billion", class: "dashed")',
      'highlight(from: "pop.lines:2015", to: "pop.lines:2025", label: "India passes China")',
    ],
  },
  {
    title: 'Screen marks, and arrows from a canvas to the screen',
    screen: 'arch-diagram',
    statements: [
      'ring(x: 742, y: 457, w: 145, h: 115, label: "Database")',
      'highlight(x: 305, y: 457, w: 148, h: 115)',
      'text(x: 310, y: 760, text: "Every request passes the gateway")',
      'point_cursor(x: 380, y: 500, label: "Gateway")',
      'canvas(id: "cache", title: "Add a cache", w: 340)',
      'card(on: "cache", id: "redis", text: "**Redis cache**\\nA hit returns at once; a miss goes on to PostgreSQL.")',
      'arrow(from: "cache.redis", to: [805, 455], label: "in front of it")',
    ],
  },
  {
    title: 'Several canvases, linked',
    screen: 'desktop',
    statements: [
      'canvas(id: "plan", title: "Lisbon")',
      'card(on: "plan", id: "sat", text: "**Saturday**\\nSintra by train, Pena Palace, seafood dinner")',
      'canvas(id: "cost", title: "Spending per day, €")',
      'chart(on: "cost", id: "days", kind: "bar", h: 170, rows: """\nFri,270\nSat,295\nSun,218\n""")',
      'arrow(from: "plan.sat", to: "cost.days:Sat")',
      'canvas(id: "pack", title: "Packing", keep: true)',
      'card(on: "pack", class: "plain", text: "- [ ] Passport\\n- [ ] Comfortable shoes\\n- [x] Adapter")',
    ],
  },
  {
    title: 'What Oko reports',
    screen: 'desktop',
    statements: [
      'canvas(id: "r", title: "Reports")',
      'card(on: "r", id: "a", x: 20, y: 20, w: 200, text: "Placed card")',
      'card(on: "r", id: "b", x: 120, y: 40, w: 200, text: "Overlapping card")',
      'card(on: "r", x: 300, y: 90, w: 200, text: "Runs off the edge")',
      'frame(x: 100, y: 100, w: 100, h: 100)',
      'text(on: "r", x: 20, y: 160, text: "Hi", tone: "secondary")',
      'card(on: "r", class: "subtle", text: "Unknown class")',
      'ring(at: "r.missing")',
      'box(on: "r", x: 1, y: 1, w: 2, h: 2)',
    ],
  },
  {
    title: 'HTML parts (html format): a later add() beats an inline style, replace by id, add inside #id, a missing #id, the prompt\'s picture',
    screen: 'desktop',
    format: 'html',
    statements: [
      'canvas(id: "sort", title: "Bubble sort", w: 420)',
      'html(on: "sort", id: "bars", text: """\n<style>.track{position:relative;height:110px}.b{position:absolute;bottom:0;width:56px;border-radius:6px 6px 0 0;background:var(--tint);border:1px solid var(--line);text-align:center;font-weight:600}</style>\n<div class="track"><div class="b" id="b5" style="left:0;height:100px">5</div><div class="b" id="b1" style="left:72px;height:24px">1</div><div class="b" id="b4" style="left:144px;height:80px">4</div><div class="b" id="b2" style="left:216px;height:44px">2</div></div>\n<p id="note" class="small muted">Compare 5 and 1.</p>\n""")',
      'add(to: "sort.bars", text: "<style>#b5{left:72px;background:var(--warning)}#b1{left:0}</style><p id=\\"note\\" class=\\"small muted\\">5 > 1, so they swap.</p>")',
      'ring(at: "sort.bars:#b5", label: "Moving right")',
      'canvas(id: "pack", title: "Packing", w: 320)',
      'html(on: "pack", id: "list", text: "<ul id=\\"todo\\"><li>Passport</li></ul>")',
      'add(to: "pack.list:#todo", text: "<li>Charger</li>")',
      'add(to: "pack.list:#gone", text: "<p class=\\"small muted\\">No #gone, so this goes at the end</p>")',
      'canvas(id: "sun", title: "Day and night", w: 360)',
      'html(on: "sun", id: "pic", text: """\n<svg viewBox="0 0 300 120"><circle cx="50" cy="60" r="24" fill="var(--warning)"/>\n<g id="earth" style="transform-origin:210px 60px"><circle cx="210" cy="60" r="34" fill="var(--tint)" stroke="var(--line)"/><circle id="you" cx="176" cy="60" r="5" fill="var(--text)"/></g></svg>\n<p id="note" class="small">You face the Sun: day</p>\n""")',
      'add(to: "sun.pic", text: "<style>#earth{transform:rotate(180deg)}</style><p id=\\"note\\" class=\\"small\\">You face away: night</p>")',
      'ring(at: "sun.pic:#you", label: "You")',
    ],
  },
  {
    title: 'Components (html format): a stat with its change, coloured and arrowed by its sign',
    screen: 'desktop',
    format: 'html',
    statements: [
      'canvas(id: "nifty", title: "Nifty 50 today", w: 420, accent: "red")',
      `html(on: "nifty", id: "top", text: """
<stat label="Nifty 50" value="24,186" change="−294 · 1.20%"></stat><stat label="Day's low" value="24,180"></stat><stat icon="zap" label="Bill, this year" value="₹28,000" change="+14%" class="danger"></stat>
""")`,
      'chart(on: "nifty", id: "day", kind: "line", h: 150, rows: """\n09:15,24455\n10:15,24380\n11:15,24340\n12:15,24310\n13:15,24230\n14:15,24218\n15:15,24186\n""")',
    ],
  },
  {
    title: 'Components (html format): cards with an icon, a tag and a pick; an ask button and a link that asks before it opens',
    screen: 'desktop',
    format: 'html',
    statements: [
      'canvas(id: "laptops", title: "Three laptops under ₹70,000", w: 400)',
      `html(on: "laptops", id: "list", text: """
<card id="c" class="focus" icon="battery-full" title="Laptop C" tag="Best battery">₹68,990 · 18 h · 1.2 kg</card>
<card id="a" icon="monitor" title="Laptop A" tag="Best screen">₹64,500 · OLED · 9 h</card>
<card id="b" icon="cpu" title="Laptop B" tag="Fastest">₹69,990 · 32 GB · 7 h</card>
<card icon="not-an-icon" title="An icon name Lucide doesn't have">The tile is left out.</card>
<div class="row"><button ask="Compare Laptop C and Laptop A in a table">Compare C and A</button><a href="https://example.com/laptops/c?ref=oko">Laptop C's page</a></div>
""")`,
    ],
  },
  {
    title: 'Components (html format): steps, notes, a reveal button and a table with a picked column',
    screen: 'desktop',
    format: 'html',
    statements: [
      'canvas(id: "passport", title: "Renewing a passport", w: 380, accent: "teal")',
      `html(on: "passport", id: "how", text: """
<steps id="s"><step class="focus" title="Fill the form online" when="Day 1">Ten minutes; keep the reference number.</step>
<step title="Book a slot">The earliest is usually a week out.</step>
<step title="Visit with your old passport">Photo and fingerprints are taken there.</step></steps>
<note class="warning">Your old passport is cancelled at the visit, so don't book travel before the new one arrives.</note>
<note>Fees depend on the booklet size.</note>
<button reveal="#fees">Show the fees</button>
<table id="fees" hidden><tr><th></th><th>36 pages</th><th class="focus">60 pages</th></tr><tr><td>Normal</td><td>₹1,500</td><td>₹2,000</td></tr><tr><td>Urgent</td><td>₹3,500</td><td>₹4,000</td></tr></table>
""")`,
    ],
  },
  {
    title: 'Signature, colour: ink at rest, light for what the voice is on, fills for areas, kinds in order',
    screen: 'desktop',
    format: 'html',
    statements: [
      'canvas(id: "now", title: "Ink at rest, light for now", w: 420)',
      `html(on: "now", id: "sort", text: """
<div class="row"><div class="box big" id="a">4</div><div class="box big focus" id="b">2</div><div class="box big focus" id="c">3</div><div class="box big success" id="d">5</div></div>
<p class="small muted">Boxes in ink, the two being compared in focus, the sorted one in success.</p>
""")`,
      'canvas(id: "fills", title: "Fills for areas", w: 460)',
      `html(on: "fills", id: "atom", text: """
<svg viewBox="0 0 440 150">
<defs><radialGradient id="cloud"><stop offset="0" stop-color="var(--fill-3)"/><stop offset="1" stop-color="var(--fill)" stop-opacity="0"/></radialGradient></defs>
<ellipse cx="90" cy="68" rx="84" ry="62" fill="url(#cloud)"/>
<circle cx="84" cy="65" r="9" class="pink"/><circle cx="97" cy="72" r="9" fill="var(--fill-3)"/>
<text x="90" y="146" text-anchor="middle" class="muted">A cloud fading out</text>
<rect x="210" y="16" width="60" height="96" rx="10" fill="var(--fill)"/><rect x="285" y="16" width="60" height="96" rx="10" fill="var(--fill-2)"/><rect x="360" y="16" width="60" height="96" rx="10" fill="var(--fill-3)"/>
<g fill="var(--secondary)" text-anchor="middle"><text x="240" y="132">--fill</text><text x="315" y="132">--fill-2</text><text x="390" y="132">--fill-3</text></g>
</svg>
""")`,
      'canvas(id: "kinds", title: "Kinds, in order, and meaning", w: 460)',
      `html(on: "kinds", id: "k", text: """
<svg viewBox="0 0 440 64"><g text-anchor="middle"><circle cx="55" cy="22" r="15" class="blue"/><text x="55" y="58">blue</text><circle cx="165" cy="22" r="15" class="pink"/><text x="165" y="58">pink</text><circle cx="275" cy="22" r="15" class="violet"/><text x="275" y="58">violet</text><circle cx="385" cy="22" r="15" class="teal"/><text x="385" y="58">teal</text></g></svg>
<div class="row"><span class="pill focus">focus</span><span class="pill blue">blue</span><span class="pill pink">pink</span><span class="pill violet">violet</span><span class="pill teal">teal</span></div>
<div class="row"><span class="pill success">Sorted</span><span class="pill warning">Check this</span><span class="pill danger">Failed</span><span class="small muted">meaning, always with words</span></div>
<p>Words can carry a kind: <span class="blue">blue</span>, <span class="pink">pink</span>, <span class="violet">violet</span>, <span class="teal">teal</span>, <span class="focus">focus</span>.</p>
""")`,
    ],
  },
  {
    title: 'Signature, type and layout: sizes, figures, equal columns, cards in html as card(), chart series',
    screen: 'desktop',
    format: 'html',
    statements: [
      'canvas(id: "type", title: "Type", w: 360)',
      `html(on: "type", id: "t", text: """
<h1>Title, 17</h1><h2>Heading, 15.5</h2><h3>Subheading, 14.5</h3>
<p>Body, 14: what the canvas says in whole sentences.</p>
<p class="small muted">Small, 12: notes, sources, captions.</p>
<p class="mono">mono, 12.5: code and aligned numbers</p>
<div class="row"><span class="big">68%</span><span class="small muted">big, 26: one figure that carries the answer</span></div>
""")`,
      'canvas(id: "brew", title: "Equal columns", w: 400)',
      `html(on: "brew", id: "c", text: """
<div class="cols"><div class="card"><b>Hot</b><br><span class="muted">4 minutes</span></div><div class="card focus"><b>Cold brew</b><br><span class="muted">12–18 hours</span></div></div>
""")`,
      'card(on: "brew", text: "A card() beside an html `.card`: the same surface, rim and radius in every style.")',
      'canvas(id: "screen", title: "Screen time, hours a day", w: 420)',
      'chart(on: "screen", id: "c", kind: "line", rows: """\nweek,Laptop,Phone,TV,Tablet\nW1,5.1,3.2,1.8,0.9\nW2,5.6,3.0,1.5,1.1\nW3,4.8,3.6,2.2,0.8\nW4,6.0,3.1,1.2,1.4\n""")',
    ],
  },
  {
    title: 'Diagrams (mermaid format): a flow grown per beat, lanes, a timeline, a mind map',
    screen: 'desktop',
    format: 'mermaid',
    statements: [
      'canvas(id: "flow", title: "Thermostat", w: 440)',
      'diagram(on: "flow", id: "loop", text: """\nflowchart LR\n  C[Controller<br>Target 21 °C] -->|on/off| H[Heater]\n""")',
      'add(to: "flow.loop", text: """\n  H -->|heat| R((Room))\n  R -.->|temperature| C\n""")',
      'ring(at: "flow.loop:Heater", label: "By label")',
      'arrow(from: "flow.loop:Controller", to: [300, 160])',
      'canvas(id: "pay", title: "Checkout", w: 480)',
      'diagram(on: "pay", id: "seq", text: """\nsequenceDiagram\n  participant B as Browser\n  participant A as API\n  participant S as Stripe\n  B->>A: POST /checkout\n  A->>S: create PaymentIntent\n  S-->>A: declined\n  A-->>B: 402\n""")',
      'canvas(id: "plan", title: "Launch plan", w: 480)',
      'diagram(on: "plan", id: "gantt", text: """\ngantt\n  dateFormat YYYY-MM-DD\n  axisFormat %b %d\n  Design :crit, d, 2026-12-01, 5d\n  Backend :crit, b, after d, 8d\n  Frontend :f, after d, 6d\n  Launch :milestone, after b, 0d\n""")',
      'canvas(id: "talk", title: "Talk ideas", w: 440)',
      'diagram(on: "talk", id: "map", text: """\nmindmap\n  root((Remote work))\n    Habits\n      Focus time\n    Tools\n    Connection\n""")',
      'diagram(on: "talk", id: "bad", text: "flowchart LR\\n  A -->")',
    ],
  },
];

const main = document.querySelector('main');
const stages = [];

function section(title, note) {
  const s = document.createElement('section');
  s.className = 'specimen';
  s.innerHTML = `<h2>${title}</h2>${note ? `<p class="note">${note}</p>` : ''}<div class="frame"></div><ul class="issues"></ul>`;
  main.append(s);
  return s;
}

function fit(stage, frame) {
  frame.style.height = `${stage.scaleTo(frame.clientWidth)}px`;
}

function showIssues(list, stage) {
  const all = [...stage.issues.map((i) => `${i.level}: ${i.message}`), ...stage.layoutIssues.map((i) => `layout: ${i.message}`)];
  list.innerHTML = all.map((m) => `<li>${m}</li>`).join('');
}

for (const sp of SPECIMENS) {
  const s = section(sp.title);
  const frame = s.querySelector('.frame');
  const stage = new Stage(frame, { spec, format: sp.format });
  stage.onRedraw = () => showIssues(s.querySelector('.issues'), stage);
  stage.onOpenLink = (url) => window.open(url, '_blank', 'noopener');
  stage.onAsk = (canvasId, text) => console.log(`ask from ${canvasId}: ${text}`);
  await stage.setScreen({ src: `${SCREENS}${sp.screen}.png`, window: windowOf(sp.screen) });
  fit(stage, frame);
  const draw = () => { stage.reset(); sp.statements.forEach((raw, index) => stage.apply(raw, { index })); stage.render(); showIssues(s.querySelector('.issues'), stage); };
  draw();
  stages.push({ stage, frame, draw });
}

// Worked examples replayed with Oko's pacing: the eval prompt's, then the ones the app's own prompt ships.
const exampleSources = [
  { url: '/evals/visual-formats/formats/canvas.md', label: 'Prompt example' },
  { url: '/Sources/Agent/prompts.md', label: 'App prompt example', format: 'html' },
];
for (const source of exampleSources) {
  const text = await fetch(source.url).then((r) => (r.ok ? r.text() : '')).catch(() => '');
  // Only the worked examples, without the <!-- swap:… --> markers the assembled prompt drops.
  const section0 = (text.split('### Examples')[1] || '').split(/^## /m)[0];
  replayExamples(section0.replace(/^<!-- \/?swap:[\w-]+ -->\n/gm, ''), source);
}

/** One play-able section per ```oko block in `examples`, titled by the bold label above its fence. */
function replayExamples(examples, { label, format }) {
  const blocks = okoBlocks(examples);
  const openers = [...examples.matchAll(/````\n([^\n`]+)\n\n```oko/g)].map((m) => m[1]);
  const titles = [...examples.matchAll(/^\*\*([^*]+)\*\*.*\n````/gm)].map((m) => `${label}: ${m[1].replace(/[.:]$/, '')}`);
  blocks.forEach((body, i) => {
    const parsed = parseBlock(body);
    if (parsed.error) { section(titles[i] || `${label} ${i + 1}`, `Doesn't parse: ${parsed.error.reason}`); return; }
    const raws = splitStatements(body);
    const answer = exampleAnswer(openers[i] || '', raws);
    const s = section(titles[i] || `${label} ${i + 1}`, 'Replayed at Oko’s pace. Press play.');
    const frame = s.querySelector('.frame');
    const stage = new Stage(frame, { spec, format });
    const bar = document.createElement('div');
    bar.className = 'transport';
    bar.innerHTML = '<button>Play</button><span class="caption"></span>';
    s.insertBefore(bar, frame);
    stage.setScreen({ src: `${SCREENS}desktop.png`, window: windowOf('desktop') }).then(() => {
      fit(stage, frame);
      const tl = buildTimeline(answer, { lift: liftableBlocks });
      const at = (t) => {
        stage.reset();
        for (const item of tl.items) if (item.t <= t) item.kind === 'lift' ? stage.lift(item.markdown, item) : stage.apply(item.raw, { ...item, fresh: item.t > t - 0.35 });
        stage.render({ beat: tl.beatAt(t) });
        bar.querySelector('.caption').textContent = tl.captionAt(t)?.text || '';
        showIssues(s.querySelector('.issues'), stage);
      };
      at(tl.duration);
      // The page can be driven to any moment, so a still of each beat can be checked without waiting for playback.
      s.seek = at; s.timeline = tl;
      bar.querySelector('button').onclick = () => {
        const t0 = performance.now();
        let shown = -1;
        const tick = () => {
          const t = (performance.now() - t0) / 1000;
          const count = tl.items.filter((i) => i.t <= t).length;
          if (count !== shown || Math.floor(t * 4) !== Math.floor((t - 0.016) * 4)) { shown = count; at(t); }
          if (t < tl.duration) requestAnimationFrame(tick);
        };
        tick();
      };
      stages.push({ stage, frame, draw: () => at(tl.duration) });
    });
  });
}

/** The statements of a block, one string each, using the parser's own framing. */
function splitStatements(body) {
  const out = [];
  let depth = 0, buf = '', inStr = false, triple = false;
  for (let i = 0; i < body.length; i++) {
    const c = body[i];
    buf += c;
    if (triple) { if (body.startsWith('"""', i)) { buf += '""'; i += 2; triple = false; } continue; }
    if (inStr) { if (c === '\\') { buf += body[++i] ?? ''; } else if (c === '"') inStr = false; continue; }
    if (body.startsWith('"""', i)) { buf += '""'; i += 2; triple = true; continue; }
    if (c === '"') { inStr = true; continue; }
    if (c === '/' && body[i + 1] === '/') { const nl = body.indexOf('\n', i); buf = buf.slice(0, -1); i = nl < 0 ? body.length : nl - 1; continue; }
    if (c === '(') depth++;
    if (c === ')') { depth--; if (depth === 0) { out.push(buf.trim()); buf = ''; } }
  }
  return out.filter(Boolean);
}

const theme = document.querySelector('#theme');
theme.onchange = () => { for (const s of stages) { s.stage.setTheme(theme.value); s.draw(); } };
const style = document.querySelector('#style');
style.onchange = () => {
  for (const s of stages) {
    if (style.value === 'glass') delete s.stage.root.dataset.canvasStyle;
    else s.stage.root.dataset.canvasStyle = style.value;
    s.draw();
  }
};
addEventListener('resize', () => { for (const s of stages) { fit(s.stage, s.frame); } });
