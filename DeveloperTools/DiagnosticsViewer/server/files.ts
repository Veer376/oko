/** Bounded, read-only file access for every diagnostics reader. Paths stay inside
 * their configured root, symbolic links are refused and sizes are capped. */
import { constants } from 'node:fs';
import { lstat, open, realpath } from 'node:fs/promises';
import { dirname, join, resolve, sep } from 'node:path';

export const MAX_JSON_BYTES = 2_000_000;

/** Enforce path containment even if an archive subdirectory is later replaced by a symlink. */
export async function boundedRead(root: string, segments: string[], max = MAX_JSON_BYTES): Promise<string> {
  if (segments.some(segment => !/^[\w.\-]+$/.test(segment) || segment === '.' || segment === '..')) {
    throw new Error('Invalid data path segment');
  }
  const base = await realpath(root);
  let current = base;
  for (const parentComponent of segments.slice(0, -1)) {
    current = join(current, parentComponent);
    const component = await lstat(current);
    if (!component.isDirectory() || component.isSymbolicLink()) {
      throw new Error('Evidence path contains a non-directory or symbolic link');
    }
  }
  const file = resolve(base, ...segments);
  const parent = await realpath(dirname(file));
  if (parent !== base && !parent.startsWith(base + sep)) throw new Error('Evidence path escaped configured root');
  const info = await lstat(file);
  if (!info.isFile() || info.isSymbolicLink() || info.size > max) {
    throw new Error('Evidence file not a bounded regular file');
  }
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const actual = await handle.stat();
    if (actual.size > max || !actual.isFile()) throw new Error('Evidence changed during inspection');
    return await handle.readFile({ encoding: 'utf8' });
  } finally { await handle.close(); }
}

/** Read only recent complete JSONL rows; a growing capture must remain inspectable. */
export async function boundedJSONLTail(root: string, segments: string[], max = 3_000_000): Promise<string> {
  if (segments.some(segment => !/^[A-Za-z0-9_.-]+$/.test(segment) || segment === '.' || segment === '..')) {
    throw new Error('Invalid data path segment');
  }
  const base = await realpath(root);
  let current = base;
  for (const component of segments.slice(0, -1)) {
    current = join(current, component);
    const info = await lstat(current);
    if (!info.isDirectory() || info.isSymbolicLink()) throw new Error('Invalid capture directory');
  }
  const file = resolve(base, ...segments);
  const parent = await realpath(dirname(file));
  if (parent !== base && !parent.startsWith(base + sep)) throw new Error('Capture escaped private root');
  const info = await lstat(file);
  if (!info.isFile() || info.isSymbolicLink() || info.size > 64 * 1024 * 1024) {
    throw new Error('Invalid or excessive capture file');
  }
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const actual = await handle.stat();
    if (!actual.isFile() || actual.size > 64 * 1024 * 1024) throw new Error('Capture changed during inspection');
    const size = Math.min(max, actual.size);
    const offset = Math.max(0, actual.size - size);
    const buffer = Buffer.alloc(size);
    let read = 0;
    while (read < size) {
      const next = await handle.read(buffer, read, size - read, offset + read);
      if (next.bytesRead === 0) break;
      read += next.bytesRead;
    }
    const result = buffer.subarray(0, read).toString('utf8');
    // Do not parse the partial JSON row at the beginning of a tail window.
    return offset > 0 ? result.slice(result.indexOf('\n') + 1) : result;
  } finally { await handle.close(); }
}
