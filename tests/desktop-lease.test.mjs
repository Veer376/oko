import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm, readFile, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DesktopLease } from '../dist/lifecycle/desktop-lease.js';
test('whole-cell desktop lease refuses competitors and never reaps uncertain owners', async () => {
  const root = await mkdtemp(join(tmpdir(), 'desktop-owner-'));
  try {
    const path = join(root, 'owner'),
      a = new DesktopLease(path),
      b = new DesktopLease(path);
    await a.acquire();
    await assert.rejects(b.acquire(), /busy/);
    assert.equal((await b.status()).busy, true);
    await a.release();
    await b.acquire();
    await b.release();
    await a.acquire();
    const record = JSON.parse(await readFile(join(path, 'owner.json'), 'utf8'));
    record.pid = 2147483647;
    await writeFile(join(path, 'owner.json'), JSON.stringify(record));
    await assert.rejects(b.acquire(), /busy/);
    await assert.rejects(a.release(), /changed/);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('installed desktop owner carries validated kernel boot identity without reaping old owners', async () => {
  const root = await mkdtemp(join(tmpdir(), 'desktop-boot-'));
  try {
    const path = join(root, 'owner'),
      boot = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
      a = new DesktopLease(path, boot);
    assert.throws(() => new DesktopLease(path, 'malformed'), /boot identity/);
    await a.acquire();
    const record = JSON.parse(await readFile(join(path, 'owner.json'), 'utf8'));
    assert.equal(record.bootSessionUUID, boot);
    await assert.rejects(
      new DesktopLease(path, '11111111-2222-3333-4444-555555555555').acquire(),
      /busy/,
    );
    await a.release();
    assert.equal((await a.status()).busy, false);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});

test('old acquisition handles cannot release a newer acquisition on the same connection', async () => {
  const root = await mkdtemp(join(tmpdir(), 'desktop-exact-owner-'));
  try {
    const lease = new DesktopLease(join(root, 'lease')),
      old = await lease.acquire();
    await old.release();
    const next = await lease.acquire(),
      token = lease.admissionToken();
    await old.release();
    assert.equal((await lease.status()).busy, true);
    assert.equal(lease.admissionToken(), token);
    await assert.rejects(
      lease.acquire(),
      (e) => e.issue.blocker.kind === 'desktop_owner' && e.issue.blocker.pid === process.pid,
    );
    await next.release();
    assert.equal((await lease.status()).busy, false);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});
test('failed exact release can be retried without acquiring replacement ownership', async () => {
  const root = await mkdtemp(join(tmpdir(), 'desktop-release-retry-'));
  try {
    const path = join(root, 'lease'),
      lease = new DesktopLease(path),
      handle = await lease.acquire();
    const original = await readFile(join(path, 'owner.json'), 'utf8');
    await writeFile(
      join(path, 'owner.json'),
      JSON.stringify({ pid: process.pid, token: 'foreign' }),
    );
    await assert.rejects(handle.release(), /changed/);
    assert.equal((await lease.status()).busy, true);
    await writeFile(join(path, 'owner.json'), original);
    await handle.release();
    assert.equal((await lease.status()).busy, false);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});
