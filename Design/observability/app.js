// The observability study: Overview, Turns and the Turn page over made-up turn records.
// Routes: #/ (overview), #/turns, #/turn/<id>. State is in memory; only the theme is remembered.

import { TURNS, NOW, BUILDS, CAUSES, LIVE_STAGES } from './data.js';
import * as M from './model.js';
import { h, hover, responsive, legend, timeline, segmentedBar, barList, scatter, trend, hideTip, GROUPS } from './charts.js';
import { icon } from '../icons/icons.js';

const state = { period: '7d', source: 'mine', hideText: false, live: false, empty: false, filter: 'all', query: '', sort: { key: 'at', dir: -1 },
  x: 'total', from: 'start', selected: null, showAnswer: false };
const app = document.getElementById('app');
const svgIcon = (name, cls = '') => { const span = h('span', { class: `ico ${cls}`, 'aria-hidden': 'true' }); span.innerHTML = icon(name); return span; };

// ---------- scope ----------
const DAY = 86_400_000;
const midnight = (() => { const d = new Date(NOW); d.setHours(0, 0, 0, 0); return d.getTime(); })();
const PERIODS = [{ id: 'today', label: 'Today', from: midnight }, { id: '7d', label: '7 days', from: NOW - 7 * DAY }, { id: 'build', label: 'Latest build', from: BUILDS[1].at }];
const SOURCES = [{ id: 'mine', label: 'My use' }, { id: 'benchmark', label: 'Benchmark' }, { id: 'test', label: 'Tests' }];
const inPeriod = t => t.at >= PERIODS.find(p => p.id === state.period).from;
const scoped = () => state.empty ? [] : TURNS.filter(t => t.source === state.source && inPeriod(t));
const usualFor = t => M.usualTimes(TURNS.filter(x => x.source === t.source && x.at >= NOW - 7 * DAY));

// ---------- words ----------
const when = at => { const d = new Date(at); const day = at >= midnight ? 'Today' : at >= midnight - DAY ? 'Yesterday' : d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' });
  return `${day}, ${d.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' }).toLowerCase()}`; };
const shape = t => [t.mode === 'voice' ? 'Voice' : 'Typed', t.commands.length ? `${t.commands.length} ${t.commands.length === 1 ? 'command' : 'commands'}` : null,
  t.calls.some(c => c.searches.length) ? 'web search' : null].filter(Boolean).join(' · ');
const question = t => state.hideText ? null : t.text.expired ? null : t.text.question;
const titleOf = t => question(t) ?? `${shape(t)} turn`;
const OUTCOME = { completed: { label: 'Completed', icon: 'check', tone: 'ok' }, stopped: { label: 'Stopped', icon: 'stop', tone: 'neutral' },
  failed: { label: 'Failed', icon: 'close', tone: 'bad' }, unknown: { label: 'No end recorded', icon: 'question', tone: 'evidence' } };
const CHIP_ICON = { bad: 'close', evidence: 'question', neutral: 'stop', wait: 'lock', slow: 'history', cost: 'image' };
const outcome = t => { const o = OUTCOME[t.outcome]; return h('span', { class: `status status--${o.tone}` }, svgIcon(o.icon), o.label); };
const chip = c => h('span', { class: `chip chip--${c.tone}` }, c.icon === 'steps' ? null : svgIcon(CHIP_ICON[c.tone]), c.text);
const GROUP_OF = { transcribe: 'voice', prep: 'mac', upload: 'net', accept: 'ai1', think: 'ai2', search: 'search', write: 'ai3', run: 'mac', consent: 'wait' };
const PART_LABEL = { transcribe: 'Transcription', prep: 'Preparing', upload: 'Local send', accept: 'Waiting for response start', think: 'Reading and thinking',
  search: 'Web search', write: 'Writing', run: 'Commands', consent: 'Waiting for consent' };

// ---------- shell ----------
function header(route) {
  const tab = (href, label, on) => h('a', { href, class: 'tab', 'aria-current': on ? 'page' : null }, label);
  const theme = document.documentElement.dataset.okoTheme ?? 'auto';
  return h('header', { class: 'top' },
    h('div', { class: 'top__row' },
      h('a', { class: 'brand', href: '#/' }, h('span', { class: 'brand__eyes', 'aria-hidden': 'true' }, h('i'), h('i')), 'Observability'),
      h('nav', { class: 'tabs', 'aria-label': 'Screens' }, tab('#/', 'Overview', route === 'overview'), tab('#/turns', 'Turns', route !== 'overview')),
      h('div', { class: 'top__tools' },
        h('button', { class: `tool${state.hideText ? ' is-on' : ''}`, type: 'button', 'data-focus': 'hide-text', 'aria-pressed': String(state.hideText), title: 'Hide captured text, for screen sharing',
          onclick: () => { state.hideText = !state.hideText; render(); } }, svgIcon('hide'), state.hideText ? 'Text hidden' : 'Hide text'),
        seg('Theme', [['auto', 'Auto'], ['light', 'Light'], ['dark', 'Dark']], theme, v => { setTheme(v); render(); }))),
    route === 'turn' ? null : h('div', { class: 'filters' },
      seg('Period', PERIODS.map(p => [p.id, p.label]), state.period, v => { state.period = v; render(); }),
      seg('Source', SOURCES.map(x => [x.id, x.label, TURNS.filter(t => t.source === x.id && inPeriod(t)).length]), state.source, v => { state.source = v; render(); }),
      h('span', { class: 'filters__note' }, 'Made-up turns for this study. The journal keeps seven days; text, 24 hours.')));
}

function seg(label, options, value, onChange) {
  return h('div', { class: 'seg-control', role: 'group', 'aria-label': label }, options.map(([id, text, n]) =>
    h('button', { type: 'button', 'data-focus': `${label}:${id}`, 'aria-pressed': String(id === value), onclick: () => onChange(id) }, text, n != null ? h('span', { class: 'n' }, n) : null)));
}

function setTheme(v) {
  if (v === 'auto') delete document.documentElement.dataset.okoTheme; else document.documentElement.dataset.okoTheme = v;
  try { localStorage.setItem('oko-observability-theme', v); } catch { /* private window: theme resets */ }
}

// A made-up running turn: its stage and elapsed time update ten times a second, then it starts again.
let liveTimer = null; let liveStart = 0;
function liveStrip() {
  clearInterval(liveTimer); liveTimer = null;
  if (!state.live) { liveStart = 0; return null; }
  liveStart ||= performance.now();
  const stageNode = h('span', { class: 'live__stage' }); const timeNode = h('span', { class: 'live__time' });
  const strip = h('div', { class: 'live', role: 'status', 'aria-live': 'off' }, h('span', { class: 'live__dot', 'aria-hidden': 'true' }), h('strong', {}, 'Running'),
    stageNode, timeNode, h('span', { class: 'live__line', 'aria-hidden': 'true' }));
  const total = LIVE_STAGES.reduce((a, x) => a + x.ms, 0);
  const tick = () => {
    const el = (performance.now() - liveStart) % (total + 1_500);
    let acc = 0; const stage = LIVE_STAGES.find(x => (acc += x.ms) > el);
    stageNode.textContent = stage ? stage.label : 'Finished · it appears in Turns';
    timeNode.textContent = M.seconds(Math.min(el, total));
  };
  tick(); liveTimer = setInterval(tick, 100);
  return strip;
}

function studyDock() {
  const scenarios = TURNS.filter(t => t.scenario);
  return h('section', { class: 'dock', 'aria-label': 'Study controls' },
    h('div', { class: 'dock__head' }, h('strong', {}, 'Study'), h('span', {}, 'States to review. Not part of the dashboard.')),
    h('div', { class: 'dock__row' },
      toggle('Turn running', state.live, v => { state.live = v; render(); }),
      toggle('Empty period', state.empty, v => { state.empty = v; render(); })),
    h('div', { class: 'dock__row' }, h('span', { class: 'dock__label' }, 'Scenarios'),
      scenarios.map(t => h('a', { class: 'dock__link', href: `#/turn/${t.id}` }, t.scenario))));
}
const toggle = (label, on, set) => h('button', { class: `switch${on ? ' is-on' : ''}`, type: 'button', 'data-focus': `switch:${label}`, role: 'switch', 'aria-checked': String(on), onclick: () => set(!on) }, h('span', { class: 'switch__knob', 'aria-hidden': 'true' }), label);

function card(title, desc, tools, ...body) {
  return h('section', { class: 'card' }, h('div', { class: 'card__head' }, h('div', {}, h('h2', {}, title), desc ? h('p', { class: 'desc' }, desc) : null), tools), ...body);
}
const tile = (label, value, sub, extra) => h('div', { class: 'tile' }, h('span', { class: 'tile__label' }, label), h('strong', { class: 'tile__value' }, value), sub ? h('span', { class: 'tile__sub' }, sub) : null, extra);
const empty = (title, body) => h('div', { class: 'empty' }, h('h2', {}, title), h('p', {}, body));

// ---------- overview ----------
function overview() {
  const list = scoped();
  if (!list.length) return [empty('No turns in this period', 'Use Oko, or pick a longer period. The journal keeps seven days.')];
  const usual = M.usualTimes(list); const sum = M.summary(list);
  const notDone = [sum.stopped && `${sum.stopped} stopped`, sum.failed && `${sum.failed} failed`, sum.unknown && `${sum.unknown} without an end`].filter(Boolean).join(', ');
  const tiles = h('div', { class: 'tiles' },
    tile('Turns', String(sum.turns), notDone || 'All completed'),
    tile('First word', M.seconds(sum.firstWord), `Median · 90% within ${M.seconds(sum.firstWord90)}`),
    tile('Whole turn', M.seconds(sum.total), `Median · 90% within ${M.seconds(sum.total90)}`),
    tile('API-equivalent cost', M.dollars(sum.cost), `${M.dollars(sum.costPerTurn)} a turn, median`),
    tile('Input read from cache', M.percent(sum.cachedShare), 'Cached input costs 5% of fresh'));

  // Most serious first: failures, then missing evidence, then slowness by how far over usual, then waits and cost.
  const SEVERITY = { bad: 5, evidence: 4, slow: 3, wait: 2, cost: 1 };
  const ranked = list.map(t => ({ t, c: M.chips(t, usual) })).filter(x => x.c.some(c => SEVERITY[c.tone]))
    .map(x => ({ ...x, score: Math.max(...x.c.map(c => SEVERITY[c.tone] ?? 0)) * 1e6 + (x.t.totalMS ?? 0) }))
    .sort((a, b) => b.score - a.score).slice(0, 6);
  const worth = card('Worth a look', 'Turns that stand out, and why. A stage counts as slow at more than twice its usual time, and at least 0.5 s longer. Usual means the median for the same kind of turn on the same build.', null,
    ranked.length ? h('ul', { class: 'worth' }, ranked.map(({ t, c }) => h('li', {}, h('a', { href: `#/turn/${t.id}` },
      h('span', { class: 'worth__title' }, h('span', { class: question(t) ? '' : 'faint' }, titleOf(t)), h('span', { class: 'worth__meta' }, `${when(t.at)} · ${M.seconds(t.totalMS)}`)),
      h('span', { class: 'chips' }, c.slice(0, 3).map(chip)))))) : h('p', { class: 'desc' }, 'Nothing stands out in this period.'));

  const xKey = state.x === 'total' ? 'totalMS' : 'firstWordMS'; const xLabel = state.x === 'total' ? 'Whole turn' : 'First word';
  const points = list.filter(t => t[xKey] != null && M.turnCost(t).dollars != null).map(t => ({ id: t.id, x: t[xKey], y: M.turnCost(t).dollars, outcome: t.outcome,
    title: titleOf(t), short: question(t) ? shorten(question(t)) : when(t.at), chips: M.chips(t, usual).map(c => c.text) }));
  const labelled = [...new Map([...points].sort((a, b) => b.x - a.x).slice(0, 3).concat([...points].sort((a, b) => b.y - a.y).slice(0, 2)).map(p => [p.id, p])).values()];
  const every = card('Every turn', 'Time across, API-equivalent cost up. The slowest and costliest are named; open any dot.',
    seg('Time', [['total', 'Whole turn'], ['first', 'First word']], state.x, v => { state.x = v; render(); }),
    h('ul', { class: 'legend' }, h('li', {}, h('span', { class: 'shape shape--dot' }), 'Completed'), h('li', {}, h('span', { class: 'shape shape--ring' }), 'Stopped'), points.some(p => p.outcome === 'failed') ? h('li', {}, h('span', { class: 'shape shape--x' }, '×'), 'Failed') : null),
    responsive(w => scatter(points, { width: w, xLabel, labelled, onOpen: id => { location.hash = `#/turn/${id}`; } })));

  const comp = M.composition(list);
  const seen = new Set(Object.values(comp).flatMap(k => k.parts.map(p => GROUP_OF[p.key])));
  const time = card('Where the time goes', 'The median of each stage, from key release to the end of the answer. Medians of parts don’t add up to the median turn.', null,
    legend(GROUPS.filter(g => seen.has(g.id))),
    h('div', { class: 'bars' }, Object.entries(comp).map(([kind, v]) => h('div', { class: 'bars__row' },
      h('div', { class: 'bars__label' }, M.KIND_LABEL[kind], h('span', {}, `${v.n} turns`)),
      segmentedBar(v.parts.map(p => ({ value: p.ms, label: PART_LABEL[p.key], group: GROUP_OF[p.key] })), { title: M.KIND_LABEL[kind] })))));

  const sp = M.spend(list);
  const money = card('Where the cost goes', 'API-equivalent, at the study’s made-up prices. Oko’s requests count against your ChatGPT plan, not an API bill.', null,
    h('div', { class: 'split' },
      h('div', {}, h('h3', {}, 'By token type'), barList([{ label: 'Fresh input', value: sp.money.fresh }, { label: 'Cached input', value: sp.money.cached },
        { label: 'Cache writes', value: sp.money.cacheWrite }, { label: 'Output', value: sp.money.output }], M.dollars)),
      h('div', {}, h('h3', {}, 'What requests carried'), barList([{ label: 'Screenshots', value: sp.made.screenshots }, { label: 'Instructions', value: sp.made.instructions },
        { label: 'Conversation', value: sp.made.history }, { label: 'Command output', value: sp.made.commandOutput }], M.bytes))));

  const days = M.daily(list);
  const marker = [{ at: BUILDS[1].at, label: BUILDS[1].name.split(' · ')[0] }];
  const byDay = card('By day', 'Daily medians. A line marks the day a new build was installed.', null,
    days.length < 2 ? h('p', { class: 'desc' }, 'Pick 7 days to see a trend.') : h('div', { class: 'split' },
      h('div', {}, h('h3', {}, 'First word'), responsive(w => trend(days.map(d => ({ ...d, v: d.firstWord })), { width: w, format: (v, axis) => axis ? `${(v / 1_000).toFixed(v < 10_000 ? 1 : 0)} s` : M.seconds(v), markers: marker, label: 'First word' }))),
      h('div', {}, h('h3', {}, 'Cost per turn'), responsive(w => trend(days.map(d => ({ ...d, v: d.cost })), { width: w, format: v => M.dollars(v), markers: marker, label: 'Cost per turn' })))));

  return [tiles, worth, every, time, money, byDay];
}
const shorten = text => text.length > 26 ? `${text.slice(0, 25).trimEnd()}…` : text;

// ---------- turns ----------
const FILTERS = [
  ['all', 'All', () => true], ['slow', 'Slow', (t, c) => c.some(x => x.tone === 'slow')], ['expensive', 'Expensive', (t, c, cut) => (M.turnCost(t).dollars ?? 0) >= cut],
  ['problems', 'Stopped or failed', t => t.outcome !== 'completed'], ['commands', 'Commands', t => t.commands.length > 0],
  ['search', 'Web search', t => t.calls.some(c => c.searches.length)], ['evidence', 'Missing evidence', t => t.evidence.missing.length > 0],
];
const SORTS = { at: t => t.at, firstWord: t => t.firstWordMS, total: t => t.totalMS, calls: t => t.calls.length, tokens: t => M.tokens(t).input, cost: t => M.turnCost(t).dollars };

function turnsScreen() {
  const list = scoped(); const usual = M.usualTimes(list);
  const cut = 2 * (M.median(list.map(t => M.turnCost(t).dollars)) ?? 0);
  const withChips = list.map(t => ({ t, c: M.chips(t, usual) }));
  const counts = Object.fromEntries(FILTERS.map(([id, , f]) => [id, withChips.filter(x => f(x.t, x.c, cut)).length]));
  const active = FILTERS.find(f => f[0] === state.filter)[2];
  const q = state.query.trim().toLowerCase();
  let rows = withChips.filter(x => active(x.t, x.c, cut) && (!q || (question(x.t) ?? '').toLowerCase().includes(q)));
  const key = SORTS[state.sort.key]; rows = rows.sort((a, b) => ((key(a.t) ?? -Infinity) - (key(b.t) ?? -Infinity)) * state.sort.dir);

  const search = h('input', { class: 'search', type: 'search', placeholder: 'Search questions from the last 24 hours', value: state.query, 'aria-label': 'Search questions',
    oninput: e => { state.query = e.target.value; const pos = e.target.selectionStart; render(); const el = document.querySelector('.search'); el.focus(); el.setSelectionRange(pos, pos); } });
  const tools = h('div', { class: 'toolbar' }, search, h('div', { class: 'filter-chips', role: 'group', 'aria-label': 'Show' },
    FILTERS.map(([id, label]) => h('button', { type: 'button', class: 'fchip', 'data-focus': `filter:${id}`, 'aria-pressed': String(state.filter === id), onclick: () => { state.filter = id; render(); } }, label, h('span', { class: 'n' }, counts[id])))));
  if (!list.length) return [tools, empty('No turns in this period', 'Use Oko, or pick a longer period. The journal keeps seven days.')];

  const th = (k, label, cls = '') => {
    const on = state.sort.key === k;
    return h('th', { class: cls, scope: 'col', 'aria-sort': on ? (state.sort.dir < 0 ? 'descending' : 'ascending') : null },
      k ? h('button', { type: 'button', class: `sort${on ? ' is-on' : ''}`, 'data-focus': `sort:${k}`, onclick: () => { state.sort = { key: k, dir: on ? -state.sort.dir : -1 }; render(); } }, label, h('span', { class: 'sort__arrow', 'aria-hidden': 'true' }, on ? (state.sort.dir < 0 ? '↓' : '↑') : '')) : label);
  };
  const table = h('table', { class: 'turns' },
    h('thead', {}, h('tr', {}, th('at', 'Turn'), th('firstWord', 'First word', 'num'), th('total', 'Whole turn', 'num'), th('calls', 'Steps', 'num hide-s'),
      th('tokens', 'Input', 'num hide-s'), th('cost', 'Cost', 'num'), th(null, 'Outcome', 'hide-xs'))),
    h('tbody', {}, rows.map(({ t, c }) => {
      const tk = M.tokens(t); const cost = M.turnCost(t);
      const tr = h('tr', { onclick: e => { if (!e.target.closest('a')) location.hash = `#/turn/${t.id}`; } },
        h('td', { class: 'turn-cell' }, h('a', { href: `#/turn/${t.id}`, class: question(t) ? 'q' : 'q faint' }, question(t) ?? (state.hideText ? 'Text hidden' : 'Text expired')),
          h('span', { class: 'meta' }, `${shape(t)} · ${when(t.at)}`), c.length ? h('span', { class: 'chips' }, c.slice(0, 2).map(chip), c.length > 2 ? h('span', { class: 'chip chip--more' }, `+${c.length - 2}`) : null) : null),
        h('td', { class: 'num' }, M.seconds(t.firstWordMS)), h('td', { class: 'num' }, M.seconds(t.totalMS)),
        h('td', { class: 'num hide-s' }, `${t.calls.length} ${t.calls.length === 1 ? 'call' : 'calls'}`, t.commands.length ? h('span', { class: 'sub' }, `${t.commands.length} cmd`) : null),
        h('td', { class: 'num hide-s' }, tk.known ? M.count(tk.input) : '—', h('span', { class: 'sub' }, tk.known ? `${M.percent(tk.cached / tk.input)} cached` : 'unknown')),
        h('td', { class: 'num' }, cost.dollars == null ? '—' : `${cost.partial ? '≥ ' : ''}${M.dollars(cost.dollars)}`),
        h('td', { class: 'hide-xs' }, outcome(t)));
      return tr;
    })));
  return [tools, h('div', { class: 'card card--flush' }, rows.length ? table : empty('No turns match', 'Clear the search or pick another filter.'))];
}

// ---------- turn ----------
const EXPLAIN = {
  you: () => 'You were holding the key and speaking. This is your time and never counts as slowness.',
  transcribe: () => 'Transcription was finishing after you released the key.',
  capture: () => 'Oko captured the window you were looking at.',
  encode: () => 'Oko turned the capture into a JPEG of at most 1280 pixels.',
  assemble: () => 'Oko built the request: instructions, the conversation and the new question.',
  connect: () => 'Oko was opening a connection to OpenAI. A reused connection takes almost nothing.',
  upload: (t, s) => { const c = t.calls[s.call]; return `Oko handed ${M.bytes(M.sentBytes(c))} to the transport. Request bytes may still be in transit when the local send returns.`; },
  accept: () => 'Time from local send completion until Oko observed response.created. It can include network delivery and provider processing.',
  think: () => 'The model was reading the request and thinking. A long request or long command output makes this longer.',
  search: (t, s) => `OpenAI was searching the web${s.query ? ` for “${s.query}”` : ''}. Oko sees when the search starts and ends, not its results.`,
  write: (t, s) => s.command ? 'The model was writing the command it wanted to run.' : 'The model was writing the answer. The first word appeared when this began.',
  consent: () => 'Oko was waiting for you to allow access. This is your time, not Oko’s.',
  run: (t, s) => state.hideText ? 'The command ran on the Mac.' : `The command ran on the Mac: ${t.commands[s.command].command}`,
  action: (t, s) => `Oko opened ${s.action.target}.`,
  speechPrep: () => 'Oko was preparing speech while the answer was still being written.',
  speech: () => 'Oko was speaking the answer.',
  retry: () => 'The request couldn’t reach OpenAI. Oko retried three times before giving up.',
  open: () => 'This call started, but no end was recorded. The app quit before the turn finished.',
  gap: () => 'No event explains this time. If it keeps happening, the code path needs an event.',
};

function turnScreen(id) {
  const t = TURNS.find(x => x.id === id);
  if (!t) return [empty('Turn not found', 'It may have been removed by retention. The journal keeps seven days.')];
  const list = scoped(); const i = list.indexOf(t); const usual = usualFor(t); const base = usual[M.shapeOf(t)] ?? {};
  // A part of a model call is compared with the same call in similar turns; anything else with the whole turn's stage.
  const usualCalls = M.usualCallTimes(TURNS.filter(x => x.source === t.source && x.at >= NOW - 7 * DAY));
  const usualOf = sg => { const key = M.STAGES[sg.stage].stage ?? sg.stage; if (key === 'gap' || key === 'you') return null;
    return (sg.call != null ? usualCalls[`${M.shapeOf(t)}#${t.calls[sg.call].index}`]?.[key] : base[key]) ?? null; };
  // Search queries are captured text: hidden with the rest, and gone once the text expires.
  const segs = M.segments(t).map(x => x.query && (state.hideText || t.text.expired) ? { ...x, query: null } : x);
  const cost = M.turnCost(t); const tk = M.tokens(t);
  const from = state.from === 'release' && t.voice ? t.voice.keyUpMS : 0;
  const to = t.totalMS ?? Math.max(...segs.map(x => x.end));
  const nav = h('div', { class: 'crumbs' }, h('a', { href: '#/turns', class: 'back' }, svgIcon('chevron', 'flip'), 'Turns'),
    h('div', { class: 'crumbs__step' },
      h('a', { class: `step-btn${i > 0 ? '' : ' is-off'}`, href: i > 0 ? `#/turn/${list[i - 1].id}` : null, 'aria-label': 'Newer turn' }, svgIcon('chevron', 'flip')),
      h('a', { class: `step-btn${i >= 0 && i < list.length - 1 ? '' : ' is-off'}`, href: i >= 0 && i < list.length - 1 ? `#/turn/${list[i + 1].id}` : null, 'aria-label': 'Older turn' }, svgIcon('chevron'))));
  const copy = h('button', { class: 'copy', type: 'button', 'aria-label': 'Copy turn ID', onclick: async e => {
    const b = e.currentTarget; try { await navigator.clipboard.writeText(t.id); b.classList.add('is-done'); b.replaceChildren(svgIcon('check'), 'Copied'); }
    catch { b.classList.add('is-failed'); } setTimeout(() => { b.classList.remove('is-done', 'is-failed'); b.replaceChildren(svgIcon('copy'), t.id); }, 1_500); } }, svgIcon('copy'), t.id);
  const ans = state.hideText ? 'Text hidden' : t.text.expired ? null : t.text.answer;
  const head = h('div', { class: 'turn-head' },
    h('p', { class: 'turn-head__meta' }, `${shape(t)} · ${when(t.at)} · ${t.model}, ${t.effort} · ${BUILDS.find(b => b.id === t.build).name}`, copy),
    h('h1', { class: question(t) ? '' : 'faint' }, question(t) ?? (state.hideText ? 'Text hidden' : 'Text expired after 24 hours')),
    ans ? h('p', { class: `answer${state.showAnswer ? ' is-open' : ''}` }, ans) : null,
    ans && ans.length > 140 ? h('button', { class: 'link', type: 'button', 'data-focus': 'answer', onclick: () => { state.showAnswer = !state.showAnswer; render(); } }, state.showAnswer ? 'Show less' : 'Show the whole answer') : null,
    h('div', { class: 'turn-head__status' }, outcome(t), t.stopReason ? h('span', { class: 'faint' }, t.stopReason) : null, t.failure ? h('span', { class: 'faint' }, t.failure) : null));
  const tiles = h('div', { class: 'tiles' },
    tile('First word', M.seconds(t.firstWordMS), base.n ? `Usual ${M.seconds(M.median(TURNS.filter(x => M.shapeOf(x) === M.shapeOf(t) && x.outcome === 'completed' && x.source === t.source).map(x => x.firstWordMS)))}` : null),
    tile('Whole turn', t.totalMS == null ? 'Unknown' : M.seconds(t.totalMS), t.voice ? `You spoke for ${M.seconds(t.voice.keyUpMS)}` : 'Typed'),
    tile('Steps', `${t.calls.length} ${t.calls.length === 1 ? 'call' : 'calls'}`, [t.commands.length && `${t.commands.length} ${t.commands.length === 1 ? 'command' : 'commands'}`, t.calls.reduce((a, c) => a + c.searches.length, 0) && 'web search'].filter(Boolean).join(' · ') || 'No tools'),
    tile('Input tokens', tk.known ? M.count(tk.input) : tk.input ? `≥ ${M.count(tk.input)}` : 'Unknown', tk.input ? `${M.percent(tk.cached / tk.input)} from cache · ${M.count(tk.output)} out` : null),
    tile('API-equivalent cost', cost.dollars == null ? 'Unknown' : `${cost.partial ? '≥ ' : ''}${M.dollars(cost.dollars)}`, cost.partial ? 'A call reported no tokens' : `At study prices for ${t.model}`));
  const chips = M.chips(t, usual);

  const groups = new Set(segs.map(x => M.STAGES[x.stage].group));
  const marks = [t.firstWordMS != null && { at: t.firstWordMS, label: `First word ${M.seconds(t.firstWordMS - from)}` }].filter(Boolean);
  const picked = state.selected && state.selected.turn === t.id ? state.selected.seg : null;
  const detail = picked && segs.find(x => x.lane === picked.lane && x.start === picked.start && x.stage === picked.stage); // this render's copy
  const tl = card('Timeline', t.voice ? 'From the moment you pressed the key. Lighter parts overlap other work.' : 'From the moment you sent it. Lighter parts overlap other work.',
    t.voice ? seg('Start', [['start', 'Key down'], ['release', 'Key release']], state.from, v => { state.from = v; render(); }) : null,
    legend([...GROUPS.filter(g => groups.has(g.id)), ...(groups.has('you') ? [{ id: 'you', label: 'You speaking' }] : []), ...(groups.has('gap') ? [{ id: 'gap', label: 'Unaccounted' }] : []),
      ...(groups.has('bad') ? [{ id: 'bad', label: 'Retrying' }] : []), ...(groups.has('unknown') ? [{ id: 'unknown', label: 'No end recorded' }] : [])]),
    timeline(segs, { from, to, marks, selected: detail, usualOf,
      onSelect: sg => { state.selected = { turn: t.id, seg: sg }; render(); } }),
    detail ? segDetail(t, detail, usualOf(detail)) : h('p', { class: 'hint' }, 'Select any part for what happened and how it compares.'));

  return [nav, head, tiles, chips.length ? h('div', { class: 'chips chips--lead' }, chips.map(chip)) : null, tl, steps(t), transcript(t), evidence(t)];
}

function segDetail(t, sg, u) {
  const st = M.STAGES[sg.stage]; const dur = sg.end - sg.start;
  const label = sg.command ? 'Writing the command' : st.label;
  return h('div', { class: 'seg-detail', 'aria-live': 'polite' },
    h('div', { class: 'seg-detail__head' }, h('span', { class: 'swatch', 'data-g': st.group }), h('strong', {}, `${sg.lane} · ${label}`),
      h('button', { class: 'icon-btn', type: 'button', 'aria-label': 'Close details', onclick: () => { state.selected = null; render(); } }, svgIcon('close'))),
    h('dl', { class: 'facts' },
      h('div', {}, h('dt', {}, 'Took'), h('dd', {}, M.seconds(dur))),
      h('div', {}, h('dt', {}, 'From'), h('dd', {}, `${M.seconds(sg.start)} → ${M.seconds(sg.end)}`)),
      u != null ? h('div', {}, h('dt', {}, 'Usual'), h('dd', {}, M.seconds(u), dur > 2 * u && dur - u >= 500 ? h('span', { class: 'delta delta--bad' }, `${(dur / u).toFixed(1)}×`) : null)) : null),
    h('p', {}, EXPLAIN[sg.stage](t, sg)));
}

function steps(t) {
  const usualCalls = M.usualCallTimes(TURNS.filter(x => x.source === t.source && x.at >= NOW - 7 * DAY));
  return card('Model calls', 'One card per request to OpenAI: what it carried, what it cost and how each part compared with usual.', null,
    h('div', { class: 'calls' }, t.calls.map(c => {
      const segs = M.segments(t).filter(x => x.lane === `Model call ${c.index}`);
      const cost = M.callCost(c, t.model);
      const returned = c.finishedMS == null ? 'No end recorded' : c.createdMS == null ? 'Failed to reach OpenAI' : c.returned === 'command' ? 'Asked to run a command' : c.searches.length ? 'Searched the web, then answered' : 'Answered';
      const mine = M.callTimes(t, c); const base = usualCalls[`${M.shapeOf(t)}#${c.index}`] ?? {};
      const parts = ['upload', 'accept', 'think', 'search', 'write'].filter(k => mine[k]).map(k => ({ k, ms: mine[k] }));
      return h('article', { class: 'call' },
        h('header', { class: 'call__head' }, h('h3', {}, `Model call ${c.index}`), h('span', { class: 'faint' }, returned),
          h('span', { class: 'call__time' }, c.finishedMS == null ? '—' : M.seconds(c.finishedMS))),
        segmentedBar(segs.filter(x => x.stage !== 'gap').map(x => ({ value: x.end - x.start, label: x.command ? 'Writing the command' : M.STAGES[x.stage].label, group: M.STAGES[x.stage].group })), { title: `Model call ${c.index}` }),
        h('div', { class: 'call__grid' },
          h('div', {}, h('h4', {}, `Sent ${M.bytes(M.sentBytes(c))}`), barList([{ label: 'Screenshots', value: c.sent.screenshots }, { label: 'Instructions', value: c.sent.instructions },
            { label: 'Conversation', value: c.sent.history }, { label: 'Command output', value: c.sent.commandOutput }].filter(x => x.value), M.bytes),
            h('p', { class: 'fine' }, `${c.images} ${c.images === 1 ? 'image' : 'images'} · ${c.transport === 'socket' ? 'socket' : 'HTTP'}, ${c.reused ? 'reused connection' : 'new connection'}${c.retries ? ` · ${c.retries} retries` : ''}`),
            c.socketTiming ? h('div', {},
              h('p', { class: 'fine' }, `WebSocket offsets · local send +${M.seconds(c.sentMS)} · first frame +${M.seconds(c.socketTiming.metadataMS)} · provider metadata +${M.seconds(c.socketTiming.metadataMS)} · response.created +${M.seconds(c.createdMS)}`),
              h('p', { class: 'fine' }, `Provider durations · pre-inference ${M.seconds(c.socketTiming.preInferenceMS)} · total ${M.seconds(c.socketTiming.totalMS)}`)) : null),
          h('div', {}, h('h4', {}, c.tokens ? `Tokens · ${M.dollars(cost)}` : 'Tokens'), c.tokens ? h('table', { class: 'mini' }, h('tbody', {},
            row('Fresh input', M.count(c.tokens.input - c.tokens.cached - c.tokens.cacheWrite)), row('Read from cache', M.count(c.tokens.cached)),
            row('Written to cache', M.count(c.tokens.cacheWrite)), row('Output', M.count(c.tokens.output), `${M.count(c.tokens.reasoning)} reasoning`))) : h('p', { class: 'fine' }, 'Not reported: the call has no end.')),
          h('div', {}, h('h4', {}, 'Against usual'), parts.length ? h('table', { class: 'mini' }, h('tbody', {}, parts.map(p => {
            const u = base[p.k]; const slow = u != null && p.ms > 2 * u && p.ms - u >= 500;
            return h('tr', {}, h('th', { scope: 'row' }, h('span', { class: 'swatch', 'data-g': GROUP_OF[p.k] }), PART_LABEL[p.k]), h('td', { class: 'num' }, M.seconds(p.ms)),
              h('td', { class: 'num faint' }, u == null ? '—' : M.seconds(u)), h('td', { class: 'num' }, slow ? h('span', { class: 'delta delta--bad' }, `${(p.ms / u).toFixed(1)}×`) : ''));
          }))) : h('p', { class: 'fine' }, 'No parts recorded.'), h('p', { class: 'fine' }, `Usual: the median for call ${c.index} of the same kind of turn on the same build${base.n ? `, from ${base.n} turns` : ''}.`))));
    })));
}
const row = (label, value, sub) => h('tr', {}, h('th', { scope: 'row' }, label), h('td', { class: 'num' }, value, sub ? h('span', { class: 'sub' }, sub) : null));

function transcript(t) {
  const hidden = state.hideText; const gone = t.text.expired;
  const text = (s, fallback = 'Text expired') => hidden ? 'Text hidden' : gone ? fallback : s;
  const items = [];
  const item = (ico, who, body, extra) => h('li', { class: 'tx' }, svgIcon(ico, 'tx__ico'), h('div', {}, h('span', { class: 'tx__who' }, who), body, extra));
  items.push(item(t.mode === 'voice' ? 'mic' : 'compose', t.mode === 'voice' ? 'You said' : 'You typed', h('p', { class: hidden || gone ? 'faint' : '' }, text(t.text.question))));
  items.push(item('screenshot', 'Screenshot', h('p', { class: 'fine' }, `${t.calls[0].images > 1 ? `${t.calls[0].images} screenshots` : '1280 × 800 JPEG'}, ${M.bytes(t.calls[0].sent.screenshots)}. The image itself is never kept.`)));
  for (const c of t.calls) {
    for (const s2 of c.searches) items.push(item('search', 'Searched the web', h('p', { class: hidden || gone ? 'faint' : '' }, text(`“${s2.query}”`)), h('p', { class: 'fine' }, `${M.seconds(s2.endMS - s2.startMS)} · results stay with OpenAI`)));
    if (c.text) items.push(item('thinking', `Model call ${c.index}`, h('p', { class: hidden || gone ? 'faint' : '' }, text(c.text))));
    const cmd = t.commands.find(x => x.callIndex === c.index);
    if (cmd) {
      if (cmd.consent) items.push(item('lock', 'Asked for access', h('p', {}, `You allowed it after ${M.seconds(cmd.consent.answeredMS - cmd.consent.askedMS)}.`)));
      items.push(item('terminal', 'Ran a command', h('pre', { class: `code${hidden || gone ? ' faint' : ''}` }, text(cmd.command)),
        h('details', { class: 'out' }, h('summary', {}, `Exit ${cmd.exitCode} · ${M.bytes(cmd.outputBytes)} of output · ${M.seconds(cmd.endMS - cmd.startMS)}${cmd.cut ? ' · cut to 32 KB' : ''}`),
          h('pre', { class: `code${hidden || gone ? ' faint' : ''}` }, text(cmd.output)))));
    }
  }
  if (t.answer) items.push(item('speak', t.outcome === 'stopped' ? 'Answered, until you stopped it' : 'Answered', h('p', { class: hidden || gone ? 'faint' : '' }, text(t.text.answer))));
  for (const a of t.actions) items.push(item('window', 'On the Mac', h('p', {}, `Opened ${a.target}`), h('span', { class: 'status status--ok' }, svgIcon('check'), 'Done')));
  if (t.outcome === 'failed') items.push(item('close', 'Failed', h('p', {}, t.failure)));
  if (t.outcome === 'unknown') items.push(item('question', 'Nothing after this', h('p', { class: 'fine' }, 'The app quit during model call 1. See the evidence below.')));
  return card('What happened', gone && !hidden ? 'The words expired after 24 hours. Times, sizes and counts stay for seven days.' : 'In order, as Oko recorded it.', null, h('ol', { class: 'txs' }, items));
}

function evidence(t) {
  const missing = new Map(t.evidence.missing.map(m => [m.event, m.cause]));
  const ok = t.evidence.expected.filter(e => !missing.has(e)).length;
  const raw = t.calls.filter(c => c.finishedMS != null).map(c => JSON.stringify({ event: 'harnessModelCall', details: { durationMS: c.finishedMS, modelCall: {
    index: c.index, connectedMS: c.connectMS, sentMS: c.sentMS, createdMS: c.createdMS, firstTextMS: c.firstTextMS, finishedMS: c.finishedMS, images: c.images,
    requestBytes: M.sentBytes(c), tokens: c.tokens } } }));
  // Missing events lead and stay open; the recorded ones fold away, since a complete turn needs no reading.
  const item = e => h('li', { class: missing.has(e) ? 'is-missing' : '' }, svgIcon(missing.has(e) ? 'close' : 'check'), h('code', {}, e),
    missing.has(e) ? h('span', {}, CAUSES[missing.get(e)]) : null);
  return card('Evidence', missing.size ? `${missing.size} of ${t.evidence.expected.length} expected events are missing.` : `All ${t.evidence.expected.length} expected events were recorded.`, null,
    missing.size ? h('ul', { class: 'ev ev--missing' }, [...missing.keys()].map(item)) : null,
    h('details', { class: 'raw' }, h('summary', {}, `Show the ${ok} recorded events`), h('ul', { class: 'ev' }, t.evidence.expected.filter(e => !missing.has(e)).map(item))),
    h('details', { class: 'raw' }, h('summary', {}, 'Raw events'), h('pre', { class: 'code' }, raw.join('\n') || 'No terminal events.')),
    h('p', { class: 'fine' }, `Writer health at the time: 0 dropped records${t.outcome === 'unknown' ? '. The launch ended without a clean stop' : ''}.`));
}

// ---------- render ----------
function render() {
  hideTip();
  const [, route = '', id] = location.hash.split('/');
  const name = route === 'turns' ? 'turns' : route === 'turn' ? 'turn' : 'overview';
  const body = name === 'turns' ? turnsScreen() : name === 'turn' ? turnScreen(id) : overview();
  const scrollY = window.scrollY;
  const focused = document.activeElement?.dataset?.focus; // the redraw replaces every node, so keyboard focus is carried over by key
  app.replaceChildren(header(name), h('main', { class: `main main--${name}` }, liveStrip(), ...body.filter(Boolean)), studyDock());
  if (render.last === location.hash) window.scrollTo(0, scrollY); else { window.scrollTo(0, 0); state.showAnswer = false; }
  if (focused) document.querySelector(`[data-focus="${CSS.escape(focused)}"]`)?.focus({ preventScroll: true });
  render.last = location.hash;
  document.title = name === 'turn' ? 'Turn · Oko observability' : name === 'turns' ? 'Turns · Oko observability' : 'Oko observability';
}

try { const saved = localStorage.getItem('oko-observability-theme'); setTheme(saved ?? 'light'); } catch { setTheme('light'); }
window.addEventListener('hashchange', () => { state.selected = null; render(); });
render();
