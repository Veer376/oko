// Extracts all html() + add() chunk sequences from one or more visual-formats run directories as JSON.
import fs from 'node:fs';
import path from 'node:path';
import { parseStatement, parseName, validate } from '../../Design/present/canvas/spec.js';

const args = process.argv.slice(2);
const runsRoot = 'evals/visual-formats/runs';
const runDirs = args.length
  ? args
  : fs.readdirSync(runsRoot)
      .map((name) => path.join(runsRoot, name))
      .filter((p) => fs.statSync(p).isDirectory() && fs.existsSync(path.join(p, 'answers')))
      .sort();

const spec = JSON.parse(fs.readFileSync('Design/present/canvas/spec.json', 'utf8'));
const sequences = [];

for (const runDir of runDirs) {
  const answersDir = path.join(runDir, 'answers');
  if (!fs.existsSync(answersDir)) continue;
  const runName = path.basename(runDir);
  const files = fs.readdirSync(answersDir).filter((f) => f.endsWith('.json')).sort();
  for (const file of files) {
    const data = JSON.parse(fs.readFileSync(path.join(answersDir, file), 'utf8'));
    const parts = new Map();
    for (const ev of data.events || []) {
      if (ev.type !== 'statement' || !ev.raw) continue;
      const parsed = parseStatement(ev.raw);
      if (parsed.error) continue;
      const fmt = data.format || 'html';
      const v = validate(parsed.action, spec, fmt === 'mermaid' ? 'html' : fmt);
      if (v.skip || !v.call) continue;
      const { name, args: callArgs } = v.call;
      if (name === 'html') {
        const key = `${callArgs.on}.${callArgs.id}`;
        const seq = { run: runName, task: file.replace('.json', ''), key, chunks: [{ text: callArgs.text, into: null }] };
        parts.set(key, seq);
        sequences.push(seq);
      } else if (name === 'add') {
        const ref = parseName(callArgs.to);
        if (!ref) continue;
        const seq = parts.get(`${ref.canvas}.${ref.part}`);
        if (seq) {
          const into = ref.inside && ref.inside.startsWith('#') ? ref.inside.slice(1) : ref.inside;
          seq.chunks.push({ text: callArgs.text, into: into || null });
        }
      }
    }
  }
}

process.stdout.write(JSON.stringify(sequences));
