import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const script = fileURLToPath(new URL('../scripts/native_build_manifest.py', import.meta.url));

test('native source identity covers staged/unstaged edits and refuses untracked source', async (t) => {
  const root = await mkdtemp(join(tmpdir(), 'companion-provenance-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const source = join(root, 'vendor', 'cua');
  await mkdir(source, { recursive: true });
  const git = (...args) => execFileSync('git', ['-C', source, ...args], { encoding: 'utf8' });
  git('init', '-q');
  await writeFile(join(source, 'source.rs'), 'baseline\n');
  git('add', 'source.rs');
  git(
    '-c',
    'user.name=Fixture',
    '-c',
    'user.email=fixture@example.invalid',
    'commit',
    '-qm',
    'baseline',
  );
  const identity = () =>
    spawnSync(
      'python3',
      [
        '-c',
        `import importlib.util,json,sys;from pathlib import Path;s=importlib.util.spec_from_file_location('manifest',sys.argv[1]);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);m.ROOT=Path(sys.argv[2]);print(json.dumps(m.source_identity()))`,
        script,
        root,
      ],
      { encoding: 'utf8' },
    );
  const baseline = JSON.parse(identity().stdout);
  await writeFile(join(source, 'source.rs'), 'staged change\n');
  git('add', 'source.rs');
  const staged = JSON.parse(identity().stdout);
  assert.notEqual(staged.diff_sha256, baseline.diff_sha256);
  await writeFile(join(source, 'source.rs'), 'staged and unstaged change\n');
  assert.notEqual(JSON.parse(identity().stdout).diff_sha256, staged.diff_sha256);
  await writeFile(join(source, 'untracked.rs'), 'new source\n');
  const refused = identity();
  assert.notEqual(refused.status, 0);
  assert.match(refused.stderr, /Untracked native source/);
});
