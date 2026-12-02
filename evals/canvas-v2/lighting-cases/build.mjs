// Turns the lighting cases into a run the eval viewer plays, so lighting can be judged on and off.
//
//   node evals/canvas-v2/lighting-cases/build.mjs [run name]
//   python3 evals/visual-formats/voice.py runs/<run name>        Oko's voice for every sentence
//   python3 evals/visual-formats/serve.py                        then switch "Light with the voice"
//
//   NN-name.oko            first line: the opener · blank line · the oko block's statements
//   04 has no file         it is the worked lesson in the canvas skill, read from there
//        │
//        ▼  every statement checked against spec.json
//   runs/<run name>/answers/NN-app-1.json    the events a recorded answer has: the opener as text,
//                                            then each statement at the moment a model writing
//                                            50 tokens a second would have finished it
//   runs/<run name>/run.json                 what the viewer lists
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { check, parseStatement } from '../../../Design/present/canvas/spec.js';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..', '..');
const spec = JSON.parse(readFileSync(join(root, 'Design', 'present', 'canvas', 'spec.json'), 'utf8'));
const runName = process.argv[2] ?? `${new Date().toISOString().slice(0, 10)}-lighting-cases`;

/** Measured on the format test: the first word after about 2.2 s, then about 140 characters a second. */
const FIRST_WORD_MS = 2200;
const CHARS_PER_SECOND = 140;

const CASES = {
  '01': { title: 'A table, one row a sentence', say: 'Compare these three laptops for me.', tests: ['seven rows of the same shape', 'is it clear which row the voice is on?'] },
  '02': { title: 'Eight cards, very short sentences', say: 'Which Finder shortcuts should I know?', tests: ['sentences of three to five words', 'does the light flash or keep up?'] },
  '03': { title: 'One sentence brings everything', say: 'How has my electricity bill changed?', tests: ['the first sentence brings two figures, a chart and a note', 'the next three bring only marks on the chart'] },
  '04': { title: 'A drawing the model lights itself', say: 'Teach me bubble sort.', tests: ['the model already lights the boxes with its own rules', 'a caption replaced every sentence', 'does Oko\'s light fight the model\'s?'] },
  '05': { title: 'A diagram, steps and figures together', say: 'What happens when I tap my card?', tests: ['a diagram that grows is lit only as a whole, when it first appears', 'steps are lit one by one', 'two parts arrive in one sentence'] },
};

/** One statement per entry: a line, or a call that runs on until its triple-quoted string closes. */
function statements(body) {
  const out = [];
  const lines = body.split('\n');
  for (let i = 0; i < lines.length; i++) {
    if (!lines[i].trim()) continue;
    let raw = lines[i];
    while ((raw.split('"""').length - 1) % 2 === 1 && i + 1 < lines.length) raw += `\n${lines[++i]}`;
    out.push(raw);
  }
  return out;
}

function source(id) {
  if (id === '04') {
    const skill = readFileSync(join(root, 'Resources', 'Skills', 'canvas', 'SKILL.md'), 'utf8');
    return { opener: 'Swap neighbours until sorted.', body: /```oko\n([\s\S]*?)\n```/.exec(skill)[1] };
  }
  const file = readdirSync(here).find((f) => f.startsWith(`${id}-`) && f.endsWith('.oko'));
  const text = readFileSync(join(here, file), 'utf8');
  const gap = text.indexOf('\n\n');
  return { opener: text.slice(0, gap).trim(), body: text.slice(gap + 2) };
}

const dir = join(root, 'evals', 'visual-formats', 'runs', runName);
mkdirSync(join(dir, 'answers'), { recursive: true });
const taskMeta = {};
for (const [id, meta] of Object.entries(CASES)) {
  const { opener, body } = source(id);
  let ms = FIRST_WORD_MS;
  const events = [{ ms, type: 'text', text: `${opener}\n\n` }];
  const seen = new Set();
  statements(body).forEach((raw, index) => {
    const parsed = parseStatement(raw);
    if (parsed.error) throw new Error(`Case ${id}, statement ${index + 1}: ${parsed.error.reason}\n${raw}`);
    const text = (key) => parsed.action.args.find((a) => a.name === key)?.value.value;
    const key = `${text('on')}|${parsed.action.name}|${text('id')}`;
    const result = check(raw, spec, 'html', { isUpdate: seen.has(key) });
    seen.add(key);
    for (const issue of result.issues ?? []) throw new Error(`Case ${id}, statement ${index + 1}: ${issue.message}\n${raw}`);
    ms += Math.round((raw.length / CHARS_PER_SECOND) * 1000);
    events.push({ ms, type: 'statement', raw, source: 'answer', index });
  });
  const answer = { task: id, format: 'app', repeat: 1, run: runName, model: 'hand-written', effort: '', firstTextMS: FIRST_WORD_MS,
    totalMS: ms, usage: {}, requests: [], answerText: `${opener}\n\n`, events, error: null };
  writeFileSync(join(dir, 'answers', `${id}-app-1.json`), `${JSON.stringify(answer, null, 2)}\n`);
  taskMeta[id] = { id, ...meta, screen: 'desktop', source: 'hand-written for the lighting test',
    good_answer: 'With "Light with the voice" on, is it easier to follow than with it off?' };
}
const other = readdirSync(join(root, 'evals', 'visual-formats', 'runs')).filter((n) => n !== runName).sort().reverse()
  .map((n) => { try { return JSON.parse(readFileSync(join(root, 'evals', 'visual-formats', 'runs', n, 'run.json'), 'utf8')); } catch { return null; } })
  .find((r) => r?.screens?.desktop);
writeFileSync(join(dir, 'run.json'), `${JSON.stringify({
  runName, date: runName.slice(0, 10), spec: spec.version, model: 'hand-written', effort: '',
  about: 'Five hand-written answers that push sentence lighting to its edges (evals/canvas-v2/lighting-cases). Not model output.',
  formats: ['app'], skillMode: 'with', repeats: 1, tasks: Object.keys(CASES), taskMeta,
  screens: { desktop: other.screens.desktop },
  jobs: Object.keys(CASES).map((taskId) => ({ taskId, format: 'app', baseFormat: 'html', repeat: 1 })),
}, null, 2)}\n`);
writeFileSync(join(dir, 'key.json'), `${JSON.stringify({ A: 'app' }, null, 2)}\n`);
console.log(`Wrote ${Object.keys(CASES).length} cases to ${dir}`);
