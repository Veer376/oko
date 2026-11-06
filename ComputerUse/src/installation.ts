import { createHash } from 'node:crypto';
import { constants } from 'node:fs';
import { lstat, open, readFile, readdir, rm } from 'node:fs/promises';
import { join } from 'node:path';

import { controlFailure } from './shared/control-error.js';

/** Only the process that registered this exact private marker may remove it. */
export async function retireConnectionMarker(
  path: string,
  identity: { pid: number; release?: string; bootSessionUUID?: string },
): Promise<void> {
  const file = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  let before;
  try {
    before = await file.stat();
    if (
      !before.isFile() ||
      before.uid !== process.getuid?.() ||
      before.mode & 0o077 ||
      before.size > 2048
    )
      throw new Error('Invalid connection ownership');
    const record = JSON.parse(await file.readFile('utf8'));
    if (
      record.pid !== identity.pid ||
      (identity.release !== undefined && record.release !== identity.release) ||
      (identity.bootSessionUUID !== undefined &&
        record.bootSessionUUID !== identity.bootSessionUUID)
    )
      throw new Error('Connection ownership changed');
  } finally {
    await file.close();
  }
  const current = await lstat(path);
  if (
    current.dev !== before.dev ||
    current.ino !== before.ino ||
    current.mtimeMs !== before.mtimeMs ||
    current.ctimeMs !== before.ctimeMs
  )
    throw new Error('Connection ownership changed');
  await rm(path);
}

export async function fileHash(path: string): Promise<string> {
  try {
    return createHash('sha256')
      .update(await readFile(path))
      .digest('hex');
  } catch {
    return 'unavailable';
  }
}
export async function runtimeBuildHash(root: string): Promise<string> {
  try {
    const hash = createHash('sha256');
    let count = 0;
    async function collect(root: string, relative = ''): Promise<void> {
      const entries = await readdir(join(root, relative), { withFileTypes: true });
      for (const entry of entries.sort((a, b) => a.name.localeCompare(b.name))) {
        const next = join(relative, entry.name);
        if (entry.isDirectory()) await collect(root, next);
        else if (entry.isFile() && entry.name.endsWith('.js')) {
          if (++count > 500) throw new Error('Build inventory exceeds bound');
          hash
            .update(next + '\0')
            .update(await readFile(join(root, next)))
            .update('\0');
        }
      }
    }
    await collect(root);
    return hash.digest('hex');
  } catch {
    return 'unavailable';
  }
}

export async function verifyConfiguration(path: string, expected: string): Promise<void> {
  if (!path.startsWith('/') || !/^[a-f0-9]{64}$/.test(expected))
    throw controlFailure(
      'invalid_configuration',
      'readiness',
      'Installed configuration identity unavailable; reconnect before control.',
      'reconnect',
    );
  try {
    const fd = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW);
    try {
      const info = await fd.stat();
      if (
        !info.isFile() ||
        info.uid !== process.getuid?.() ||
        info.mode & 0o077 ||
        info.size > 16 * 1024 * 1024
      )
        throw Error('Invalid profile');
      const actual = createHash('sha256')
        .update(await fd.readFile())
        .digest('hex');
      if (actual !== expected) throw Error('Changed profile');
    } finally {
      await fd.close();
    }
  } catch {
    throw controlFailure(
      'invalid_configuration',
      'readiness',
      'Installed configuration changed; reconnect. This cell was not evaluated.',
      'reconnect',
    );
  }
}
