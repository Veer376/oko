import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pages } from './shared-assets.mjs';

const dist = resolve(import.meta.dirname, '../dist');
const read = (file) => readFile(resolve(dist, file.replace(/^\//, '')), 'utf8');
const linkedAssets = new Set();
const fonts = new Set();
for (const page of pages) {
  const html = await read(page);
  assert.doesNotMatch(html, /\{\{[a-z0-9_]+\}\}/, `Unexpanded template token in ${page}`);
  assert.match(html, /<link rel="icon" href="(?:\/assets\/[^"]+|data:image\/svg\+xml[^"]+)"/);
  assert.match(html, /<link rel="stylesheet"[^>]* href="\/assets\/[^"]+\.css"/);
  if (page === 'index.html') {
    assert.match(html, /id="waitlist-form"[^>]*action="\/api\/waitlist"/);
    assert.match(html, /type="email"[^>]*required/);
    assert.match(html, /id="waitlist-status"[^>]*role="status"/);
    assert.match(html, /data-app-name="[^"]+"/);
    // Chat and feed previews fetch this picture by its full address.
    const [, card] = html.match(/<meta property="og:image" content="https:\/\/withoko\.com(\/[^"]+\.png)">/) ?? [];
    assert(card, 'No link-preview picture on the landing page');
    const picture = await readFile(resolve(dist, card.slice(1)));
    assert.equal(picture.readUInt32BE(16), 1200); assert.equal(picture.readUInt32BE(20), 630);
    assert.match(html, /<script type="module"[^>]* src="\/assets\/[^"]+\.js"/);
    const tutorials = [...html.matchAll(/<video src="(\/assets\/[^"]+\.mp4)" poster="(\/assets\/[^"]+\.jpg)"[^>]* muted[^>]* playsinline/g)];
    assert(tutorials.length > 0, 'No muted, inline tutorial videos on the landing page');
    await Promise.all(tutorials.flatMap(([, video, poster]) => [video, poster]).map((file) => readFile(resolve(dist, file.slice(1)))));
  }
  for (const [, asset] of html.matchAll(/(?:href|src)="(\/assets\/[^"]+)"/g)) linkedAssets.add(asset);
}
for (const asset of linkedAssets) {
  const contents = await read(asset);
  assert.doesNotMatch(contents, /sb_secret_|SUPABASE_SECRET_KEY|WAITLIST_IP_SALT/, `Server configuration leaked into ${asset}`);
  if (!asset.endsWith('.css')) continue;
  for (const [, font] of contents.matchAll(/url\((\/assets\/[^)]+\.ttf)\)/g)) fonts.add(font);
}
assert(fonts.size > 0, 'No local fonts in the bundled CSS');
await Promise.all([...fonts].map((font) => readFile(resolve(dist, font.slice(1)))));
assert.match(await read('geist-license.txt'), /SIL OPEN FONT LICENSE/);
console.log(`Verified ${pages.length} built pages, bundled assets and the font licence.`);

const release = JSON.parse(await readFile(resolve(import.meta.dirname, '../releases/preview.json'), 'utf8'));
assert.match(release.version, /^\d+\.\d+\.\d+$/);
assert(Number.isInteger(release.build) && release.build > 0);
assert(Number.isSafeInteger(release.bytes) && release.bytes > 0);
assert.match(release.sha256, /^[a-f0-9]{64}$/);
assert.equal(release.architecture, 'arm64');
for (const link of [release.downloadURL, release.checksumURL]) {
  const url = new URL(link);
  assert.equal(url.origin, 'https://github.com');
  assert(url.pathname.startsWith('/Veer376/oko-releases/releases/download/'));
  assert.equal(url.search, '');
}
const download = await read('download/index.html');
assert(download.includes(`href="${release.downloadURL}"`), 'Installer link differs from the release manifest');
assert(download.includes(`href="${release.checksumURL}"`), 'Checksum link differs from the release manifest');
assert(download.includes(release.sha256), 'Download page is missing the exact checksum');
assert.match(download, /It does not update automatically/);
assert.doesNotMatch(await read('index.html'), /Downloads aren’t available yet/);
console.log(`Verified preview ${release.version} build ${release.build}, installer URL and SHA-256.`);
