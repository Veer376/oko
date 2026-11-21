/** Every retained launch in Oko's metadata journal, read once per file change.
 *
 * Oko writes one journal per launch, split into segments of about 1 MiB:
 *
 *   events-<launch>-00000.jsonl   sequence 1 … 2310     (removed by retention when old)
 *   events-<launch>-00001.jsonl   sequence 2311 … 4598
 *
 * Within a launch, `sequence` rises by one per record and `elapsedMilliseconds` is one
 * monotonic clock. Two kinds of hole are visible from the files alone:
 *
 *   retention  a lower segment is gone          → records before `removedBefore` are lost
 *   writing    a step in `sequence` is skipped  → `gaps` (encoding or write failure)
 *
 * Records refused before they were numbered (a full queue) leave no hole; only
 * status.json's health counters show them, and only for the launch that wrote it.
 */
import { lstat, readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { boundedRead } from './files.ts';

export type Row = Record<string, unknown>;

const FILE = /^(events|ledger)-([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})-(\d{5})\.jsonl$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const EVENT = /^[A-Za-z][A-Za-z0-9_]{0,65}$/;
/** A segment rolls over near 1 MiB; one oversized record can push it a little past. */
const MAX_SEGMENT_BYTES = 4 * 1024 * 1024;
/** Oko keeps 16 MiB full journal + 32 MiB 90-day turn ledger; this leaves headroom. */
const MAX_JOURNAL_BYTES = 96 * 1024 * 1024;
const MAX_LINE = 16_000;

export interface Segment {
  file: string;
  stream: 'events' | 'ledger';
  launchID: string;
  index: number;
  bytes: number;
  rows: Row[];
  /** Bytes per event name, counted from the lines as written. */
  eventBytes: Map<string, { count: number; bytes: number }>;
  /** Bytes per UTC day (YYYY-MM-DD) of the records' timestamps. */
  dayBytes: Map<string, number>;
  malformed: number;
}

export interface Launch {
  id: string;
  segments: number[];
  /** True when assembled from the 90-day turn ledger because full 7-day event segments rotated out. */
  fromLedger?: boolean;
  rows: Row[];
  firstSequence: number | null;
  lastSequence: number | null;
  firstAt: string | null;
  lastAt: string | null;
  /** Records with a lower sequence were removed by retention. */
  removedBefore: number | null;
  /** Sequence numbers that were assigned but never reached the file. */
  gaps: { after: number; before: number }[];
  bytes: number;
  dayBytes: Map<string, number>;
}

export interface WriterStatus {
  available: boolean;
  launchID: string | null;
  buildID: string | null;
  heartbeat: string | null;
  /** Counters for `launchID` only; earlier launches' counters are not kept. */
  health: Record<string, number | null>;
}

export interface Journal {
  root: string;
  launches: Launch[];
  status: WriterStatus;
  eventBytes: Map<string, { count: number; bytes: number }>;
  files: number;
  bytes: number;
  malformed: number;
  /** Files skipped because the journal exceeded the reader's budget. */
  skipped: number;
}

const obj = (value: unknown): Row =>
  value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Row : {};
const sequenceOf = (row: Row): number | null =>
  Number.isSafeInteger(row.sequence) && (row.sequence as number) > 0 ? row.sequence as number : null;
const uuid = (value: unknown): string | null =>
  typeof value === 'string' && UUID.test(value) ? value.toLowerCase() : null;
const count = (value: unknown): number | null =>
  Number.isSafeInteger(value) && (value as number) >= 0 ? value as number : null;

/** Parsed segments by file name. A file is read again only when its size or time changes. */
const cache = new Map<string, { root: string; size: number; mtimeMs: number; segment: Segment }>();

function parseSegment(file: string, stream: 'events' | 'ledger', launchID: string, index: number, text: string): Segment {
  const rows: Row[] = [];
  const eventBytes = new Map<string, { count: number; bytes: number }>();
  const dayBytes = new Map<string, number>();
  let malformed = 0;
  const lines = text.split('\n');
  for (const [lineIdx, line] of lines.entries()) {
    if (!line.trim()) continue;
    // The writer may be mid-line at the end of the live segment. A cut line never parses
    // as JSON, so a final line that fails is unfinished, not malformed.
    const unfinished = lineIdx === lines.length - 1;
    if (line.length > MAX_LINE) { if (!unfinished) malformed++; continue; }
    let row: Row;
    try { row = obj(JSON.parse(line)); } catch { if (!unfinished) malformed++; continue; }
    const name = row.event;
    if (typeof name !== 'string' || !EVENT.test(name)) { malformed++; continue; }
    rows.push(row);
    const size = Buffer.byteLength(line) + 1;
    const tally = eventBytes.get(name) ?? { count: 0, bytes: 0 };
    tally.count++; tally.bytes += size;
    eventBytes.set(name, tally);
    const day = typeof row.timestamp === 'string' && /^\d{4}-\d{2}-\d{2}T/.test(row.timestamp) ? row.timestamp.slice(0, 10) : 'unknown';
    dayBytes.set(day, (dayBytes.get(day) ?? 0) + size);
  }
  return { file, stream, launchID, index, bytes: Buffer.byteLength(text), rows, eventBytes, dayBytes, malformed };
}

async function readStatus(root: string): Promise<WriterStatus> {
  try {
    const status = obj(JSON.parse(await boundedRead(root, ['status.json'])));
    const health = obj(status.health);
    return {
      available: true,
      launchID: uuid(status.launchID),
      buildID: uuid(obj(status.build).imageUUID),
      heartbeat: typeof status.writerHeartbeat === 'string' ? status.writerHeartbeat : null,
      health: Object.fromEntries(['droppedRecords', 'encodingFailures', 'writeFailures', 'rotationFailures',
        'omissions', 'droppedContentBytes'].map(key => [key, count(health[key])])),
    };
  } catch {
    return { available: false, launchID: null, buildID: null, heartbeat: null, health: {} };
  }
}

function addMaps(maps: Map<string, number>[]): Map<string, number> {
  const total = new Map<string, number>();
  for (const map of maps) for (const [key, value] of map) total.set(key, (total.get(key) ?? 0) + value);
  return total;
}

function assemble(id: string, allSegments: Segment[]): Launch {
  const eventSegments = allSegments.filter(s => s.stream === 'events');
  const fromLedger = eventSegments.length === 0;
  const segments = (fromLedger ? allSegments : eventSegments).sort((a, b) => a.index - b.index);
  const rows = segments.flatMap(segment => segment.rows)
    .sort((a, b) => (sequenceOf(a) ?? 0) - (sequenceOf(b) ?? 0));
  const numbered = rows.map(sequenceOf).filter((value): value is number => value !== null);
  const gaps: Launch['gaps'] = [];
  // Sequence gaps are only meaningful on the full events stream; the turn ledger omits non-turn noise.
  if (!fromLedger) {
    for (let i = 1; i < segments.length; i++) {
      const previous = segments[i - 1], current = segments[i];
      if (current.index !== previous.index + 1) continue;
      const last = previous.rows.map(sequenceOf).filter(v => v !== null).at(-1);
      const first = current.rows.map(sequenceOf).find(v => v !== null);
      if (last != null && first != null && first > last + 1) gaps.push({ after: last, before: first });
    }
    for (const segment of segments) {
      const values = segment.rows.map(sequenceOf).filter((v): v is number => v !== null).sort((a, b) => a - b);
      for (let i = 1; i < values.length; i++) {
        if (values[i] > values[i - 1] + 1) gaps.push({ after: values[i - 1], before: values[i] });
      }
    }
    gaps.sort((a, b) => a.after - b.after);
  }
  const firstSequence = numbered[0] ?? null;
  // Segment 0 starts at sequence 1. A later first segment means retention removed the
  // start; segment 0 starting later means its first records never reached the file.
  const trimmed = (segments[0]?.index ?? 0) > 0;
  if (!fromLedger && !trimmed && firstSequence !== null && firstSequence > 1) gaps.unshift({ after: 0, before: firstSequence });
  const stamps = rows.map(row => typeof row.timestamp === 'string' ? row.timestamp : null)
    .filter((value): value is string => value !== null && Number.isFinite(Date.parse(value)));
  return {
    id, segments: segments.map(segment => segment.index), fromLedger, rows,
    firstSequence, lastSequence: numbered.at(-1) ?? null,
    firstAt: stamps[0] ?? null, lastAt: stamps.at(-1) ?? null,
    removedBefore: trimmed ? firstSequence : null,
    gaps, bytes: segments.reduce((sum, segment) => sum + segment.bytes, 0),
    dayBytes: addMaps(segments.map(segment => segment.dayBytes)),
  };
}

/** Read every retained launch (7-day full journal plus 90-day turn ledger fallback). */
export async function readJournal(root: string): Promise<Journal> {
  let names: string[] = [];
  try { names = (await readdir(root)).filter(name => FILE.test(name)); } catch { /* no journal yet */ }
  const files: { name: string; stream: 'events' | 'ledger'; launchID: string; index: number; size: number; mtimeMs: number }[] = [];
  for (const name of names) {
    try {
      const info = await lstat(join(root, name));
      if (!info.isFile() || info.isSymbolicLink() || info.size > MAX_SEGMENT_BYTES) continue;
      const match = name.match(FILE)!;
      files.push({ name, stream: match[1] as 'events' | 'ledger', launchID: match[2].toLowerCase(), index: Number(match[3]), size: info.size, mtimeMs: info.mtimeMs });
    } catch { /* the writer may rotate a file while we list */ }
  }
  // Prefer full events segments over ledger segments for the same launch when budgeting reads.
  const launchesWithEvents = new Set(files.filter(f => f.stream === 'events').map(f => f.launchID));
  const selectedFiles = files.filter(f => f.stream === 'events' || !launchesWithEvents.has(f.launchID));
  selectedFiles.sort((a, b) => b.mtimeMs - a.mtimeMs);
  const segments: Segment[] = [];
  let budget = MAX_JOURNAL_BYTES, skipped = 0;
  const live = new Set<string>();
  for (const file of selectedFiles) {
    if (file.size > budget) { skipped++; continue; }
    budget -= file.size;
    live.add(file.name);
    const cached = cache.get(file.name);
    if (cached && cached.root === root && cached.size === file.size && cached.mtimeMs === file.mtimeMs) {
      segments.push(cached.segment); continue;
    }
    let text: string;
    try { text = await boundedRead(root, [file.name], MAX_SEGMENT_BYTES); } catch { continue; }
    const segment = parseSegment(file.name, file.stream, file.launchID, file.index, text);
    cache.set(file.name, { root, size: file.size, mtimeMs: file.mtimeMs, segment });
    segments.push(segment);
  }
  for (const [name, entry] of cache) if (entry.root === root && !live.has(name)) cache.delete(name);

  const byLaunch = new Map<string, Segment[]>();
  for (const segment of segments) {
    const list = byLaunch.get(segment.launchID) ?? [];
    list.push(segment);
    byLaunch.set(segment.launchID, list);
  }
  const launches = [...byLaunch].map(([id, list]) => assemble(id, list))
    .sort((a, b) => (a.firstAt ?? '').localeCompare(b.firstAt ?? ''));
  const eventBytes = new Map<string, { count: number; bytes: number }>();
  for (const segment of segments) {
    for (const [name, tally] of segment.eventBytes) {
      const total = eventBytes.get(name) ?? { count: 0, bytes: 0 };
      total.count += tally.count; total.bytes += tally.bytes;
      eventBytes.set(name, total);
    }
  }
  return {
    root, launches, status: await readStatus(root), eventBytes,
    files: segments.length, bytes: segments.reduce((sum, segment) => sum + segment.bytes, 0),
    malformed: segments.reduce((sum, segment) => sum + segment.malformed, 0), skipped,
  };
}
