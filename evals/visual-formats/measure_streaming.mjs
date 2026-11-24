// Measures whole-statement arrival vs progressive partial rendering on tasks 19, 21, 26, 51
// from evals/visual-formats/runs/2026-11-24-all51-html-sol.
import fs from 'node:fs';
import path from 'node:path';
import { parsePartialStatement, parseStatement, safeStreamingHtmlPrefix } from '../../Design/present/canvas/spec.js';

const RUN_DIR = 'evals/visual-formats/runs/2026-11-24-all51-html-sol/answers';
const TASKS = ['19', '21', '26', '51'];
const TOKENS_PER_SEC = 50; // measured median throughput on gpt-6.2-sol
const CHARS_PER_TOKEN = 4; // conservative average for HTML/Markdown/Mermaid

function measureStatementStreaming(raw, arrivalMS, prevMS) {
  const parsed = parseStatement(raw);
  if (parsed.error) return null;
  const name = parsed.action.name;
  if (!['html', 'card', 'diagram', 'add'].includes(name)) return null;

  // Estimate streaming duration from recorded gap (capped by char-length model at 50 tok/s).
  const estStreamMS = Math.round((raw.length / CHARS_PER_TOKEN / TOKENS_PER_SEC) * 1000);
  const gapMS = prevMS !== null ? Math.max(0, arrivalMS - prevMS) : estStreamMS;
  const streamMS = Math.min(gapMS, Math.max(estStreamMS, 200));
  const startMS = arrivalMS - streamMS;

  // Simulate chunk arrival in 40-char (~10 token / 200 ms) increments.
  let firstPartialOffset = null;
  let safeUpdates = 0;
  let lastSafe = '';
  for (let pos = 40; pos < raw.length; pos += 40) {
    const slice = raw.slice(0, pos);
    const p = parsePartialStatement(slice);
    if (!p.partial) continue;
    const textArg = p.partial.args.find((a) => a.name === 'text');
    if (!textArg || textArg.value.type !== 'string') continue;
    const text = textArg.value.value;
    let safe = '';
    if (name === 'html' || name === 'add') {
      safe = safeStreamingHtmlPrefix(text);
    } else if (name === 'card') {
      safe = text.trim();
    } else if (name === 'diagram') {
      const lines = text.split('\n').filter((l) => l.trim());
      safe = lines.length >= 2 ? lines.slice(0, -1).join('\n') : '';
    }
    if (safe && safe !== lastSafe) {
      if (firstPartialOffset === null) firstPartialOffset = pos;
      lastSafe = safe;
      safeUpdates++;
    }
  }

  const firstPartialMS = firstPartialOffset !== null
    ? Math.round(startMS + (firstPartialOffset / raw.length) * streamMS)
    : arrivalMS;

  return {
    name,
    chars: raw.length,
    streamMS,
    wholeArrivalMS: arrivalMS,
    firstPartialMS,
    savedMS: Math.max(0, arrivalMS - firstPartialMS),
    safeUpdates,
  };
}

const report = [];
for (const task of TASKS) {
  const file = path.join(RUN_DIR, `${task}-html-1.json`);
  const data = JSON.parse(fs.readFileSync(file, 'utf8'));
  const statements = (data.events || []).filter((e) => e.type === 'statement' && e.raw);
  const rows = [];
  let prevMS = data.firstTextMS ?? 0;
  for (const st of statements) {
    const m = measureStatementStreaming(st.raw, st.ms, prevMS);
    if (m) rows.push(m);
    prevMS = st.ms;
  }
  const firstPart = rows[0] || null;
  const maxSaved = rows.reduce((acc, r) => Math.max(acc, r.savedMS), 0);
  const totalSaved = rows.reduce((acc, r) => acc + r.savedMS, 0);
  report.push({
    task,
    partStatements: rows.length,
    firstPartKind: firstPart?.name ?? null,
    firstPartWholeMS: firstPart?.wholeArrivalMS ?? null,
    firstPartPartialMS: firstPart?.firstPartialMS ?? null,
    firstPartSavedMS: firstPart?.savedMS ?? 0,
    maxStatementSavedMS: maxSaved,
    totalSavedMS: totalSaved,
    details: rows,
  });
}

console.log(JSON.stringify(report, null, 2));
