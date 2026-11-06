import { readdir, lstat } from 'node:fs/promises';
import { join } from 'node:path';
import { defaultPaths, internal, type ViewerPaths } from './data.ts';
import type { CapturedToolContent, CapturedToolContentResult } from '../src/types.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_SESSIONS = 24;
const MAX_ROWS = 3500;
const MAX_TOOL_ITEMS = 64;
const obj = (value: unknown): Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};
const str = (value: unknown): string | null => typeof value === 'string' ? value : null;

export function projectToolRows(rows: readonly unknown[], interactionID: string, permittedIDs: readonly string[]): CapturedToolContent[] {
  const selected = interactionID.toLowerCase();
  const allowed = new Set(permittedIDs.map(id => id.toLowerCase()));
  const calls = new Map<string, CapturedToolContent>();
  for (const source of rows.slice(0, MAX_ROWS)) {
    const row = obj(source), ctx = obj(row.context);
    const interaction = str(ctx.interactionID)?.toLowerCase();
    const toolCallID = str(ctx.toolCallID)?.toLowerCase();
    if (interaction !== selected || !toolCallID || !UUID.test(toolCallID) || !allowed.has(toolCallID)) continue;
    if (row.kind !== 'toolCall' && row.kind !== 'toolResult') continue;
    const value = str(row.text);
    if (!value || value.length > 65_536) continue;
    let payload: Record<string, unknown>;
    try { payload = obj(JSON.parse(value)); } catch { continue; }
    let entry = calls.get(toolCallID);
    if (!entry) {
      if (calls.size >= MAX_TOOL_ITEMS) break;
      entry = { toolCallID, name: null, namespace: null, arguments: null,
        response: null, requestAt: null, responseAt: null };
      calls.set(toolCallID, entry);
    }
    const at = str(row.timestamp);
    if (row.kind === 'toolCall') {
      entry.name = str(payload.name)?.slice(0, 100) ?? null;
      entry.namespace = str(payload.namespace)?.slice(0, 100) ?? null;
      entry.arguments = payload.omitted === true ? null : obj(payload.arguments);
      entry.requestAt = at;
    } else {
      const safe = Array.isArray(payload.contentItems) ? payload.contentItems : [];
      entry.response = {
        success: typeof payload.success === 'boolean' ? payload.success : null,
        contentItems: safe.slice(0, 48).map(item => {
          const cell = obj(item);
          return {
            type: str(cell.type)?.slice(0, 40) ?? 'omitted',
            ...(str(cell.text) ? { text: str(cell.text)!.slice(0, 36_000) } : {}),
            ...(cell.truncated === true ? { truncated: true } : {}),
          };
        }),
        itemsOmitted: payload.itemsOmitted === true,
        error: str(payload.error)?.slice(0, 2_000) ?? null,
      };
      entry.responseAt = at;
    }
  }
  return [...calls.values()];
}

/** Only expose exact local interaction/tool-call UUID matches from the
 * bounded, continuously captured Companion diagnostic sessions.
 * Historical Codex transcript timestamps are never treated as exact joins.
 */
export async function capturedToolContent(interactionID: string, permittedIDs: readonly string[],
                                          paths: ViewerPaths = defaultPaths()): Promise<CapturedToolContentResult> {
  if (!UUID.test(interactionID)) throw new Error('invalid_interaction_id');
  const result: CapturedToolContentResult = {
    source: 'local Companion diagnostic capture', interactionID,
    calls: [], note: 'No tool code/response is retained for this interaction. Historical tasks from before always-on capture cannot be reconstructed.'
  };
  if (!permittedIDs.length) return result;
  const root = join(paths.app, 'sessions');
  let folders: { name: string; timestamp: number }[] = [];
  try {
    const entries = await readdir(root, { withFileTypes: true });
    for (const entry of entries) {
      if (!entry.isDirectory() || !UUID.test(entry.name)) continue;
      try {
        const stat = await lstat(join(root, entry.name));
        if (!stat.isDirectory() || stat.isSymbolicLink()) continue;
        folders.push({ name: entry.name, timestamp: stat.mtimeMs });
      } catch { /* Capture may have been deleted while browsing. */ }
    }
    folders.sort((a, b) => b.timestamp - a.timestamp);
  } catch { return result; }
  const rows: unknown[] = [];
  for (const session of folders.slice(0, MAX_SESSIONS)) {
    let text: string;
    try { text = await internal.boundedJSONLTail(root, [session.name, 'text.jsonl'], 3_000_000); }
    catch { continue; }
    for (const line of text.split('\n')) {
      if (rows.length >= MAX_ROWS || line.length > 70_000 || !line.trim()) continue;
      try {
        const parsed = obj(JSON.parse(line));
        const ctx = obj(parsed.context);
        if (str(ctx.interactionID)?.toLowerCase() !== interactionID.toLowerCase()) continue;
        if (parsed.kind !== 'toolCall' && parsed.kind !== 'toolResult') continue;
        rows.push(parsed);
      } catch { /* Ignore malformed individual captured rows. */ }
    }
    if (rows.length >= MAX_ROWS) break;
  }
  result.calls = projectToolRows(rows, interactionID, permittedIDs);
  if (result.calls.length) result.note = 'Automatically captured and locally retained. Redacted and bounded; screenshot/image bytes are omitted. A tool response does not prove the requested desktop effect.';
  return result;
}
