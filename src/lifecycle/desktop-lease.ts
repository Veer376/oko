import { mkdir, readFile, writeFile, rm, lstat } from 'node:fs/promises';
import { join, dirname } from 'node:path';
import { randomUUID } from 'node:crypto';
import { controlFailure } from '../shared/control-error.js';

export type DesktopAdmission = { release(): Promise<void> };
type Owner = { token: string; release?: Promise<void> };
/** An acquisition owns its exact release handle. Dead/changed owners stay fenced. */
export class DesktopLease {
  private owner?: Owner;
  constructor(
    private readonly path: string,
    private readonly bootSessionUUID?: string,
  ) {
    if (
      bootSessionUUID !== undefined &&
      !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(bootSessionUUID)
    )
      throw new Error('Invalid kernel boot identity');
  }
  async acquire(): Promise<DesktopAdmission> {
    await mkdir(dirname(this.path), { recursive: true, mode: 0o700 });
    try {
      await mkdir(this.path, { mode: 0o700 });
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'EEXIST') {
        const status = await this.status();
        throw controlFailure(
          'competing_client',
          'readiness',
          'Desktop busy or prior cleanup unconfirmed; no input admitted. Wait for confirmed retirement.',
          'wait_for_owner',
          'not_dispatched',
          'not_required',
          { kind: 'desktop_owner', ...(status.owner ? { pid: status.owner.pid } : {}) },
        );
      }
      throw error;
    }
    const owner: Owner = { token: randomUUID() };
    // A failed write intentionally leaves an incomplete on-disk fence.
    await writeFile(
      join(this.path, 'owner.json'),
      JSON.stringify({
        version: 1,
        pid: process.pid,
        token: owner.token,
        ...(this.bootSessionUUID ? { bootSessionUUID: this.bootSessionUUID } : {}),
        startedAt: new Date().toISOString(),
      }),
      { mode: 0o600, flag: 'wx' },
    );
    this.owner = owner;
    return Object.freeze({ release: () => this.releaseOwned(owner) });
  }
  admissionToken(): string {
    if (!this.owner) throw new Error('Desktop admission required');
    return this.owner.token;
  }
  /** Compatibility for campaign owners. Request handlers use the acquired handle. */
  release(): Promise<void> {
    return this.owner ? this.releaseOwned(this.owner) : Promise.resolve();
  }
  private releaseOwned(owner: Owner): Promise<void> {
    if (owner.release) return owner.release;
    const release = (async () => {
      if (this.owner !== owner)
        throw new Error('Desktop acquisition changed; cleanup remains fenced');
      const record = JSON.parse(await readFile(join(this.path, 'owner.json'), 'utf8'));
      if (record.token !== owner.token || record.pid !== process.pid)
        throw new Error('Desktop owner changed; cleanup remains fenced');
      await rm(this.path, { recursive: true });
      if (this.owner === owner) this.owner = undefined;
    })();
    owner.release = release;
    // Failed cleanup can be retried on this exact handle, never a newer owner.
    void release.catch(() => {
      if (owner.release === release) owner.release = undefined;
    });
    return release;
  }
  async status(): Promise<{
    busy: boolean;
    ownedByConnection: boolean;
    cleanup: string;
    owner?: { pid: number };
  }> {
    try {
      const st = await lstat(this.path);
      let owner: { pid: number } | undefined;
      if (st.isDirectory() && !st.isSymbolicLink())
        try {
          const path = join(this.path, 'owner.json'),
            recordStat = await lstat(path);
          if (
            recordStat.isFile() &&
            !recordStat.isSymbolicLink() &&
            recordStat.uid === process.getuid?.() &&
            !(recordStat.mode & 0o077) &&
            recordStat.size <= 2048
          ) {
            const record = JSON.parse(await readFile(path, 'utf8'));
            if (Number.isSafeInteger(record.pid) && record.pid > 0) owner = { pid: record.pid };
          }
        } catch {
          /* Incomplete or changed owner records remain fenced. */
        }
      return {
        busy: true,
        ownedByConnection: !!this.owner,
        cleanup: st.isDirectory() ? 'pending_or_unconfirmed' : 'invalid_owner',
        ...(owner ? { owner } : {}),
      };
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === 'ENOENT')
        return { busy: false, ownedByConnection: false, cleanup: 'confirmed' };
      throw error;
    }
  }
}
