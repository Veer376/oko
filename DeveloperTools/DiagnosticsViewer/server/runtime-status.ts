import { createHash } from 'node:crypto';
import { constants } from 'node:fs';
import { lstat, open } from 'node:fs/promises';
import { homedir } from 'node:os';
import { resolve } from 'node:path';

export interface InstalledRuntimeStatus {
  installed: boolean;
  release: string | null;
  sourceArtifactMatch: boolean | null;
  nativeDriverFork: boolean | null;
  browserProfileEnabled: boolean | null;
  note: string;
}

const PROFILE = resolve(homedir(), 'Library/Application Support/CompanionComputerUse/installed/upstream/connection.json');
const SOURCE_ARTIFACT = resolve(import.meta.dirname, '../../../ComputerUse/dist/server.js');
const RELEASE = /^[a-f0-9]{20}$/;
const SHA = /^[a-f0-9]{64}$/;

async function regularFile(path: string, max: number, privateMode: boolean): Promise<Buffer> {
  const stat = await lstat(path);
  if (!stat.isFile() || stat.isSymbolicLink() || stat.size > max || stat.size < 1 ||
      (typeof process.getuid === 'function' && stat.uid !== process.getuid()) ||
      (privateMode && (stat.mode & 0o077) !== 0)) throw new Error('private_file_required');
  const handle = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  try { return await handle.readFile(); } finally { await handle.close(); }
}

/** Compare only the verified installed manifest with the local compiled artifact.
 * Do not run the native helper or expose paths, app selections, environment or tokens.
 */
export async function installedRuntimeStatus(profilePath = PROFILE, compiledPath = SOURCE_ARTIFACT): Promise<InstalledRuntimeStatus> {
  try {
    // Frozen runtime manifests contain a hash for every packaged file and can
    // exceed 128 KiB. Keep a hard cap while admitting the complete inventory.
    const profile = JSON.parse((await regularFile(profilePath, 2_000_000, true)).toString('utf8')) as Record<string, unknown>;
    const release = profile.release;
    const files = profile.files as Record<string, unknown> | undefined;
    if (profile.version !== 1 || typeof release !== 'string' || !RELEASE.test(release)) throw new Error('invalid_manifest');
    const runtimeDigest = files?.['dist/server.js'];
    let sourceArtifactMatch: boolean | null = null;
    if (typeof runtimeDigest === 'string' && SHA.test(runtimeDigest)) {
      try {
        // The compiled artifact is not a certificate that unbuilt source files match.
        const bytes = await regularFile(compiledPath, 12_000_000, false);
        sourceArtifactMatch = createHash('sha256').update(bytes).digest('hex') === runtimeDigest;
      } catch { sourceArtifactMatch = null; }
    }
    return {
      installed: true, release,
      sourceArtifactMatch,
      nativeDriverFork: profile.driverRepository === 'https://github.com/Veer376/cua',
      browserProfileEnabled: 'browserMode' in profile,
      note: sourceArtifactMatch === true ?
        'The installed server binary matches the compiled checkout artifact. This does not prove permissions or all unbuilt source files match.' :
        'The installed runtime has not been verified equivalent to this source catalog. Check the installed release before using an API.'
    };
  } catch {
    return { installed: false, release: null, sourceArtifactMatch: null, nativeDriverFork: null,
      browserProfileEnabled: null, note: 'Installed backend profile is unavailable or not a verified private file.' };
  }
}
