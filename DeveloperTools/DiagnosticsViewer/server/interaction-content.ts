import { readdir, lstat } from 'node:fs/promises';
import { join } from 'node:path';
import { defaultPaths, internal, type ViewerPaths } from './data.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const obj = (value: unknown): Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};
const str = (value: unknown): string | null => typeof value === 'string' ? value : null;

/** Authenticated detail-only reading. Never joined into metadata overview. */
export async function interactionMessages(interactionID: string, paths: ViewerPaths = defaultPaths()): Promise<{
  interactionID: string; request: string | null; response: string | null;
  requestTruncated: boolean; responseTruncated: boolean;
}> {
  if (!UUID.test(interactionID)) throw new Error('invalid_interaction_id');
  const result = { interactionID, request: null as string|null, response: null as string|null,
    requestTruncated: false, responseTruncated: false };
  const files = await messageFiles(paths.app);
  let request: {text:string;at:string;sequence:number} | null = null;
  let response: {text:string;at:string;sequence:number} | null = null;
  for (const file of files) {
    let content: string;
    try { content = await internal.boundedJSONLTail(paths.app,file,3_000_000); }
    catch { continue; }
    for (const line of content.split('\n').slice(0,3500)) {
      if (line.length>70_000 || !line.trim()) continue;
      try {
        const row = obj(JSON.parse(line));
        if (str(obj(row.context).interactionID)?.toLowerCase()!==interactionID.toLowerCase()) continue;
        const kind = str(row.kind);
        if (kind!=='prompt' && kind!=='agentFinal') continue;
        const value = str(row.text);
        if (!value) continue;
        const at = str(row.timestamp) || '';
        const sequence = Number.isFinite(Date.parse(at)) ? Date.parse(at) : 0;
        if (kind==='prompt' && (!request || sequence<request.sequence)) request={text:value,at,sequence};
        if (kind==='agentFinal' && (!response || sequence>response.sequence)) response={text:value,at,sequence};
      } catch { /* Malformed rows cannot enter the detail view. */ }
    }
  }
  const limit=18_000;
  if (request) { result.request = request.text.slice(0,limit);result.requestTruncated=request.text.length>limit; }
  if (response) { result.response = response.text.slice(0,limit);result.responseTruncated=response.text.length>limit; }
  return result;
}

export async function messageFiles(root: string): Promise<string[][]> {
  // A shared export may contain only the files the user selected. A damaged
  // manifest must not make a bundle fall back to the live session reader.
  try {
    await lstat(join(root, 'manifest.json'));
    const manifest = JSON.parse(await internal.boundedRead(root, ['manifest.json']));
    const hasText = manifest.contentIncluded === true && Array.isArray(manifest.files) &&
      manifest.files.some((entry: unknown) => obj(entry).file === 'content/text.jsonl' && obj(entry).kind === 'text');
    return hasText ? [['content', 'text.jsonl']] : [];
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') return [];
  }
  const sessions: {name:string;time:number}[] = [];
  const directory = join(root, 'sessions');
  try {
    for (const entry of await readdir(directory,{withFileTypes:true})) {
      if (!entry.isDirectory() || !UUID.test(entry.name)) continue;
      try {
        const stat = await lstat(join(directory,entry.name));
        if (stat.isDirectory() && !stat.isSymbolicLink()) sessions.push({name:entry.name,time:stat.mtimeMs});
      } catch { /* Capture may rotate while browsing. */ }
    }
  } catch { return []; }
  return sessions.sort((a,b)=>b.time-a.time).slice(0,24).map(session=>['sessions',session.name,'text.jsonl']);
}
