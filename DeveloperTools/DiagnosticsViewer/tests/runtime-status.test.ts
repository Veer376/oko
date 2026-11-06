import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, writeFile, rm, symlink, chmod, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { installedRuntimeStatus } from '../server/runtime-status.ts';

test('installed runtime comparison uses private manifest and truthful artifact hashes', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'companion-runtime-test-'));
  t.after(async () => { await rm(dir, { recursive:true, force:true }); });
  const profile = join(dir, 'connection.json'), compiled = join(dir, 'server.js');
  const artifact = Buffer.from('controlled compiled backend');
  const digest = createHash('sha256').update(artifact).digest('hex');
  await writeFile(compiled, artifact, { mode:0o644 });
  await writeFile(profile, JSON.stringify({ version:1, release:'a'.repeat(20),
    files:{'dist/server.js':digest}, driverRepository:'https://github.com/Veer376/cua' }), { mode:0o600 });
  const matching = await installedRuntimeStatus(profile, compiled);
  assert.equal(matching.installed,true);
  assert.equal(matching.sourceArtifactMatch,true);
  assert.equal(matching.nativeDriverFork,true);
  assert.ok(!JSON.stringify(matching).includes(dir));
  await writeFile(compiled, 'different compiled backend');
  assert.equal((await installedRuntimeStatus(profile, compiled)).sourceArtifactMatch,false);
  const files = Object.fromEntries(Array.from({ length: 5885 }, (_, index) =>
    [`dist/generated/file-${index}.js`, digest]));
  files['dist/server.js'] = digest;
  await writeFile(profile, JSON.stringify({ version:1, release:'a'.repeat(20), files,
    driverRepository:'https://github.com/Veer376/cua' }));
  assert.ok((await stat(profile)).size > 128_000, 'representative installed inventory is larger than the old limit');
  assert.equal((await installedRuntimeStatus(profile, compiled)).installed, true);
  await chmod(profile,0o644);
  assert.equal((await installedRuntimeStatus(profile, compiled)).installed,false);
  await rm(profile);
  await symlink(compiled, profile);
  assert.equal((await installedRuntimeStatus(profile, compiled)).installed,false);
});
