/** Captured text per turn, for the authenticated turn endpoints only.
 *
 * Oko keeps captured text for 24 hours in sessions/<session>/text.jsonl, one row per piece:
 *
 *   { kind: "prompt",         context: { interactionID }, text }              what was sent to the agent
 *   { kind: "transcript",     context: { interactionID }, text }              speech as transcribed (several per turn)
 *   { kind: "agentStep",      context: { interactionID }, text }              intermediate step/commentary text
 *   { kind: "webSearchQuery", context: { interactionID }, text }              web search query
 *   { kind: "toolCall",       context: { interactionID, toolCallID }, text }  JSON command line & description
 *   { kind: "toolResult",     context: { interactionID, toolCallID }, text }  JSON bounded command output & status
 *   { kind: "agentFinal",     context: { interactionID }, text }              the final answer
 *
 * The question is the first prompt, or the last transcript when no prompt was kept; the
 * answer is the last agentFinal. Nothing here is joined into the metadata endpoints.
 */
import { lstat } from 'node:fs/promises';
import { join } from 'node:path';
import type { TurnCommandText, TurnTextResult } from '../src/types.ts';
import { boundedJSONLTail } from './files.ts';
import { messageFiles } from './interaction-content.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_LINE = 70_000;
/** Longest question or answer returned for one turn. */
export const TEXT_LIMIT = 18_000;
/** Longest question returned in the list. */
export const LIST_LIMIT = 240;

const ALLOWED_KINDS = new Set(['prompt', 'transcript', 'agentFinal', 'agentStep', 'webSearchQuery', 'toolCall', 'toolResult', 'okoBlock']);
type PieceKind = 'prompt' | 'transcript' | 'agentFinal' | 'agentStep' | 'webSearchQuery' | 'toolCall' | 'toolResult' | 'okoBlock';

export interface TurnText {
  question: string | null;
  answer: string | null;
  steps: string[];
  searchQueries: string[];
  commands: TurnCommandText[];
  okoBlocks: string[];
}

interface Piece {
  kind: PieceKind;
  text: string;
  toolCallID: string | null;
  at: number;
  order: number;
}

const obj = (value: unknown): Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};

/** Parsed pieces by file, re-read only when the file's size or time changes. */
const cache = new Map<string, { size: number; mtimeMs: number; pieces: Map<string, Piece[]> }>();

function parse(text: string): Map<string, Piece[]> {
  const byTurn = new Map<string, Piece[]>();
  let order = 0;
  for (const line of text.split('\n')) {
    if (!line.trim() || line.length > MAX_LINE) continue;
    let row: Record<string, unknown>;
    try { row = obj(JSON.parse(line)); } catch { continue; }
    const kind = row.kind;
    if (typeof kind !== 'string' || !ALLOWED_KINDS.has(kind)) continue;
    const ctx = obj(row.context);
    const id = ctx.interactionID;
    if (typeof id !== 'string' || !UUID.test(id) || typeof row.text !== 'string' || !row.text.trim()) continue;
    const toolCallID = typeof ctx.toolCallID === 'string' && UUID.test(ctx.toolCallID) ? ctx.toolCallID.toLowerCase() : null;
    const at = typeof row.timestamp === 'string' ? Date.parse(row.timestamp) : NaN;
    const list = byTurn.get(id.toLowerCase()) ?? [];
    list.push({ kind: kind as PieceKind, text: row.text, toolCallID, at: Number.isFinite(at) ? at : 0, order: order++ });
    byTurn.set(id.toLowerCase(), list);
  }
  return byTurn;
}

/** Every retained turn's captured text, by interaction ID. */
export async function readTurnText(root: string): Promise<Map<string, TurnText>> {
  const pieces = new Map<string, Piece[]>();
  const live = new Set<string>();
  for (const parts of await messageFiles(root)) {
    const path = join(root, ...parts);
    let info;
    try { info = await lstat(path); } catch { continue; }
    if (!info.isFile() || info.isSymbolicLink()) continue;
    live.add(path);
    let entry = cache.get(path);
    if (!entry || entry.size !== info.size || entry.mtimeMs !== info.mtimeMs) {
      let text: string;
      try { text = await boundedJSONLTail(root, parts, 3_000_000); } catch { continue; }
      entry = { size: info.size, mtimeMs: info.mtimeMs, pieces: parse(text) };
      cache.set(path, entry);
    }
    for (const [id, list] of entry.pieces) pieces.set(id, [...(pieces.get(id) ?? []), ...list]);
  }
  for (const path of cache.keys()) if (path.startsWith(root) && !live.has(path)) cache.delete(path);

  const result = new Map<string, TurnText>();
  for (const [id, list] of pieces) {
    const sorted = list.sort((a, b) => a.at - b.at || a.order - b.order);
    const question = sorted.find(piece => piece.kind === 'prompt') ?? sorted.findLast(piece => piece.kind === 'transcript');
    const answer = sorted.findLast(piece => piece.kind === 'agentFinal');
    const steps = sorted.filter(p => p.kind === 'agentStep').map(p => p.text.slice(0, 4_000));
    const okoBlocks = sorted.filter(p => p.kind === 'okoBlock').map(p => p.text.slice(0, TEXT_LIMIT));
    const searchQueries: string[] = [];
    for (const p of sorted) {
      if (p.kind !== 'webSearchQuery') continue;
      for (const q of p.text.split('\n').map(s => s.trim()).filter(Boolean)) {
        if (!searchQueries.includes(q)) searchQueries.push(q.slice(0, 500));
      }
    }
    const byTool = new Map<string, TurnCommandText>();
    for (const p of sorted) {
      if ((p.kind !== 'toolCall' && p.kind !== 'toolResult') || !p.toolCallID) continue;
      let parsed: Record<string, unknown>;
      try { parsed = obj(JSON.parse(p.text)); } catch { continue; }
      const entry = byTool.get(p.toolCallID) ?? {
        toolCallID: p.toolCallID, command: null, description: null,
        output: null, truncated: null, exitCode: null, status: null,
      };
      if (p.kind === 'toolCall') {
        if (typeof parsed.command === 'string') entry.command = parsed.command.slice(0, 4_096);
        if (typeof parsed.description === 'string') entry.description = parsed.description.slice(0, 240);
      } else {
        if (typeof parsed.output === 'string') entry.output = parsed.output.slice(0, TEXT_LIMIT);
        if (typeof parsed.truncated === 'boolean') entry.truncated = parsed.truncated;
        if (typeof parsed.exitCode === 'number' && Number.isSafeInteger(parsed.exitCode)) entry.exitCode = parsed.exitCode;
        if (typeof parsed.status === 'string') entry.status = parsed.status.slice(0, 40);
      }
      byTool.set(p.toolCallID, entry);
    }
    result.set(id, {
      question: question?.text ?? null,
      answer: answer?.text ?? null,
      steps,
      searchQueries,
      commands: [...byTool.values()],
      okoBlocks,
    });
  }
  return result;
}

const cut = (text: string | null, limit: number) =>
  text === null ? { text: null, truncated: false } : { text: text.slice(0, limit), truncated: text.length > limit };

/** One turn's text, cut to TEXT_LIMIT. */
export function turnText(all: Map<string, TurnText>, id: string): TurnTextResult {
  const text = all.get(id.toLowerCase()) ?? { question: null, answer: null, steps: [], searchQueries: [], commands: [], okoBlocks: [] };
  const question = cut(text.question, TEXT_LIMIT), answer = cut(text.answer, TEXT_LIMIT);
  return {
    id: id.toLowerCase(),
    question: question.text, questionTruncated: question.truncated,
    answer: answer.text, answerTruncated: answer.truncated,
    steps: text.steps,
    searchQueries: text.searchQueries,
    commands: text.commands,
    okoBlocks: text.okoBlocks,
  };
}

/** The first words of every retained question, for the list and its search. */
export function questionList(all: Map<string, TurnText>): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [id, text] of all) if (text.question) out[id] = text.question.replace(/\s+/g, ' ').trim().slice(0, LIST_LIMIT);
  return out;
}
