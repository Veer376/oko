import { execFileSync } from 'node:child_process';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { brandFile, fontLicense, sharedAssets } from './shared-assets.mjs';

const checkout = resolve(import.meta.dirname, '../..');
const files = [
  'Website', 'api', 'vercel.json', '.github/workflows/website.yml',
  brandFile, fontLicense, ...Object.values(sharedAssets),
];
const archive = execFileSync('git', ['archive', 'HEAD', ...files], { cwd: checkout, maxBuffer: 64 * 1024 * 1024 });
const destination = mkdtempSync(join(tmpdir(), 'oko-website-'));
execFileSync('tar', ['-xf', '-'], { cwd: destination, input: archive });
console.log(destination);
