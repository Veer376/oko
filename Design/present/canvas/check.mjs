// Checks the canvas spec's moving parts from the command line:
//   node Design/present/canvas/check.mjs                  parser fixture + every example in the eval's format files
//   node Design/present/canvas/check.mjs <answer.json>…   also lists off-spec statements in recorded answers
//   node Design/present/canvas/check.mjs --prompt <file>:<format>   checks an assembled prompt's examples (run.py prepare)
// Exits non-zero when the fixture or an example fails.
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseStatement, parsePartialStatement, parseBlock, okoBlocks, check, validate } from './spec.js';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..', '..');
const spec = JSON.parse(readFileSync(join(here, 'spec.json'), 'utf8'));
let failures = 0;
function validateBlockActions(actions, format) {
  const seen = new Set();
  const out = [];
  for (const action of actions) {
    const str = (k) => { const a = action.args.find((x) => x.name === k); return a?.value?.type === 'string' ? a.value.value : null; };
    const key = str('on') && str('id') ? `${str('on')}|${action.name}|${str('id')}` : null;
    const isUpdate = !!(key && seen.has(key));
    const res = validate(action, spec, format, { isUpdate });
    if (key && !res.skip) seen.add(key);
    out.push({ action, res });
  }
  return out;
}

// 1. The parser reads every fixture statement the way OkoActionParser does.
const tag = (v) => ({ [v.type]: v.value });
const fixture = JSON.parse(readFileSync(join(here, 'fixtures', 'statements.json'), 'utf8'));
for (const c of fixture.cases) {
  const r = parseStatement(c.raw);
  const got = r.error ? { error: r.error } : { expect: { name: r.action.name, arguments: r.action.args.map((a) => ({ name: a.name, value: tag(a.value) })) } };
  const want = c.error ? { error: c.error } : { expect: c.expect };
  if (JSON.stringify(got) !== JSON.stringify(want)) {
    failures++;
    console.log(`✗ fixture ${JSON.stringify(c.raw)}\n    want ${JSON.stringify(want)}\n    got  ${JSON.stringify(got)}`);
  }
}
const partialCases = fixture.partialCases || [];
for (const c of partialCases) {
  const r = parsePartialStatement(c.raw);
  const got = r.partial
    ? { name: r.partial.name, incompleteArg: r.partial.incompleteArg, arguments: r.partial.args.map((a) => ({ name: a.name, value: tag(a.value) })) }
    : null;
  if (JSON.stringify(got) !== JSON.stringify(c.expect)) {
    failures++;
    console.log(`✗ partial fixture ${JSON.stringify(c.raw)}\n    want ${JSON.stringify(c.expect)}\n    got  ${JSON.stringify(got)}`);
  }
}
console.log(`parser fixture: ${fixture.cases.length} cases, ${partialCases.length} partial cases`);

// 2. Every example in the format files parses and uses only what the spec allows.
const formatsDir = join(root, 'evals', 'visual-formats', 'formats');
for (const file of existsSync(formatsDir) ? readdirSync(formatsDir).filter((f) => f.endsWith('.md')) : []) {
  // A patch file's examples belong to the format that swaps it in; the base file is canvas.
  const format = Object.entries(spec.formats).find(([, f]) => [f.patch].flat().includes(file))?.[0] || 'canvas';
  let count = 0;
  // The <!-- swap:… --> markers only mark what a patch file swaps; the assembled prompt drops them.
  const text = readFileSync(join(formatsDir, file), 'utf8').replace(/^<!-- \/?swap:[\w-]+ -->\n/gm, '');
  for (const body of okoBlocks(text)) {
    const parsed = parseBlock(body);
    if (parsed.error) { failures++; console.log(`✗ ${file}: block doesn't parse: ${parsed.error.reason} (line ${parsed.error.line})`); continue; }
    for (const { action, res } of validateBlockActions(parsed.actions, format)) {
      count++;
      for (const issue of res.issues) { failures++; console.log(`✗ ${file}: ${action.name}(): ${issue.message}`); }
    }
  }
  console.log(`${file}: ${count} example statements`);
}

// 2b. The canvas skill's examples are html-format answers too; the model copies them, so they must pass.
const skillFile = join(root, 'Resources', 'Skills', 'canvas', 'SKILL.md');
if (existsSync(skillFile)) {
  let count = 0;
  for (const body of okoBlocks(readFileSync(skillFile, 'utf8'))) {
    const parsed = parseBlock(body);
    if (parsed.error) { failures++; console.log(`✗ canvas skill: block doesn't parse: ${parsed.error.reason} (line ${parsed.error.line})`); continue; }
    for (const { action, res } of validateBlockActions(parsed.actions, 'html')) {
      count++;
      for (const issue of res.issues) { failures++; console.log(`✗ canvas skill: ${action.name}(): ${issue.message}`); }
    }
  }
  console.log(`canvas skill: ${count} example statements`);
}

// 3. Assembled prompts, and off-spec statements in recorded answers.
const argv = process.argv.slice(2);
const answers = [];
for (let i = 0; i < argv.length; i++) {
  if (argv[i] !== '--prompt') { answers.push(argv[i]); continue; }
  const [file, format = 'canvas'] = argv[++i].split(/:(?=[\w-]+$)/);
  let count = 0;
  for (const body of okoBlocks(readFileSync(file, 'utf8'))) {
    const parsed = parseBlock(body);
    if (parsed.error) { failures++; console.log(`✗ ${file}: block doesn't parse: ${parsed.error.reason} (line ${parsed.error.line})`); continue; }
    for (const { action, res } of validateBlockActions(parsed.actions, format)) {
      count++;
      for (const issue of res.issues) { failures++; console.log(`✗ ${file}: ${action.name}(): ${issue.message}`); }
    }
  }
  console.log(`${file}: ${count} example statements (${format})`);
}
for (const path of answers) {
  const answer = JSON.parse(readFileSync(path, 'utf8'));
  for (const e of answer.events || []) {
    if (e.type !== 'statement') continue;
    const r = check(e.raw, spec, answer.format);
    for (const issue of r.issues) console.log(`${path}: ${e.raw.split('\n')[0].slice(0, 60)} → ${issue.level}: ${issue.message}`);
  }
}

if (failures) { console.log(`\n${failures} problem(s)`); process.exit(1); }
console.log('\nall good');
